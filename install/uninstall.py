#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Remove only files in the device-bound, position-checked installation record."""
from __future__ import annotations
import json, sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import wuji_common as paths, wuji_owner as owner
from wuji_common import cli, GIB, args, check_pin, command, fail, identity, live_file, record, release_json, save, sha256, su, inode, reclaim, staging

def main():
    ns = args('核对并清理本次安装，默认仅预览',lambda p:p.add_argument('--yes',action='store_true'))
    release_json()
    m = record(ns.work)
    identity(m)
    # A failed preflight in older builds could leave only the initial local record.
    initial = {'chip','id','userdata','data_gib','rom','verified','files','images','ready'}
    tab = ns.work/'tablet'
    if (m.keys()-{'preview','tablet_dir'} == initial and m['ready'] is False and
            m['files'] == m['verified'] == m['images'] == {} and
            not (tab/'seed').exists() and not (tab/'extents').exists()):
        previous = m.pop('preview',None)
        preview = sha256(json.dumps(m,sort_keys=True).encode())
        if not ns.yes or previous != preview:
            save(ns.work,dict(m,preview=preview))
            fail('CONFIRM_REQUIRED','未开始建盘，仅归档电脑上的空安装记录，平板不做改动','没有盘文件要删。确定不用这份空安装记录了，才单独运行：\n'+command(ns,'uninstall.py',' --yes'))
        dest = ns.work/f"tablet-uninstalled-{m['id']}"
        if dest.exists() or dest.is_symlink(): fail('FILE_EXISTS','旧安装记录归档已存在','请先检查工作目录')
        tab.rename(dest)
        print('已归档电脑上的空安装记录，平板未改动。')
        return
    if paths.DIR != paths.DEFAULT_DIR: paths.check_ranges(m)
    check_pin(ns.release)
    slots = owner.slots_without_menu()
    files = dict(m['files'])
    present = set(su(f'ls -1 {paths.DIR}').splitlines())
    trial = f"rehearsal-{m['id']}"
    pending = m.get('pending')
    for name,path in ((pending,staging(m,pending)),(trial if m.get('trial') else None,f'{paths.DIR}/{trial}.img')):
        if name and name not in files and Path(path).name in present and not m.get('removing'):
            files[name] = live_file(path,pinned=False)
    def verify(name,f):
        path = f['file']
        ino = inode(path)
        resume = m.get('truncating')==[path,ino]
        got = live_file(path,pinned=not resume and name not in (pending,trial))
        if got!=f and not (resume and got['size']==0):
            fail('EXTENT_DRIFT','文件位置已变化','停止清理')
        return ino
    for name,f in list(files.items()):
        if Path(f['file']).name not in present:
            if m.get('removing'):
                if m.get('truncating',[None])[0] == f['file']: m.pop('truncating')
                del files[name]
                continue
            if f['file']==staging(m,name) and 'macos-data0' in m['verified']:
                files[name] = f = dict(f,file=f'{paths.DIR}/{name}.img')
        verify(name,f)
    for path,ino in list(m.get('trash',{}).items()):
        now = inode(path,optional=True)
        if now is None: del m['trash'][path]
        elif now!=ino: fail('EXTENT_DRIFT','回收对象已更换','停止操作')
    keep = present - {Path(f['file']).name for f in files.values()}
    trash = su(f'du -sk {paths.DIR}/.Trash-*{f" {owner.TRASH}*" if paths.DIR == paths.DEFAULT_DIR else ""} 2>/dev/null || true')      # the guard is the primary installation's
    kib = sum(int(line.split()[0]) for line in trash.splitlines() if line.split() and line.split()[0].isdigit())
    if m.get('removing'): print('上次卸载中断，下面是剩余清单。')
    print(f"将永久删除 {len(files)} 个固定文件，共 {sum(f['size'] for f in files.values())/GIB:.2f} GiB")
    for f in files.values(): print(f"  {f['file']}  {f['size']/GIB:.2f} GiB")
    print(f'回收目录共 {kib} KiB，仅清理已登记的 {len(m.get("trash",{}))} 项。保留其他文件 {len(keep)} 个、共享工具和电脑工作目录')
    for path in m.get('trash',{}): print('  '+path)
    print('两个启动分区都没有双系统菜单。删除前会先移走安卓保护，清除归属标记。')
    preview = sha256(json.dumps([files,m.get('trash',{})],sort_keys=True).encode())
    if not ns.yes or (not m.get('removing') and m.get('preview')!=preview):
        m['preview'] = preview
        save(ns.work,m)
        fail('CONFIRM_REQUIRED',('本次预览没有继续删除' if m.get('removing') else '这次只列清单，还没有删除任何东西')+'。含数据盘时，删除后不可恢复','逐项核对清单、备份好要保留的数据；确定要永久删除这套 macOS，才单独运行：\n'+command(ns,'uninstall.py',' --yes'))
    check_pin(ns.release,install=True)
    owner.withdraw(ns,m,files,slots)
    m.update(ready=False,removing=True,files=files)
    save(ns.work,m)
    for path in m.get('trash',{}): reclaim(ns,m,path,inode(path))
    for name,f in list(files.items()):
        reclaim(ns,m,f['file'],verify(name,f))
        del files[name]
        save(ns.work,m)
    (ns.work/'tablet').rename(ns.work/f"tablet-uninstalled-{m['id']}")
    print('卸载完成。请妥善保管本地旧安装记录、镜像和日志。')

if __name__ == '__main__': cli(main)
