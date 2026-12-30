#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""dualboot-rebuild.py: rebuild the dual-boot menu image for the ROM and slot in use now. It only writes files under --work, never the tablet."""
from __future__ import annotations
import contextlib, gzip, io, json, lzma, os, re, runpy, struct, subprocess, sys, tempfile, time, tomllib, zlib
from pathlib import Path

sys.dont_write_bytecode = True     # --check must leave no file, not even in the release
_HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(_HERE))
import wuji_boot_lib as lib, wuji_common as paths, wuji_pack_lib
from wuji_common import (BLOCK, DEV, args, atomic_write, check_live, check_loaders, cli, command, discard, fail, inspect_tablet, record,
    release_json, same_release, save, sha256, su, verify_boot_image)
from wuji_pack_lib import RESEED_NAME, _read_fdt, generate_adt, read_fat32_file

MENU_FD, MENU_SHA = 'uefi/menu.fd', 'bc9f5fd0e851db003783c8c9f24bf968ef0373d688d36bb7d7508ea9601714f0'
SHIM, SHIM_SHA, SHIM_SIZE = 'kernel/auto-daily.bin', '37e3f756a66dbfa685f2d9e22e93522da16db4edd1eae5910e8e015ef23a9646', 5615
DIRECT_FD, BOOTSHIM = 'uefi/SILICIUM_UEFI.fd', 'kernel/bootshim.bin'
VOLUME = 'EFI/UniXNU/Payloads/'
KERNEL = VOLUME + 'kernel.macho'
PARTITION, TEMPORARY = 'partition-AUTO_DAILY.img', 'temporary-AUTO_DAILY.img'

# Load address and layout the shim and the menu firmware were built for.
BASE, LINUX_OFF, UEFI_OFF, DESC_OFF = 0xC7880000, 0x180000, 0x2860000, 0x100
FDT_LIM, FAT_LEN, PG = 0xD6A07000, 192 << 20, 4096
RAM_LO, RAM_HI, RAM_GIB = 0xC4800000, 0xD7800000, 16

# What the shim knows the tablet by (shim.S); anything else starts Android without a menu.
CELLS = struct.pack('>I', 2)
MODEL = b'Qualcomm Technologies, Inc. Canoe QRD + ST54L + Pandeiro\0'
COMPATIBLE = b'qcom,canoe-qrd\0'
BOARD_ID, MSM_ID = struct.pack('>2I', 0x2000b, 0), struct.pack('>2I', 0x2d3, 0x30000)
SPLASH = struct.pack('>2Q', 0xFC800000, 0x02B00000)
NORMAL = {'androidboot.force_normal_boot': '0', 'androidboot.mode': 'normal', 'ufsffu.boot_mode': 'normal', 'offmode.charge': '0'}

# The bootconfig grammar of shim.S. The kernel shows the word a,b as "a", "b"; the shim reads it as one word, so that form is accepted too.
BC_SKIP = re.compile(rb'(?:[\x01-\x20;]|#[^\n]*)*')
BC_PAIR = re.compile(rb'''([^\0-\x20={};#"'+:]+)[ \t]*=[ \t]*("[^\0-\x20;#{}"',]+"(?:, "[^\0-\x20;#{}"',]+")+|"[^\0\n\r"]*"|'[^\0\n\r']*'|[^\0-\x20;#{}"']+)[ \t]*(?=[\n\r;#]|\Z)''')

HEX = re.compile('[0-9a-f]{64}')
a4k = lambda n: (n + PG - 1) & ~(PG - 1)


@contextlib.contextmanager
def stage(code, next):
    """Turn a failed pure check into the installer's FAILED message."""
    try: yield
    except (ArithmeticError, AttributeError, EOFError, LookupError, OSError, TypeError, ValueError, struct.error, zlib.error, lzma.LZMAError) as exc:
        fail(code, str(exc) if type(exc) is ValueError else f'数据缺失或格式不符（{type(exc).__name__}: {exc}）', next)


# --- pure checks: bytes and dicts in, ValueError out ---

def check_config(rel, board):
    """Validate the release as far as the menu needs it; returns the verified loader pairs and the daily arguments.
    What release.json may leave out has the same default as in 4-pack.py, here and wherever else rel is read."""
    dual, files, payload = rel['dualboot'], rel['files'], board['payload']
    daily = (rel.get('boot_args') or {}).get('daily') or payload['kernel_args']
    blank = (rel.get('prelink') or {}).get('prelinked_sha256')
    if dual.keys() != {'format', 'menu_fd', 'shim', 'loaders'} or type(dual['format']) is not int or type(dual['loaders']) is not list or \
            (dual['format'], dual['menu_fd'], dual['shim']) != (1, MENU_FD, SHIM): raise ValueError('双系统配置的格式或路径不符')
    if (files.get(MENU_FD), files.get(SHIM)) != (MENU_SHA, SHIM_SHA): raise ValueError('菜单固件或垫片不是验证过的版本')
    check_loaders(dual['loaders'])
    if type(daily) is not list or not daily or not all(type(w) is str for w in daily) or (blank and not HEX.fullmatch(blank)):
        raise ValueError('日用启动参数或内核摘要的格式不符')
    if int(payload.get('size_mib', 192)) << 20 != FAT_LEN: raise ValueError('macOS 启动盘的大小与菜单固件不符')
    return dual['loaders'], daily


def gunzip(data, *, trailing=False):
    limit, dec = FDT_LIM - BASE, zlib.decompressobj(31)
    raw = dec.decompress(data, limit + 1)
    if len(raw) > limit or not dec.eof or (dec.unused_data and not trailing): raise ValueError('压缩内容损坏、过大或带有多余数据')
    return raw


def vbmeta_of(image):
    magic, major, minor, _, off, size = struct.unpack_from('>4sIIQQQ', image, len(image) - 64)
    blob = image[off:off + size]
    if (magic, major, minor) != (b'AVBf', 1, 0) or not 256 <= size <= 65536 or off + size > len(image) - 64 or blob[:4] != b'AVB0':
        raise ValueError('boot 尾部的校验信息无法识别')
    return blob


def split_stock(raw):
    """(kernel, vbmeta) of an untouched factory boot image that the menu can carry."""
    boot = lib.parse_boot_v4(raw)
    if lib.classify(raw) != 'stock': raise ValueError('备份不是原厂 boot，不能用来重建')
    if (boot['header_version'], boot['ramdisk_size']) != (4, 0) or any(raw[24:40]) or any(raw[44:1580]) or any(raw[1584:PG]):
        raise ValueError('原厂 boot 头里带有内存盘、启动参数或未知内容，菜单无法原样保留')
    # Android binds its keys to this version; the menu image has none. The signature at 1580 is only for Google's test suite and may go.
    if any(raw[16:20]): raise ValueError('原厂 boot 头里写了系统版本，菜单无法原样保留')
    kernel = boot['kernel']
    text, size = struct.unpack_from('<2Q', kernel, 8)
    if text or size < len(kernel): raise ValueError('安卓内核的格式无法识别')
    if size > UEFI_OFF - LINUX_OFF: raise ValueError('安卓内核太大，菜单里放不下')
    return kernel, vbmeta_of(raw)


def check_match(m, rom, backup, stock, snap, current):
    """The backup, the install record and the running tablet must agree. Returns whether init_boot changed since the backup.
    wuji_boot_lib has already checked both manifests against their bytes."""
    if not m['chip'] == backup['chip'] == snap['chip']: raise ValueError('备份、安装记录和当前平板不是同一台')
    if not list(rom) == m['rom'] == backup['rom'] == snap['rom']: raise ValueError('安卓版本或启动槽与备份、安装记录不一致')
    if snap['ota_idle'] is not True: raise ValueError('安卓还有没完成的系统更新，或无法确认更新状态。重启一次安卓再试')
    changed = [n for n in ('vendor_boot', 'dtbo', 'vbmeta') if backup['parts'][n] != snap['parts'][n]]
    if changed: raise ValueError(f'备份之后这些分区变过：{"、".join(changed)}')
    if len(current) != len(stock): raise ValueError('boot 分区大小与备份不一致')
    kernel, vbmeta = split_stock(stock)
    if snap['kind'] == 'menu':
        raw = gunzip(lib.parse_boot_v4(current)['kernel'])
        same = raw[LINUX_OFF:UEFI_OFF] == kernel.ljust(UEFI_OFF - LINUX_OFF, b'\0') and vbmeta_of(current) == vbmeta
    else: same = snap['kind'] == 'stock' and current == stock
    if not same: raise ValueError('当前 boot 里的安卓内核或校验信息与所选备份不一致')
    return backup['parts']['init_boot'] != snap['parts']['init_boot']


def check_mode(pairs):
    for key, value in pairs:
        if NORMAL.get(key, value) != value: raise ValueError(f'安卓不是正常启动（{key}）')


def check_bootconfig(raw):
    """raw is /proc/bootconfig: the kernel's own rendering, all there is to see of the text the shim reads."""
    pairs, at = [], BC_SKIP.match(raw).end()
    while at < len(raw):
        m = BC_PAIR.match(raw, at)
        if not m: raise ValueError('安卓启动配置里有菜单读不懂的内容')
        value = m[2][1:-1] if m[2][:1] in (b'"', b"'") else m[2]
        pairs.append((m[1].decode('latin-1'), value.decode('latin-1')))
        at = BC_SKIP.match(raw, m.end()).end()
    if 'androidboot.force_normal_boot' not in dict(pairs): raise ValueError('安卓启动配置缺少 force_normal_boot')
    check_mode(pairs)


def check_tree(blob):
    """Same identity as shim.S: on any other tree the menu would never show."""
    if len(blob) > 0x200000: raise ValueError('设备树太大，菜单读不了')
    root = _read_fdt(blob)
    prop = root.properties
    msm = prop.get('qcom,msm-id', b'')
    if (prop.get('model'), prop.get('qcom,board-id'), msm[:8], len(msm)) != (MODEL, BOARD_ID, MSM_ID, 96) or not prop.get('compatible', b'').startswith(COMPATIBLE):
        raise ValueError('设备树不是这款平板的已知型号')
    resv = [n for n in root.children if n.name == 'reserved-memory']
    screens = [n for r in resv for n in r.children if n.name.split('@')[0] == 'splash_region']
    if len(resv) != 1 or any(n.properties.get(k) != CELLS for n in (root, *resv) for k in ('#address-cells', '#size-cells')) or [
            (n.name in ('splash_region', 'splash_region@fc800000'), n.properties.get('reg')) for n in screens] != [(True, SPLASH)]:
        raise ValueError('屏幕显存的位置或大小与菜单不符')
    chosen = [n.properties for n in root.children if n.name == 'chosen']
    if len(chosen) != 1: raise ValueError('设备树的启动信息不完整')
    words = chosen[0]['bootargs'].split(b'\0')[0].decode('utf-8', 'replace').split()
    start, end = (int.from_bytes(chosen[0][k]) if len(chosen[0][k]) in (4, 8) else 0 for k in ('linux,initrd-start', 'linux,initrd-end'))
    if b'\0' not in chosen[0]['bootargs'] or 'bootconfig' not in words or start < RAM_LO or not start + 20 <= end <= RAM_HI: raise ValueError('启动信息不在菜单能读取的内存里')
    check_mode(w.split('=', 1) for w in words if '=' in w)


def check_daily_args(line, daily):
    words = line.split()
    clock = [w for w in words if w.startswith('wuji-rtc-offset=')]
    if len(clock) != 1 or not re.fullmatch('wuji-rtc-offset=[1-9][0-9]{0,9}', clock[0]) or int(clock[0].split('=')[1]) > 0xffffffff:
        raise ValueError('启动镜像里没有有效的时钟偏移')
    if [w for w in words if w != clock[0]] != [w for w in daily if not w.startswith('wuji-rtc-offset=')]: raise ValueError('启动镜像带有日用以外的参数')


def split_macos(image):
    """(bootshim + firmware, FAT volume) of the v0 image 4-pack.py makes."""
    ksize, rsize, page = struct.unpack_from('<I4xI16xI', image, 8)
    at = PG + a4k(ksize)
    fat = image[at:at + rsize]
    if image[:8] != b'ANDROID!' or page != PG or len(fat) != FAT_LEN or fat[510:512] != b'\x55\xaa': raise ValueError('启动镜像的布局不符')
    return gunzip(image[PG:PG + ksize], trailing=True), fat


def pack(kernel, vbmeta, uefi, fat, shim, size):
    """(partition image, temporary image)."""
    packed = bytearray(lzma.compress(fat, format=lzma.FORMAT_ALONE, preset=9))
    struct.pack_into('<Q', packed, 5, len(fat))     # EDK2 rejects the unknown-size marker
    fat_off = UEFI_OFF + a4k(len(uefi))
    end = fat_off + len(packed)
    if a4k(end) > FDT_LIM - BASE: raise ValueError('解压后的镜像会盖住设备树')
    desc = struct.pack('<8sIIQQQIIQI', b'WUJIFAT1', 1, 0, BASE + fat_off, len(packed), len(fat), zlib.crc32(packed), zlib.crc32(fat), 0, 0)
    raw = bytearray(end)
    for at, blob in ((0, shim), (DESC_OFF, desc + struct.pack('<I', zlib.crc32(desc))), (16, struct.pack('<Q', a4k(end))),
                     (LINUX_OFF, kernel), (UEFI_OFF, uefi), (fat_off, packed)): raw[at:at + len(blob)] = blob
    body = gzip.compress(raw, 9, mtime=0)
    temporary = struct.pack('<8s4I16xI', b'ANDROID!', len(body), 0, 0, 1584, 4).ljust(PG, b'\0') + body + bytes(-len(body) % PG)
    gap = size - 64 - len(vbmeta) - len(temporary)
    if gap < 0: raise ValueError('成品超出 boot 分区')
    footer = struct.pack('>4sIIQQQ28s', b'AVBf', 1, 0, len(temporary), len(temporary), len(vbmeta), b'')
    return temporary + vbmeta + bytes(gap) + footer, temporary


def verify_image(image, partition, kernel, vbmeta, uefi, fat, shim, size):
    """Take a finished image apart and compare every piece with its source. Shares no value with pack()."""
    ksize, *rest = struct.unpack_from('<4I16xI', image, 8)
    end = PG + a4k(ksize)
    if image[:8] != b'ANDROID!' or rest != [0, 0, 1584, 4] or any(image[44:PG]) or any(image[PG + ksize:end]): raise ValueError('成品的文件头不符')
    if partition: tail = vbmeta.ljust(size - 64 - end, b'\0') + struct.pack('>4sIIQQQ28s', b'AVBf', 1, 0, end, end, len(vbmeta), b'')
    else: tail = b''
    if image[end:] != tail or len(image) != (size if partition else end) or end > size: raise ValueError('成品的大小或尾部校验信息不符')
    raw = gunzip(image[PG:PG + ksize])
    desc = raw[DESC_OFF:DESC_OFF + 64]
    magic, version, chosen, at, clen, rlen, ccrc, rcrc, tree, spare, dcrc = struct.unpack('<8sIIQQQIIQII', desc)
    at -= BASE
    if (magic, version, chosen, rlen, tree, spare, dcrc) != (b'WUJIFAT1', 1, 0, len(fat), 0, 0, zlib.crc32(desc[:60])) or \
            at % PG or not UEFI_OFF + len(uefi) <= at < at + clen == len(raw) <= FDT_LIM - BASE: raise ValueError('成品的启动盘描述不符')
    head = bytearray(shim.ljust(LINUX_OFF, b'\0'))
    head[16:24], head[DESC_OFF:DESC_OFF + 64] = struct.pack('<Q', a4k(len(raw))), desc
    if raw[:LINUX_OFF] != head: raise ValueError('成品的垫片不符')
    if raw[LINUX_OFF:UEFI_OFF] != kernel.ljust(UEFI_OFF - LINUX_OFF, b'\0'): raise ValueError('成品的安卓内核不符')
    if raw[UEFI_OFF:at] != uefi.ljust(at - UEFI_OFF, b'\0'): raise ValueError('成品的菜单固件不符')
    blob = raw[at:]
    if struct.unpack_from('<Q', blob, 5)[0] != rlen or (zlib.crc32(blob), zlib.crc32(fat)) != (ccrc, rcrc) or \
            lzma.decompress(blob, format=lzma.FORMAT_ALONE) != fat: raise ValueError('成品的 macOS 启动盘不符')


def check_output(folder, inputs, parts):
    """Verify a finished folder from disk alone; returns its file list."""
    if folder.is_symlink() or any(p.is_symlink() for p in folder.iterdir()): raise ValueError('成品被换成了链接')
    info = json.loads((folder / 'manifest.json').read_bytes())
    want = {TEMPORARY, PARTITION} if inputs['persistent'] else {TEMPORARY}
    if info['inputs'] != inputs or info['files'].keys() != want or {p.name for p in folder.iterdir()} != want | {'manifest.json'}:
        raise ValueError('成品目录与本次输入不符')
    images = {n: (folder / n).read_bytes() for n in want}
    for name, raw in images.items():
        if info['files'][name] != {'size': len(raw), 'sha256': sha256(raw)}: raise ValueError(f'{name} 与清单不符')
        verify_image(raw, name == PARTITION, *parts)
    if not images.get(PARTITION, images[TEMPORARY]).startswith(images[TEMPORARY]): raise ValueError('分区包与临时启动包不是同一份内容')
    return info['files']


# --- release, tablet (read only) and files ---

def read(ns, rel, name):
    raw = (ns.release / name).read_bytes()
    if sha256(raw) != rel['files'].get(name): raise ValueError(f'{name} 没有登记在发布配置里，或内容不符')
    return raw


def load(ns, rel, name):
    """Run a script of this very release, never one of the same name found elsewhere."""
    read(ns, rel, name)
    return runpy.run_path(str(ns.release / name))


def payload(ns, rel, board, m, image):
    """The files 4-pack.py of this release puts on the volume today. boot.img must hold the same: the firmware alone does not tell releases apart."""
    step, tab = load(ns, rel, 'install/4-pack.py'), ns.work / 'tablet'
    addon = step['_collect_addon'](ns.release, tab / 'fw')
    tree = read_fat32_file(image, VOLUME + 'kernel.macho.adt')
    at = tree.find(RESEED_NAME) + len(RESEED_NAME)
    if tree.count(RESEED_NAME) != 1 or at + 256 > len(tree): raise ValueError('启动镜像里没有随机种子的位置')
    read(ns, rel, 'kernel/hardware.dtb')
    return {VOLUME + 'kernel.macho.vroot': read(ns, rel, 'kernel/root-policies.bin'),
            VOLUME + 'scratch-data.img': read(ns, rel, f'skeleton/macos-skeleton-{m["data_gib"] - 1}.dbr'),
            VOLUME + 'kernel.macho.gpuaddon': step['_pack_addon'](addon),
            VOLUME + 'kernel.macho.trustcache': step['_build_trust'](
                ns.work / 'ipsw', rel.get('trust_components') or ['StaticTrustCache', 'Cryptex1,SystemTrustCache', 'Cryptex1,AppTrustCache'], addon, rel.get('extra_trust_cdhashes') or []),
            VOLUME + 'kernel.macho.adt': generate_adt(ns.release / 'kernel/hardware.dtb', board, unique_chip_id=(tab / 'seed').read_text().strip(), random_seed=tree[at:at + 256])}


def blank_kernel(ns, rel):
    """Digest of the kernel 4-pack.py fills for this release. If release.json does not say, its own note tells what out/prelinked.macho was made of."""
    pre, out = rel.get('prelink') or {}, ns.work / 'out'
    if pre.get('prelinked_sha256'): return pre['prelinked_sha256']
    parts = [ns.release / pre.get('kernel_base', 'kernel/kernel-base.macho'), ns.work / 'ipsw/kernelcache.macho',
             *(ns.release / n for n in pre.get('components', ['kernel/WujiBluetooth.a', 'kernel/WujiSleep.a', 'kernel/WujiVideo.a', 'kernel/WujiWifi.a']))]
    note = sha256(json.dumps([*map(sha256, parts), pre.get('roots', []), pre.get('early_security_init', '')]).encode())
    return sha256(out / 'prelinked.macho') if (out / '.prelink.sig').read_text().strip() == note else None


def check_kernel(ns, rel, kernel):
    """The question 4-pack.py asks wuji-fill.py before it reuses a kernel: which blank kernel was this filled from?"""
    read(ns, rel, 'scripts/wuji-fill.py')
    path, tab = ns.work / 'out/kernel.macho', ns.work / 'tablet'
    r = subprocess.run([sys.executable, '-X', 'utf8', '-B', str(ns.release / 'scripts/wuji-fill.py'), '--check', str(path), '--disk', str(ns.work / 'out/vud/vud.json'),
                        '--userdata', str(tab / 'userdata.json'), '--firmware', str(tab / 'fw/wuji-gpu'), '--json'], capture_output=True, encoding='utf-8', errors='replace')
    if path.read_bytes() != kernel or r.returncode or json.loads(r.stdout)['blank_sha256'] != blank_kernel(ns, rel):
        raise ValueError('启动镜像里的 macOS 内核不是这个发布包的')
    # Either text shows the check, as in wuji_owner.stamp_for_boot.
    if (b'WUJISTMP' not in kernel and b'OWNER-STAMP' not in kernel) or b'wuji_next' not in kernel:
        raise ValueError('macOS 内核没有旧盘表自查，不能放进菜单')


def inspect(ns, rel, m, backup, stock):
    """Every check that depends on the tablet; run before packing and again before the result gets its final name."""
    _, _, rom, _ = inspect_tablet(ns, rel, m)
    with stage('BOOT_READ', '检查平板连接后重试'): snap, current = lib.snapshot()
    with stage('BACKUP_MISMATCH', '核对 --backup。刷过机的先重做第 3、4 步，再在原厂 boot 下重新备份'):
        if check_match(m, rom, backup, stock, snap, current): print('init_boot 与备份时不同，重新 root 后会这样，不影响菜单。')
    check_live(ns.release, m)
    # As in 5-boot.py, which a start from the menu skips: read both headers at their disk address.
    with stage('BLOCK0_MISMATCH', '停止操作，重跑 3-tablet.py'):
        for name, local in (('macos-root', 'tablet/extents/macos-root.manifest.bin'), ('macos-vroot', 'out/vud/vroot.img')):
            want = (ns.work / local).read_bytes()[:BLOCK]
            if len(want) != BLOCK or su(f'{paths.PIN} rawreadat {paths.DIR}/{name}.img {DEV} 0 {BLOCK} 2>/dev/null', binary=True) != want:
                raise ValueError(f'{name}.img 块 0 与本地记录不符')
    with stage('DEVICE_LAYOUT', '这台平板不能用菜单，请继续用 ' + command(ns, '5-boot.py')):
        tree = su('cat /sys/firmware/fdt', binary=True)
        check_tree(tree)
        ram = load(ns, rel, 'scripts/wuji-memory-rules.py')['recognize'](tree)
        if (ram.get('format'), ram.get('code'), ram.get('gib')) != (1, 'OK', RAM_GIB): raise ValueError(f'菜单目前只支持 {RAM_GIB} GB 内存的平板')
        check_bootconfig(su('cat /proc/bootconfig', binary=True))
    return {k: v for k, v in snap.items() if k != 'created'}


def owner_ready(ns, rel, m):
    """Any failure, a missing module included, forbids the partition image. The run goes on, so its FAILED block becomes a plain sentence."""
    said = io.StringIO()
    try:
        with contextlib.redirect_stderr(said): load(ns, rel, 'install/wuji_owner.py')['verify_ready'](ns, m)
        return True
    except (Exception, SystemExit) as exc:
        text = said.getvalue().partition('FAILED ')[2].partition('\n')[2].strip().replace('NEXT: ', '处理办法：')
        print('安卓侧的保护程序没有就绪：' + (text or f'{type(exc).__name__}: {exc}'))
        return False


def usable(ns, rel, m, known):
    """Whether the partition image may be made. The temporary one needs the stamp too, or macOS stops at its own check; without one nothing is made."""
    if known and owner_ready(ns, rel, m): return True
    with stage('RELEASE_INVALID', '重新解压完整发布包'): verify_stamp = load(ns, rel, 'install/wuji_owner.py')['verify_stamp']
    verify_stamp(ns, m)
    return False


def main():
    def extra(p):
        p.add_argument('--backup', required=True, metavar='ID', help='原厂 boot 备份的 ID')
        p.add_argument('--check', action='store_true', help='只核对，不生成文件')
    about = '按当前安卓版本和启动槽重建双系统菜单。只生成文件，不写平板'
    ns = args(about, extra, lock=False)
    if not ns.check: ns = args(about, extra)      # the lock is a file, which --check must not create
    rel = release_json()
    if 'dualboot' not in rel: fail('DUALBOOT_UNSUPPORTED', '这个发布包不支持双系统菜单', '继续用 ' + command(ns, '5-boot.py'))
    with stage('RELEASE_INVALID', '重新解压完整发布包'):
        # 4-pack.py and wuji_owner.py of --release run on top of the modules loaded here.
        same_release(ns, __file__, 'wuji_boot_lib.py', 'wuji_common.py', 'wuji_pack_lib.py',
                     next='改用那个发布包自己的脚本 ' + command(ns, 'dualboot-rebuild.py', f' --backup "{ns.backup}"' + ' --check' * ns.check))
        board = tomllib.loads(read(ns, rel, 'config/board-macos.toml').decode())
        loaders, daily = check_config(rel, board)
        blobs = {n: read(ns, rel, n) for n in (MENU_FD, SHIM, BOOTSHIM, DIRECT_FD)}
        shim, uefi = blobs[SHIM], blobs[BOOTSHIM] + blobs[MENU_FD]
        # The bootshim is shared, so both firmwares must have the size it was built for.
        if len(shim) != SHIM_SIZE or len(blobs[BOOTSHIM]) != 224 or uefi[0x38:0x3c] != b'ARMd' or len(blobs[MENU_FD]) != len(blobs[DIRECT_FD]):
            raise ValueError('垫片或固件的大小不符')
    m = record(ns.work, complete=True)
    with stage('BACKUP_INVALID', '核对 --backup，或在原厂 boot 下重新备份'):
        backup, stock = lib.load_backup(ns.work, ns.backup)
        android = split_stock(stock)
    with stage('IMAGE_INVALID', '重新运行 ' + command(ns, '4-pack.py')):
        image = (ns.work / 'out/boot.img').read_bytes()
        if sha256(image) != m['images'].get('boot.img'): raise ValueError('out/boot.img 与安装记录不符')
        line = verify_boot_image(image, ns.work, expect_files=payload(ns, rel, board, m, image))['args']
        direct, fat = split_macos(image)
        if direct != blobs[BOOTSHIM] + blobs[DIRECT_FD]: raise ValueError('启动镜像不是用这个发布包打的')
        check_kernel(ns, rel, read_fat32_file(image, KERNEL))
        if 'wuji-rtc-offset=' not in line:      # last: starting an image of another release would not help
            todo = f'重新打包 {command(ns, "4-pack.py")}\n然后再重试这一步'
            if load(ns, rel, 'install/4-pack.py')['_probe_rtc_offset'](ns.work / 'tablet', None) is None:
                todo = f'先启动一次 macOS，它会记下偏移 {command(ns, "5-boot.py")}\n回到安卓后' + todo
            fail('CLOCK_MISSING', '启动镜像里没有时钟偏移', todo)
        check_daily_args(line, daily)

    parts = (*android, uefi, fat, shim, len(stock))
    before = inspect(ns, rel, m, backup, stock)
    known = {n: before['parts'][n]['sha256'] for n in ('abl', 'efisp')} in loaders
    if not known: print('当前引导程序没有验证过。')
    persistent = usable(ns, rel, m, known)
    print('本次包含分区包和临时启动包。' if persistent else '本次只提供临时启动包，不提供分区包。以前生成的分区包现在也不要写入。')
    inputs = dict(format=1, chip=m['chip'], rom=m['rom'], ram_gib=RAM_GIB, backup=ns.backup,
                  macos=sha256(image), menu_fd=MENU_SHA, shim=SHIM_SHA, bootshim=sha256(blobs[BOOTSHIM]), persistent=persistent)
    key = sha256(json.dumps(inputs, sort_keys=True).encode())
    dst, tmp = ns.work / 'out/dualboot' / key, None

    if os.path.lexists(dst.parent) and (dst.parent.is_symlink() or not dst.parent.is_dir()): fail('OUTPUT_INVALID', '成品目录的位置上是链接或文件', f'移走 {dst.parent} 再重试')
    try:
        if os.path.lexists(dst):
            with stage('OUTPUT_INVALID', f'不会覆盖已有文件。请先移走 {dst} 再重试'): files = check_output(dst, inputs, parts)
        elif ns.check:
            print('核对通过，还没有生成镜像。')
            return
        else:
            dst.parent.mkdir(parents=True, exist_ok=True)
            tmp = Path(tempfile.mkdtemp(prefix='.new-', dir=dst.parent))
            with stage('PACK_FAIL', '没有留下成品，检查可用空间和输入后重试'):
                images = dict(zip((PARTITION, TEMPORARY), pack(*parts)))
                if not persistent: del images[PARTITION]
                for name, raw in images.items(): atomic_write(tmp / name, raw, secret=True)
                info = dict(inputs=inputs, created=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
                            files={n: dict(size=len(raw), sha256=sha256(raw)) for n, raw in images.items()})
                atomic_write(tmp / 'manifest.json', json.dumps(info, indent=1) + '\n', secret=True)
                files = check_output(tmp, inputs, parts)
        if inspect(ns, rel, m, backup, stock) != before or usable(ns, rel, m, persistent) != persistent:
            fail('TABLET_CHANGED', '核对期间平板状态变了，这次的镜像不能用', '重新运行')
        if tmp:
            with stage('PACK_FAIL', '检查工作目录后重试'): os.rename(tmp, dst)
    except BaseException:
        if tmp: discard(tmp)
        raise
    if ns.check:
        print(f'核对通过，已有的镜像可用：{dst}')
        return
    # Only the images that may be used now stay on record.
    m['images'] = {n: v for n, v in m['images'].items() if not n.startswith('dualboot/')} | {f'dualboot/{key}/{n}': f['sha256'] for n, f in files.items()}
    save(ns.work, m)
    print('完成，镜像在这里：')
    for name in sorted(files): print(f'  {dst / name}')
    print(f'只适用于这台平板、当前安卓版本和 {m["rom"][1]} 槽，更新安卓或刷机后要重建。这个工具不写平板。')
    if persistent: print('分区包只能写进已解锁的平板，写入后不能回锁。')
    else: print(f'这个包只用来接电脑试菜单，不要写进任何分区。让平板重启到 bootloader，再运行 fastboot{" -s 目标设备号" if ns.serial else ""} boot "{dst / TEMPORARY}"。平时接电脑启动用 ' + command(ns, '5-boot.py'))


if __name__ == '__main__': cli(main)
