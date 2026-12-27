#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Read-only boot snapshot, boot v4 parsing and backup loading. Every function stops through fail() on bad input."""
from __future__ import annotations
import datetime, hashlib, itertools, json, re, struct, zlib
from pathlib import Path
from wuji_common import MIB, adb, fail, identity, select_device, sha256, su

PAGE, MAX_BOOT = 4096, 256 * MIB
PARTS = ('init_boot', 'vendor_boot', 'dtbo', 'vbmeta', 'abl', 'efisp')
REDO = '不要使用这份备份，也不要手动修补。先把它的文件夹移到别处，再重新备份'
KEYS = {'format', 'chip', 'rom', 'kind', 'boot', 'kernel_sha256', 'parts', 'ota_idle', 'created'}


def _end(raw):
    sizes = *struct.unpack_from('<II', raw, 8), struct.unpack_from('<I', raw, 1580)[0]    # kernel, ramdisk, signature
    return PAGE + sum(-(-n // PAGE) * PAGE for n in sizes)

def parse_boot_v4(raw: bytes) -> dict:
    if len(raw) < PAGE or raw[:8] != b'ANDROID!':
        fail('BOOT_FORMAT', '这不是安卓 boot 镜像，或内容不完整', '停止操作，不要用它恢复或重建')
    ksize, rsize, _, hsize, version = struct.unpack_from('<4I16xI', raw, 8)
    if (version, hsize) != (4, 1584) or not ksize or _end(raw) > len(raw):
        fail('BOOT_FORMAT', f'boot 头部版本 {version} 不受支持，或内容被截断', '停止操作，本工具只认完整的 v4 boot')
    kernel = bytes(raw[PAGE:PAGE + ksize])
    return dict(kernel=kernel, kernel_sha256=sha256(kernel), header_version=version, ramdisk_size=rsize)

def _avb_ok(raw):
    """The embedded vbmeta agrees with itself and with the image. Its signature is not checked: this never proves the origin."""
    try:
        magic, major, _, _, at, size = struct.unpack_from('>4sIIQQQ', raw, len(raw) - 64)
        if magic != b'AVBf' or major != 1 or at + size > len(raw) - 64: return False
        vb = raw[at:at + size]
        magic, major, _, auth, aux, algorithm, h_at, h_size = struct.unpack_from('>4sIIQQIQQ', vb)
        d_at, d_size = struct.unpack_from('>QQ', vb, 96)
        if magic != b'AVB0' or major != 1 or algorithm > 6 or 256 + auth + aux > size or d_at + d_size > aux or h_at + h_size > auth: return False
        body = vb[256 + auth:256 + auth + aux]
        # Algorithm 0 is an unsigned vbmeta, as avbtool writes when the main vbmeta covers boot. 1-3 are SHA-256, 4-6 SHA-512.
        if algorithm and hashlib.new('sha256' if algorithm < 4 else 'sha512', vb[:256] + body).digest() != vb[256 + h_at:256 + h_at + h_size]:
            return False
        rows, pos, seen = body[d_at:d_at + d_size], 0, []
        while pos < len(rows):
            tag, follow = struct.unpack_from('>QQ', rows, pos)
            if follow % 8 or pos + 16 + follow > len(rows): return False
            if tag == 2:
                if follow < 116: return False
                covered, algo, n_name, n_salt, n_digest = struct.unpack_from('>Q32sIII', rows, pos + 16)
                if follow < 116 + n_name + n_salt + n_digest: return False
                name, salt, digest = struct.unpack_from(f'{n_name}s{n_salt}s{n_digest}s', rows, pos + 132)
                algo = algo.rstrip(b'\0')
                if name != b'boot' or algo not in (b'sha256', b'sha512') or not _end(raw) <= covered <= at: return False
                h = hashlib.new(algo.decode(), salt)
                h.update(memoryview(raw)[:covered])
                seen.append(h.digest() == digest)
            pos += 16 + follow
        return pos == len(rows) and seen == [True]
    except struct.error: return False

def classify(raw: bytes) -> str:
    kernel = parse_boot_v4(raw)['kernel']
    head = kernel[:0x108]
    if head[:2] == b'\x1f\x8b':
        try: head = zlib.decompressobj(31).decompress(kernel, 0x108)
        except zlib.error: return 'modified'
    # Only the disk descriptor is common to all menu builds; the mark at 0x20 is not.
    if head[0x100:0x108] == b'WUJIFAT1': return 'menu'
    return 'stock' if kernel[0x38:0x3c] == b'ARMd' and _avb_ok(raw) else 'modified'


def device_rom() -> list[str]:
    """The model and ROM checks of wuji_common.inspect_tablet, without its installation checks."""
    select_device()
    prop = lambda k: adb('shell', 'getprop', k).strip()
    models = ' '.join(prop(k) for k in ('ro.product.model', 'ro.product.device', 'ro.product.vendor.model', 'ro.product.vendor.device'))
    soc = prop('ro.soc.model')
    if not re.search(r'\b(TB324ZC|wuji|iPA2693)\b', models, re.I) or (soc and 'SM8850' not in soc.upper()):
        fail('DEVICE_MODEL', '机型或芯片不符', '仅支持 TB324ZC / wuji / iPA2693')
    rom = [prop('ro.build.fingerprint'), prop('ro.boot.slot_suffix')]
    if not rom[0] or rom[1] not in ('_a', '_b'): fail('ROM_UNKNOWN', '安卓版本或槽位未知', '停止操作')
    return rom

def _survey(slot):
    """Node, size and digest of boot and PARTS, and whether no OTA is pending. Reads only."""
    parts = {n: n if n == 'efisp' else n + slot for n in ('boot', *PARTS)}    # efisp has no slots
    listing = lambda *names: '"' + '\n'.join(('.', '..', *names, 'END')) + '"'
    r = su('set -e\n'
           f'for p in {" ".join(parts.values())}; do\n'
           '  dev=$(readlink -f /dev/block/by-name/$p); [ -b "$dev" ]\n'
           '  grep -qx "PARTNAME=$p" "/sys/class/block/${dev##*/}/uevent"\n'
           '  size=$(blockdev --getsize64 "$dev"); sum=$(sha256sum < "$dev")\n'
           '  echo $p $dev $size ${sum%% *}\n'
           'done\n'
           'ota=/metadata/ota; idle=0\n'
           # Idle takes proof, and anything else counts as pending: both folders list exactly what they should, down to the end mark, and the state file is
           # looked at by itself. It is empty, or there is none: no update either, as in Android's libsnapshot.
           'list() { [ -d "$1" ] && [ ! -L "$1" ] && LC_ALL=C ls -1a "$1" && echo "END"; }\n'
           f'if top=$(list $ota) && left=$(list $ota/snapshots) && [ "$left" = {listing()} ]; then\n'
           f'  if [ "$top" = {listing("snapshots")} ]; then [ -e $ota/state ] || [ -L $ota/state ] || idle=1\n'
           f'  elif [ "$top" = {listing("snapshots", "state")} ] && [ -f $ota/state ] && [ ! -L $ota/state ] && size=$(stat -c %s $ota/state) && [ "$size" = 0 ]; then idle=1; fi\n'
           'fi\n'
           'echo ota $idle', check=False, timeout=600)
    lines = r.stdout.decode('utf-8', 'replace').replace('\r\n', '\n').split('\n')
    stop = lambda what: fail('PART_UNKNOWN', f'没能核对{what}，没有保存任何备份', '确认平板连接正常、root 已授权后重试。反复出现说明这版系统的分区不受支持')
    rows = {}
    for (n, p), line in itertools.zip_longest(parts.items(), lines[:len(parts)], fillvalue=''):
        m = re.fullmatch(p + r' (/dev/block/[A-Za-z0-9_-]+) ([0-9]+) ([0-9a-f]{64})', line)
        if not m: stop(f'分区 {p}')
        size = int(m[2])
        if not size or size % PAGE or (n == 'boot' and size > MAX_BOOT):
            fail('PART_SIZE', f'分区 {p} 的大小 {size} 不符合预期，没有保存任何备份', '停止操作，这版系统的分区不受支持')
        rows[n] = dict(node=m[1], size=size, sha256=m[3])
    if r.returncode or lines[len(parts):] not in (['ota 0', ''], ['ota 1', '']): stop('系统更新状态')
    return rows, lines[-2] == 'ota 1'

def snapshot() -> tuple[dict, bytes]:
    """The active slot's boot and its manifest, proven unchanged while it was read. Nothing is written on either side."""
    seed, _ = identity({})
    rom = device_rom()
    before = _survey(rom[1])
    rows, idle = before
    boot = rows['boot']
    raw = su(f'cat {boot["node"]}', binary=True, timeout=600)
    if len(raw) != boot['size']:
        fail('BOOT_SHORT', f'boot 读取不完整（{len(raw)} / {boot["size"]} 字节），没有保存任何备份', '检查数据线后重试')
    if _survey(rom[1]) != before or device_rom() != rom or sha256(raw) != boot['sha256']:
        fail('BOOT_CHANGED', '读取期间分区内容、槽位或系统更新状态有变化，没有保存任何备份', '等系统更新结束，期间不要重启平板，再重试')
    entry = lambda f: dict(size=f['size'], sha256=f['sha256'])
    return dict(format=1, chip=sha256(seed.encode()), rom=rom, kind=classify(raw), boot=entry(boot),
                kernel_sha256=parse_boot_v4(raw)['kernel_sha256'], parts={n: entry(rows[n]) for n in PARTS}, ota_idle=idle,
                created=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')), raw


def backup_id(m: dict) -> str:
    body = {k: v for k, v in m.items() if k != 'created'}
    return sha256(json.dumps(body, sort_keys=True, separators=(',', ':'), ensure_ascii=True).encode())

def read_backup(folder: Path, id: str) -> tuple[dict, bytes]:
    """The bytes returned are the bytes that were checked."""
    files = folder / 'manifest.json', folder / 'boot.img'
    is_hash = lambda v: isinstance(v, str) and re.fullmatch('[0-9a-f]{64}', v)
    is_entry = lambda v: isinstance(v, dict) and v.keys() == {'size', 'sha256'} and type(v['size']) is int and v['size'] > 0 and is_hash(v['sha256'])
    if any(p.is_symlink() or not p.is_file() for p in files):
        fail('BACKUP_INVALID', '备份缺少文件，或文件被换成了链接', REDO)
    try:
        with files[0].open('rb') as f: data = f.read(64 * 1024 + 1)
        if len(data) > 64 * 1024: raise ValueError('manifest too long')
        m = json.loads(data)
        ok = (isinstance(m, dict) and m.keys() == KEYS and type(m['format']) is int and m['format'] == 1 and
              is_hash(m['chip']) and is_hash(m['kernel_sha256']) and is_entry(m['boot']) and m['boot']['size'] <= MAX_BOOT and
              isinstance(m['rom'], list) and len(m['rom']) == 2 and isinstance(m['rom'][0], str) and m['rom'][0] and m['rom'][1] in ('_a', '_b') and
              isinstance(m['parts'], dict) and m['parts'].keys() == set(PARTS) and all(map(is_entry, m['parts'].values())) and
              type(m['ota_idle']) is bool and isinstance(m['created'], str) and
              re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ', m['created']) and backup_id(m) == id)
    except (OSError, ValueError, RecursionError): ok = False
    if not ok: fail('BACKUP_INVALID', '备份清单损坏、被改过或与编号不符', REDO)
    try:
        with files[1].open('rb') as f: raw = f.read(m['boot']['size'] + 1)
    except OSError:
        fail('BACKUP_INVALID', '无法读取备份的 boot，请检查文件权限', REDO)
    if (len(raw), sha256(raw)) != (m['boot']['size'], m['boot']['sha256']):
        fail('BACKUP_INVALID', '备份的 boot 内容与清单不符', REDO)
    if (parse_boot_v4(raw)['kernel_sha256'], classify(raw)) != (m['kernel_sha256'], m['kind']):
        fail('BACKUP_INVALID', '备份的内核或类型与清单不符', REDO)
    return m, raw

def load_backup(work: Path, id: str) -> tuple[dict, bytes]:
    if not isinstance(id, str) or not re.fullmatch('[0-9a-f]{64}', id):
        fail('BACKUP_ID', '备份编号应为 64 位小写十六进制', '复制备份时显示的完整编号')
    root = Path(work) / 'boot-backups'
    folder = root / id
    if root.is_symlink() or folder.is_symlink(): fail('BACKUP_INVALID', '备份目录被换成了链接', '停止操作，核对工作目录')
    if any(p.exists() and not p.is_dir() for p in (root, folder)):
        fail('BACKUP_INVALID', '备份路径不是目录', REDO)
    if not folder.is_dir(): fail('BACKUP_MISSING', '工作目录里没有这份备份', '核对 --work 和备份编号')
    return read_backup(folder, id)
