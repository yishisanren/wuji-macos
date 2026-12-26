#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""2-fetch.py: resumable IPSW fetch, ipsw AEA/KernelCache decrypt, SHNGROOT v1 root image + .vroot + trustcaches."""
from __future__ import annotations
import struct, subprocess, sys, tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from wuji_common import cli, DATA_TIERS, args, atomic_write, command, discard, fail, release_json, replace_file, sha256, tool
from wuji_pack_lib import (build_root_image, check_trustcache, decrypt_aea, extract_member,
                           open_ipsw, parse_policies, verify_dmg_vroot)

def main():
    def extra(p):
        p.add_argument('--ipsw', help='本地 IPSW 路径或 URL（默认读 release.json）')
        p.add_argument('--data-gib',type=int,choices=sorted(DATA_TIERS),help='传给第 3 步的数据盘大小')
    ns = args('从苹果 IPSW 下载、解密并拼装系统盘与信任表',extra)
    rel = release_json()
    ipsw_cfg = rel.get('ipsw') or {}
    out_dir = ns.work / 'ipsw'
    out_dir.mkdir(parents=True, exist_ok=True)
    wins, total = parse_policies(ns.release / 'kernel' / 'root-policies.bin')
    members_cfg = ipsw_cfg.get('members') or {}
    pins = ipsw_cfg.get('sha256') or {}
    want_kc = rel.get('kernelcache_sha256') or ipsw_cfg.get('kernelcache_sha256')
    tc_comps = rel.get('trust_components') or ['StaticTrustCache', 'Cryptex1,SystemTrustCache', 'Cryptex1,AppTrustCache']
    tc_pins = rel.get('trustcache_sha256') or ipsw_cfg.get('trustcache_sha256') or {}

    handle = None
    def get_ipsw():
        nonlocal handle
        if handle is None:
            spec = ns.ipsw or ipsw_cfg.get('url')
            if not spec:
                fail('RELEASE_INVALID', 'release.json 缺少 ipsw.url 且未传 --ipsw', '补充 --ipsw <URL或路径>')
            handle = open_ipsw(spec, ipsw_cfg)
        return handle

    def member_path(key: str, comp: str) -> str:
        if key in members_cfg: return members_cfg[key]
        if comp in members_cfg: return members_cfg[comp]
        _, _, iman, _ = get_ipsw()
        if iman and comp in iman: return iman[comp]['Info']['Path']
        fail('IPSW_MISMATCH', f'在 IPSW 与 release.json 中都找不到成员: {key} ({comp})', '检查 release.json 或 IPSW 文件')

    try:
        for w in wins:
            dmg_dst, vout = out_dir / f"{w['name']}.dmg", out_dir / f"{w['name']}.vroot"
            if dmg_dst.is_file() and vout.is_file() and dmg_dst.stat().st_size == w['size'] and sha256(dmg_dst) == w['img_sha'].hex() and sha256(vout) == w['tbl_sha'].hex():
                print(f"跳过 {w['name']}.dmg / {w['name']}.vroot（哈希匹配）")
                continue
            stream, zf, _, remote = get_ipsw()
            mpath = member_path(w['name'], w['comp'])
            raw_m = extract_member(zf, stream, ns.ipsw or ipsw_cfg['url'], remote, mpath, out_dir, pins.get(Path(mpath).name))
            dmg = decrypt_aea(tool('ipsw'), raw_m) if raw_m.suffix == '.aea' else raw_m
            if dmg != dmg_dst: replace_file(dmg, dmg_dst)
            verify_dmg_vroot(dmg_dst, vout, w)
            print(f"完成 {w['name']}.dmg 与 {w['name']}.vroot")

        build_root_image(out_dir, wins, total, ipsw_cfg.get('root_img_sha256'))

        kc_dst = out_dir / 'kernelcache.macho'
        if kc_dst.is_file() and kc_dst.read_bytes()[:4] == b'\xcf\xfa\xed\xfe' and (not want_kc or sha256(kc_dst) == want_kc):
            print('跳过 kernelcache.macho（哈希匹配）')
        else:
            stream, zf, _, remote = get_ipsw()
            mpath = member_path('KernelCache', 'KernelCache')
            kc_im4p = extract_member(zf, stream, ns.ipsw or ipsw_cfg['url'], remote, mpath, out_dir, pins.get(Path(mpath).name))
            td = Path(tempfile.mkdtemp(prefix='.kc-', dir=out_dir))
            try:
                r = subprocess.run([tool('ipsw'), 'kernel', 'dec', str(kc_im4p), '-o', str(td)], capture_output=True, encoding="utf-8", errors="replace", timeout=300)
                files = [p for p in td.rglob('*') if p.is_file()]
                if r.returncode or len(files) != 1:
                    fail('AEA_DECRYPT', f'ipsw kernel dec 失败 (exit {r.returncode})', '检查 ipsw 版本后重跑')
                fat = files[0].read_bytes()
            finally:
                discard(td); discard(kc_im4p)
            if fat[:4] == b'\xca\xfe\xba\xbe':
                a64 = [s for s in (struct.unpack('>5I', fat[8 + 20 * i:28 + 20 * i]) for i in range(struct.unpack('>I', fat[4:8])[0])) if s[0] == 0x0100000c]
                if len(a64) != 1:
                    fail('CORRUPT', 'KernelCache 无唯一 arm64 分片', '检查 IPSW 文件')
                fat = fat[a64[0][2]:a64[0][2] + a64[0][3]]
            if fat[:4] != b'\xcf\xfa\xed\xfe':
                fail('CORRUPT', '解压后 KernelCache 非 64 位 Mach-O', '检查 IPSW 文件')
            if want_kc and sha256(fat) != want_kc:
                fail('HASH_MISMATCH', f'kernelcache.macho 哈希不符 (got {sha256(fat)})', '检查 IPSW 或 release.json')
            atomic_write(kc_dst, fat)
            print('完成 kernelcache.macho')

        for comp in tc_comps:
            dst, want = out_dir / f'{comp}.trustcache', tc_pins.get(comp)
            if dst.is_file() and (not want or sha256(dst) == want):
                check_trustcache(dst.read_bytes())
                print(f'跳过 {dst.name}（哈希匹配）')
                continue
            stream, zf, _, remote = get_ipsw()
            mpath = member_path(comp, comp)
            tp = extract_member(zf, stream, ns.ipsw or ipsw_cfg['url'], remote, mpath, out_dir, pins.get(Path(mpath).name))
            raw = check_trustcache(tp.read_bytes())
            discard(tp)
            if want and sha256(raw) != want:
                fail('HASH_MISMATCH', f'{dst.name} 哈希不符', '检查 IPSW 或 release.json')
            atomic_write(dst, raw)
            print(f'完成 {dst.name}')
    except subprocess.TimeoutExpired: fail('FETCH_TIMEOUT','外部解密工具超时','检查网络与磁盘后重试')
    finally:
        if handle is not None:
            handle[1].close(); handle[0].close()
    print('2-fetch 完成。下一步', command(ns,'3-tablet.py',f' --data-gib {ns.data_gib}' if ns.data_gib else ''))


if __name__ == '__main__': cli(main)
