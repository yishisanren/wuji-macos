#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""4-pack.py: prelink & fill kernel, build GPU addon + trust bundle, ADT, FAT32 volume, and boot.img."""
from __future__ import annotations
import warnings, getpass, gzip, hashlib, json, os, re, runpy, struct, subprocess, sys, tomllib, uuid, zlib
from pathlib import Path

_HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(_HERE))
from wuji_common import (cli, DATA_TIERS, MIB, args, atomic_write, build_vud, check_args_rules, check_uefi_fd,
    command, discard, fail, patch_dtb, record, release_json, run_py, save, sha256, verify_boot_image)
from wuji_pack_lib import boot_v0, fat32, generate_adt, unwrap_trustcache

def _macho_cdhashes(raw: bytes) -> list[bytes]:
    slices = ([raw[o:o + s] for i in range(struct.unpack_from('>I', raw, 4)[0]) for _, _, o, s, _ in (struct.unpack_from('>5I', raw, 8 + 20 * i),)]
              if len(raw) >= 8 and raw[:4] == b'\xca\xfe\xba\xbe' else ([raw] if len(raw) >= 32 and raw[:4] == b'\xcf\xfa\xed\xfe' else []))
    out = []
    for sl in slices:
        if len(sl) < 32 or sl[:4] != b'\xcf\xfa\xed\xfe': continue
        at = 32
        for _ in range(struct.unpack_from('<I', sl, 16)[0]):
            cmd, sz = struct.unpack_from('<II', sl, at)
            if cmd == 0x1d:
                off, dsz = struct.unpack_from('<II', sl, at + 8); sb = sl[off:off + dsz]
                if len(sb) >= 12 and struct.unpack_from('>I', sb, 0)[0] == 0xfade0cc0:
                    for j in range(struct.unpack_from('>I', sb, 8)[0]):
                        bo = struct.unpack_from('>II', sb, 12 + 8 * j)[1]
                        if bo + 40 <= len(sb):
                            m, bl = struct.unpack_from('>II', sb, bo)
                            if m == 0xfade0c02 and bo + bl <= len(sb):
                                cd = sb[bo:bo + bl]; out.append((hashlib.sha1(cd) if cd[37] == 1 else hashlib.sha256(cd)).digest()[:20])
            at += sz
    return out

def _pack_addon(entries: list[tuple[str, int, bytes]]) -> bytes:
    body = bytearray()
    for name, mode, data in entries:
        enc = name.encode('utf-8') + b'\0'
        if len(enc) > 160 or '..' in name.split('/') or name.startswith('/'): fail('ADDON_PATH', f'非法插件包路径: {name}', '检查发布包与固件')
        pk = zlib.compress(data, 9)
        body.extend(struct.pack('<IIQQ', len(enc), mode, len(data), len(pk)) + enc + bytes(-len(enc) % 8) + pk + bytes(-len(pk) % 8))
    blob = b'NGPUADD2' + struct.pack('<IIQ', len(entries), 0, 24 + len(body)) + bytes(body)
    if len(blob) > 64 * MIB: fail('ADDON_TOO_BIG', f'插件包 {len(blob) / MIB:.1f} MiB 超过 64 MiB', '检查固件目录')
    return blob

def _build_trust(ipsw_dir: Path, comps: list[str], addon_entries: list[tuple[str, int, bytes]], extra_hex: list[str]) -> bytes:
    mods = []
    for c in comps:
        p = ipsw_dir / f'{c}.trustcache'
        if not p.is_file(): fail('PREREQ_FETCH', f'缺少信任表: {p.name}', '先运行 2-fetch.py')
        try: mods.append(unwrap_trustcache(p.read_bytes()))
        except ValueError as e: fail('CORRUPT', f'{p.name}: {e}', '重跑 2-fetch.py')
    own = {bytes.fromhex(h) for h in extra_hex}
    for _, _, d in addon_entries: own.update(_macho_cdhashes(d))
    ordered = sorted(own)
    if not ordered: fail('TRUST_EMPTY', '插件包未提取到程序签名哈希', '确认发布包 programs/graphics 完整')
    uid = uuid.uuid5(uuid.NAMESPACE_URL, 'org.unixnu.wuji-release:' + ''.join(h.hex() for h in ordered))
    mods.append(struct.pack('<I16sI', 2, uid.bytes, len(ordered)) + b''.join(h + b'\x02\x00\x00\x00' for h in ordered))
    cur, offs = 4 + 4 * len(mods), []
    for m in mods: offs.append(cur); cur += len(m)
    for i, m in enumerate(mods):
        cnt = struct.unpack_from('<I', m, 20)[0]
        if offs[i] & 3 or len(m) != 24 + cnt * 24 or any(m[24 + 24 * (j - 1):44 + 24 * (j - 1)] >= m[24 + 24 * j:44 + 24 * j] for j in range(1, cnt)):
            fail('TRUST_INVALID', f'信任表模块 {i} 格式无效', '检查信任表输入')
    return struct.pack(f'<{1 + len(mods)}I', len(mods), *offs) + b''.join(mods)

def _collect_addon(release: Path, fw_dir: Path) -> list[tuple[str, int, bytes]]:
    entries, seen = [], set()
    def add(rel: str, mode: int, data: bytes):
        if rel in seen: fail('ADDON_DUP', f'插件包路径重复: {rel}', '检查发布包与固件目录')
        seen.add(rel); entries.append((rel, mode, data))
    mode_of = lambda d: 0o755 if (d[:4] in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe') or d[:2] == b'#!') else 0o644
    for sub, pfx in (('graphics', 'GPUBundles/'), ('programs', '')):
        base = release / sub
        if not base.is_dir(): fail('RELEASE_INVALID', f'发布包缺少 {base}', '检查发布包完整性')
        for p in sorted(x for x in base.rglob('*') if x.is_file()):
            rel = p.relative_to(base).as_posix()
            if not pfx and rel == 'sbin/bluetoothd': continue
            d = p.read_bytes()
            add('setup/bluetoothd.diff' if (not pfx and rel == 'bluetoothd.diff') else pfx + rel,
                0o644 if (not pfx and rel == 'bluetoothd.diff') else mode_of(d), d)
    if not fw_dir.is_dir(): fail('PREREQ_TABLET', f'缺少平板固件目录: {fw_dir}', '先运行 3-tablet.py')
    tsv, allow_fw = release / 'config/firmware.tsv', None
    if tsv.is_file():
        allow_fw = {ln.split('\t')[1] for ln in tsv.read_text(encoding='utf-8').splitlines() if ln.strip() and not ln.startswith('#')}
        allow_fw |= {'audio/aw882xx-34.txt', 'audio/aw882xx-37.txt', 'sensors/sensors_registry.bin'}
    for p in sorted(x for x in fw_dir.rglob('*') if x.is_file()):
        rel = p.relative_to(fw_dir).as_posix()
        if rel.startswith('wuji-gpu/') or p.name in ('aw882xx_acf.bin', 'wlan_mac.bin', 'warnings.txt') or p.suffix.lower() in ('.acf', '.acdb'): continue
        if allow_fw is not None and rel not in allow_fw: continue
        add('firmware/' + rel, 0o644, p.read_bytes())
    for amp in ('firmware/audio/aw882xx-34.txt', 'firmware/audio/aw882xx-37.txt'):
        if amp not in seen: print(f'警告: 插件包缺少 {amp}（功放配置未派生，扬声器可能无声）', file=sys.stderr)
    return entries

def _probe_rtc_offset(tab_dir: Path, explicit: int | None) -> int | None:
    if explicit is not None:
        if not 0 < explicit <= 0xffffffff: fail('ARGS_INVALID', f'--rtc-offset 超出 u32 范围: {explicit}', '提供有效秒数')
        return explicit
    cached = tab_dir / 'rtc-offset'
    try:
        if cached.is_file() and (t := cached.read_text(encoding='utf-8').strip()).isdigit() and 0 < int(t) <= 0xffffffff: return int(t)
    except UnicodeDecodeError:
        pass                     # a corrupt time record is the same as no record
    return None

def _prompt_account(release: Path) -> bytes:
    fb = release / 'scripts/wuji-first-boot.py'
    if not fb.is_file(): fail('RELEASE_INVALID', f'发布包缺少 {fb}', '检查发布包完整性')
    acct_fn = runpy.run_path(str(fb))['account']
    print('首次启动账户设置（仅在本机算哈希写入一次性首启镜像，不存明文）：', file=sys.stderr)
    name = input('macOS 管理员用户名（小写字母开头，可含数字/_/-）: ').strip()
    with warnings.catch_warnings():
        warnings.simplefilter('error',getpass.GetPassWarning)
        try: pw1, pw2 = getpass.getpass('macOS 管理员密码: '), getpass.getpass('再次输入密码确认: ')
        except (getpass.GetPassWarning,EOFError): fail('NO_PRIVATE_TTY','无法安全隐藏输入','请换用交互终端，不要通过管道输入密码')
    if pw1 != pw2: fail('ACCOUNT_INVALID', '两次输入的密码不一致', '重跑 4-pack.py --first')
    try: return acct_fn(name, pw1)
    except ValueError as e: fail('ACCOUNT_INVALID', f'账户或密码不符合要求: {e}', '重跑 4-pack.py --first')

def main():
    def _extra(p):
        p.add_argument('--first', action='store_true', help='打首次启动镜像 (out/boot-first.img)')
        p.add_argument('--data-gib', type=int, choices=sorted(DATA_TIERS), help='数据盘大小 GiB')
        p.add_argument('--args', default='', help='额外或覆盖的内核启动参数')
        p.add_argument('--rtc-offset', type=int, default=None, help='显式指定 wuji-rtc-offset')
    ns = args('打包通用内核、插件包、设备树、FAT32 载荷与 boot.img', _extra)
    rel = release_json()
    ipsw_dir, tab_dir, out_dir = ns.work / 'ipsw', ns.work / 'tablet', ns.work / 'out'
    ext_dir, vud_dir = tab_dir / 'extents', out_dir / 'vud'; out_dir.mkdir(parents=True, exist_ok=True)
    m = record(ns.work,complete=True)
    data_gib = m['data_gib']
    if ns.data_gib and ns.data_gib != data_gib: fail('DATA_TIER','数据盘档位不符','沿用安装时的档位')

    pre = rel.get('prelink') or {}
    prelinked, kc = out_dir / 'prelinked.macho', ipsw_dir / 'kernelcache.macho'
    kbase = ns.release / pre.get('kernel_base', 'kernel/kernel-base.macho')
    comps = [ns.release / c for c in pre.get('components', ['kernel/WujiBluetooth.a', 'kernel/WujiSleep.a', 'kernel/WujiVideo.a', 'kernel/WujiWifi.a'])]
    for p in (kbase, *comps, ns.release / 'kernel/root-policies.bin', ns.release / 'kernel/hardware.dtb',
              ns.release / 'kernel/bootshim.bin', ns.release / 'uefi/SILICIUM_UEFI.fd', ns.release / 'config/board-macos.toml',
              ns.release / 'programs/bootshim/apfs_boot_util',ns.release / 'programs/bluetoothd.diff'):
        if not p.is_file(): fail('RELEASE_INVALID', f'发布包缺少必需文件: {p}', '确认 --release 指向完整发布包')
    if not kc.is_file(): fail('PREREQ_FETCH', f'缺少 {kc}', '先运行 2-fetch.py')
    if not (ext_dir / 'macos-root.manifest.bin').is_file(): fail('PREREQ_TABLET', '缺少 extents/macos-root.manifest.bin', '先运行 3-tablet.py')

    want_pre, sig_f = pre.get('prelinked_sha256'), out_dir / '.prelink.sig'
    pre_sig = sha256(json.dumps([sha256(kbase), sha256(kc), *(sha256(c) for c in comps), pre.get('roots', []), pre.get('early_security_init', '')]).encode())
    if prelinked.is_file() and ((want_pre and sha256(prelinked) == want_pre) or (not want_pre and sig_f.is_file() and sig_f.read_text().strip() == pre_sig)):
        print('跳过内核预链接（out/prelinked.macho 已就绪）')
    else:
        for old in out_dir.glob('prelinked.*'): discard(old)      # of another release, or of a run cut short: wuji-prelink.py never overwrites
        env = dict(os.environ)
        for cand in (ns.release / 'kits/XnuPrelink', ns.release / 'scripts/XnuPrelink'):
            if cand.is_dir(): env['XNU_PRELINK'] = str(cand); break
        argv = ['--kernel', str(kbase), '--prelinked', str(kc), f"--slide={pre.get('slide', 0)}",
                *(a for c in comps for a in ('--component', str(c))), *(a for r in pre.get('roots', []) for a in ('--root', r))]
        if pre.get('early_security_init'): argv += ['--early-security-init', pre['early_security_init']]
        run_py(ns.release / 'scripts/wuji-prelink.py', [*argv, '--output', str(prelinked)], 'wuji-prelink.py', env=env)
        if want_pre and sha256(prelinked) != want_pre: fail('HASH_MISMATCH', 'prelinked.macho 哈希不符', '检查底座与 GPL 组件')
        atomic_write(sig_f, pre_sig + '\n'); print('完成内核预链接 (out/prelinked.macho)')

    build_vud(ns,m,vud_dir)
    if (tab_dir / 'vroot.img').is_file() and sha256(vud_dir / 'vroot.img') != sha256(tab_dir / 'vroot.img'):
        fail('VROOT_MISMATCH', 'vud/vroot.img 与 tablet/vroot.img 不一致', '重跑 3-tablet.py 对齐校验表')
    filled_k = out_dir / 'kernel.macho'
    fargs = ['--disk', str(vud_dir / 'vud.json'), '--userdata', str(tab_dir / 'userdata.json'), '--firmware', str(tab_dir / 'fw/wuji-gpu'), '--json']
    chk = subprocess.run([sys.executable, '-X','utf8','-B', str(ns.release / 'scripts/wuji-fill.py'), '--check', str(filled_k), *fargs], capture_output=True, encoding='utf-8',errors='replace') if filled_k.is_file() else None
    if chk and chk.returncode == 0 and json.loads(chk.stdout).get('blank_sha256')==sha256(prelinked): print('跳过内核填空（out/kernel.macho 校验通过）')
    else:
        run_py(ns.release / 'scripts/wuji-fill.py', ['--kernel', str(prelinked), *fargs, '--out', str(filled_k)], 'wuji-fill.py')
        run_py(ns.release / 'scripts/wuji-fill.py', ['--check', str(filled_k), *fargs], 'wuji-fill.py --check'); print('完成内核填空与复核 (out/kernel.macho)')

    addon_entries = _collect_addon(ns.release, tab_dir / 'fw')
    addon_daily = _pack_addon(addon_entries); atomic_write(out_dir / 'gpuaddon.bin', addon_daily)
    tc_comps = rel.get('trust_components') or ['StaticTrustCache', 'Cryptex1,SystemTrustCache', 'Cryptex1,AppTrustCache']
    trust_b = _build_trust(ipsw_dir, tc_comps, addon_entries, rel.get('extra_trust_cdhashes') or [])
    atomic_write(out_dir / 'owner-trust.bundle', trust_b)

    board_cfg = tomllib.loads((ns.release / 'config/board-macos.toml').read_text(encoding='utf-8'))
    if not (tab_dir / 'seed').is_file(): fail('PREREQ_TABLET', '缺少 tablet/seed', '先运行 3-tablet.py')
    seed_hex = (tab_dir / 'seed').read_text(encoding='utf-8').strip()
    if not re.fullmatch(r'[0-9a-fA-F]{1,16}', seed_hex) or int(seed_hex, 16) == 0: fail('SEED_INVALID', 'tablet/seed 无效', '重跑 3-tablet.py')
    adt_b = generate_adt(ns.release / 'kernel/hardware.dtb', board_cfg, unique_chip_id=seed_hex)

    base_args = list((rel.get('boot_args') or {}).get('daily') or board_cfg['payload']['kernel_args'])
    ov = (list((rel.get('boot_args') or {}).get('first_overrides', ['data-reset=0', 'vc-text=1', 'wuji-autoreset=600'])) if ns.first else []) + ns.args.split()
    if not any(w.split('=', 1)[0] == 'wuji-rtc-offset' for w in ov + base_args):
        if (rtc := _probe_rtc_offset(tab_dir, ns.rtc_offset)) is not None: ov.append(f'wuji-rtc-offset={rtc}')
    ov_k = {w.split('=', 1)[0] for w in ov}
    final_args = ov + [w for w in base_args if w.split('=', 1)[0] not in ov_k]
    try: arg_line = check_args_rules(final_args, first=ns.first)
    except ValueError as e: fail('ARGS_INVALID', f'启动参数校验失败: {e}', '检查 --args 或 config/release.json')
    kv = dict(w.partition('=')[::2] for w in final_args)
    if int(kv['wuji-autoreset']) > 14400 and kv.get('wuji-sleep') not in ('1', '2'):
        dm = {k: d for k, _, d in addon_entries}
        if 'bin/wuji-deadman.sh' not in dm or 'Library/LaunchDaemons/org.unixnu.wuji-deadman.plist' not in dm:
            fail('DEADMAN_MISSING', 'wuji-autoreset > 14400 需配合 wuji-deadman', '补齐 programs/bin/wuji-deadman.sh 与对应 plist')
        if b'wuji-autoreset=86400' in dm['bin/wuji-deadman.sh'] and kv['wuji-autoreset'] != '86400':
            fail('DEADMAN_MISMATCH', f'wuji-deadman.sh 写死 86400，与 wuji-autoreset={kv["wuji-autoreset"]} 冲突（1 小时后复位）', '换用支持 >14400 的 wuji-deadman.sh')

    addon_img = _pack_addon([*addon_entries, ('setup/account.plist', 0o600, _prompt_account(ns.release))]) if ns.first else addon_daily
    title = board_cfg['payload'].get('title', 'Lenovo Y700 Wuji (TB324ZC) UniXNU')
    toml_txt = (f'version = 1\n[boot]\ntimeout = {board_cfg["payload"].get("timeout", 0)}\ndefault = "xnu"\n[kits]\nautoload = false\n'
                f'[[entry]]\nid = "xnu"\ntitle = "{title}"\ntype = "xnu"\npath = "Payloads/kernel.macho"\ninitrd = "Payloads/scratch-data.img"\nargs = "{arg_line}"\n'
                '[[entry]]\nid = "reset"\ntitle = "Restart"\ntype = "action"\naction = "reset"\n'
                '[[entry]]\nid = "shutdown"\ntitle = "Power off"\ntype = "action"\naction = "shutdown"\n')
    skel = ns.release / 'skeleton' / f'macos-skeleton-{data_gib - 1}.dbr'
    if not skel.is_file(): fail('RELEASE_INVALID', f'发布包缺少骨架种子 {skel.name}', '检查 --data-gib 与发布包 skeleton/')
    pay_files = {'EFI/UniXNU/unixnu.toml': toml_txt.encode('utf-8'), 'EFI/UniXNU/Payloads/kernel.macho': filled_k.read_bytes(),
                 'EFI/UniXNU/Payloads/kernel.macho.vroot': (ns.release / 'kernel/root-policies.bin').read_bytes(),
                 'EFI/UniXNU/Payloads/kernel.macho.trustcache': trust_b, 'EFI/UniXNU/Payloads/kernel.macho.gpuaddon': addon_img,
                 'EFI/UniXNU/Payloads/kernel.macho.adt': adt_b, 'EFI/UniXNU/Payloads/scratch-data.img': skel.read_bytes()}
    size_mib = int(board_cfg['payload'].get('size_mib', 192))
    if size_mib > 192: fail('PAYLOAD_LIMIT', f'size_mib={size_mib} 超过 192 MiB', '修正 board-macos.toml')
    try: vol = fat32(pay_files, size_mib, label=board_cfg['payload'].get('volume', 'WUJIESP'))
    except ValueError as e: fail('PAYLOAD_OVERFLOW', str(e), '确认载荷未超 192 MiB 上限')

    uefi_fd = (ns.release / 'uefi/SILICIUM_UEFI.fd').read_bytes()
    try: check_uefi_fd(uefi_fd)
    except ValueError as e: fail('UEFI_INVALID', str(e), '更换正式发布包的 uefi/SILICIUM_UEFI.fd')
    if not (tab_dir / 'wuji.dtb').is_file(): fail('PREREQ_TABLET', '缺少 tablet/wuji.dtb', '先运行 3-tablet.py')
    bi = board_cfg.get('bootimg', {}).get('image', {})
    img_b = boot_v0(gzip.compress((ns.release / 'kernel/bootshim.bin').read_bytes() + uefi_fd, mtime=0) +
                    patch_dtb((tab_dir / 'wuji.dtb').read_bytes(), board_cfg.get('bootimg', {}).get('dtb_node', [])), vol,
                    base=bi.get('base', 0), koff=bi.get('kernel_offset', 0x8000), roff=bi.get('ramdisk_offset', 0x1000000),
                    soff=bi.get('second_offset', 0), tags=bi.get('tags_offset', 0x1e00000), page=bi.get('pagesize', 4096))
    dst = out_dir / ('boot-first.img' if ns.first else 'boot.img')
    try: info = verify_boot_image(img_b, ns.work, first=ns.first, expect_files=pay_files)
    except (ValueError, FileNotFoundError, KeyError, OSError) as e:
        fail('SELF_CHECK_FAIL', f'打包后自检未通过: {e}', '未写入目标镜像，检查后重跑')
    atomic_write(dst, img_b, secret=True)
    if not ns.first: m['images'] = {n: v for n, v in m['images'].items() if not n.startswith('dualboot/')}      # menus made from the boot.img that is gone now
    m['images'][dst.name] = sha256(img_b)
    save(ns.work,m)
    print(f'4-pack 完成: {dst.name} ({len(img_b) / MIB:.1f} MiB, 块表 {info["segments"]} 段/{info["blocks"]} 块, 参数 {info["args_bytes"]} B, 载荷 {info["ramdisk_bytes"] / MIB:.0f} MiB)')
    print('下一步',command(ns,'5-boot.py',' --first' if ns.first else ''))

if __name__ == '__main__': cli(main)
