#!/usr/bin/env python3
"""Does this boot image's kernel carry the block tables of these pinned files? usage: check-image-tables.py IMAGE ios|macos|t417

Derive the table from pinfile records, never from vud.json rows. Old kernels use one fixed console extent.
A macOS image is refused too when its arguments, read from the image itself, could start the Data store over (data-reset): it is in use.
t417 is the trial of a Data disk of its own: the daily kernel with its table exchanged (work/t417/device/exchange.py), so the daily table must be gone,
the trial file must share no block with any other file, and the kernel must reset by itself (wuji-autoreset above 0) with its text on the screen.
"""
import hashlib, json, mmap, re, struct, sys, tomllib
from pathlib import Path
R, B = Path(__file__).resolve().parents[2] / 'out', 4096
IOS = ('extents', 'ipados27-root', 'wuji-vroot', ['wuji-data'], 'vud')
MAC = ('extents-macos', 'macos-root', 'macos-vroot', [f'macos-data{i}' for i in range(4)], 'vud-macos')
T417 = ('extents-t417', 'macos-root', 'macos-vroot', ['t417-data0'], 'vud-macos')
A = bytes.fromhex('9d1ed63f7f8dd7675dcb3c51612cca7721588f50344829a819deab982584752d')
def sha(data): return hashlib.sha256(data).digest()
FW = sha(b'wuji firmware slots v1')
def require(ok, why):
    if not ok: sys.exit('REFUSED: ' + why)
def rows(name, where):
    info = json.loads((R / where / f'{name}.json').read_bytes())
    runs, at = [], 0
    for a,b,c,_ in sorted(info['extents']):
        require(a==at and b>=0 and c>0 and not (a%B or b%B or c%B), f'{name}: invalid extent')
        runs.append((a//B,b//B,c//B)); at += c
    require(at and at==info['size'], f'{name}: incomplete extents')
    return runs
def build(where, root, vroot, data, vud, total=0, con=None):
    def size(name): return sum(r[2] for r in rows(name, where))
    tables, segments = (R / vud / 'vroot.img').stat().st_size // B - 1, []
    def put(base, name, first, count, writable):
        cut = [(max(l, first), p + max(l, first) - l, min(l + n, first + count) - max(l, first)) for l, p, n in rows(name, where)]
        segments.extend((base + l - first, p, n, writable) for l, p, n in cut if n > 0)
    put(0, vroot, 0, 1, 0)
    put(1, root, 1, size(root) - 1, 0)
    put(size(root), vroot, 1, tables, 0)
    at = total - 262144 - sum(map(size, data)) if total else size(root) + tables + 1024      # t417: at the end of the daily disk's Data area
    for name in data:
        put(at, name, 0, size(name), 1); at += size(name)
    total = at + 262144
    put(total - 8192 - 65536, 'wuji-export', 0, 65536, 1)
    put(total - 8192, 'wuji-log', 0, 8192, 1)
    if con:
        require(size('wuji-log')==size(con)==8192 and size('wuji-export')==65536 and tables+1<=size(vroot), 'window size')
        put(total, con, 0, 8192, 1)
        return segments, total, b''.join(struct.pack('<3I', *r[:3]) for r in segments)
    CONSOLE = [(0, int(os.environ['WUJI_CONSOLE_BLOCK']), 8192)]
    if rows('wuji-con', where) != CONSOLE: sys.exit('REFUSED: the console file is not where the kernels have it')
    return segments, total, b''.join(struct.pack('<3QiI', *s, 0) for s in segments)
trial = sys.argv[2] == 't417'; layout = dict(ios=IOS, macos=MAC, t417=T417)[sys.argv[2]]
def strings(value):
    if isinstance(value, str): return [value]
    return [s for v in (value.values() if isinstance(value, dict) else value if isinstance(value, list) else ()) for s in strings(v)]
def payload(image, path):
    """Read a file from the boot image's FAT32 volume, including fragmented cluster chains."""
    require(image[:8]==b'ANDROID!', 'not an Android boot image')
    k, page = (struct.unpack_from('<I',image,i)[0] for i in (8,36))
    require(page==4096, 'boot page size')
    vol = page * (1 + (k+page-1)//page)
    sec,spc,res,n = struct.unpack_from('<HBHB',image,vol+11)
    fat,cluster = struct.unpack_from('<I4xI',image,vol+36)
    require(sec==512 and spc and fat, 'FAT32 parameters')
    data = vol + sec*(res+n*fat)
    def chain(c):
        buf,seen = bytearray(),set()
        while c<0xffffff8:
            at = data+(c-2)*sec*spc
            require(2<=c<fat*sec//4 and c not in seen and at+sec*spc<=len(image),'FAT32 chain')
            seen.add(c); buf.extend(image[at:at+sec*spc])
            c = struct.unpack_from('<I',image,vol+res*sec+4*c)[0] & 0xfffffff
        return buf
    for part in path.split('/'):
        directory,long,found = chain(cluster),b'',False
        for at in range(0,len(directory),32):
            e = directory[at:at+32]
            if not e[0]: break
            if e[0]==229 or e[11]==8: long=b''; continue
            if e[11]==15: long=e[1:11]+e[14:26]+e[28:32]+long; continue
            name = long.decode('utf-16le').split(chr(0))[0] if long else (e[:8].strip()+b'.'+e[8:11].strip()).decode().rstrip('.')
            long = b''
            if name.lower()==part.lower():
                cluster = int.from_bytes(e[20:22],'little')*65536+int.from_bytes(e[26:28],'little')
                size,found = int.from_bytes(e[28:32],'little'),True
                break
        require(found, 'missing '+path)
    buf = chain(cluster)
    require(0<size<=len(buf), 'truncated '+path)
    return buf[:size]
def check_arguments(config):
    config = tomllib.loads(config.decode()); entries = config.pop('entry')
    for part in [config, *entries]:      # args, and what a confirmation adds to them (confirm_args)
        words = [t for s in strings(part) for t in re.split(r'[\s\0]+', s)]
        def named(name): return [t for t in words if t.split('=')[0] == name]
        found = named('data-reset')
        if found not in ([], ['data-reset=0']): sys.exit(f'REFUSED: {" ".join(found)} could erase the Data store; only data-reset=0 boots')
        if trial and part is not config and part.get('type') != 'action' and not (named('vc-text') == ['vc-text=1'] and re.fullmatch(r"\['wuji-autoreset=[1-9][0-9]{0,4}'\]", str(named('wuji-autoreset')))): sys.exit('REFUSED: a trial without wuji-autoreset above 0, or without vc-text=1, would stay where it stops')
def filled(kernel):
    require(sys.argv[2]=='macos' and kernel.count(A)==kernel.count(FW)==1, 'unexpected or missing fill markers')
    a,b = kernel.index(A),kernel.index(FW)
    h,fw = kernel[a:a+98560],kernel[b:b+278560]
    require(len(h)==98560 and len(fw)==278560 and sha(h[:216])==h[216:248] and not any(h[248:256]) and sha(h[256:])==h[184:216], 'fill hashes')
    version,state,size,count,first,last,t,s,n,*sizes = struct.unpack_from('<4I2Q6I',h,32)
    require((version,state,size)==(1,1,98560) and 1<=count<=8192 and 2<=first<=last<0xffffffff, 'fill header')
    root = Path(sys.argv[1]).resolve().parent
    if (root/'vud/vud.json').is_file():
        where,vud,user = root.parent/'tablet/extents',root/'vud',root.parent/'tablet/userdata.json'
    else:
        where,vud,user = R/MAC[0],R/MAC[4],R/MAC[4]/'userdata.json'
    files = json.loads((vud/'vud.json').read_bytes()).get('files',dict(data=MAC[3],con='wuji-con'))
    data = files['data']
    require(data in [MAC[3][:i] for i in (1,2,4)] and files['con']=='wuji-con', 'file list')
    if user.is_file() or where.name=='extents':
        u = json.loads(user.read_bytes())
        require((first,last,4096)==(u['first'],u['last'],u['block_size']), 'userdata mismatch')
    segs,total,table = build(where,MAC[1],MAC[2],data,vud,con=files['con'])
    require(count==len(segs) and table.ljust(8192*12,b'\0')==h[256:], 'the pinned files have moved')
    require(t==total<=0xffffffff-8192 and s==next(v for v,_,_,w in segs if w) and s>1024 and n==t-262144-s>0, 'disk geometry')
    end = 0
    for p,k in sorted((p,k) for _,p,k,_ in segs):
        require(end<=p and p+k<=last-first+1, 'overlap or outside userdata')
        end = p+k
    off = 32
    for i,cap in enumerate((131072,131072,16384)):
        k = sizes[i]
        require(0<k<=cap and sha(fw[off:off+k])==h[88+i*32:120+i*32] and not any(fw[off+k:off+cap]), 'GPU firmware')
        off += cap
    return segs,total
def verify(image):
    if sys.argv[2]!='ios': check_arguments(payload(image,'EFI/UniXNU/unixnu.toml'))
    kernel = payload(image,'EFI/UniXNU/Payloads/kernel.macho')
    if A in kernel or FW in kernel: return filled(kernel)
    if trial:
        daily, blocks, old = build(*MAC); segments, total, table = build(*T417, blocks)
        if len(table) > len(old): sys.exit('REFUSED: the trial file has more extents than the table has room for')
        table += bytes(len(old) - len(table))      # empty rows
        mine = rows('t417-data0', 'extents-t417')
        for other in sorted(f for where in ('extents-macos', 'extents') for f in (R / where).glob('*.json')):      # iPadOS keeps its files as well
            if any(p < q + m and q < p + n for _, p, n in mine for _, q, m in rows(other.stem, other.parent.name)): sys.exit(f'REFUSED: t417-data0 lies on {other.stem}')
    else: segments, total, table = build(*layout)
    if kernel.find(table) < 0: sys.exit(f'REFUSED: the block table of {layout[0]} is not in {sys.argv[1]}')
    if trial and kernel.find(old) >= 0: sys.exit('REFUSED: the daily table is in the trial image')
    return segments,total
try:
    with open(sys.argv[1], 'rb') as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as image:
        segments,total = verify(image)
except (OSError,ValueError,KeyError,IndexError,TypeError,struct.error) as error:
    sys.exit(f'REFUSED: {error}')
print(f'image carries the {sys.argv[2]} block table: {len(segments)} segments, {total} blocks')
