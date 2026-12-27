#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""owner-guard.py: install, refresh, check or remove the Android guard that a start menu in the boot partition needs."""
from __future__ import annotations
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import wuji_owner as owner
from wuji_common import args, cli, command, inspect_tablet, record, release_json, same_release

def main():
    def _extra(p):
        g = p.add_mutually_exclusive_group()
        g.add_argument('--check',action='store_true',help='只读核对，不改动平板')
        g.add_argument('--remove',action='store_true',help='移走安卓保护，macOS 文件不动，启动分区里有菜单时会拒绝')
    ns = args('安装或刷新安卓保护。只有常驻的双系统菜单需要它，每次用电脑启动不需要',_extra)
    owner.primary_only()
    rel = release_json()
    same_release(ns,__file__,'wuji_common.py','wuji_owner.py','wuji_boot_lib.py','wuji_pack_lib.py')
    m = record(ns.work,complete=True)
    if ns.check:
        owner.verify_ready(ns,m)
        print('安卓保护正常，归属标记有效，可以使用常驻菜单。')
        return
    inspect_tablet(ns,rel,m)
    if ns.remove:
        owner.withdraw(ns,m,m['files'],owner.slots_without_menu())
        print('安卓保护已移到平板的 /data/adb/.Trash-wuji-* 目录，归属标记已清除。macOS 仍可用第 5 步启动。')
        return
    owner.install(ns,m)
    print('安卓保护已装好，这次核对通过。装好后要重启一次安卓，进桌面一分钟后运行',command(ns,'owner-guard.py',' --check'))

if __name__ == '__main__': cli(main)
