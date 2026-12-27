#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Owner stamp of the macOS disk, and the Android guard that erases and renews it on every start.

The stamp is block 8191 of wuji-con.img. The kernel opens the disk only if it names the kernel's own block table and the
present first block of userdata. The computer changes it through pinfile alone, inside wuji-con.img, never at a bare disk
address. The guard is needed only where macOS starts without the computer, from a menu in the boot partition.
"""
from __future__ import annotations
import hashlib, json, re, struct, uuid, zlib
from pathlib import Path
import wuji_common as paths
from wuji_common import (BLOCK, DATA_TIERS, DEV, FILL_A, GIB, MIB, _ext_rows, _norm, check_live, check_pin, command, fail, live_file, names, record, sha256, su)
from wuji_boot_lib import classify, parse_boot_v4
from wuji_pack_lib import read_fat32_file

MAGIC, ZERO, LAST = b'WUJISTMP', bytes(BLOCK), 8191 * BLOCK
BASE = '/data/adb/wuji-owner'
CLEAR, SERVICE = '/data/adb/post-fs-data.d/wuji-owner-clear.sh', '/data/adb/service.d/wuji-owner-stamp.sh'
# The guard is only ever moved inside /data/adb. That tree is encrypted and /data/unixnu is not, so between the two mv would copy and delete, and
# leave half of it on each side when cut off. Root managers run nothing from here, and the dot keeps it out of the patterns in _found.
TRASH = '/data/adb/.Trash-wuji-'
FLUSH = f'blockdev --flushbufs {DEV} 2>/dev/null || true'
# Guards of earlier versions that may be replaced. Add the digests of clear.sh and service.sh here whenever either changes.
OLDER = {CLEAR: {'823122a6c5953e9c56f29ef415ae263ae6edb429afdc16d68430d95c3bdf6487'},
         SERVICE: {'88b777c30be7e923b4177512fa3760f43a99fe3053b5f05fc9871783444ea683', 'a0e5e8155f3ab299d9d2fe648b4159c5571c1f279d9f9b24c3884b67f83a8570'}}
STOP = '停止操作，保留工作目录。这一步没有放开平板上的任何文件'
ONLY_OURS = ('只恢复确认装过本工具常驻菜单的槽。它是当前槽，就按安装说明「恢复原厂启动分区（boot）」一节恢复成同版系统的原厂 boot，再重试。'
             '认不出，或者不是当前槽，就停下，不要试刷。这一步没有改动平板')


def _run(cmd, code, why, next=STOP, **kw):
    r = su(cmd, check=False, **kw)
    if r.returncode: fail(code, why, next)
    return _norm(r.stdout)


# ---- the stamp: same bytes as owner/stamp.sh and the kernel's wuji_stamp_verdict

def stamp(table_sha: str, head: bytes) -> bytes:
    body = MAGIC + struct.pack('<II', 1, 0) + bytes.fromhex(table_sha) + hashlib.sha256(head).digest()
    return (body + hashlib.sha256(body).digest()).ljust(BLOCK, b'\0')

def table(work: Path, m: dict) -> str:
    """SHA-256 of the kernel's block table for this installation, the rows verify_boot_image expects."""
    ext, vroot, data = work/'tablet/extents', work/'tablet/vroot.img', names(m)[5:]
    rows = {n: _ext_rows(ext/f'{n}.json') for n in names(m)}
    size = {n: sum(r[2] for r in v) for n, v in rows.items()}
    tables = vroot.stat().st_size//BLOCK - 1
    if (sha256(vroot) != m['verified']['macos-vroot'] or not 0 < tables < size['macos-vroot'] or
            [size[n] for n in ('wuji-export','wuji-log','wuji-con',*data)] != [65536,8192,8192,*(g*GIB//BLOCK for g in DATA_TIERS[m['data_gib']])]):
        fail('OWNER_GEOMETRY','磁盘布局与安装记录不符','停止操作，核对工作目录')
    segs = []
    def put(base, n, first, count):
        for at, phys, length in rows[n]:
            lo, hi = max(at,first), min(at+length,first+count)
            if lo < hi: segs.append((base+lo-first, phys+lo-at, hi-lo))
    put(0,'macos-vroot',0,1)
    put(1,'macos-root',1,size['macos-root']-1)
    put(size['macos-root'],'macos-vroot',1,tables)
    at = size['macos-root'] + tables + 1024
    for n in data:
        put(at,n,0,size[n])
        at += size[n]
    end = at + 262144
    put(end-73728,'wuji-export',0,65536)
    put(end-8192,'wuji-log',0,8192)
    put(end,'wuji-con',0,8192)
    if len(segs) > 8192: fail('OWNER_GEOMETRY','磁盘分段过多','停止操作')
    return sha256(b''.join(struct.pack('<3I',*s) for s in segs).ljust(8192*12,b'\0'))

def _block(con: dict, m: dict) -> int:
    """Where the kernel looks for the stamp, in blocks from the start of userdata."""
    hit = [(phys+LAST-at)//BLOCK for at, phys, length, _ in con['extents'] if at <= LAST < at+length]
    if con['size'] != LAST+BLOCK or len(hit) != 1 or not 0 < hit[0] <= m['userdata']['last']-m['userdata']['first']:
        fail('OWNER_GEOMETRY','控制台文件的位置与预期不符','停止操作，核对工作目录')
    return hit[0]

def _head() -> bytes:
    data = su(f'{FLUSH}; dd if={DEV} bs={BLOCK} count=1 2>/dev/null', binary=True)
    if len(data) != BLOCK: fail('OWNER_READ','安卓数据分区的首块读取不完整','检查连接后重试')
    return data

def _read(con: dict) -> bytes:
    data = su(f'{FLUSH}; {paths.PIN} rawreadat {con["file"]} {DEV} {LAST} {BLOCK} 2>/dev/null', binary=True)
    if len(data) != BLOCK: fail('OWNER_READ','归属标记读取不完整','检查连接后重试')
    return data

def _same(ns, con: dict | None):
    """The condition for every write of the stamp: our own pinfile, and the console file fixed exactly where the record has it."""
    if not con: fail('OWNER_LEFT','控制台文件已释放，但归属标记还在','停止操作，不要再启动任何旧的 macOS 镜像')
    check_pin(ns.release)
    live_file(con['file'],con)

def _put(ns, con: dict | None, new: bytes):
    """The only write of the stamp from the computer. pinfile writes only while the block still holds what was read here.
    The read-back decides, not the exit code."""
    _same(ns,con)
    old = _read(con)
    if old != new: su(f'{paths.PIN} rawwriteat {con["file"]} {DEV} {LAST} {sha256(old)} --yes', input=new, check=False)
    if _read(con) != new: fail('OWNER_WRITE','归属标记写入后读回不符',STOP)

def _marked(block: int) -> bool:
    """Read at the disk address, as the kernel does."""
    data = su(f'{FLUSH}; dd if={DEV} bs={BLOCK} count=1 skip={block} 2>/dev/null', binary=True)
    if len(data) != BLOCK: fail('OWNER_READ','归属标记读取不完整','检查连接后重试')
    return data.startswith(MAGIC)

def _valid(ns, m: dict) -> bool:
    return _read(m['files']['wuji-con']) == stamp(table(ns.work,m),_head())


# ---- the guard on the tablet

def _payload(ns, m: dict) -> dict[str, bytes]:
    owner, tab = ns.release/'install/owner', ns.work/'tablet'
    line = lambda v: f'{v}\n'.encode()
    ref = {f'{n}.json': line(json.dumps({k: m['files'][n][k] for k in ('file','size','extents')})) for n in names(m)}
    ref |= {'files': line('\n'.join(names(m))), 'table.sha256': line(table(ns.work,m)), 'stamp.block': line(_block(m['files']['wuji-con'],m)),
            'macos-root.sha256': line(sha256((tab/'extents/macos-root.manifest.bin').read_bytes())),
            'macos-vroot.sha256': line(sha256((tab/'vroot.img').read_bytes()[:BLOCK]))}
    return {'pinfile': (ns.release/'tools/pinfile').read_bytes(), 'stamp.sh': (owner/'stamp.sh').read_bytes(),
            'ref.sha256': line(sha256(b''.join(ref[k] for k in sorted(ref)))), **{f'ref/{k}': v for k, v in ref.items()}}

def _scripts(ns): return {CLEAR: sha256(ns.release/'install/owner/clear.sh'), SERVICE: sha256(ns.release/'install/owner/service.sh')}

def _found(ns) -> dict[str, tuple[str, str]]:
    """{path: (digest or kind, mode:owner:links)} of every guard file on the tablet. Stops at one this installer did not make."""
    out = _run('for d in /data/adb /data/adb/*; do [ ! -d "$d" ] || ls "$d" > /dev/null || exit 1; done\n'
               'for p in /data/adb/*wuji-owner* /data/adb/*/*wuji-owner*; do\n'
               '  [ -e "$p" ] || [ -L "$p" ] || continue\n'
               '  if [ -L "$p" ]; then t=link; elif [ -d "$p" ]; then t=dir; elif [ -f "$p" ]; then t=$(sha256sum < "$p") || exit 1; t=${t%% *}; else t=other; fi\n'
               '  s=$(stat -c %a:%u:%h "$p") && [ -n "$t" ] && [ -n "$s" ] || exit 1\n'
               '  echo "$t $s $p"\n'
               'done; echo end', 'OWNER_READ','无法查看平板上的安卓保护','检查 root 权限后重试').split('\n')
    if out[-2:] != ['end','']: fail('OWNER_READ','安卓保护的清单读取不完整','检查连接后重试')
    found = {p: (kind,stat) for kind, stat, p in (row.split(' ',2) for row in out[:-2])}
    now = _scripts(ns)
    for p, (kind, stat) in found.items():
        known = kind in OLDER[p] | {now[p]} if p in now else kind == 'dir' and re.fullmatch(rf'{BASE}(\.[0-9a-f]{{32}}\.new)?',p)
        if not known or stat.split(':')[1] != '0':
            fail('OWNER_UNKNOWN',f'平板上有来源不明的归属保护文件 {p}','没有改动它。确认来源并自行移走后再重试')
    return found

def _digests(folder: str) -> dict[str, str]:
    out = _run(f'cd {folder} && find . ! -type d -exec sha256sum {{}} +','OWNER_READ','无法核对安卓保护的内容','检查连接后重试')
    return {name[2:]: digest for digest, name in (row.split(None,1) for row in out.splitlines())}

def _problem(ns, m: dict, found: dict, *, started=False) -> tuple[str, str, str] | None:
    """Why the installed guard cannot be relied on. started: the root manager must have run it at this start of Android."""
    redo = command(ns,'owner-guard.py')
    want = {k: sha256(v) for k, v in _payload(ns,m).items()}
    have = {k: v for k, v in (_digests(BASE) if BASE in found else {}).items() if k not in ('last','early','cleared','.block')}
    if (have != want or len(found) != 3 or not found[BASE][1].startswith('700:') or
            any(found.get(p) != (digest,'700:0:1') for p, digest in _scripts(ns).items())):
        return 'OWNER_STALE','平板上的安卓保护不完整，或不属于这次安装和这个版本','刷新安卓保护 '+redo
    last, early, cleared, boot = _run(f'for f in {BASE}/last {BASE}/early {BASE}/cleared /proc/sys/kernel/random/boot_id; do echo "$(cat $f 2>/dev/null)"; done',
                             'OWNER_READ','无法读取安卓保护的结果','检查连接后重试').splitlines()
    if last == f'svc:no-flock {boot}':
        return 'OWNER_TOOLS','root 管理器在开机时没有 flock 命令可用，安卓保护不能工作','要继续用第 5 步启动，先移走安卓保护（装着菜单的要先恢复原厂启动分区） '+command(ns,'owner-guard.py',' --remove')+'。要用常驻菜单，先更新 root 管理器，重启后再试'
    if not boot or last != f'svc:ok {boot}':
        return 'OWNER_FAILED',f'安卓保护这次开机没有完成核对，停在 {last.split(" ")[0] or "未运行"}','刚开机就等一分钟再试。仍然这样就刷新安卓保护 '+redo
    if started and (early != boot or not cleared):
        return 'OWNER_REBOOT','安卓保护装好后，还没有在开机时清过一次归属标记','重启一次安卓，进桌面一分钟后重试。仍然这样说明当前的 root 方式不会在开机时运行它，不能写入常驻菜单'

def _place(ns, m: dict, con: dict | None) -> int | None:
    """The stamp's block, None if this installation never got as far as being stamped."""
    if 'macos-data0' not in m['verified']: return None
    try: return _block(con or json.loads((ns.work/'tablet/extents/wuji-con.json').read_bytes()),m)
    except (OSError,ValueError): fail('OWNER_GEOMETRY','缺少控制台文件的位置记录','找回原工作目录')

def _tools():
    """Without these nobody can tell whether a copy of the guard is still running. Asked before anything is changed."""
    _run(f'r=0; pgrep -f "wuji-owner-stam[p]" > /dev/null || r=$?; [ $r -le 1 ] && flock -n 0 < {paths.DIR}',
         'OWNER_TOOLS','平板的 root 命令行里 flock 或 pgrep 不能用，无法确认安卓保护是否还在运行','没有改动平板。先让 root 命令行能运行这两个命令，再重试')

def _withdraw(ns, m: dict, files: dict):
    """Late script out of Android's start, stamp erased, then the rest. Everything goes to a recycle folder, nothing is deleted."""
    found = _found(ns) if paths.DIR == paths.DEFAULT_DIR else {}      # the guard belongs to the primary installation
    # First every check, while nothing has been moved yet.
    con = files.get('wuji-con')
    block = _place(ns,m,con)
    if BASE in found:       # its stamp may be that of an earlier installation
        other = _run(f'cat {BASE}/ref/stamp.block','OWNER_READ','安卓保护里没有归属标记的位置，无法确认标记是否还在').strip()
        if not other.isdigit(): fail('OWNER_READ','安卓保护里的归属标记位置无法识别',STOP)
        if int(other) != block and _marked(int(other)):
            fail('OWNER_OTHER','平板上还有上一次安装留下的归属标记','重启一次安卓，让原有的保护清掉它，再重试')
    if block is not None and _marked(block): _same(ns,con)
    if found: _tools()
    trash = TRASH+uuid.uuid4().hex
    def away(p):
        _run(f'mv -n {p} {trash}/ && [ ! -e {p} ] && sync','OWNER_REMOVE','安卓保护移动失败')
    if found: _run(f'mkdir -m 700 {trash}','OWNER_REMOVE','无法建立回收目录')
    if SERVICE in found: away(SERVICE)
    # One started earlier may still be about to stamp. It has the path in its name, and it holds a lock on the folder.
    if found: _run(f'n=0; exec 8< {BASE if BASE in found else trash}\n'
                   'while r=0; pgrep -f "wuji-owner-stam[p]" > /dev/null || r=$?; [ $r -le 1 ] || exit 1; [ $r = 0 ] || ! flock -n 0 <&8; do\n'
                   '  n=$((n+1)); [ $n -le 60 ] || exit 1; sleep 1\n'
                   'done',
                   'OWNER_BUSY','安卓保护还在运行，或无法确认它已停下','等一分钟后重试')
    if block is not None and _marked(block):
        _put(ns,con,ZERO)
        if _marked(block): fail('OWNER_WRITE','归属标记没有清掉',STOP)
    for p in found.keys() - {SERVICE}: away(p)
    if found and _found(ns): fail('OWNER_REMOVE','安卓保护没有全部移走',STOP)

def primary_only():
    if paths.DIR != paths.DEFAULT_DIR: fail('OWNER_DIR','安卓保护只支持默认安装目录','独立目录的安装请继续用第 5 步启动')

def install(ns, m: dict):
    primary_only()
    check_live(ns.release,m)
    _tools()
    if _problem(ns,m,_found(ns)):
        data = _payload(ns,m)
        _withdraw(ns,m,m['files'])
        owner, stage = ns.release/'install/owner', f'{BASE}.{m["id"]}.new'
        data |= {'clear.sh': (owner/'clear.sh').read_bytes(), 'service.sh': (owner/'service.sh').read_bytes()}
        write = lambda cmd, **kw: _run(cmd,'OWNER_INSTALL','安卓保护写入失败','检查连接后重试同一条命令',**kw)
        write(f'mkdir -m 700 {stage} {stage}/ref')
        for name, body in data.items(): write(f'umask 077; cat > {stage}/{name}',input=body)
        write(f'chmod 700 {stage}/pinfile {stage}/*.sh')
        if _digests(stage) != {k: sha256(v) for k, v in data.items()}: fail('OWNER_INSTALL','安卓保护写入后读回不符','重试同一条命令')
        # The late script goes last: without it nothing stamps, and an unstamped disk does not start.
        write(f'mkdir -p {Path(CLEAR).parent.as_posix()} {Path(SERVICE).parent.as_posix()} && sync && [ ! -e {BASE} ] && mv -n {stage} {BASE} && [ ! -e {stage} ] && '
              f'mv -n {BASE}/clear.sh {CLEAR} && [ ! -e {BASE}/clear.sh ] && mv -n {BASE}/service.sh {SERVICE} && [ ! -e {BASE}/service.sh ] && sync')
    elif _valid(ns,m): return
    su(f'sh {SERVICE}',check=False,timeout=300)       # new, or the guard is in order and only the stamp is gone
    why = _problem(ns,m,_found(ns)) or (None if _valid(ns,m) else ('OWNER_STAMP','安卓保护运行后，平板上的归属标记仍对不上'))
    if why: fail(*why[:2],'不要写入常驻菜单。要继续用第 5 步启动，先移走安卓保护（装着菜单的要先恢复原厂启动分区） '+command(ns,'owner-guard.py',' --remove'))

def verify_ready(ns, m: dict):
    """Read only. Returns if this start of Android ran the present guard, and the stamp is right now valid for this installation."""
    primary_only()
    if record(ns.work,complete=True)['files'] != m['files']: fail('INSTALL_RECORD','安装记录已变化','重新运行这一步')
    check_live(ns.release,m)
    found = _found(ns)
    if not found: fail('OWNER_MISSING','安卓保护还没装，不能使用常驻菜单','先安装安卓保护 '+command(ns,'owner-guard.py'))
    if why := _problem(ns,m,found,started=True): fail(*why)
    if not _valid(ns,m): fail('OWNER_STAMP','平板上的归属标记对不上','重新运行 '+command(ns,'owner-guard.py'))

def verify_stamp(ns, m: dict):
    """Read only. What a menu started from the computer needs: no guard, but a stamp that is valid right now."""
    check_live(ns.release,m)
    if not _valid(ns,m):
        guard = f'装了安卓保护的，先刷新它 {command(ns,"owner-guard.py")}\n没装的，' if paths.DIR == paths.DEFAULT_DIR else ''
        fail('OWNER_STAMP','平板上没有这次安装的有效归属标记，从菜单进 macOS 会停住',
             f'{guard}先用电脑启动一次 macOS，它会写好标记 {command(ns,"5-boot.py")}\n回到安卓后再重试这一步')


# ---- called by 5-boot.py and uninstall.py

def stamp_for_boot(ns, m: dict, image: bytes):
    """Kernels up to 0.2.0 know no stamp and use this block for their log, so for them nothing is written."""
    kernel = read_fat32_file(image,'EFI/UniXNU/Payloads/kernel.macho')
    if MAGIC not in kernel and b'OWNER-STAMP' not in kernel: return
    want, at = table(ns.work,m), kernel.index(FILL_A)+184
    if kernel[at:at+32].hex() != want: fail('OWNER_GEOMETRY','启动镜像里的位置表与安装记录不符','重跑第 4 步')
    if paths.DIR == paths.DEFAULT_DIR:
        if found := _found(ns):
            if why := _problem(ns,m,found): fail(*why)
        elif any(map(_has_menu,('boot_a','boot_b'))):       # it would find this stamp on a later start, with nothing to erase it
            fail('OWNER_MISSING','启动分区里有双系统菜单，但安卓保护没有装','先安装安卓保护 '+command(ns,'owner-guard.py'))
    check_live(ns.release,m)
    head = _head()
    _put(ns,m['files']['wuji-con'],stamp(want,head))
    if _head() != head: fail('OWNER_CHANGED','写归属标记期间安卓数据分区的首块有变化','重试第 5 步')

def _has_menu(p: str) -> bool:
    """A quick look at the start of the kernel. False proves nothing, see slots_without_menu."""
    kernel = su(f'dd if=/dev/block/by-name/{p} bs=65536 count=1 2>/dev/null',binary=True)
    if len(kernel) != 65536: fail('BOOT_UNKNOWN',f'启动分区 {p} 读取不完整','检查连接后重试')
    kernel = kernel[BLOCK:]
    if kernel[:2] == b'\x1f\x8b':
        try: kernel = zlib.decompressobj(31).decompress(kernel,0x108)
        except zlib.error: kernel = b''
        if len(kernel) != 0x108: fail('BOOT_UNKNOWN',f'启动分区 {p} 里的内核解不开，无法确认有没有双系统菜单',ONLY_OURS)
    return kernel[0x100:0x108] == b'WUJIFAT1'

def _slot(p: str) -> list[str]:
    r = _run(f'set -e; dev=$(readlink -f /dev/block/by-name/{p}); [ -b "$dev" ]; grep -qx PARTNAME={p} /sys/class/block/${{dev##*/}}/uevent\n'
             'size=$(blockdev --getsize64 "$dev"); sum=$(sha256sum < "$dev"); echo $dev $size ${sum%% *}','BOOT_UNKNOWN',f'无法核对启动分区 {p}').split()
    if len(r) != 3 or not r[1].isdigit() or not 0 < int(r[1]) <= 256*MIB: fail('BOOT_UNKNOWN',f'启动分区 {p} 的信息不符合预期',STOP)
    return r

def _no_menu(raw: bytes) -> bool:
    if not raw.strip(b'\0'): return True       # an empty slot starts nothing
    if raw[:8] != b'ANDROID!': return False
    kind = classify(raw)
    if kind != 'modified': return kind == 'stock'
    # "modified" also covers what classify could not read. Accept only a kernel that is fully readable and has no menu in it.
    kernel = parse_boot_v4(raw)['kernel']
    if kernel[:2] == b'\x1f\x8b':
        d = zlib.decompressobj(31)
        try: kernel = d.decompress(kernel,512*MIB)
        except zlib.error: return False
        if not d.eof or d.unused_data or d.unconsumed_tail: return False      # cut off, or something behind it
    return kernel[0x38:0x3c] == b'ARMd' and b'WUJIFAT1' not in kernel

def slots_without_menu() -> dict[str, list[str]]:
    """Both boot slots as they are now. Stops unless it is certain that neither starts macOS."""
    print('正在核对两个启动分区，请保持连接。',flush=True)
    seen = {}
    for p in ('boot_a','boot_b'):
        seen[p] = _slot(p)
        raw = su(f'cat {seen[p][0]}',binary=True,timeout=600)
        if [str(len(raw)),sha256(raw)] != seen[p][1:]: fail('BOOT_CHANGED',f'启动分区 {p} 读取不完整或期间有变化','检查连接后重试')
        if not _no_menu(raw):
            fail('BOOT_MENU',f'启动分区 {p} 里还有双系统菜单，或内容无法识别',ONLY_OURS)
    return seen

def withdraw(ns, m: dict, files: dict, slots: dict[str, list[str]]):
    """The last step before any file is given back to Android: no guard, no stamp, and still no menu."""
    _withdraw(ns,m,files)
    if {p: _slot(p) for p in slots} != slots: fail('BOOT_CHANGED','核对之后启动分区有变化',STOP)
