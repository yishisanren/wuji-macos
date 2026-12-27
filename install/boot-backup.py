#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""boot-backup.py: read the active slot's boot into WORK/boot-backups/<ID>/, or check a saved one. Never writes to the tablet."""
from __future__ import annotations
import json, os, sys, tempfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wuji_common import args, atomic_write, cli, command, discard, fail, release_json
from wuji_boot_lib import backup_id, load_backup, read_backup, snapshot

KINDS = {'stock': '内核未压缩，自带校验与内容一致，可用于重建双系统。这不能证明它出自官方固件',
         'menu': '当前 boot 已是双系统菜单。已备份，但不能用来重建，重建需要同版系统的原厂 boot 备份',
         'modified': '当前 boot 被改过或无法识别。已备份，但不能用来重建。先查清是谁改的、手上的原厂 boot 从哪来；认不出就停下，不要试刷'}


def save_backup(work: Path, m: dict, raw: bytes) -> tuple[str, bool, dict]:
    root, id = work / 'boot-backups', backup_id(m)
    if root.exists() and not root.is_dir(): fail('BACKUP_INVALID', '备份路径不是目录', '核对工作目录')
    if root.is_symlink(): fail('BACKUP_INVALID', '备份目录被换成了链接', '停止操作，核对工作目录')
    root.mkdir(mode=0o700, exist_ok=True)
    root.chmod(0o700)
    if os.path.lexists(root / id):
        saved, _ = load_backup(work, id)
        return id, True, saved
    tmp = Path(tempfile.mkdtemp(prefix='.new-', dir=root))
    try:
        atomic_write(tmp / 'boot.img', raw, secret=True)
        atomic_write(tmp / 'manifest.json', json.dumps(m, indent=2, sort_keys=True) + '\n', secret=True)
        read_backup(tmp, id)
        if os.name != 'nt':
            fd = os.open(tmp, os.O_RDONLY)
            try: os.fsync(fd)
            finally: os.close(fd)
        tmp.rename(root / id)
    except BaseException:
        discard(tmp)
        raise
    if os.name != 'nt':
        fd = os.open(root, os.O_RDONLY)
        try: os.fsync(fd)
        finally: os.close(fd)
    return id, False, m


def main():
    ns = args('只读备份平板当前使用的 boot，或核对已有备份', lambda p: p.add_argument('--check', metavar='ID', help='只核对电脑上的这份备份，不连接平板'))
    release_json()
    if ns.check is not None:
        m, _ = load_backup(ns.work, ns.check)
        id, state = ns.check, '备份完好'
    else:
        print('正在读取平板当前的 boot 并核对，请保持连接，不要重启平板。', flush=True)
        m, raw = snapshot()
        id, reused, m = save_backup(ns.work, m, raw)
        state = '相同内容已经备份过，核对无误，沿用原备份' if reused else '备份完成'
    print(f'{state}：{ns.work / "boot-backups" / id}\n编号：{id}\n槽位：{m["rom"][1][1:].upper()}，备份时间：{m["created"]}\n{KINDS[m["kind"]]}。')
    if not m['ota_idle']: print('备份时系统更新还没完成，或无法确认更新状态。请完成更新并重启，再备份一次，用新备份重建。')
    if ns.check is None: print('以后核对这份备份：', command(ns, 'boot-backup.py', f' --check {id}'))


if __name__ == '__main__': cli(main)
