#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""1-check.py: read-only host & tablet preflight (tools, model, root, unlock note, RAM rules, firmware, disk space)."""
from __future__ import annotations
import re, shutil, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wuji_common import (cli, DATA_TIERS, GIB, adb, args, check_android_root, fail, read_firmware, release_json, sha256, su, tool, inspect_tablet,
    record, command, staging, system_sizes, tablet_free, choose_data_gib,
    ANDROID_RESERVE, REHEARSAL)



def _check_tools():
    if sys.version_info < (3, 12):
        fail('TOOL_VERSION', f'需要 Python 3.12+，当前 {sys.version.split()[0]}', '请升级 Python 到 3.12 或更高版本')
    adb('version')
    fb_r = subprocess.run([tool('fastboot'), '--version'], capture_output=True, encoding="utf-8", errors="replace")
    if fb_r.returncode != 0: fail('TOOL_VERSION', 'fastboot --version 执行失败', '请重新安装 Android platform-tools')
    ip_r = subprocess.run([tool('ipsw'), 'version'], capture_output=True, encoding="utf-8", errors="replace")
    if ip_r.returncode != 0: fail('TOOL_VERSION', 'ipsw version 执行失败', '请安装 blacktop/ipsw (v3.1.530+)')
    iv = (ip_r.stdout or ip_r.stderr).strip()
    m = re.search(r'(\d+)\.(\d+)\.(\d+)', iv)
    if not m or tuple(map(int, m.groups())) < (3, 1, 530):
        fail('TOOL_VERSION', 'ipsw 版本过旧（需 >= 3.1.530）', '请升级 blacktop/ipsw')
    print(f'工具 OK: {sys.executable} Python {sys.version.split()[0]} / adb / fastboot / ipsw')


def _host_free(work: Path) -> int:
    p = work
    while not p.exists() and p != p.parent: p = p.parent
    return shutil.disk_usage(p).free


def options(parser):
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--data-gib', type=int, choices=sorted(DATA_TIERS), help='macOS 数据盘大小 (GiB)')
    group.add_argument('--list-data-sizes', action='store_true', help='只列出可选大小和安卓预计剩余空间')


SENSORS_PROBE = ("[ -s /vendor/etc/sensors/sns_reg_config ] && [ -s /sys/devices/soc0/soc_id ] && "
                 "find -L /vendor/etc/sensors/config -type f -name '*.json' -exec echo sensors-config \\; -quit && "
                 "find -L /mnt/vendor/persist/sensors/registry/registry -type f -exec echo sensors-registry \\; -quit")
MODEM_PROBE = ("find -L /vendor/firmware_mnt/image -type f -name 'modem.*' -exec echo modem \\; -quit && "
               "find -L /vendor/firmware_mnt/image -type f -name 'modem_dtb.*' -exec echo modem-dtb \\; -quit && "
               "find -L /vendor/firmware_mnt/image -type f -name 'ipa_fws.*' -exec echo ipa-fws \\; -quit && "
               "find -L /vendor/firmware_mnt/image/modem_pr -type f -exec echo modem-pr \\; -quit && "
               "find -L /vendor/firmware_mnt/image/modem_oem -type f -exec echo modem-oem \\; -quit")


def _source_present(cmd, items):
    for _ in range(2):
        r = su(cmd, check=False)
        if not r.returncode and len(r.stdout.splitlines()) == items: return True
        check_android_root()      # do not misreport a dropped connection or lost root as a missing source
    return False


def _check_extra_sources(video_missing):
    missing = []
    if video_missing:
        missing.append('提示: 缺少视频固件 qcom/video/vpu40_2v.mbn，H.264/HEVC 硬件解码不可用，仍可继续安装')
    if not _source_present(SENSORS_PROBE, 2):
        missing.append('提示: 缺少传感器注册表源文件，自动旋转和自动亮度不可用，仍可继续安装')
    if not _source_present(MODEM_PROBE, 5):
        missing.append('提示: 缺少基带固件或配置（qcom/modem/），移动网络不可用，仍可继续安装')
    print('\n'.join(missing) if missing else '附加固件源 OK: 视频、传感器、基带都在')


def main():
    ns = args('只读体检：工具、平板型号、root、内存规则与空间', options, lock=False)
    _check_tools()
    rel = release_json()
    need_host = GIB if (ns.work / 'ipsw/macos-root.img').is_file() else 35 * GIB
    free_host = _host_free(ns.work)
    if free_host < need_host:
        fail('HOST_SPACE', f'电脑空闲 {free_host / GIB:.1f} GiB，不足 {need_host / GIB:.0f} GiB', '清理磁盘或将 --work 换到空间足够的磁盘')
    print(f'电脑空间 OK: 可用 {free_host / GIB:.1f} GiB（需 >= {need_host / GIB:.0f} GiB）')
    if need_host>GIB: print('下载中间文件会移入回收站，建议同盘额外预留约 16 GiB。')
    print('真实解锁状态将在第 5 步用 fastboot getvar unlocked 确认')
    m = record(ns.work, optional=True)
    _, _, _, data_gib = inspect_tablet(ns, rel, m)
    firmware, video_missing = read_firmware(ns.release)
    _check_extra_sources(video_missing)
    other = [name for name, want, data in firmware if sha256(data) != want]      # never a graphics file, those stop above
    print(f'已读到 {len(firmware)} 个固件，其中 {len(other)} 个非图形固件与清单不同，第 3 步会使用平板原文件：\n  ' + '\n  '.join(other) if other
          else f'固件 OK: {len(firmware)} 个都在')
    free = tablet_free()
    root = ns.work / 'ipsw/macos-root.img'
    system = sum(system_sizes(root)) if root.is_file() and root.stat().st_size else 18 * GIB
    if not m:
        data_gib = choose_data_gib(free, system, data_gib, list_only=ns.list_data_sizes)
    elif not m['ready']:
        existing = sum(f['size'] for f in m['files'].values())
        if m.get('pending') and m['pending'] not in m['files']:
            path = staging(m, m['pending'])
            blocks = su(f'[ -f {path} ] && [ ! -L {path} ] && stat -c %b {path} || echo 0').strip()
            if blocks.isdigit():
                existing += min(int(blocks) * 512, 64 * GIB)
        needed = max(0, system + data_gib * GIB - existing) + REHEARSAL + ANDROID_RESERVE
        if free < needed:
            fail('TABLET_SPACE', f'安卓可用 {free / GIB:.2f} GiB，续装需要 {needed / GIB:.2f} GiB', '请先清理安卓存储空间')
    if ns.list_data_sizes:
        return
    print('体检通过。下一步', command(ns,'2-fetch.py',f' --data-gib {data_gib}'))


if __name__ == '__main__': cli(main)
