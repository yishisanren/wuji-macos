#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Ported IPSW, firmware, ADT/DTB, packing and reseed helpers (Linux / macOS / Windows, stdlib only).

PORTED section (counted separately): fat32, boot_v0 (work/t410/tool/finish.py); generate_adt + FDT/ADT encoders
(build/src/UniXNU/scripts/unixnu/devicetree.py); boot_v0_digest, reseed_image (scripts/ios/reseed.py);
_fat32_locate, read_fat32_file (work/t490/check-image-tables.py).
The fetch, vroot and amplifier helpers are adapted from the sources identified below.
"""
from __future__ import annotations
from dataclasses import dataclass, field
import errno, hashlib, http.client, io, os, plistlib, shutil, socket, struct, subprocess, sys, tempfile, time, urllib.error, urllib.request, uuid, zipfile, zlib
from pathlib import Path
from wuji_common import BLOCK, MIB, atomic_write, discard, fail, replace_file, sha256

RESEED_NAME = b'random-seed'.ljust(32, b'\0') + struct.pack('<I', 256)


def build_sensors_registry(files):
    """Build OPDSNSR2 and its manifest from {device-relative POSIX path: bytes}."""
    # Device path prefix -> archive path prefix, first match; keep in sync with WujiSnsCore.c.
    RULES = (
        ("mnt/vendor/persist/sensors/registry/registry/", "sensors/registry/"),
        ("mnt/vendor/persist/sensors/registry/", "sensors/regroot/"),
        ("vendor/etc/sensors/", "sensors/"),
        ("odm/etc/", "odm/"),
        ("sys/devices/soc0/", "socinfo/"),
    )
    items, source = {}, {}
    for real in sorted(files):
        name = next((v + real[len(d):] for d, v in RULES if real.startswith(d)), None)
        if name is None:
            raise ValueError(f"错误：不认识的路径 {real}")
        if name in items:
            raise ValueError(f"错误：{real} 和 {source[name]} 映射到同一个名字 {name}")
        if len(name.encode()) >= 120:
            raise ValueError(f"错误：归档路径超过 119 字节：{name}")
        items[name], source[name] = files[real], real

    def count(prefix, suffix=""):
        return sum(n.startswith(prefix) and n.endswith(suffix) for n in items)

    for what, ok in (("/vendor/etc/sensors/sns_reg_config", "sensors/sns_reg_config" in items),
                     ("/vendor/etc/sensors/config/*.json", count("sensors/config/", ".json")),
                     ("persist 里解析好的注册表", count("sensors/registry/")),
                     ("/sys/devices/soc0/soc_id", items.get("socinfo/soc_id", b"").strip())):
        if not ok:
            raise ValueError(f"错误：缺 {what}")
    for n in ("sensors/config/json.lst", "sensors/regroot/sns_reg_version", "sensors/regroot/parsed_file_list.csv"):
        if n not in items:
            print(f"注意：设备上没有 {n}，没有代造")
    if len(items) > 4096:
        raise ValueError(f"错误：{len(items)} 个文件，超过 4096")

    names = sorted(items, key=str.encode)          # The kernel's binary search is bytewise.
    at = 16 + 128 * len(names)
    table, data = b"", b""
    for n in names:
        blob = items[n]
        table += struct.pack("<120sII", n.encode(), at + len(data), len(blob))
        data += blob + bytes(-len(blob) % 4)
    pack = struct.pack("<8sII", b"OPDSNSR2", len(names), at + len(data)) + table + data
    if len(pack) > 32 << 20:
        raise ValueError("错误：归档超过 32 MiB，wuji_audio_file 读不了")

    # Read back every table entry against the source bytes.
    _, n, total = struct.unpack_from("<8sII", pack)
    assert n == len(names) and total == len(pack)
    for i, want in enumerate(names):
        path, off, size = struct.unpack_from("<120sII", pack, 16 + 128 * i)
        assert path.rstrip(b"\0").decode() == want and pack[off:off + size] == items[want]
    manifest = (f"# sensors_registry.bin {len(pack)} 字节 sha256 {hashlib.sha256(pack).hexdigest()}\n# sha256 字节数 归档路径 设备路径\n"
                + "".join(f"{hashlib.sha256(items[n]).hexdigest()} {len(items[n])} {n} /{source[n]}\n" for n in names))
    return pack, manifest, names


def write_sensors_registry(stage: Path, out: Path):
    """Shared pull-registry.sh --pack entry; output text and bytes stay compatible."""
    files = {p.relative_to(stage).as_posix(): p.read_bytes() for p in sorted(stage.rglob("*")) if p.is_file()}
    pack, manifest, names = build_sensors_registry(files)
    out.mkdir(parents=True, exist_ok=True)
    for old in ("sensors_registry.bin", "sensors_registry.manifest.txt"):
        discard(out / old)
    (out / "sensors_registry.bin").write_bytes(pack)
    (out / "sensors_registry.manifest.txt").write_text(manifest, encoding="utf-8")
    count = lambda prefix, suffix="": sum(n.startswith(prefix) and n.endswith(suffix) for n in names)
    print(f"{out / 'sensors_registry.bin'}: {len(names)} 个文件，{len(pack)} 字节，sha256 {hashlib.sha256(pack).hexdigest()}")
    print(f"  config {count('sensors/config/')}，解析好的注册表 {count('sensors/registry/')}，odm {count('odm/')}，socinfo {count('socinfo/')}")


# === PORTED-START ===


def fat32(files, size_mib, label=b'WUJIESP    ', serial=0x53484e47):
    """Ported from work/t410/tool/finish.py: build one deterministic FAT32 volume in pure Python."""
    label = (label.encode('ascii') if isinstance(label, str) else label)[:11].ljust(11, b' ')
    SEC, total, res, nf = 512, size_mib * 2048, 32, 2
    spc = 1
    while (total // spc) > 4_000_000: spc *= 2
    fsz = 1
    while True:
        clusters = (total - res - nf * fsz) // spc
        need = ((clusters + 2) * 4 + SEC - 1) // SEC
        if need <= fsz: break
        fsz = need
    if clusters < 65525: raise ValueError('FAT32 volume too small')
    fat, data, base = [0x0FFFFFF8, 0x0FFFFFFF], bytearray(), (res + nf * fsz) * SEC
    CL = spc * SEC

    def alloc(blob):
        n = max(1, -(-len(blob) // CL)); first = len(fat)
        fat.extend(range(first + 1, first + n)); fat.append(0x0FFFFFFF)
        data.extend(blob); data.extend(bytes(n * CL - len(blob))); return first

    tree = {}
    for path, blob in files.items():
        d = tree; *dirs, leaf = path.split('/')
        for x in dirs: d = d.setdefault(x, {})
        d[leaf] = blob

    def entries(name, first, size, attr, idx):
        plain = name.upper()
        stem, _, ext = plain.rpartition('.') if '.' in plain else (plain, '', '')
        short_ok = name == plain and len(stem) <= 8 and len(ext) <= 3 and '.' not in stem
        s83 = (stem.ljust(8) + ext.ljust(3)).encode() if short_ok else (''.join(c for c in stem if c.isalnum())[:4] + '~%03d' % idx).ljust(8).encode() + ext[:3].ljust(3).encode()
        out = b''
        if not short_ok:
            ck = 0
            for c in s83: ck = ((ck & 1) << 7 | ck >> 1) + c & 0xff
            u = name.encode('utf-16le') + b'\0\0'; u += b'\xff' * (-len(u) % 26); k = len(u) // 26
            for i in range(k, 0, -1):
                p = u[(i - 1) * 26:i * 26]
                out += bytes([i | (0x40 if i == k else 0)]) + p[:10] + b'\x0f\0' + bytes([ck]) + p[10:22] + b'\0\0' + p[22:]
        dt = 0x0021
        return out + struct.pack('<11sBBBHHHHHHHI', s83, attr, 0, 0, 0, dt, dt, first >> 16, 0, dt, first & 0xffff, size)

    def write_dir(d, parent, is_root):
        first = len(fat); n = max(1, -(-(64 + sum(32 * (2 + len(x.encode('utf-16le')) // 26 + 1) for x in d)) // CL))
        fat.extend(range(first + 1, first + n)); fat.append(0x0FFFFFFF); at = len(data); data.extend(bytes(n * CL))
        body = struct.pack('<11sB20x', label, 8) if is_root else b''.join(
            struct.pack('<11sBBBHHHHHHHI', nm.ljust(11), 0x10, 0, 0, 0, 0x21, 0x21, c >> 16, 0, 0x21, c & 0xffff, 0) for nm, c in ((b'.', first), (b'..', parent)))
        for i, (nm, v) in enumerate(sorted(d.items()), 1):
            c = write_dir(v, 0 if is_root else first, False) if isinstance(v, dict) else (alloc(v) if v else 0)
            body += entries(nm, c, 0 if isinstance(v, dict) else len(v), 0x10 if isinstance(v, dict) else 0x20, i)
        if len(body) > n * CL: raise ValueError('FAT32 directory overflow')
        data[at:at + len(body)] = body; return first

    root = write_dir(tree, 0, True)
    used = len(fat) - 2
    if used > clusters: raise ValueError(f'payload exceeds {size_mib} MiB FAT32 volume ({used}/{clusters} clusters)')
    bpb = bytearray(512)
    struct.pack_into('<3s8sHBHBHHBHHHII', bpb, 0, b'\xeb\x58\x90', b'MSWIN4.1', SEC, spc, res, nf, 0, 0, 0xF8, 0, 63, 255, 0, total)
    struct.pack_into('<IHHIHH', bpb, 36, fsz, 0, 0, root, 1, 6)
    struct.pack_into('<BBBI11s8s', bpb, 64, 0x80, 0, 0x29, serial, label, b'FAT32   ')
    bpb[510:] = b'\x55\xaa'
    info = bytearray(512); info[:4] = b'RRaA'
    struct.pack_into('<4sII', info, 484, b'rrAa', clusters - used, len(fat)); info[510:] = b'\x55\xaa'
    out = bytearray(total * SEC)
    out[:512] = bpb; out[512:1024] = info; out[6 * 512:7 * 512] = bpb; out[7 * 512:8 * 512] = info
    table = struct.pack(f'<{len(fat)}I', *fat)
    for i in range(nf): o = (res + i * fsz) * SEC; out[o:o + len(table)] = table
    out[base:base + len(data)] = data
    return bytes(out)


def boot_v0(kernel, ramdisk, base=0, koff=0x8000, roff=0x1000000, soff=0x0, tags=0x1E00000, page=4096, cmdline=b'', os_version=0):
    """Ported from work/t410/tool/finish.py: Android boot image v0 matching mkbootimg.py."""
    sha = hashlib.sha1()
    for part in (kernel, ramdisk, b''): sha.update(part); sha.update(struct.pack('<I', len(part)))
    head = struct.pack('<8s10I16s512s32s1024s', b'ANDROID!', len(kernel), base + koff, len(ramdisk), base + roff,
                       0, soff, base + tags, page, 0, os_version, b'', cmdline, sha.digest(), b'')
    pad = lambda b: b + bytes(-len(b) % page)
    return pad(head) + pad(kernel) + pad(ramdisk)


def boot_v0_digest(image) -> bytes:
    """Ported from scripts/ios/reseed.py: SHA-1 id over v0 kernel, ramdisk, second."""
    mv = memoryview(image)
    sizes = struct.unpack_from('<I4xI4xI', mv, 8)
    page = struct.unpack_from('<I', mv, 36)[0]
    at, h = page, hashlib.sha1()
    for size in sizes:
        h.update(mv[at:at + size]); h.update(struct.pack('<I', size))
        at += -(-size // page) * page
    return h.digest()


def reseed_image(image: bytearray, seed: bytes | None = None) -> bytearray:
    """Ported from scripts/ios/reseed.py: replace the unique 256-byte random-seed and update SHA-1."""
    seed = os.urandom(256) if seed is None else seed
    if len(seed) != 256: raise ValueError('seed must be 256 bytes')
    at = image.find(RESEED_NAME)
    if image[:8] != b'ANDROID!' or at < 0 or image.find(RESEED_NAME, at + 1) >= 0:
        raise ValueError('boot image must have exactly one 256-byte random-seed')
    if bytes(image[576:596]) != boot_v0_digest(image):
        raise ValueError('boot image SHA-1 header mismatch before reseed')
    image[at + 36:at + 36 + 256] = seed
    image[576:596] = boot_v0_digest(image)
    return image


def _fat32_locate(image, path: str):
    """Ported from work/t490/check-image-tables.py: locate a file's cluster chain and dir-entry offset."""
    if bytes(image[:8]) != b'ANDROID!': raise ValueError('not an Android boot image')
    k, page = struct.unpack_from('<I', image, 8)[0], struct.unpack_from('<I', image, 36)[0]
    if page != 4096: raise ValueError('unsupported boot image page size')
    vol = page * (1 + (k + page - 1) // page)
    sec, spc, res, n = struct.unpack_from('<HBHB', image, vol + 11)
    fat, cluster = struct.unpack_from('<I4xI', image, vol + 36)
    if sec != 512 or not spc or not fat: raise ValueError('invalid FAT32 BPB')
    data, cl_sz = vol + sec * (res + n * fat), sec * spc

    def chain(c):
        offs, seen = [], set()
        while c < 0xffffff8:
            at = data + (c - 2) * cl_sz
            if not (2 <= c < fat * sec // 4) or c in seen or at + cl_sz > len(image):
                raise ValueError('corrupt FAT32 cluster chain')
            seen.add(c); offs.append(at)
            c = struct.unpack_from('<I', image, vol + res * sec + 4 * c)[0] & 0xfffffff
        return offs

    size, dir_ent_off = 0, -1
    for part in path.split('/'):
        c_offs = chain(cluster)
        directory = b''.join(bytes(image[o:o + cl_sz]) for o in c_offs)
        lfn, found = b'', False
        for at in range(0, len(directory), 32):
            e = directory[at:at + 32]
            if not e[0]: break
            if e[0] == 229 or e[11] == 8: lfn = b''; continue
            if e[11] == 15: lfn = e[1:11] + e[14:26] + e[28:32] + lfn; continue
            name = lfn.decode('utf-16le').split('\0')[0] if lfn else (e[:8].strip() + b'.' + e[8:11].strip()).decode().rstrip('.')
            lfn = b''
            if name.lower() == part.lower():
                cluster = int.from_bytes(e[20:22], 'little') * 65536 + int.from_bytes(e[26:28], 'little')
                size = int.from_bytes(e[28:32], 'little')
                dir_ent_off = c_offs[at // cl_sz] + (at % cl_sz)
                found = True; break
        if not found: raise FileNotFoundError(f'missing {path} in FAT32 volume')
    return chain(cluster), cl_sz, size, dir_ent_off


def read_fat32_file(image: bytes | memoryview, path: str) -> bytes:
    """Ported from work/t490/check-image-tables.py: read a file from the boot image's FAT32 ramdisk."""
    offs, cl_sz, size, _ = _fat32_locate(image, path)
    buf = b''.join(bytes(image[o:o + cl_sz]) for o in offs)
    if size <= 0 or size > len(buf): raise ValueError(f'invalid size for {path}')
    return buf[:size]


# Ported from build/src/UniXNU/scripts/unixnu/devicetree.py (pure-Python FDT -> Apple DeviceTree)
def _adt_node(name, properties=(), children=()):
    props = [('name', name.encode() + b'\0'), *properties]
    res = struct.pack('<II', len(props), len(children))
    for k, d in props:
        if len(k.encode()) > 31: raise ValueError(f'ADT prop name too long: {k}')
        res += struct.pack('<32sI', k.encode(), len(d)) + d + bytes(-len(d) % 4)
    return res + b''.join(children)


def _empty_nvram():
    def hdr(name, size):
        raw = bytearray(struct.pack('<BBH12s', 0x70, 0, size // 16, name))
        ck = sum(raw)
        while ck > 255: ck = (ck & 255) + (ck >> 8)
        raw[1] = ck; return raw
    img = bytearray(8192); img[:16] = hdr(b'nvram', 32); img[32:48] = hdr(b'common', 16 + 2048)
    fa = 32 + 16 + 2048; img[fa:fa + 16] = hdr(b'free', len(img) - fa)
    struct.pack_into('<I', img, 16, zlib.adler32(img[20:]))
    return [('nvram-bank-size', struct.pack('<I', len(img))), ('nvram-bank-count', struct.pack('<I', 1)),
            ('nvram-current-bank', struct.pack('<I', 0)), ('nvram-proxy-data', bytes(img))]


@dataclass
class _FdtNode:
    name: str
    parent: object = None
    properties: dict = field(default_factory=dict)
    children: list = field(default_factory=list)
    def walk(self):
        yield self
        for c in self.children: yield from c.walk()
    def strings(self, k):
        raw = self.properties.get(k, b'')
        if raw and not raw.endswith(b'\0'): raise ValueError(f'{self.name}: {k} unterminated')
        return [v.decode() for v in raw.rstrip(b'\0').split(b'\0')] if raw else []
    def cells(self, k):
        raw = self.properties.get(k, b'')
        if len(raw) % 4: raise ValueError(f'{self.name}: {k} not 32-bit cells')
        return list(struct.unpack(f'>{len(raw) // 4}I', raw))
    def scalar(self, k, default=None):
        v = self.cells(k)
        if not v and default is not None: return default
        if len(v) != 1: raise ValueError(f'{self.name}: {k} needs 1 cell')
        return v[0]
    def enabled(self): return self.strings('status') in ([], ['okay'], ['ok']) and (self.parent is None or self.parent.enabled())


def _read_fdt(blob: bytes) -> _FdtNode:
    if len(blob) < 40: raise ValueError('FDT truncated')
    magic, total, st, strs, _, ver, _, _, str_b, st_b = struct.unpack_from('>10I', blob)
    if magic != 0xd00dfeed or total > len(blob) or ver != 17 or strs + str_b > total or st + st_b > total:
        raise ValueError('invalid FDT header')
    stack, root, cur, lim = [], None, st, st + st_b
    while cur + 4 <= lim:
        tag = struct.unpack_from('>I', blob, cur)[0]; cur += 4
        if tag == 1:
            end = blob.find(b'\0', cur, lim)
            if end < 0: raise ValueError('unterminated FDT node')
            e = _FdtNode(blob[cur:end].decode(), stack[-1] if stack else None)
            if stack: stack[-1].children.append(e)
            elif root is None: root = e
            else: raise ValueError('multiple FDT roots')
            stack.append(e); cur = (end + 4) & ~3
        elif tag == 2:
            if not stack: raise ValueError('unbalanced FDT')
            stack.pop()
        elif tag == 3:
            ln, off = struct.unpack_from('>II', blob, cur); cur += 8
            end = blob.find(b'\0', strs + off, strs + str_b)
            if not stack or off >= str_b or end < 0 or cur + ln > lim: raise ValueError('bad FDT prop')
            stack[-1].properties[blob[strs + off:end].decode()] = blob[cur:cur + ln]; cur = (cur + ln + 3) & ~3
        elif tag == 9:
            if root is None or stack: raise ValueError('incomplete FDT')
            return root
        elif tag != 4: raise ValueError(f'unknown FDT tag {tag}')
    raise ValueError('missing FDT end')


def _num(cells):
    v = 0
    for c in cells: v = (v << 32) | c
    return v


def _regs(e):
    ac, sc = e.parent.scalar('#address-cells', 2), e.parent.scalar('#size-cells', 1)
    st, cells = ac + sc, e.cells('reg')
    return [(_num(cells[i:i + ac]), _num(cells[i + ac:i + st])) for i in range(0, len(cells), st)]


def _phys(bus, addr, size):
    while bus.parent is not None:
        cells = bus.cells('ranges')
        if cells:
            cn, pn, sn = bus.scalar('#address-cells', 2), bus.parent.scalar('#address-cells', 2), bus.scalar('#size-cells', 1)
            w = cn + pn + sn
            ms = [_num(cells[i + cn:i + cn + pn]) + addr - _num(cells[i:i + cn])
                  for i in range(0, len(cells), w)
                  if _num(cells[i:i + cn]) <= addr and addr + size <= _num(cells[i:i + cn]) + _num(cells[i + cn + pn:i + w])]
            if len(ms) != 1: raise ValueError(f'{bus.name}: bad ranges translation')
            addr = ms[0]
        bus = bus.parent
    return addr


_STRINGS = {'compatible', 'device_type', 'reg-names', 'interrupt-names', 'clock-names', 'method'}
_U32 = {'phandle', 'linux,phandle', '#interrupt-cells', '#iommu-cells', '#clock-cells', 'clock-frequency', 'timebase-frequency', 'transport-encoding', 'transport-speed'}
_U64, _FLAGS = {'redistributor-stride'}, {'interrupt-controller', 'dma-coherent'}
_REFS = {'interrupt-parent': None, 'iommus': '#iommu-cells', 'clocks': '#clock-cells'}
_PTYPES = ('string', 'strings', 'u32', 'u64', 'bytes')


def _hw_props(e, handles, base=0):
    ps = []
    for k, raw in e.properties.items():
        if k in _STRINGS: e.strings(k); ps.append((k, raw))
        elif k in _U32: ps.append((k, struct.pack('<I', e.scalar(k))))
        elif k in _U64: ps.append((k, struct.pack('<Q', _num(e.cells(k)))))
        elif k in _FLAGS: ps.append((k, b''))
        elif k in _REFS:
            cells = e.cells(k); ps.append((k, struct.pack(f'<{len(cells)}I', *cells)))
        elif k == 'interrupts':
            prov = e
            while prov and 'interrupt-parent' not in prov.properties: prov = prov.parent
            h = prov.scalar('interrupt-parent')
            cells = e.cells(k); ps.append((k, struct.pack(f'<{len(cells)}I', *cells)))
            if 'interrupt-parent' not in e.properties: ps.append(('interrupt-parent', struct.pack('<I', h)))
        elif k == 'reg':
            ps.append((k, b''.join(struct.pack('<QQ', _phys(e.parent, a, s) - base, s) for a, s in _regs(e))))
    return ps


def _typed(tbl):
    out = []
    for kind, props in tbl.items():
        if kind not in _PTYPES: raise ValueError(f'unknown ADT prop type {kind}')
        for k, v in props.items():
            raw = (v.encode() + b'\0' if kind == 'string' else b''.join(x.encode() + b'\0' for x in v) if kind == 'strings'
                   else bytes.fromhex(v) if kind == 'bytes' else struct.pack('<I' if kind == 'u32' else '<Q', int(v, 0) if isinstance(v, str) else v))
            out.append((k, raw))
    return out


def _plat(name, tbl):
    return _adt_node(name, _typed({k: v for k, v in tbl.items() if k in _PTYPES}),
                     [_plat(k, v) for k, v in tbl.items() if k not in _PTYPES])


def generate_adt(dtb_path: Path, config: dict, *, unique_chip_id: str, data=True, trust=True, addon=True, root_policies=True, random_seed: bytes | None = None) -> bytes:
    """Ported from UniXNU devicetree.py:generate()."""
    root = _read_fdt(Path(dtb_path).read_bytes())
    entries = list(root.walk())
    handles = {e.scalar('phandle'): e for e in entries if 'phandle' in e.properties}
    payload, platform = config.get('payload', {}), config.get('adt', {})
    opts = payload.get('adt', {})
    mem = [e for e in root.children if e.strings('device_type') == ['memory'] and e.enabled()]
    dram_base, dram_size = _regs(mem[0])[0]
    seed_val, chip_val = int(str(unique_chip_id).strip(), 16), int(str(opts['chip_id']), 16)
    if not 0 < seed_val < (1 << 64) or not 0 < chip_val < (1 << 32): raise ValueError('invalid seed or chip_id')
    chosen = [('random-seed', os.urandom(256) if random_seed is None else random_seed),
              ('dram-base', struct.pack('<Q', dram_base)), ('dram-size', struct.pack('<Q', dram_size)),
              *_empty_nvram(), ('unique-chip-id', struct.pack('<Q', seed_val)), ('chip-id', struct.pack('<I', chip_val))]
    if opts.get('owned_memory_size'):
        chosen.append(('darwinboot-memory-size', struct.pack('<Q', int(str(opts['owned_memory_size']), 0))))
    if opts.get('owned_memory_excluded_ranges'):
        chosen.append(('darwinboot-memory-excluded', bytes(16 * int(str(opts['owned_memory_excluded_ranges']), 0))))
    if opts.get('loader_inputs'): chosen.append(('darwinboot-loader-inputs', bytes(64)))
    if opts.get('owned_memory_outside_ranges'):
        chosen.append(('darwinboot-memory-outside', bytes(16 * int(str(opts['owned_memory_outside_ranges']), 0))))
        kept = b''.join(struct.pack('<QQ', int(a, 0), int(b, 0)) for a, _, b in (str(x).partition(':') for x in opts.get('owned_memory_outside_reserved', [])))
        if kept: chosen.append(('darwinboot-memory-outside-kept', kept))
    if opts.get('root_match_volume_uuid'):
        vol = str(uuid.UUID(opts['root_match_volume_uuid'])).upper()
        chosen.append(('root-matching', f'<dict><key>IOProviderClass</key><string>IOMedia</string><key>IOPropertyMatch</key><dict><key>UUID</key><string>{vol}</string></dict></dict>\0'.encode()))
    if payload.get('text_fixups'):
        chosen.append(('text-fixups', b''.join(v.encode() + b'\0' for v in payload['text_fixups'])))
    ct = platform.get('chosen', {})
    chosen += _typed({k: v for k, v in ct.items() if k in _PTYPES})
    ckids = [_plat(k, v) for k, v in ct.items() if k not in _PTYPES]
    maps = ([('PackedRAMDisk' if opts.get('packed_data_ramdisk') else 'RAMDisk', bytes(16))] if data else []) + \
           ([('TrustCache', bytes(16))] if trust else []) + ([('GpuAddon', bytes(16))] if addon else []) + \
           ([('RootPolicies', bytes(16))] if root_policies else [])
    kids = [_adt_node('chosen', chosen, [_adt_node('memory-map', maps), _adt_node('manifest-properties'), *ckids])]
    cpus = next(e for e in root.children if e.name == 'cpus')
    cnodes = []
    for e in cpus.children:
        if not e.enabled(): continue
        ps = [('reg', struct.pack('<I', _regs(e)[0][0])), ('state', b'running\0' if not cnodes else b'waiting\0'),
              ('device_type', b'cpu\0'), ('compatible', e.properties['compatible']),
              ('timebase-frequency', struct.pack('<I', cpus.scalar('timebase-frequency')))]
        if 'unixnu,cluster-type' in e.properties: ps.append(('cluster-type', struct.pack('<I', ord(e.strings('unixnu,cluster-type')[0][0]))))
        cnodes.append(_adt_node(f'cpu{len(cnodes)}', ps))
    kids.append(_adt_node('cpus', children=cnodes))
    psci = next((e for e in root.children if e.name == 'psci'), None)
    if len(cnodes) > 1 and psci is not None: kids.append(_adt_node('psci', _hw_props(psci, handles)))
    hw = [e for e in entries if 'unixnu,adt-name' in e.properties and e.enabled()]
    spans = [(_phys(e.parent, a, s), s) for e in hw if 'reg' in e.properties for a, s in _regs(e)]
    base = min(a for a, _ in spans) & ~((1 << 24) - 1) if spans else (1 << 24)
    top = -(-max(a + s for a, s in spans) // (1 << 24)) * (1 << 24) if spans else (2 << 24)
    kids.append(_adt_node('arm-io', [('device_type', b'arm-io\0'), ('#address-cells', struct.pack('<I', 2)),
                                     ('#size-cells', struct.pack('<I', 2)), ('ranges', struct.pack('<QQQ', 0, base, top - base))],
                          [_adt_node(e.strings('unixnu,adt-name')[0], _hw_props(e, handles, base)) for e in hw]))
    for nm in ('defaults', 'options', 'product', 'buttons'):
        if nm in platform or nm in ('defaults', 'options', 'product'): kids.append(_plat(nm, platform.get(nm, {})))
    cfg = dict(_typed(platform.get('root', {})))
    compat = cfg.pop('compatible', b'') + root.properties['compatible']
    rprops = [('compatible', compat), ('#address-cells', struct.pack('<I', 2)), ('#size-cells', struct.pack('<I', 2)), *cfg.items()]
    if not any(k == 'model' for k, _ in rprops): rprops.append(('model', root.properties['model']))
    return _adt_node('device-tree', rprops, kids)

def unwrap_trustcache(raw: bytes) -> bytes:
    """Ported from work/t489/install/2-fetch.py: unwrap IM4P DER TrustCache to raw v2 module bytes."""
    def der(b, at):
        t, n, at = b[at], b[at + 1], at + 2
        if n & 128: k = n & 127; n, at = int.from_bytes(b[at:at + k], 'big'), at + k
        if at + n > len(b): raise ValueError('TrustCache DER truncated')
        return t, b[at:at + n], at + n
    body = raw
    if body[:1] == b'\x30':
        _, seq, _ = der(body, 0); items, at = [], 0
        while at < len(seq): k, v, at = der(seq, at); items.append((k, v))
        if len(items) < 4 or items[0][1] != b'IM4P' or items[3][0] != 4: raise ValueError('not IM4P TrustCache')
        body = items[3][1]
    ver, cnt = struct.unpack_from('<I', body, 0)[0], struct.unpack_from('<I', body, 20)[0]
    if ver != 2 or len(body) != 24 + cnt * 24: raise ValueError(f'not v2 TrustCache (ver={ver})')
    return body


def _derive_audio_amp(acf_path: Path):
    """Ported from device/scripts/stage-audio-firmware.py: derive aw882xx-34/37.txt."""
    acf = acf_path.read_bytes()
    a_id, = struct.unpack_from('<I', acf, 0)
    ddt_sz, ddt_num, hdr_off, hdr_ver = struct.unpack_from('<4I', acf, 0x34)
    if a_id != 0x0a15f908 or hdr_ver != 0x01000000 or ddt_sz != 96 * ddt_num: raise ValueError('unsupported acf')
    def crc8(b):
        c = 0
        for x in b:
            for _ in range(8): c = ((c ^ 0x18) >> 1 | 0x80) if (c ^ x) & 1 else c >> 1; x >>= 1
        return c
    addrs, scripts = (0x34, 0x37), {}
    for i in range(ddt_num):
        at = hdr_off + 96 * i
        dt, = struct.unpack_from('<I', acf, at); dev_i, = struct.unpack_from('<H', acf, at + 20)
        d_ty, d_sz, d_off, d_crc = struct.unpack_from('<4I', acf, at + 28)
        prof, chip = acf[at + 44:at + 76].split(b'\0')[0], struct.unpack_from('<I', acf, at + 76)[0]
        if d_off + d_sz > len(acf) or crc8(acf[d_off:d_off + d_sz]) != d_crc: raise ValueError(f'DDE {i} CRC')
        if dt == 2 and d_ty == 7 and chip == 0x2418 and prof == b'Music' and dev_i < 2:
            blob = acf[d_off:d_off + d_sz]; sub = 60 + struct.unpack_from('<I', blob, 64)[0]
            n, = struct.unpack_from('<I', blob, sub + 60)
            scripts[addrs[dev_i]] = [struct.unpack_from('<HH', blob, sub + 64 + 4 * k) for k in range(n)]
    if len(scripts) != 2: raise ValueError('missing Music profiles')
    sha16 = sha256(acf)[:16]
    for addr, pairs in scripts.items():
        lines = [f'# aw882xx 4-00{addr:02x}: chip 2418 (AW88480), aw882xx_acf.bin profile Music (sha256 {sha16}), Android load order.',
                 '# Load-time masks of aw_dev_reg_value_check applied: SYSINTM 03 = ffff, SYSCTRL 04 |= 8103 (ULS_HMUTE, HMUTE, AMPPD,',
                 '# PWDN), I2SCTRL3 08 bit 5 (I2STXEN) cleared. Made by scripts/stage-audio-firmware.py; never in git.']
        for reg, raw in pairs:
            val = 0xffff if reg == 0x03 else (raw | 0x8103 if reg == 0x04 else (raw & ~0x20 if reg == 0x08 else raw))
            lines.append(f'0x{reg:02x} 0x{val:04x}' + (f'   # acf {raw:04x}' if val != raw else ''))
        atomic_write(acf_path.parent / f'aw882xx-{addr:02x}.txt', '\n'.join(lines) + '\n')


# Portions ported from work/t421/installer-ad9349e.tar.gz (wuji_fetch.py), which adapted:
#   onepluspad-2pro-macos tools/build-support/tablet.py (Copyright (c) 2026 yzddMr6 and contributors)
#   OPPO Pad Mini (OPD2515) scripts/build_shngroot.py (Copyright (c) 2026, UniXNU & OPD2515 contributors)
READ, CHUNK = 256 << 10, 4 * MIB
VROOT_HDR = struct.Struct('<8s4I2Q16s32s32s32sQ')
WINDOWS = (('OS', 'OS'), ('SystemOS', 'Cryptex1,SystemOS'), ('App', 'Cryptex1,AppOS'))
TRANSIENT_HTTP = (408, 425, 429, 500, 502, 503, 504)
HTTP_HEADERS = {'Accept-Encoding': 'identity', 'User-Agent': 'wuji-installer/1.0'}


def _retry_delays():
    raw = os.environ.get('WUJI_RETRY_DELAYS')
    return tuple(float(x) for x in raw.split(',')) if raw else (1.0, 2.0, 3.0, 5.0, 8.0)


class _NetErr(Exception):
    def __init__(self, msg: str, hint: str = '重跑同一条命令续传'):
        super().__init__(msg); self.hint = hint


def _net_retry(fn, label='网络请求', *, raise_err=False):
    for delay in (*_retry_delays(), None):
        try:
            return fn()
        except urllib.error.HTTPError as err:
            code = err.code
            err.close()
            if code not in TRANSIENT_HTTP or delay is None:
                msg, hint = f'{label} HTTP {code}', '检查网络或传 --ipsw <本地路径> 重跑（支持续传）'
                if raise_err: raise _NetErr(msg, hint) from err
                fail('NET_FAIL', msg, hint)
            time.sleep(delay)
        except (urllib.error.URLError, socket.gaierror, TimeoutError, ConnectionError, http.client.HTTPException, OSError) as err:
            if getattr(err, 'errno', None) == errno.ENOSPC:
                raise
            if delay is None:
                msg = f'{label}失败 ({type(err).__name__})'
                if raise_err: raise _NetErr(msg) from err
                fail('NET_FAIL', msg, '重跑同一条命令续传')
            time.sleep(delay)


def _open_range(url, start=None, end=None, *, method='GET'):
    hdrs = dict(HTTP_HEADERS)
    if start is not None:
        hdrs['Range'] = f'bytes={start}-{"" if end is None else end}'
    return urllib.request.urlopen(urllib.request.Request(str(url), headers=hdrs, method=method), timeout=60)


class RangeFile(io.RawIOBase):
    """Block-cached HTTP Range reader for zipfile.ZipFile over remote IPSW."""
    def __init__(self, url, block=MIB):
        self.url, self.block, self.pos, self.cache = url, block, 0, {}
        self.size = self._req()
        self._req(0, 0)

    def _req(self, start=None, end=None):
        def once():
            with _open_range(self.url, start, end, method='HEAD' if start is None else 'GET') as r:
                if start is None:
                    cl = int(r.headers['Content-Length'])
                    if r.status != 200 or cl <= 0:
                        raise OSError(f'HEAD status={r.status} len={cl}')
                    return cl
                want = end - start + 1
                if r.status != 206:
                    raise OSError(f'HTTP {r.status}, expected 206')
                buf = r.read(want)
                if len(buf) != want:
                    raise ConnectionError(f'short range {len(buf)}/{want}')
                return buf
        return _net_retry(once, 'IPSW 范围读取')

    def readable(self): return True
    def seekable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = [off, self.pos + off, self.size + off][whence]
        if self.pos < 0:
            raise ValueError('negative seek')
        return self.pos

    def readinto(self, b):
        mv, want, done = memoryview(b).cast('B'), min(len(b), self.size - self.pos), 0
        while done < want:
            idx, off = divmod(self.pos, self.block)
            if idx not in self.cache:
                s = idx * self.block
                if len(self.cache) >= 4:
                    self.cache.pop(next(iter(self.cache)))
                self.cache[idx] = self._req(s, min(self.size, s + self.block) - 1)
            blk = self.cache[idx]
            take = min(want - done, len(blk) - off)
            mv[done:done + take] = blk[off:off + take]
            self.pos += take
            done += take
        return done


def download_slice(url, dst: Path, base_off, length, check_fn):
    dst, part = Path(dst), Path(dst).with_name(Path(dst).name + '.part')
    dst.parent.mkdir(parents=True, exist_ok=True)
    start = done = part.stat().st_size if part.is_file() else 0
    if length is not None and done > length:
        discard(part)
        start = done = 0
    t0, d0, last_p = time.monotonic(), done, 0.0

    def take():
        nonlocal done, last_p
        if length is not None and done >= length:
            return
        r_start = (base_off + done) if length is not None else (done or None)
        r_end = (base_off + length - 1) if length is not None else None
        try:
            stream = _open_range(url, r_start, r_end)
        except urllib.error.HTTPError as err:
            if done and err.code == 416:
                err.close(); return
            raise
        with stream, part.open('ab', buffering=0) as out:
            if stream.status != 206 and (length is not None or done):
                fail('NET_FAIL', f'服务器未返回 206（HTTP {stream.status}）', '检查网络或传 --ipsw 本地文件')
            want_end = length if length is not None else (stream.length and done + stream.length)
            while True:
                n = min(READ, length - done) if length is not None else READ
                if n <= 0 or not (blk := stream.read(n)):
                    break
                try:
                    if out.write(blk) != len(blk):
                        raise OSError(errno.ENOSPC, os.strerror(errno.ENOSPC))
                except OSError as err:
                    if err.errno == errno.ENOSPC:
                        fail('HOST_SPACE', f'下载 {dst.name} 时磁盘已满', '清理磁盘空间后重跑')
                    raise
                done += len(blk)
                now = time.monotonic()
                if now - last_p >= 2.0:
                    mbps = (done - d0) / max(0.05, now - t0) / 1e6
                    print(f'  {dst.name}: {done / MIB:.1f}/{(want_end or done) / MIB:.1f} MiB ({mbps:.1f} MB/s)', file=sys.stderr, flush=True)
                    last_p = now
            if want_end and done < want_end:
                raise ConnectionError(f'连接中断 ({done}/{want_end})')

    while True:
        before = done
        try:
            _net_retry(take, f'下载 {dst.name}', raise_err=True)
            break
        except _NetErr as err:
            if done > before:
                continue
            fail('NET_FAIL', str(err), err.hint)
    if not check_fn(part):
        discard(part)
        if not start:
            fail('HASH_MISMATCH', f'下载校验失败: {dst.name}', '重跑 2-fetch.py 重新下载')
        return download_slice(url, dst, base_off, length, check_fn)
    replace_file(part, dst)
    return dst


def open_ipsw(spec: str, prof: dict):
    remote = spec.startswith(('http://', 'https://'))
    stream = RangeFile(spec) if remote else Path(spec).expanduser().resolve().open('rb')
    try:
        zf = zipfile.ZipFile(stream)
    except Exception as err:
        stream.close()
        fail('IPSW_MISMATCH', f'无法打开 IPSW ({type(err).__name__})', '检查 --ipsw 地址或本地文件')
    iman = None
    if 'BuildManifest.plist' in zf.namelist():
        m = plistlib.loads(zf.read('BuildManifest.plist'))
        if prof.get('version') and (m.get('ProductVersion'), m.get('ProductBuildVersion')) != (prof['version'], prof['build']):
            zf.close(); stream.close()
            fail('IPSW_MISMATCH', f"IPSW 版本不符: {m.get('ProductVersion')} ({m.get('ProductBuildVersion')})", f"需要 {prof['version']} ({prof['build']})")
        if prof.get('product') and prof['product'] not in m.get('SupportedProductTypes', []):
            zf.close(); stream.close()
            fail('IPSW_MISMATCH', f"IPSW 不支持 {prof['product']}", '请使用发布包指定的 macOS 恢复镜像')
        if prof.get('device_class'):
            ident = next((it for it in m.get('BuildIdentities', []) if it.get('Info', {}).get('DeviceClass') == prof['device_class']
                          and it.get('Info', {}).get('RestoreBehavior') == 'Erase'
                          and (not prof.get('chip_id') or int(it.get('ApChipID', '0'), 16) == prof['chip_id'])
                          and (not prof.get('board_id') or int(it.get('ApBoardID', '0'), 16) == prof['board_id'])), None)
            if not ident:
                zf.close(); stream.close()
                fail('IPSW_MISMATCH', f"IPSW 缺少 Erase BuildIdentity ({prof['device_class']})", '检查 IPSW 文件是否正确')
            iman = ident['Manifest']
    return stream, zf, iman, remote


def extract_member(zf, stream, spec, remote, member, out_dir: Path, pin=None) -> Path:
    info, dst = zf.getinfo(member), out_dir / Path(member).name
    if dst.is_file() and dst.stat().st_size == info.file_size and (not pin or sha256(dst) == pin):
        return dst
    discard(dst)

    def verify(p: Path) -> bool:
        crc, h = 0, hashlib.sha256()
        with p.open('rb') as f:
            while b := f.read(CHUNK):
                crc = zlib.crc32(b, crc)
                h.update(b)
        return p.stat().st_size == info.file_size and (crc & 0xffffffff) == info.CRC and (not pin or h.hexdigest() == pin)

    if remote and info.compress_type == 0:
        stream.seek(info.header_offset + 26)
        nl, xl = struct.unpack('<HH', stream.read(4))
        return download_slice(spec, dst, info.header_offset + 30 + nl + xl, info.file_size, verify)
    part = dst.with_name(dst.name + '.part')
    try:
        with zf.open(member) as src, part.open('wb') as out:
            shutil.copyfileobj(src, out, CHUNK)
        if not verify(part):
            discard(part)
            fail('HASH_MISMATCH', f'IPSW 成员校验失败: {member}', '检查网络或重新下载 IPSW')
    except OSError as err:
        discard(part)
        if err.errno == errno.ENOSPC:
            fail('HOST_SPACE', f'提取 {dst.name} 时磁盘已满', '清理磁盘后重跑')
        raise
    replace_file(part, dst)
    return dst


def decrypt_aea(ipsw_exe: str, aea_path: Path) -> Path:
    if aea_path.suffix != '.aea':
        return aea_path
    plain = aea_path.with_suffix('')

    def get_key():
        r = subprocess.run([ipsw_exe, 'fw', 'aea', '--key', str(aea_path)], capture_output=True, encoding="utf-8", errors="replace", timeout=120)
        keys = [ln.strip() for ln in r.stdout.splitlines() if ln.strip().startswith('base64:')]
        if r.returncode or len(keys) != 1:
            msg = (r.stderr + r.stdout).lower()
            if any(w in msg for w in ('try again', 'no such host', 'timeout', 'dial tcp', 'reset by peer', 'temporary failure')):
                raise ConnectionError('ipsw network failure')
            fail('AEA_DECRYPT', f'取 AEA 密钥失败: {aea_path.name} (exit {r.returncode})', '检查网络或 ipsw 版本后重跑')
        return keys[0][7:]

    key = _net_retry(get_key, f'取密钥 {aea_path.name}')
    td = Path(tempfile.mkdtemp(prefix='.aea-', dir=aea_path.parent))
    try:
        r = subprocess.run([ipsw_exe, 'fw', 'aea', '--key-val', key, '-o', str(td), str(aea_path)], capture_output=True, encoding="utf-8", errors="replace", timeout=3600)
        if r.returncode:
            fail('AEA_DECRYPT', f'ipsw 解密失败: {aea_path.name} (exit {r.returncode})', '检查磁盘空间与 ipsw 版本后重跑')
        cand = td / plain.name
        if not cand.is_file():
            files = [p for p in td.rglob('*') if p.is_file()]
            if len(files) != 1:
                fail('AEA_DECRYPT', f'ipsw 未产出 {plain.name}', '检查 ipsw 版本后重跑')
            cand = files[0]
        replace_file(cand, plain)
    finally:
        discard(td)
    discard(aea_path)
    return plain


def parse_policies(path: Path):
    if not path.is_file():
        fail('RELEASE_INVALID', f'发布包缺少策略文件: {path}', '确认 --release 指向完整发布包')
    blob = path.read_bytes()
    if len(blob) < 32 or blob[:8] != b'VROOTB01':
        fail('CORRUPT', 'root-policies.bin 魔数无效', '重新下载发布包')
    cnt, out, off = struct.unpack_from('<Q', blob, 16)[0], [], MIB
    for i, (name, comp) in enumerate(WINDOWS[:cnt]):
        at, _ = struct.unpack_from('<QQ', blob, 32 + 16 * i)
        h = VROOT_HDR.unpack(blob[at:at + 160])
        if h[0] != b'VROOT01\0' or h[5] % BLOCK:
            fail('CORRUPT', f'策略头无效: {name}', '重新下载发布包')
        out.append({'name': name, 'comp': comp, 'offset': off, 'size': h[5], 'img_sha': h[8], 'tbl_sha': h[9]})
        off += (h[5] + MIB - 1) // MIB * MIB
    return out, off


def verify_dmg_vroot(dmg: Path, vout: Path, w: dict):
    sz = dmg.stat().st_size
    with dmg.open('rb') as f:
        koly = (f.seek(sz - 512), f.read(4))[1] if sz >= 512 else b''
    if koly == b'koly' or sz != w['size']:
        discard(dmg)
        fail('CORRUPT', f"{w['name']} 镜像格式或大小不符 ({sz} != {w['size']})", '重跑 2-fetch.py 重新下载解密')
    vpart, img_h, tbl_h = vout.with_suffix('.vroot.partial'), hashlib.sha256(), hashlib.sha256()
    try:
        with dmg.open('rb') as src, vpart.open('wb') as vf:
            while chunk := src.read(CHUNK):
                img_h.update(chunk)
                blks = b''.join(hashlib.sha256(chunk[o:o + BLOCK]).digest() for o in range(0, len(chunk), BLOCK))
                vf.write(blks)
                tbl_h.update(blks)
            vf.flush(); os.fsync(vf.fileno())
    except OSError as err:
        discard(vpart)
        if err.errno == errno.ENOSPC:
            fail('HOST_SPACE', f'生成 {vout.name} 时磁盘已满', '清理空间后重跑')
        raise
    if img_h.digest() != w['img_sha'] or tbl_h.digest() != w['tbl_sha']:
        discard(vpart); discard(dmg)
        fail('HASH_MISMATCH', f"{w['name']} 镜像或校验表与策略不符", '重跑 2-fetch.py 重新下载')
    replace_file(vpart, vout)


def check_trustcache(raw: bytes) -> bytes:
    try: unwrap_trustcache(raw)
    except (ValueError,IndexError,struct.error): fail('CORRUPT','TrustCache 格式不符','重新下载系统文件')
    return raw


def build_root_image(out_dir: Path, wins: list[dict], total: int, want_root_sha: str | None = None):
    hdr = bytearray(BLOCK)
    hdr[:8] = b'SHNGROOT'
    struct.pack_into('<IIQ', hdr, 8, 1, len(wins), total)
    for i, w in enumerate(wins):
        struct.pack_into('<32sQQII32s40s', hdr, 24 + 128 * i, w['name'].encode(), w['offset'], w['size'], 512, 1, w['img_sha'], bytes(40))
    hdr[4064:] = hashlib.sha256(bytes(hdr[:4064])).digest()
    hdr_b = bytes(hdr)
    root_img, mf = out_dir / 'macos-root.img', out_dir / 'macos-root.manifest.bin'
    if root_img.is_file() and mf.is_file() and root_img.stat().st_size == total and mf.read_bytes() == hdr_b:
        with root_img.open('rb') as f:
            if f.read(BLOCK) == hdr_b and (not want_root_sha or sha256(root_img) == want_root_sha):
                print('跳过 macos-root.img（已存在且校验通过）')
                return
    part = out_dir / 'macos-root.img.partial'
    try:
        with part.open('wb') as dst:
            dst.write(hdr_b)
            for w in wins:
                dst.seek(w['offset'])
                h = hashlib.sha256()
                with (out_dir / f"{w['name']}.dmg").open('rb') as src:
                    while buf := src.read(CHUNK):
                        h.update(buf); dst.write(buf)
                if h.digest() != w['img_sha']:
                    fail('HASH_MISMATCH', f"拼装时 {w['name']}.dmg 哈希不符", '重跑 2-fetch.py')
            dst.truncate(total); dst.flush(); os.fsync(dst.fileno())
    except OSError as err:
        discard(part)
        if err.errno == errno.ENOSPC:
            fail('HOST_SPACE', '拼装 macos-root.img 时磁盘已满', '清理空间后重跑')
        raise
    if not want_root_sha or sha256(part) != want_root_sha: fail('HASH_MISMATCH','系统盘整体哈希不符','检查下载和发布包版本')
    replace_file(part, root_img)
    atomic_write(mf, hdr_b)
    print(f'已生成 macos-root.img ({total / MIB:.1f} MiB) 与 macos-root.manifest.bin')
# === PORTED-END ===
