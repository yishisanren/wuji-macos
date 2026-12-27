#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""5-boot.py: re-verify tablet extents/block0/RAM rules + owner stamp + RTC offset + fastboot getvar unlocked, then fastboot boot."""
from __future__ import annotations
import os, re, sys, time, tempfile
from pathlib import Path
_HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(_HERE))
import wuji_common as paths, wuji_owner as owner
from wuji_common import (cli, BLOCK, DEV, adb, args, atomic_write, check_live, check_pin, command, fail, fastboot,
    inspect_tablet, live_file, record, release_json, same_release, select_device, sha256, su, check_args_rules, update_fat32_file, verify_boot_image)
from logs import pull_and_decode
from wuji_pack_lib import read_fat32_file, reseed_image

ZERO = bytes(BLOCK)

def _fb_var(name: str, serial: str) -> str:
    for ln in fastboot('getvar', name, serial=serial, timeout=30).splitlines():
        if m := re.match(rf'^{re.escape(name)}:\s*(.*)$', ln.strip(), re.I): return m.group(1).strip()
    return ''

def _header(name):
    data = su(f'{paths.PIN} rawreadat {paths.DIR}/{name}.img {DEV} 0 {BLOCK}', binary=True)
    if len(data)!=BLOCK: fail('LOG_CLEAR_FAIL','日志块头读取不完整','保留原件，重试取日志')
    return data

def _clear_archived(ns,m,dst):
    check_live(ns.release,m)
    headers = {}
    for kind in ('log','con'):
        with (dst/f'{kind}.bin').open('rb') as f: headers['wuji-'+kind] = f.read(BLOCK)
    if any(_header(n)!=h for n,h in headers.items()):
        fail('LOG_CLEAR_FAIL','日志块头与归档不符，已保留原件','重试 logs.py')
    for name, old in headers.items():
        if old == ZERO: continue
        path = m['files'][name]['file']
        live_file(path,m['files'][name])
        su(f'{paths.PIN} rawwriteat {path} {DEV} 0 {sha256(old)} --yes', input=ZERO)
        if _header(name)!=ZERO: fail('LOG_CLEAR_FAIL','日志清零回读失败','检查存储状态')

def _inject_rtc_offset(raw: bytearray, tab_dir: Path, first: bool) -> None:
    r = su('printf "%s %s\\n" "$(date +%s)" "$(cat /sys/class/rtc/rtc0/since_epoch)"', check=False)
    pts = r.stdout.decode('utf-8', 'replace').split() if r.returncode == 0 else []
    if len(pts) != 2 or not (pts[0].isdigit() and pts[1].isdigit()): return
    off = int(pts[0]) - int(pts[1])
    if not 0 < off <= 0xffffffff: return
    atomic_write(tab_dir / 'rtc-offset', f'{off}\n')
    txt = read_fat32_file(raw, 'EFI/UniXNU/unixnu.toml').decode('utf-8')
    m = re.search(r'(^args = ")([^"]*)(")', txt, re.M)
    if not m: return
    words = m.group(2).split()
    cur = next((int(w.split('=', 1)[1]) for w in words if w.startswith('wuji-rtc-offset=') and w.split('=', 1)[1].isdigit()), None)
    if cur is not None and abs(cur - off) <= 2: return
    new_words = [w for w in words if not w.startswith('wuji-rtc-offset=')]
    new_words.insert(1 if new_words and new_words[0] == 'data-reset=0' else 0, f'wuji-rtc-offset={off}')
    line = check_args_rules(new_words, first=first)
    try: update_fat32_file(raw, 'EFI/UniXNU/unixnu.toml', (txt[:m.start(2)] + line + txt[m.end(2):]).encode('utf-8'))
    except ValueError as e: fail('RTC_INJECT_FAIL', f'写入 wuji-rtc-offset 失败: {e}', '已缓存 tablet/rtc-offset，重跑 4-pack.py 后再启动')

def main():
    def _extra(p):
        p.add_argument('--first', action='store_true', help='启动首次开机镜像 (out/boot-first.img)')
        p.add_argument('--wait', type=int, default=None, help='等待回安卓的超时秒数')
        p.add_argument('--no-pull', action='store_true', help='回安卓后不自动拉取解码日志')
    ns = args('启动前重查平板位置、块 0、内存规则与 fastboot 解锁，再 fastboot boot', _extra)
    rel, img = release_json(), ns.work / 'out' / ('boot-first.img' if ns.first else 'boot.img')
    same_release(ns,__file__,'wuji_common.py','wuji_owner.py','wuji_boot_lib.py','wuji_pack_lib.py','logs.py')
    if not img.is_file(): fail('PREREQ_PACK', f'缺少启动镜像: {img}', f'先运行 4-pack.py{" --first" if ns.first else ""}')
    m = record(ns.work,complete=True)
    raw = bytearray(img.read_bytes())
    try:
        info = verify_boot_image(raw,ns.work,first=ns.first)
        if sha256(raw)!=m['images'].get(img.name): raise ValueError('stale image')
    except (ValueError,KeyError,OSError):
        fail('IMAGE_INVALID','镜像与本次安装或启动模式不符',command(ns,'4-pack.py',' --first' if ns.first else ''))
    serial = select_device()
    _, _, rom, _ = inspect_tablet(ns,rel,m)
    if rom!=m['rom']: fail('ROM_CHANGED','安卓版本或槽位已变更','重跑第 3 步刷新固件，再用第 4 步重打包')
    check_pin(ns.release)
    for f in m['files'].values(): live_file(f['file'],f)
    ext_dir = ns.work/'tablet/extents'
    if su(f'{paths.PIN} rawreadat {paths.DIR}/macos-root.img {DEV} 0 {BLOCK} 2>/dev/null', binary=True) != (ext_dir / 'macos-root.manifest.bin').read_bytes():
        fail('BLOCK0_MISMATCH', 'macos-root.img 块 0 与本地清单不符', '严禁启动，重跑 3-tablet.py')
    if su(f'{paths.PIN} rawreadat {paths.DIR}/macos-vroot.img {DEV} 0 {BLOCK} 2>/dev/null', binary=True) != (ns.work / 'out/vud/vroot.img').read_bytes()[:BLOCK]:
        fail('BLOCK0_MISMATCH', 'macos-vroot.img 块 0 与本地校验表不符', '严禁启动，重跑 3-tablet.py')

    if not ns.no_pull and any(_header(n)!=ZERO for n in ('wuji-log','wuji-con')):
        pull_and_decode(ns.release,ns.work,serial,archive_only=True)
    _inject_rtc_offset(raw, ns.work / 'tablet', ns.first)
    try:
        reseed_image(raw)
        verify_boot_image(raw,ns.work,first=ns.first)
    except (ValueError,KeyError,OSError): fail('IMAGE_INVALID','发送前复核失败','请重打启动镜像')
    owner.stamp_for_boot(ns,m,raw)
    with tempfile.NamedTemporaryFile(dir=img.parent,prefix='.boot-',suffix='.img',delete_on_close=False) as tmp:
        tmp.write(raw)
        tmp.close()
        send_img = Path(tmp.name)
        adb('shell', 'sync', serial=serial); adb('reboot', 'bootloader', serial=serial)
        end = time.monotonic() + 90
        while time.monotonic() < end:
            r = fastboot('devices', serial=None, timeout=15, check=False)
            if any(ln.split()[:1] == [serial] for ln in (r.stdout + r.stderr).decode('utf-8', 'replace').splitlines() if ln.strip()): break
            time.sleep(1)
        else: fail('FB_TIMEOUT', '90s 内未检测到 fastboot 设备', '安装 Google USB / Android Bootloader Interface 驱动' if os.name == 'nt' else '检查长边中间的 USB 口')
        prod, unlocked = _fb_var('product', serial).lower(), _fb_var('unlocked', serial).lower()
        if prod != 'wuji' or unlocked != 'yes':
            fastboot('reboot', serial=serial, check=False)
            fail('NOT_UNLOCKED' if unlocked != 'yes' else 'DEVICE_MODEL', 'fastboot 机型或解锁核对未通过',
                 '已尝试重启回安卓；解锁只认 fastboot getvar unlocked == yes')
        try: intact = send_img.read_bytes()==raw
        except OSError: intact = False
        if not intact:
            fastboot('reboot',serial=serial,check=False)
            fail('IMAGE_INVALID','发送副本已变化，已取消启动','请检查工作目录')
        r = fastboot('boot', str(send_img), serial=serial, timeout=180, check=False)
        if r.returncode != 0:
            fastboot('reboot', serial=serial, check=False)
            fail('FB_BOOT_FAIL',f'fastboot boot 失败 (exit {r.returncode})','已尝试重启回安卓，检查连接与驱动')
    del raw

    limit = ns.wait if ns.wait is not None else (info['autoreset'] + 180)
    print('镜像已通过 fastboot boot 送出（按 Ctrl-C 退出等待，回安卓后运行 logs.py）...' if (ns.wait is None and info['autoreset'] > 3600)
          else f'镜像已通过 fastboot boot 送出，等待回安卓（上限 {limit}s）...', flush=True)
    t0 = time.monotonic()
    try:
        while time.monotonic() - t0 < limit:
            r = adb('shell', 'getprop', 'sys.boot_completed', serial=serial, timeout=15, check=False)
            if r.returncode == 0 and r.stdout.decode('utf-8', 'replace').strip() == '1':
                print(f'平板已回到安卓（耗时 {int(time.monotonic() - t0)}s）')
                if not ns.no_pull:
                    dst = pull_and_decode(ns.release,ns.work,serial)
                    _clear_archived(ns,m,dst)
                return
            time.sleep(3)
    except KeyboardInterrupt:
        print('已退出等待，回安卓后运行',command(ns,'logs.py'))
        return
    fail('BOOT_TIMEOUT', f'{limit}s 内平板未回到安卓', '回安卓后运行 '+command(ns,'logs.py'))

if __name__ == '__main__': cli(main)
