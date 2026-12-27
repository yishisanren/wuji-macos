#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Shared helpers for wuji-macos host install scripts (Linux / macOS / Windows, stdlib only).

Exports (interface.md):
  tool(name), adb(*args, input=None, binary=False), su(cmd), push(local, remote), pull(remote, local),
  stream_in(iterable, cmd) -> (sha256_hex, nbytes, stdout), fastboot(*args), sha256(path),
  fail(code, why, next=''), args(desc) -> Args (ns.release/work/serial or 3-tuple), release_json().
"""
from __future__ import annotations
import argparse, gzip, hashlib, json, os, re, runpy, shutil, struct, subprocess, sys, tempfile, threading, time, tomllib, uuid
from pathlib import Path

MIB, GIB, BLOCK = 1 << 20, 1 << 30, 4096
ANDROID_RESERVE, REHEARSAL = 8 * GIB, 64 * MIB
DATA_TIERS = {64: (64,), 96: (64, 32), 128: (64, 64), 256: (64, 64, 64, 64)}
DIR, PIN, DEV = '/data/unixnu', '/data/local/tmp/pinfile', '/dev/block/by-name/userdata'
DEFAULT_DIR = DIR
UNPIN = '/data/local/tmp/wuji-unpin'
SYSTEM = ('macos-root', 'macos-vroot', 'wuji-export', 'wuji-log', 'wuji-con')
_FB_ALLOWED = frozenset({'devices', 'getvar', 'boot', 'reboot', '--version', 'help'})
_CTX: dict[str, object] = {'release': None, 'work': None, 'serial': None}


class Args(argparse.Namespace):
    def __iter__(self):
        yield from (self.release, self.work, self.serial)


def fail(code: str, why: str, next: str = '', *, exit_code: int = 1):
    print(f'FAILED {code}\n{why}\nNEXT: {next}', file=sys.stderr, flush=True)
    raise SystemExit(exit_code)


def cli(fn):
    try: fn()
    except (OSError, ValueError, TypeError, KeyError, EOFError, struct.error, subprocess.SubprocessError) as exc:
        fail('INPUT_ERROR',f'文件、命令或输入异常（{type(exc).__name__}）','检查输入、权限和可用空间后重试')

def tool(name: str) -> str:
    found = shutil.which(name)
    if not found:
        fail('NO_TOOL', f'找不到必需工具: {name}', f'请安装 {name} 并加入 PATH 后重试')
    return found


def command(ns, script, extra=''):
    if DIR != DEFAULT_DIR: extra += f' --tablet-dir {DIR}'
    exe = ('& ' if os.name == 'nt' else '') + f'"{sys.executable}" -X utf8'
    hint = '\n多设备请在命令末尾加 --serial 和目标设备号。' if ns.serial else ''
    return f'{exe} "{ns.release / "install" / script}" --release "{ns.release}" --work "{ns.work}"{extra}{hint}'

def args(desc: str, extra=None, argv=None, *, lock=True) -> Args:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, 'reconfigure'): stream.reconfigure(encoding='utf-8', errors='replace')
    if os.name != 'nt': os.umask(0o077)
    p = argparse.ArgumentParser(description=desc)
    p.add_argument('--release', required=True, type=Path, help='发布包目录')
    p.add_argument('--work', required=True, type=Path, help='工作目录')
    p.add_argument('--serial', default=None, help='平板序列号（多台设备时必填）')
    p.add_argument('--tablet-dir', default=DEFAULT_DIR, help=argparse.SUPPRESS)
    if extra: extra(p)
    ns = p.parse_args(argv, namespace=Args())
    global DIR, PIN, UNPIN
    if not re.fullmatch(r'/data/unixnu(?:-[a-z0-9]{1,16})?', ns.tablet_dir):
        fail('ARGS_INVALID','安装目录须为 /data/unixnu 或带小写字母数字后缀的同级目录','核对 --tablet-dir')
    DIR = ns.tablet_dir
    prefix = '/data/local/tmp/' + ('wuji-' + DIR[len(DEFAULT_DIR)+1:] + '-' if DIR != DEFAULT_DIR else '')
    PIN, UNPIN = prefix+'pinfile', prefix+'wuji-unpin'
    ns.release, ns.work = ns.release.resolve(), ns.work.resolve()
    if ',' in str(ns.work) or ',' in str(ns.release):
        fail('ARGS_INVALID','目录中的英文逗号会截断磁盘列表','请换用不含英文逗号的工作和发布目录')
    if lock:
        ns.work.mkdir(parents=True, exist_ok=True)
        ns._lock = (ns.work / '.install.lock').open('a+b')
        try:
            if os.name == 'nt':
                import msvcrt
                ns._lock.seek(0)
                msvcrt.locking(ns._lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(ns._lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError: fail('WORK_BUSY','工作目录正在使用或无法加锁','等待另一条命令结束后重试')
    ns.serial = ns.serial or os.environ.get('ANDROID_SERIAL') or None
    _CTX.update(release=ns.release, work=ns.work, serial=ns.serial)
    return ns


def release_json(release: Path | str | None = None) -> dict:
    rdir = Path(release).resolve() if release is not None else _CTX['release']
    if not rdir: fail('NO_RELEASE', '未指定发布包目录', '请传入 --release <发布包目录>')
    p = Path(rdir) / 'config' / 'release.json'
    try:
        cfg = json.loads(p.read_bytes())
        required = {'tools/pinfile','tools/wuji-unpin','scripts/wuji-first-boot.py','scripts/wuji-vud.py',
                    'kernel/root-policies.bin','scripts/wuji-memory-rules.py'}
        if not required <= cfg.get('files',{}).keys() or not re.fullmatch('[0-9a-f]{64}',cfg.get('ipsw',{}).get('root_img_sha256','')):
            fail('RELEASE_INVALID','缺少文件或系统盘摘要','使用完整发布包')
        for name, digest in cfg['files'].items():
            if Path(name).anchor or '..' in Path(name).parts or not (rdir/name).is_file() or sha256(rdir/name) != digest:
                fail('RELEASE_INVALID', f'发布文件缺失或摘要不符 {name}', '重新解压完整发布包')
        return cfg
    except (OSError, ValueError, TypeError, AttributeError):
        fail('RELEASE_INVALID', f'读取 {p} 失败', '请确认 --release 指向完整的发布包目录')


def same_release(ns, script, *modules, next=None):
    """The running script and the modules beside it are those of --release. Two versions would each miss what the other one left on the tablet."""
    for f in (Path(script).resolve().parent/n for n in (Path(script).name,*modules)):
        own = ns.release/'install'/f.name
        if not own.is_file() or f.read_bytes() != own.read_bytes():
            fail('RELEASE_MIXED','这个脚本和 --release 不是同一个版本',next or f'把 --release 改成这个脚本所在的发布包 "{f.parent.parent}"，或改用 --release 那个发布包自己的脚本')


def sha256(path: Path | str | bytes | bytearray | memoryview) -> str:
    if isinstance(path, (bytes, bytearray, memoryview)):
        return hashlib.sha256(path).hexdigest()
    with Path(path).open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def discard(path):
    """Recycle only installer scratch files; keep a local quarantine if OS trash is unavailable."""
    if not path.exists(): return
    cmd = ['/usr/bin/trash'] if sys.platform=='darwin' else ['gio','trash','--']
    if os.name!='nt' and shutil.which(cmd[0]) and not subprocess.run([*cmd,path],capture_output=True).returncode: return
    path.rename(Path(tempfile.mkdtemp(prefix='.Trash-',dir=path.parent))/path.name)

def replace_file(src,dst):
    for i in range(4):
        try: os.replace(src,dst); return
        except PermissionError:
            if os.name!='nt' or i==3: fail('FILE_LOCKED',f'文件被占用或无权写入 {dst}','关闭占用文件的程序后重试')
            time.sleep(0.2*(i+1))

def atomic_write(path: Path | str, data: bytes | str, *, secret: bool = False) -> Path:
    dst = Path(path); dst.parent.mkdir(parents=True, exist_ok=True)
    raw = data.replace('\r\n', '\n').encode('utf-8') if isinstance(data, str) else bytes(data)
    fd, tmp = tempfile.mkstemp(prefix=f'.{dst.name}.', dir=dst.parent)
    try:
        with os.fdopen(fd, 'wb') as f: f.write(raw); f.flush(); os.fsync(f.fileno())
        if secret and os.name != 'nt': os.chmod(tmp, 0o600)
        replace_file(tmp,dst)
        return dst
    except BaseException:
        discard(Path(tmp))
        raise


def _norm(raw: bytes) -> str: return raw.decode('utf-8', 'replace').replace('\r\n', '\n')
def _sh_quote(cmd: str) -> str: return "'" + cmd.replace("'", "'\"'\"'") + "'"
def _ser(first: str, serial: str | None) -> list[str]:
    s = serial if serial is not None else _CTX['serial']
    return ['-s', str(s)] if s and first not in ('devices', 'version', '--version', 'help') else []


def adb(*cmd_args, input=None, binary: bool = False, serial: str | None = None, timeout: int = 120, check: bool = True):
    if not cmd_args: fail('ADB_USAGE', 'adb 缺少子命令', '请检查脚本调用')
    argv = [tool('adb'), *_ser(str(cmd_args[0]), serial), *(str(a) for a in cmd_args)]
    data = input.encode('utf-8') if isinstance(input, str) else input
    try: r = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired: fail('ADB_TIMEOUT', f'adb {cmd_args[0]} 超时 ({timeout}s)', '检查平板长边中间的 USB 口连接后重试')
    if not check: return r
    if r.returncode != 0:
        fail('ADB_FAIL', f'adb {cmd_args[0]} 失败 (exit {r.returncode})', '确认平板已开安卓并授权 USB 调试后重试')
    return r.stdout if binary else _norm(r.stdout)


def su(cmd: str, *, input=None, binary: bool = False, serial: str | None = None, timeout: int = 120, check: bool = True):
    sub = ('shell', '-T', f'su -c {_sh_quote(cmd)}')
    return adb(*sub, input=input if input is not None else b"", binary=binary, serial=serial, timeout=timeout, check=check)


def push(local: Path | str, remote: str, *, serial: str | None = None, timeout: int = 600) -> str:
    return adb('push', str(local), remote, serial=serial, timeout=timeout)


def pull(remote: str, local: Path | str, *, serial: str | None = None, timeout: int = 600) -> str:
    Path(local).parent.mkdir(parents=True, exist_ok=True)
    return adb('pull', remote, str(local), serial=serial, timeout=timeout)


def stream_in(iterable, cmd: str, *, serial: str | None = None, timeout: int = 1800) -> tuple[str, int, str]:
    """Stream bytes into root command stdin while hashing; returns (sha256_hex, nbytes, stdout)."""
    argv = [tool('adb'), *_ser('shell', serial), 'shell', '-T', f'su -c {_sh_quote(cmd)}']
    proc = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    out_buf, err_buf = [], []
    def _drain(pipe, dst):
        try:
            while b := pipe.read(65536): dst.append(b)
        finally: pipe.close()
    t1, t2 = threading.Thread(target=_drain, args=(proc.stdout, out_buf), daemon=True), threading.Thread(target=_drain, args=(proc.stderr, err_buf), daemon=True)
    t1.start(); t2.start()
    h, nbytes, pipe_err = hashlib.sha256(), 0, None
    def _chunks():
        if isinstance(iterable, (str, os.PathLike)):
            with Path(iterable).open('rb') as f:
                while b := f.read(4 * MIB): yield b
        elif isinstance(iterable, (bytes, bytearray, memoryview)): yield bytes(iterable)
        else: yield from iterable
    try:
        for chunk in _chunks():
            if chunk: h.update(chunk); nbytes += len(chunk); proc.stdin.write(chunk)
    except (BrokenPipeError, OSError) as e: pipe_err = e
    finally:
        try: proc.stdin.close()
        except OSError: pass
    try: rc = proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        proc.kill(); proc.wait(); fail('ADB_TIMEOUT', f'写入平板超时 ({timeout}s)', '检查 USB 连接后重试')
    t1.join(5); t2.join(5)
    out, err = _norm(b''.join(out_buf)), _norm(b''.join(err_buf))
    if rc != 0 or pipe_err:
        fail('ADB_STREAM_FAIL', f'流式写入平板失败 (exit {rc})', '检查数据线与平板状态后重试')
    return h.hexdigest(), nbytes, out


def fastboot(*cmd_args, serial: str | None = None, timeout: int = 180, check: bool = True):
    if not cmd_args: fail('FB_USAGE', 'fastboot 缺少子命令', '请检查脚本调用')
    sub = str(cmd_args[0])
    if sub not in _FB_ALLOWED:
        fail('FB_FORBIDDEN', f'安全拦截：禁止 fastboot {sub}（仅允许 boot/getvar/devices/reboot）', '本工具永不刷写或擦除任何分区')
    argv = [tool('fastboot'), *_ser(sub, serial), *(str(a) for a in cmd_args)]
    try: r = subprocess.run(argv, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired: fail('FB_TIMEOUT', f'fastboot {sub} 超时 ({timeout}s)', '确认平板在 fastboot 模式且已装驱动')
    if not check: return r
    text = _norm(r.stdout) + _norm(r.stderr)
    if r.returncode != 0:
        fail('FB_FAIL', f'fastboot {sub} 失败 (exit {r.returncode})', '先检查连接。如果平板一直没有反应，确认没有在写入数据，再同时按住电源键和音量减键 8 秒以上强制关机，松开后再正常开机。强制关机可能丢失未保存的数据。')
    return text


def select_device(serial: str | None = None) -> str:
    s = serial if serial is not None else _CTX['serial']
    devs = {p[0]: p[1] for ln in adb('devices').splitlines()
            if ln.strip() and not ln.lstrip().startswith(('*', 'List of devices')) and len(p := ln.split()) >= 2}
    if s:
        st = devs.get(s)
        if st is None: fail('NO_DEVICE', '未找到指定的 adb 设备', '插紧平板长边中间的 USB 口并确认已开启 USB 调试')
        if st != 'device': fail('ADB_UNAUTH', '设备状态异常', '在平板屏幕允许 USB 调试授权，或重启回安卓桌面')
        _CTX['serial'] = s; return s
    ready = [k for k, v in devs.items() if v == 'device']
    if not ready:
        if any(v == 'unauthorized' for v in devs.values()): fail('ADB_UNAUTH', '平板未授权 USB 调试', '在平板屏幕点击「允许 USB 调试」后重试')
        fail('NO_DEVICE', '未检测到已进入安卓的平板', '连接平板长边中间的 USB 口并开启 USB 调试（Windows 需装 ADB 驱动）')
    if len(ready) > 1: fail('MULTI_DEVICE', f'检测到 {len(ready)} 台 adb 设备', '请用 --serial 指定目标平板，或拔掉其他设备')
    _CTX['serial'] = ready[0]; return ready[0]


def check_android_root() -> str:
    ser = select_device()
    if adb('shell', 'getprop', 'sys.boot_completed').strip() != '1':
        fail('NOT_ANDROID', '平板尚未完成安卓开机', '等待进入安卓桌面后重试（若在 fastboot 请先重启回安卓）')
    if 'uid=0' not in su('id'):
        fail('NO_ROOT', '未取得安卓 root 权限', '先在平板完成 root（如 Magisk/KernelSU）并授予 Shell root 后重试')
    return ser

def names(m):
    return [*SYSTEM, *(f'macos-data{i}' for i in range(len(DATA_TIERS[m['data_gib']])))]

def staging(m, name):
    return f"{DIR}/{name}.img.{m['id']}.new"

def save(work, m):
    if DIR != DEFAULT_DIR: m['tablet_dir'] = DIR
    atomic_write(work/'tablet/installed.json', json.dumps(m)+'\n', secret=True)

def record(work, *, optional=False, complete=False):
    tab = work/'tablet'
    p = tab/'installed.json'
    if optional and not p.exists(): return {}
    try:
        m = json.loads(p.read_bytes())
        if not re.fullmatch('[0-9a-f]{32}',m['id']) or len(m['chip']) != 64: raise ValueError()
        if m.get('tablet_dir', DEFAULT_DIR) != DIR:
            fail('INSTALL_DIR','目录与安装记录不符','使用原 --tablet-dir 和 --work')
        allowed = names(m)
        for nm, f in m['files'].items():
            if m.get('removing') and nm==f"rehearsal-{m['id']}" and f['file']==f'{DIR}/{nm}.img': continue
            if nm not in allowed or f['file'] not in (f'{DIR}/{nm}.img',staging(m,nm)): raise ValueError()
        if m.get('pending') and m['pending'] not in allowed: raise ValueError()
        for path,ino in m.get('trash',{}).items():
            if not re.fullmatch(rf'{DIR}/\.Trash-[0-9a-f]{{32}}/[^/]+',path) or not str(ino).isdigit(): raise ValueError()
            if path.split('/')[-1] not in {f'{n}.img' for n in allowed} | {staging(m,n).split('/')[-1] for n in allowed} | {f"rehearsal-{m['id']}.img"}: raise ValueError()
        if complete:
            if not m['ready'] or set(allowed) != set(m['files']) or not {'macos-root','macos-vroot','macos-data0'} <= m['verified'].keys():
                raise ValueError()
            if not all(re.fullmatch('[0-9a-f]{64}',h) for h in m['verified'].values()): raise ValueError()
            if sha256((tab/'seed').read_bytes().strip()) != m['chip']: fail('SEED_CHANGED','本地种子与安装记录不符','使用原工作目录')
            if json.loads((tab/'userdata.json').read_bytes()) != m['userdata']: raise ValueError()
            if {p.stem for p in (tab/'extents').glob('*.json')} != set(allowed): raise ValueError()
            for nm, f in m['files'].items():
                if f['file'] != f'{DIR}/{nm}.img' or json.loads((tab/'extents'/f'{nm}.json').read_bytes()) != f: raise ValueError()
            if tuple(m['files'][n]['size'] for n in allowed[5:]) != tuple(x*GIB for x in DATA_TIERS[m['data_gib']]): raise ValueError()
            check_ranges(m)
        return m
    except (OSError, TypeError, ValueError, KeyError, AttributeError):
        fail('INSTALL_RECORD','安装清单缺失、不完整或与本地位置表不符','核对原工作目录，未完成的安装请继续第 3 步')

def live_file(path, expected=None, *, pinned=True):
    r = su(f'[ ! -L {DIR} ] && [ -f {path} ] && [ ! -L {path} ] && [ "$(stat -c %h {path})" = 1 ] && {PIN} extents {path} --json',check=False)
    try: f = json.loads(r.stdout) if not r.returncode else {}
    except ValueError: f = {}
    if not isinstance(f,dict) or f.get('file') != path or (expected is not None and f != expected):
        fail('EXTENT_DRIFT','文件类型或物理位置与记录不符','停止操作，确认平板和工作目录')
    if pinned and ': pinned ' not in su(f'{PIN} status {path}'): fail('NOT_PINNED','文件未固定','检查 F2FS 状态')
    return f

def check_ranges(m, rehearsal=None):
    limit = (m['userdata']['last'] - m['userdata']['first'] + 1)*BLOCK
    spans = []
    for f in [*m['files'].values(), *([rehearsal] if rehearsal else [])]:
        at = 0
        for log, phys, size, flags in f['extents']:
            # Same FIEMAP flags as pinfile checked_layout: LAST, MERGED, ENCRYPTED, and its ENCODED bit.
            allowed = 0x1001 | (0x88 if flags & 0x80 else 0)
            if flags & ~allowed or size <= 0 or phys < 0 or log != at or (log|phys|size)%BLOCK or phys+size > limit:
                fail('EXTENT_INVALID','文件位置未对齐、不连续或超出分区','停止操作')
            spans.append((phys,phys+size))
            at += size
        if not at or at != f['size'] or (f is not rehearsal and len(spans) > 8192): fail('EXTENT_INVALID','位置表长度或段数错误','停止操作')
    if DIR != DEFAULT_DIR:
        # The optional second installation must never target the original pinned blocks.
        try:
            old = json.loads((_CTX['work']/'primary.json').read_bytes())['images']
            if not {'macos-root.img','macos-vroot.img','macos-data0.img','wuji-con.img','wuji-log.img','wuji-export.img'} <= old.keys():
                raise ValueError()
            for name, entry in old.items():
                f = entry['layout']
                if f['file'] != f'{DEFAULT_DIR}/{name}' or not f['extents']: raise ValueError()
                end = 0
                for log, phys, length, flags in f['extents']:
                    if log != end or phys < 0 or length <= 0 or phys+length > limit or (log|phys|length)%BLOCK:
                        raise ValueError()
                    spans.append((phys,phys+length))
                    end += length
                if end != f['size']: raise ValueError()
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            fail('PRIMARY_RECORD','缺少完整的原盘基线','核对工作目录和 primary.json')
    spans.sort()
    if any(b>c for (_,b),(c,_) in zip(spans,spans[1:])): fail('EXTENT_OVERLAP','固定文件物理位置重叠','停止操作')

def check_pin(rel, install=False):
    for name in (('pinfile','wuji-unpin') if install else ('pinfile',)):
        path, src = PIN if name=='pinfile' else UNPIN, rel/'tools'/name
        if DIR != DEFAULT_DIR:
            su(f'[ ! -L {path} ] && {{ [ ! -e {path} ] || {{ [ -f {path} ] && [ "$(stat -c %h {path})" = 1 ]; }}; }}')
        check = f'sha256sum {path} 2>/dev/null || true'
        if install and not su(check).strip():
            tmp = f'{path}.{uuid.uuid4().hex}.new'
            push(src,tmp)
            su(f'chmod 755 {tmp} && [ ! -L {path} ] && mv -n {tmp} {path}')
        if su(check).split()[:1] != [sha256(src)]:
            fail('PINFILE_MISMATCH','平板工具与发布包不一致','请检查版本，不覆盖已有工具')

def first_boot(rel):
    lib = runpy.run_path(str(rel/'scripts/wuji-first-boot.py'), init_globals={'INSTALL_PATHS': (DIR,PIN,UNPIN)})
    if DIR != DEFAULT_DIR and (lib.get('DIR'),lib.get('PIN'),lib.get('UNPIN')) != (DIR,PIN,UNPIN):
        fail('RELEASE_INVALID','建盘工具不支持独立目录','使用配套发布包')
    if not {'layout','reclaim','create_disk'} <= lib.keys(): fail('RELEASE_INVALID','缺少新版建盘补丁','请更新发布包')
    return lib

def inode(path,optional=False):
    absent = f'if [ ! -e {path} ] && [ ! -L {path} ]; then echo absent; exit; fi; ' if optional else ''
    result = su(absent+f'[ ! -L {DIR} ] && [ ! -L {Path(path).parent.as_posix()} ] && [ -f {path} ] && [ ! -L {path} ] && [ "$(stat -c %h {path})" = 1 ] && stat -c %i {path}',check=False)
    if optional and not result.returncode and result.stdout.strip()==b'absent': return None
    if result.returncode or not result.stdout.strip().isdigit(): fail('EXTENT_DRIFT','文件类型或链接数已改变','停止操作')
    return int(result.stdout)

def reclaim(ns,m,path,ino):
    old = m.get('trash',{}).get(path)
    if old is not None and ino != old: fail('EXTENT_DRIFT','回收文件已更换','停止操作')
    dst = None if old else f'{DIR}/.Trash-{uuid.uuid4().hex}/{Path(path).name}'
    if m.get('removing') and dst:
        if m.setdefault('truncating',[path,ino]) != [path,ino]: fail('EXTENT_DRIFT','清理对象已改变','停止操作')
        save(ns.work,m)
    try: first_boot(ns.release)['reclaim'](su,path,ino,dst)
    except OSError: fail('TRUNCATE_FAIL','解除固定、截断或移动空壳失败','检查文件与可用空间后重试')
    if dst:
        m.setdefault('trash',{})[dst] = ino
        m.pop('truncating',None)
        save(ns.work,m)

def identity(m):
    check_android_root()
    raw = su('cat /sys/devices/soc0/serial_number').strip()
    if not re.fullmatch(r'0x[0-9a-fA-F]+|[0-9]+',raw) or not 0 < (n:=int(raw,16 if raw.startswith('0x') else 10)) < 1<<64:
        fail('SEED_READ','无法读取芯片标识','检查 root 权限')
    seed = f'{n:016x}'
    if m and m['chip'] != sha256(seed.encode()): fail('SEED_CHANGED','设备与安装清单不符','换机请新建工作目录')
    block = Path(su(f'readlink -f {DEV}').strip()).name
    if not re.fullmatch(r'[a-zA-Z0-9_-]+',block): fail('USERDATA_ALIGN','无法定位分区','停止操作')
    try: start, size = (int(su(f'cat /sys/class/block/{block}/{k}')) for k in ('start','size'))
    except ValueError: fail('USERDATA_ALIGN','分区起止无法识别','停止操作')
    if start < 0 or size <= 0 or (start|size)%8: fail('USERDATA_ALIGN','分区没有按 4 KiB 对齐','停止操作')
    ud = dict(first=start//8,last=(start+size)//8-1,block_size=BLOCK)
    if m and m['userdata'] != ud: fail('USERDATA_MISMATCH','分区起止已变化','停止操作')
    return seed, ud

def check_install_target(work):
    tab = work / 'tablet'
    if (tab / 'seed').exists() or (tab / 'extents').exists():
        fail('INSTALL_RECORD', '已有设备资料但缺少安装清单', '找回原工作目录和安装清单')
    # Do not mistake an inaccessible directory or a broken link for an empty target.
    result = su(f'if [ -L {DIR} ]; then exit 1; elif [ -e {DIR} ]; then '
                f'[ -d {DIR} ] && ls -1A {DIR}; else echo :missing; fi', check=False)
    if result.returncode:
        fail('INSTALL_DIR', '无法确认平板上的安装目录', '检查目录类型和读取权限')
    seen = result.stdout.decode(errors='replace').splitlines()
    if any(re.fullmatch(r'(?:macos-(?:data\d+|v?root)|wuji-(?:con|export|log))\.img(?:\..*)?', f) for f in seen):
        fail('FILE_EXISTS', '平板上已有盘文件，缺少对应安装记录', '找回原工作目录，不要覆盖')
    if DIR != DEFAULT_DIR and seen != [':missing']:
        fail('INSTALL_DIR', '指定的独立安装目录已存在', '核对安装目录和工作目录')


def system_sizes(root):
    aligned = -(-root.stat().st_size // (2 * MIB)) * 2 * MIB
    return aligned, 160 * MIB, 256 * MIB, 32 * MIB, 32 * MIB


def tablet_free():
    values = su('stat -f -c "%a %S" /data').split()
    if len(values) != 2 or not all(v.isdecimal() for v in values) or not int(values[1]):
        fail('STORAGE_UNKNOWN', '读不到安卓剩余空间', '检查 /data 后重试')
    return int(values[0]) * int(values[1])


def choose_data_gib(free, system, requested=None, *, list_only=False):
    # Rehearsal space is temporary. The reserve remains available to Android.
    remaining = {g: free - system - g * GIB for g in sorted(DATA_TIERS)
                 if free >= system + g * GIB + REHEARSAL + ANDROID_RESERVE}
    print(f'安卓目前可用 {free / GIB:.2f} GiB，系统文件预计占 {system / GIB:.2f} GiB。')
    if not remaining:
        minimum = system + min(DATA_TIERS) * GIB + REHEARSAL + ANDROID_RESERVE
        fail('TABLET_SPACE', f'最小的 {min(DATA_TIERS)} GiB 数据盘也放不下，至少需要 {-(-minimum * 10 // GIB) / 10:.1f} GiB 空闲。',
             '请先清理安卓存储空间，再运行第 1 步')
    print('macOS 数据盘      装完后安卓预计剩余')
    for g, left in remaining.items():
        print(f'  {g:3d} GiB          {left / GIB:.2f} GiB')
    print('预计剩余空间包含给安卓留的 8 GiB。数据盘建好后不能直接改大小。')
    options = '、'.join(map(str, remaining))
    if list_only:
        print('选定后，在第 1 步命令末尾用 --data-gib 和选定的数字替换 --list-data-sizes。')
        return
    if requested is not None:
        if requested not in remaining:
            fail('TABLET_SPACE', f'当前放不下 {requested} GiB 数据盘', f'清理空间，或用 --data-gib 选择 {options} GiB')
        return requested
    if not sys.stdin or not sys.stdin.isatty():
        fail('DATA_TIER', '还没有选择数据盘大小', f'请先选择 {options} GiB，再用 --data-gib 指定大小')
    while True:
        try:
            answer = input(f'给 macOS 多少 GiB？请输入 {options}，或输入 q 退出：').strip()
        except (EOFError, KeyboardInterrupt):
            answer = 'q'
        if answer.lower() == 'q':
            fail('CANCELLED', '已取消，未分配数据盘', '需要安装时再运行')
        if answer in map(str, remaining):
            return int(answer)
        print('请输入上表中的数据盘容量。')


def inspect_tablet(ns, rel, m):
    if m.get('removing'):
        fail('UNINSTALL_INCOMPLETE', '上次卸载中断', '先完成卸载')
    seed, ud = identity(m)
    prop = lambda k: adb('shell','getprop',k).strip()
    models = ' '.join(prop(k) for k in ('ro.product.model','ro.product.device','ro.product.vendor.model','ro.product.vendor.device'))
    soc = prop('ro.soc.model')
    if not re.search(r'\b(TB324ZC|wuji|iPA2693)\b',models,re.I) or (soc and 'SM8850' not in soc.upper()):
        fail('DEVICE_MODEL','机型或芯片不符','仅支持 TB324ZC / wuji / iPA2693')
    if prop('ro.boot.flash.locked')=='1' or prop('ro.boot.verifiedbootstate')=='green':
        print('警告：安卓报告未解锁。以 Fastboot 的 unlocked 为准，是 yes 就继续',file=sys.stderr)
    rom = [prop('ro.build.fingerprint'),prop('ro.boot.slot_suffix')]
    if not rom[0] or rom[1] not in ('_a','_b'): fail('ROM_UNKNOWN','安卓版本或槽位未知','停止操作')
    rules = ns.release/'scripts/wuji-memory-rules.py'
    if not rules.is_file(): fail('RELEASE_INVALID','缺少内存规则','检查发布包')
    ram = runpy.run_path(str(rules))['recognize'](su('cat /sys/firmware/fdt', binary=True))
    if ram.get('format') != 1 or ram.get('code') != 'OK':
        fail('RAM_RULE', f"内存布局未知 {ram.get('code')} (want={ram.get('want')} got={ram.get('got')})", '停止操作')
    if int(ram['window_size'],16) > min(int(str(rel['max_window_bytes']),0),0x600000000):
        fail('RAM_WINDOW_CAP','内存窗口超过固件上限','检查发布包')
    bc = su('cat /proc/bootconfig', check=False)
    match = re.search(rb'SM8850P_(\d+)\+(\d+)_',bc.stdout) if not bc.returncode else None
    if match and int(match[1]) != ram['gib']: fail('RAM_RULE',f"配置 {int(match[1])} GB 与设备树 {ram['gib']} GB 冲突",'停止操作')
    if not m:
        check_install_target(ns.work)
    tier = getattr(ns, 'data_gib', None) or m.get('data_gib')
    if m and tier != m['data_gib']:
        fail('DATA_TIER', '已有安装不能改大小', f"沿用原数据盘 {m['data_gib']} GiB")
    print(f"内存 {ram['gib']} GB", '推算，未经实机验证' if ram['gib'] != 16 else '')
    if m:
        print(f"沿用已有的 {tier} GiB 数据盘，不能直接改大小。")
    return seed, ud, rom, tier


FIRMWARE_DIRS = '/odm/firmware', '/vendor/firmware'      # Android systems for this tablet differ in which of the two holds a file
OPTIONAL_FIRMWARE = {'qcom/video/vpu40_2v.mbn'}          # Missing video only loses hardware decoding; do not block installation.


def read_firmware(release):
    """((name, expected digest, data), optional missing paths) from firmware.tsv; other missing files stay fatal."""
    tsv = release / 'config/firmware.tsv'
    if not tsv.is_file(): fail('RELEASE_INVALID', f'发布包缺少 {tsv}', '确认 --release 指向完整发布包')
    def read(at):
        r = su(f'cat {at}', binary=True, check=False)
        return b'' if r.returncode else r.stdout
    found, missing, optional_missing = [], [], []
    for line in tsv.read_text(encoding='utf-8').splitlines():
        if not line.strip() or line.startswith('#'): continue
        path, name, want = line.strip().split('\t')
        wrong = []
        for at in dict.fromkeys((path, *(f'{d}/{path.rpartition("/")[2]}' for d in FIRMWARE_DIRS))):
            if not (data := read(at)):
                check_android_root()      # a connection lost for a moment looks the same as a missing file
                if not (data := read(at)): continue
            got = sha256(data)
            if got != want and name.startswith('wuji-gpu/'):
                fail('FW_GPU_MISMATCH', f'图形固件哈希不符: {at} (got {got[:16]}, want {want[:16]})', '图形固件与内核不匹配，禁止继续')
            if got == want or at == path:
                found.append((name, want, data))
                break
            wrong.append(at)
        else:
            detail = path + ''.join(f'\n    {at} 有同名文件，内容不符，没有使用' for at in wrong)
            if name in OPTIONAL_FIRMWARE: optional_missing.append(name)
            else: missing.append(detail)
    if missing:
        fail('FW_MISSING', f'有 {len(missing)} 个固件没有读到:\n  ' + '\n  '.join(missing), '检查连接和 root 权限，确认平板是 TB324ZC、安卓系统完整，再重试一次。仍然缺就停下，不要从别处拷固件，带上这份清单和安卓版本提 issue')
    return found, optional_missing


def check_live(release, m):
    identity(m)
    check_pin(release)
    for f in m['files'].values(): live_file(f['file'],f)


def run_py(script: Path, argv: list[str], label: str, env=None):
    if not script.is_file(): fail('RELEASE_INVALID', f'发布包缺少脚本: {script}', '检查发布包完整性')
    r = subprocess.run([sys.executable, '-X','utf8','-B', str(script), *argv], capture_output=True, encoding='utf-8',errors='replace', env=env)
    if r.returncode != 0:
        fail('PACK_STEP_FAIL', f'{label} 失败 (exit {r.returncode})', '检查输入后重试')

def build_vud(ns,m,out):
    ext,ipsw = ns.work/'tablet/extents',ns.work/'ipsw'
    paths = [ext/f'{n}.json' for n in names(m)]
    run_py(ns.release/'scripts/wuji-vud.py', [paths[0],paths[1],paths[3],ipsw/'OS.vroot',
        f"{ipsw/'SystemOS.vroot'},{ipsw/'App.vroot'}",out,','.join(map(str,paths[5:])),paths[2],paths[4]],'wuji-vud.py')
    if json.loads((out/'vud.json').read_bytes())['segments']>8192: fail('EXTENT_INVALID','磁盘分段过多','停止操作')


# Shared boot policy and independent payload checks.
FILL_A = bytes.fromhex('9d1ed63f7f8dd7675dcb3c51612cca7721588f50344829a819deab982584752d')
FILL_B = hashlib.sha256(b'wuji firmware slots v1').digest()
FW_SLOTS = (('gen80200_gmu.bin', 131072), ('gen80200_sqe.fw', 131072), ('gen80200_zap.mbn', 16384))
UEFI_RAM_MARK = re.compile(rb'WUJI-RAM more=([0-3]) try=([0-3])\0')
STORAGE_DXE_RE = re.compile(rb'(?:Ufs|Sdcc)[A-Za-z]*Dxe', re.I)

def patch_dtb(dtb: bytes, nodes: list[dict]) -> bytes:
    """Pure-Python FDT v17 node inserter (replaces fdtput for [[bootimg.dtb_node]])."""
    if not nodes: return dtb
    magic, _, st_off, str_off, rsv_off, ver, lver, cpuid, str_sz, st_sz = struct.unpack_from('>10I', dtb)
    if magic != 0xd00dfeed or ver != 17 or str_off != st_off + st_sz: raise ValueError('unsupported FDT layout')
    st, strs = bytearray(dtb[st_off:st_off + st_sz]), bytearray(dtb[str_off:str_off + str_sz])
    def sidx(name: str) -> int:
        raw = name.encode('ascii') + b'\0'; pos = strs.find(raw)
        if pos >= 0 and (pos == 0 or strs[pos - 1] == 0): return pos
        pos = len(strs); strs.extend(raw); return pos
    for spec in nodes:
        parts = [p for p in spec['path'].split('/') if p]; parent, leaf = '/' + '/'.join(parts[:-1]), parts[-1]
        cur, stack, ins, exists = 0, [], -1, False
        while cur + 4 <= len(st):
            tag = struct.unpack_from('>I', st, cur)[0]
            if tag == 1:
                end = st.index(b'\0', cur + 4); stack.append(st[cur + 4:end].decode())
                if '/' + '/'.join(p for p in stack if p) == spec['path']: exists = True
                cur = (end + 4) & ~3
            elif tag == 2:
                if '/' + '/'.join(p for p in stack if p) == parent: ins = cur
                stack.pop(); cur += 4
            elif tag == 3: cur = (cur + 12 + struct.unpack_from('>I', st, cur + 4)[0] + 3) & ~3
            elif tag == 9: break
            else: cur += 4
        if exists: continue
        if ins < 0: raise ValueError(f'DTB parent missing: {parent}')
        lb = leaf.encode('ascii') + b'\0'; chunk = bytearray(struct.pack('>I', 1) + lb + bytes(-len(lb) % 4))
        for prop in spec.get('props', []):
            vals = prop['value'] if isinstance(prop['value'], list) else [prop['value']]
            k = prop.get('type', 's')
            raw = b''.join(str(v).encode('ascii') + b'\0' for v in vals) if k == 's' else b''.join(struct.pack('>I', int(str(v), 16 if k == 'x' else 0)) for v in vals)
            chunk.extend(struct.pack('>III', 3, len(raw), sidx(prop['name'])) + raw + bytes(-len(raw) % 4))
        st[ins:ins] = chunk + struct.pack('>I', 2)
    hdr = struct.pack('>10I', magic, st_off + len(st) + len(strs), st_off, st_off + len(st), rsv_off, ver, lver, cpuid, len(strs), len(st))
    return hdr + dtb[40:st_off] + bytes(st) + bytes(strs)

def update_fat32_file(image: bytearray, path: str, new_data: bytes) -> None:
    """Overwrite a small FAT32 file within its existing cluster allocation and refresh boot_v0 SHA-1."""
    from wuji_pack_lib import _fat32_locate, boot_v0_digest
    offs, cl_sz, _, dir_ent_off = _fat32_locate(image, path)
    if len(new_data) > len(offs) * cl_sz: raise ValueError(f'{path} exceeds allocated clusters')
    padded = new_data + bytes(len(offs) * cl_sz - len(new_data))
    for i, at in enumerate(offs): image[at:at + cl_sz] = padded[i * cl_sz:(i + 1) * cl_sz]
    struct.pack_into('<I', image, dir_ent_off + 28, len(new_data))
    image[576:596] = boot_v0_digest(image)

def check_uefi_fd(fd_bytes: bytes) -> None:
    if STORAGE_DXE_RE.search(fd_bytes): raise ValueError('UEFI contains Ufs/Sdcc storage DXE driver')
    marks = UEFI_RAM_MARK.findall(fd_bytes)
    if marks != [(b'2',b'0')]: raise ValueError(f'UEFI WUJI-RAM marker invalid: {marks}')

def check_loaders(pairs):
    for pair in pairs:
        if pair.keys() != {'abl', 'efisp'} or not all(re.fullmatch('[0-9a-f]{64}', v) for v in pair.values()): raise ValueError('引导程序摘要格式不符')

def check_args_rules(words: list[str], *, first: bool = False) -> str:
    seen: dict[str, str | None] = {}
    for w in words:
        if not re.fullmatch(r'[A-Za-z0-9_.\-]+(=[A-Za-z0-9_.,/\-:=]+)?', w): raise ValueError(f'invalid boot arg: {w}')
        k, sep, v = w.partition('=')
        if k in seen: raise ValueError(f'duplicate boot arg: {k}')
        seen[k] = v if sep else None
    if any(k.startswith('window-trial') or k=='window-auto' for k in seen):
        raise ValueError('public release requires automatic production memory layout')
    if seen.get('data-reset') != '0': raise ValueError(f'data-reset must be data-reset=0, got {seen.get("data-reset")!r}')
    ar = seen.get('wuji-autoreset') or ''
    if not re.fullmatch(r'[1-9][0-9]{0,9}', ar) or int(ar) > 2147483617: raise ValueError(f'wuji-autoreset must be 1..2147483617, got {ar!r}')
    if seen.get('wuji-sleep') in ('1', '2') and (seen.get('wuji-outside') == 'adopt' or seen.get('awdl') == '1'): raise ValueError('wuji-sleep conflicts with awdl/adopt')
    if seen.get('wuji-usb-cold', '1') not in ('0', '1'): raise ValueError('wuji-usb-cold=2|3 is for test images only')
    if seen.get('wuji-dp-low') == '1' and seen.get('wuji-dp') not in ('2', '3'): raise ValueError('wuji-dp-low=1 requires wuji-dp=2|3')
    if first and seen.get('vc-text') != '1': raise ValueError('--first requires vc-text=1')
    line = ' '.join(words)
    if len(line.encode('ascii')) > 1000: raise ValueError(f'boot args {len(line)} > 1000 bytes')
    return line

def _ext_rows(path: Path) -> list[tuple[int, int, int]]:
    info = json.loads(path.read_text(encoding='utf-8')); out, at = [], 0
    for a, b, c, _ in sorted(info['extents']):
        if a != at or b < 0 or c <= 0 or (a | b | c) % BLOCK: raise ValueError(f'{path.name}: bad extent')
        out.append((a // BLOCK, b // BLOCK, c // BLOCK)); at += c
    if not at or at != info['size']: raise ValueError(f'{path.name}: extent size mismatch')
    return out

def _check_identity(img, work, first):
    from wuji_pack_lib import read_fat32_file
    adt = read_fat32_file(img, 'EFI/UniXNU/Payloads/kernel.macho.adt')
    field = struct.pack('<32sI',b'unique-chip-id',8)
    if adt.count(field)!=1 or field+struct.pack('<Q',int((work/'tablet/seed').read_bytes(),16)) not in adt:
        raise ValueError('image chip identity mismatch')
    payload = read_fat32_file(img, 'EFI/UniXNU/Payloads/kernel.macho.gpuaddon')
    magic,count,_,size = struct.unpack_from('<8sIIQ',payload)
    if magic!=b'NGPUADD2' or size!=len(payload): raise ValueError('invalid addon')
    at, users = 24, []
    for _ in range(count):
        if at+24>size: raise ValueError('truncated addon')
        length, mode, n, compressed = struct.unpack_from('<IIQQ',payload,at)
        at += 24
        path = payload[at:at+length]
        at += (length+7)&~7
        if path==b'setup/account.plist\0': users.append(mode if n and compressed else 0)
        at += (compressed+7)&~7
    if at!=size or users!=([0o600] if first else []): raise ValueError('image account mode mismatch')


def verify_boot_image(img_src: Path | bytes | bytearray, work: Path, *, first: bool = False, expect_files: dict[str, bytes] | None = None) -> dict:
    """Offline safety check of boot.img: header, UEFI, FAT32 payload, args, and independent block table."""
    from wuji_pack_lib import read_fat32_file, boot_v0_digest
    img = img_src.read_bytes() if isinstance(img_src, Path) else bytes(img_src)
    if len(img) < 4096 or img[:8] != b'ANDROID!': raise ValueError('not an Android boot image')
    ksz, rsz, page, hver = struct.unpack_from('<I4xI16xII', img, 8)
    if (hver, page) != (0, 4096) or rsz > 192 * MIB or img[576:596] != boot_v0_digest(img): raise ValueError('boot.img header/size/SHA-1 invalid')
    kern_blob = img[page:page + ksz]; dtb_off = kern_blob.rfind(b'\xd0\x0d\xfe\xed')
    if dtb_off <= 0: raise ValueError('missing appended DTB')
    shim_fd = gzip.decompress(kern_blob[:dtb_off])
    if len(shim_fd) <= 224: raise ValueError('bootshim+UEFI truncated')
    check_uefi_fd(shim_fd[224:])
    cfg = tomllib.loads(read_fat32_file(img, 'EFI/UniXNU/unixnu.toml').decode('utf-8'))
    entries = cfg.get('entry') or []
    _strs = lambda v: [v] if isinstance(v, str) else [s for x in (v.values() if isinstance(v, dict) else v if isinstance(v, list) else ()) for s in _strs(x)]
    for part in [cfg, *entries]:
        dr = [t for s in _strs(part) for t in re.split(r'[\s\0]+', s) if t.split('=')[0] == 'data-reset']
        if dr not in ([], ['data-reset=0']): raise ValueError(f'forbidden data-reset: {dr}')
    xnu = [e for e in entries if e.get('type') == 'xnu']
    if len(xnu) != 1: raise ValueError('expected 1 xnu entry')
    line = check_args_rules(xnu[0].get('args', '').split(), first=first)
    _check_identity(img,work,first)
    kernel = read_fat32_file(img, 'EFI/UniXNU/Payloads/kernel.macho')
    if kernel.count(FILL_A) != 1 or kernel.count(FILL_B) != 1: raise ValueError('kernel missing unique fill areas')
    a, b = kernel.index(FILL_A), kernel.index(FILL_B); h, fw = kernel[a:a + 98560], kernel[b:b + 278560]
    if len(h) != 98560 or len(fw) != 278560 or hashlib.sha256(h[:216]).digest() != h[216:248] or any(h[248:256]) or hashlib.sha256(h[256:]).digest() != h[184:216]:
        raise ValueError('kernel Area A hashes/padding invalid')
    ver, state, asz, cnt, ufirst, ulast, t, s, n, *fsizes = struct.unpack_from('<4I2Q6I', h, 32)
    if (ver, state, asz) != (1, 1, 98560) or not 1 <= cnt <= 8192: raise ValueError('kernel Area A header invalid/empty')
    ud = json.loads((work / 'tablet/userdata.json').read_text(encoding='utf-8'))
    if (ufirst, ulast, 4096) != (ud['first'], ud['last'], ud['block_size']): raise ValueError('userdata bounds mismatch')
    vud = json.loads((work / 'out/vud/vud.json').read_text(encoding='utf-8'))
    data_files, con_name, ext_dir = vud['files']['data'], vud['files']['con'], work / 'tablet/extents'
    sizes = tuple(json.loads((ext_dir/f'{nm}.json').read_bytes())['size'] for nm in data_files)
    if con_name!='wuji-con' or data_files != [f'macos-data{i}' for i in range(len(data_files))] or sizes not in [tuple(x<<30 for x in v) for v in DATA_TIERS.values()]:
        raise ValueError('data files incomplete or wrong capacity')
    sz = lambda nm: sum(r[2] for r in _ext_rows(ext_dir / f'{nm}.json'))
    tables, segs = (work / 'out/vud/vroot.img').stat().st_size // BLOCK - 1, []
    def put(base, nm, first_b, count_b):
        for l, p, ln in _ext_rows(ext_dir / f'{nm}.json'):
            lo, hi = max(l, first_b), min(l + ln, first_b + count_b)
            if lo < hi: segs.append((base + lo - first_b, p + lo - l, hi - lo))
    put(0, 'macos-vroot', 0, 1); put(1, 'macos-root', 1, sz('macos-root') - 1); put(sz('macos-root'), 'macos-vroot', 1, tables)
    s_exp = at = sz('macos-root') + tables + 1024
    for nm in data_files: put(at, nm, 0, sz(nm)); at += sz(nm)
    total = at + 262144
    if sz('wuji-export') != 65536 or sz('wuji-log') != 8192 or sz(con_name) != 8192 or tables + 1 > sz('macos-vroot'): raise ValueError('window size invalid')
    put(total - 73728, 'wuji-export', 0, 65536); put(total - 8192, 'wuji-log', 0, 8192); put(total, con_name, 0, 8192)
    if cnt != len(segs) or h[256:] != b''.join(struct.pack('<3I', *r) for r in segs).ljust(8192 * 12, b'\0') or (t, s, n) != (total, s_exp, at - s_exp):
        raise ValueError('kernel block table does not match tablet extents')
    end = 0
    for p, k in sorted((p, k) for _, p, k in segs):
        if p < end or p + k > ulast - ufirst + 1: raise ValueError('extent overlap or outside userdata')
        end = p + k
    off, fw_dir = 32, work / 'tablet/fw/wuji-gpu'
    for i, (nm, cap) in enumerate(FW_SLOTS):
        fsz = fsizes[i]; blob = fw[off:off + fsz]
        if not 0 < fsz <= cap or hashlib.sha256(blob).digest() != h[88 + 32 * i:120 + 32 * i] or any(fw[off + fsz:off + cap]):
            raise ValueError(f'kernel GPU firmware {nm} invalid')
        if (fw_dir / nm).is_file() and (fw_dir / nm).read_bytes() != blob: raise ValueError(f'GPU firmware {nm} differs')
        off += cap
    for rel, want in (expect_files or {}).items():
        if read_fat32_file(img, rel) != want: raise ValueError(f'FAT32 read-back mismatch: {rel}')
    ar = int(re.search(r'(?:^| )wuji-autoreset=(\d+)(?:$| )', line).group(1))
    return {'segments': cnt, 'blocks': total, 'args_bytes': len(line), 'ramdisk_bytes': rsz,
            'autoreset': ar, 'data_files': data_files, 'con_name': con_name, 'args': line}
