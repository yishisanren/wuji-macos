#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""3-tablet.py: rehearse pinfile, pull firmware/dtb/userdata/seed, create & write fixed files, create data disk."""
from __future__ import annotations
import json, re, struct, sys, uuid
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import wuji_common as paths
from wuji_common import (cli, BLOCK, DATA_TIERS, GIB, MIB, DEV, adb, args, atomic_write, fail, build_vud,
    release_json, sha256, stream_in, su, record, save, inspect_tablet, command, live_file, check_ranges, names, staging, check_pin, first_boot, reclaim, inode)

from wuji_pack_lib import _derive_audio_amp

DEFAULT_DTB_SHA = '423f9242873359bb858fbfb754e3305b49ad9d9e8b40924d56ecfa97bfb57f34'


def _rawhash(remote: str, size: int) -> str:
    m = re.search(r'[0-9a-f]{64}', su(f'{paths.PIN} rawhash {remote} {DEV} {size}', timeout=900))
    if not m: fail('WRITE_VERIFY', f'读取 {remote} rawhash 失败', '检查平板连接后重跑 3-tablet.py')
    return m.group(0)


def _rehearse(ns,m):
    path = f"{paths.DIR}/rehearsal-{m['id']}.img"
    def sample():
        text = su("sync && echo 3 > /proc/sys/vm/drop_caches && find /data/app -name '*.apk' -size +4M | sort | head -40 | xargs -r sha256sum")
        if not text.strip() or not all(re.match(r'^[0-9a-f]{64}\s+/', l) for l in text.splitlines()):
            fail('REHEARSE_FAIL','没有完整的 APK 校验结果','检查安卓文件读取权限')
        return text
    if m.get('trial') and Path(path).name in su(f'ls -1 {paths.DIR}').splitlines():
        reclaim(ns,m,path,inode(path))
    before = sample()
    if Path(path).name in su(f'ls -1 {paths.DIR}').splitlines(): fail('FILE_EXISTS','演练文件已存在','核对安装记录')
    m['trial'] = True
    save(ns.work,m)
    require_space(paths.REHEARSAL)
    su(f'{paths.PIN} create {path} 64')
    ino = inode(path)
    try:
        rehearsal = live_file(path)
        if rehearsal['size'] != paths.REHEARSAL: fail('REHEARSE_FAIL','演练文件容量不符','停止操作')
        check_ranges(m, rehearsal)
        for op, expected in [('rawtest','wrote 16384 blocks; read back from disk: 16384 carry the pattern, 0 do not'),
                             ('rawcheck','on disk: 16384 blocks carry the test pattern, 0 do not')]:
            r = su(f'{paths.PIN} {op} {path} {DEV}' + (' all --yes' if op=='rawtest' else ''), timeout=300, check=False)
            if r.returncode or r.stdout.splitlines()[-1:] != [expected.encode()]:
                fail('REHEARSE_FAIL',f'{op} 未验证全部 16384 块','停止安装，检查平板存储')
        su(f'{paths.PIN} fsread {path}')
        if before != sample(): fail('REHEARSE_FAIL','演练前后 APK 校验不一致','停止安装')
        if su("dmesg | grep -iE 'f2fs.*(err|warn|inconsist|corrupt)' | tail -5").strip():
            fail('REHEARSE_FAIL','演练后发现 F2FS 异常','停止安装')
    finally:
        reclaim(ns,m,path,ino)
        m.pop('trial')
        save(ns.work,m)
    print('64 MiB pinfile 演练通过')


def _pull_firmware(release: Path, fw_dir: Path):
    tsv = release / 'config' / 'firmware.tsv'
    if not tsv.is_file(): fail('RELEASE_INVALID', f'发布包缺少 {tsv}', '确认 --release 指向完整发布包')
    warnings, gpu_meta = [], {}
    for ln in tsv.read_text(encoding='utf-8').splitlines():
        s = ln.strip()
        if not s or s.startswith('#'): continue
        tpath, rel_name, want = s.split('\t')
        dst = fw_dir / rel_name
        r = su(f'cat {tpath}', binary=True, check=False)
        if r.returncode != 0 or not r.stdout: fail('FW_MISSING', f'平板缺少固件: {tpath}', '确认当前为 TB324ZC 兼容 ROM')
        got = sha256(r.stdout)
        if got != want:
            if rel_name.startswith('wuji-gpu/'):
                fail('FW_GPU_MISMATCH', f'图形固件哈希不符: {rel_name} (got {got[:16]}, want {want[:16]})', '图形固件与内核不匹配，禁止继续')
            msg = f'WARN firmware mismatch {rel_name}: got={got} want={want}'
            print(msg, file=sys.stderr); warnings.append(msg)
        atomic_write(dst, r.stdout)
        if rel_name.startswith('wuji-gpu/'):
            gpu_meta[Path(rel_name).name] = {'bytes': dst.stat().st_size, 'sha256': sha256(dst)}
    atomic_write(fw_dir / 'wuji-gpu/manifest.json', json.dumps({'files': gpu_meta}, indent=2) + '\n')
    if warnings: atomic_write(fw_dir / 'warnings.txt', '\n'.join(warnings) + '\n')
    acf = fw_dir / 'audio/aw882xx_acf.bin'
    if acf.is_file():
        try: _derive_audio_amp(acf)
        except Exception as e: print(f'WARN 音频功放脚本派生失败（不阻断）: {e}', file=sys.stderr)
    print(f'固件提取完成（告警 {len(warnings)} 项）')


def _pull_dtb(tablet_dir: Path, want_sha: str, slot: str):
    dst = tablet_dir / 'wuji.dtb'
    part = f'/dev/block/by-name/vendor_boot{slot}'
    hdr = su(f'dd if={part} bs=4096 count=1 2>/dev/null', binary=True)
    if len(hdr) < 2128 or hdr[:8] != b'VNDRBOOT': fail('DTB_FAIL', f'{part} 非 vendor_boot v4', '检查槽位与 root 权限')
    ram_sz, dtb_sz = struct.unpack_from('<I', hdr, 24)[0], struct.unpack_from('<I', hdr, 2100)[0]
    skip, cnt = (4096 + ram_sz + 4095) // 4096, (dtb_sz + 4095) // 4096
    blob = su(f'dd if={part} bs=4096 skip={skip} count={cnt} 2>/dev/null', binary=True, timeout=300)[:dtb_sz]
    at, fallback = 0, None
    while at + 8 <= len(blob):
        pos = blob.find(b'\xd0\x0d\xfe\xed', at)
        if pos < 0 or pos + 8 > len(blob): break
        sz = struct.unpack_from('>I', blob, pos + 4)[0]
        if sz < 40 or pos + sz > len(blob): at = pos + 4; continue
        cand = blob[pos:pos + sz]
        if sha256(cand) == want_sha: atomic_write(dst, cand); print('已提取 wuji.dtb（精确匹配）'); return
        if fallback is None and (b'wuji' in cand or b'qcom,canoe' in cand): fallback = cand
        at = pos + sz
    if fallback:
        atomic_write(dst, fallback); print('警告: wuji.dtb 与参考哈希不同，已按标识提取', file=sys.stderr); return
    fail('DTB_NOT_FOUND', f'在 {part} 中未找到 wuji 设备树', '确认机型为 TB324ZC')


def require_space(needed):
    if paths.tablet_free() < needed + paths.ANDROID_RESERVE:
        fail('TABLET_SPACE','空间不足以补齐缺失文件并保留 8 GiB','检查安卓剩余空间和回收目录')


def allocate(ns, m, sizes, layout):
    files, done = m['files'], m['verified']
    renaming = 'macos-data0' in done
    present = set(su(f'ls -1 {paths.DIR}').splitlines())
    for name, size in sizes.items():
        path = staging(m, name)
        known = files.get(name)
        target = f'{paths.DIR}/{name}.img'
        new, final = Path(path).name in present, Path(target).name in present
        if (final and (not known or new)) or name+'.img.new' in present:
            fail('DATA_EXISTS' if name.startswith('macos-data') else 'FILE_EXISTS','发现未登记或重复的同名文件','保留原件，核对安装目录')
        if final or new:
            actual = target if final else path
            if known:
                # A completed rename can precede the local commit by one command.
                if known['file'] != actual and not (final and renaming):
                    fail('EXTENT_DRIFT','文件名与安装进度不符','停止操作')
                files[name] = live_file(actual,dict(known,file=actual))
            elif m.get('pending') == name:
                ino = inode(path)
                info = live_file(path,pinned=False)
                try: valid = layout(su,path)
                except OSError: fail('PINFILE_FAIL','临时文件读取失败，已保留','检查设备后重试')
                if valid and info['size']==size: files[name] = live_file(path,info)
                else: reclaim(ns,m,path,ino)
                m.pop('pending')
            else: fail('FILE_EXISTS','临时文件未登记','停止操作')
        elif known:
            if m['ready']: fail('EXTENT_DRIFT','已安装的文件丢失','不要重建，先排查数据盘')
            del files[name]
            done.pop(name,None)
        if name in files and files[name]['size'] != size: fail('EXTENT_DRIFT','文件容量与安装记录不符','停止操作')
    missing = [name for name in sizes if name not in files]
    if missing:
        require_space(sum(sizes[n] for n in missing) + paths.REHEARSAL)
    for name in missing:
        # The first pending entry binds this work directory before creating the file.
        m['pending'] = name
        save(ns.work,m)
        path = staging(m, name)
        su(f'{paths.PIN} create {path} {sizes[name]//MIB}',timeout=3600)
        files[name] = live_file(path)
        if files[name]['size'] != sizes[name]: fail('PINFILE_FAIL','文件实际容量不符','停止操作')
        m.pop('pending')
        save(ns.work,m)
    check_ranges(m)
    save(ns.work,m)

def main():
    ns = args('准备平板、安装系统和数据盘',lambda p:p.add_argument('--data-gib',type=int,choices=sorted(DATA_TIERS)))
    rel, work = release_json(), ns.work
    ipsw, tab, ext = work/'ipsw', work/'tablet', work/'tablet/extents'
    root, mf, vr = ipsw/'macos-root.img', ipsw/'macos-root.manifest.bin', tab/'vroot.img'
    m = record(work,optional=True)
    fresh = not m
    seed, ud, rom, tier = inspect_tablet(ns,rel,m)
    if (tab/'seed').exists() and (tab/'seed').read_bytes().strip() != seed.encode():
        fail('SEED_CHANGED','原工作目录属于另一台平板','请新建工作目录')
    for p in (root,mf,ipsw/'OS.vroot',ipsw/'SystemOS.vroot',ipsw/'App.vroot'):
        if not p.is_file(): fail('PREREQ_FETCH','缺少系统盘文件','先运行第 2 步')
    with root.open('rb') as fh:
        if sha256(root)!=rel['ipsw']['root_img_sha256'] or fh.read(BLOCK)!=mf.read_bytes():
            fail('HASH_MISMATCH','系统盘或首块校验不符','重跑第 2 步')
    fixed = paths.system_sizes(root)
    if fresh:
        tier = paths.choose_data_gib(paths.tablet_free(), sum(fixed), tier)
        m = dict(chip=sha256(seed.encode()), id=uuid.uuid4().hex, userdata=ud, data_gib=tier,
                 rom=rom, verified={}, files={}, images={}, ready=False)
    sizes = dict(zip(names(m), [*fixed, *(n * GIB for n in DATA_TIERS[tier])], strict=True))
    if m['ready']:
        record(work,complete=True)
        if m['verified']['macos-root']!=rel['ipsw']['root_img_sha256']: fail('HASH_MISMATCH','已安装的系统盘与当前版本不同','使用原发布包')
    if paths.DIR != paths.DEFAULT_DIR:
        check_ranges(m)
        if fresh:
            su(f'[ ! -e {paths.DIR} ] && [ ! -L {paths.DIR} ]')
    if fresh: require_space(sum(sizes.values()) + paths.REHEARSAL)
    fb = first_boot(ns.release)
    check_pin(ns.release,install=True)
    if m['rom'] != rom:
        m['images'] = {}
        save(work,m)
    _pull_firmware(ns.release,tab/'fw')
    _pull_dtb(tab,rel.get('wuji_dtb_sha256',DEFAULT_DTB_SHA),rom[1])
    m['rom'] = rom
    if not m['ready']: su(f'mkdir -p {paths.DIR} && [ ! -L {paths.DIR} ] && chmod 700 {paths.DIR}')
    allocate(ns,m,sizes,fb['layout'])
    if m['ready']:
        print('磁盘已完成，未写盘。重打镜像', command(ns,'4-pack.py'), '首次启动前请加 --first')
        return
    atomic_write(tab/'seed',seed+'\n',secret=True)
    atomic_write(tab/'userdata.json',json.dumps(ud))
    atomic_write(ext/'macos-root.manifest.bin',mf.read_bytes())
    for n,f in m['files'].items(): atomic_write(ext/f'{n}.json',json.dumps(f))
    build_vud(ns,m,tab)
    _rehearse(ns,m)
    files, done = m['files'],m['verified']
    for name, local in (('macos-vroot',vr),('macos-root',root)):
        path = files[name]['file']
        want = sha256(vr) if local==vr else rel['ipsw']['root_img_sha256']
        if name in done:
            if done[name]!=want or _rawhash(path,local.stat().st_size)!=want:
                fail('WRITE_VERIFY','已校验的系统文件发生变化','停止操作，检查设备')
            continue
        if path != staging(m,name): fail('FILE_EXISTS','不能覆盖正式文件','停止操作')
        live_file(path,files[name])
        h, n, _ = stream_in(local, f'{paths.PIN} rawwrite {path} {DEV} all --yes', timeout=3600)
        if h!=want or _rawhash(path,n)!=want: fail('WRITE_VERIFY',f'{name} 读回不符','重跑第 3 步')
        done[name] = want
        save(work,m)
    if 'macos-data0' not in done:
        try: done['macos-data0'] = fb['create_disk'](ns.release/'skeleton'/f'macos-skeleton-{tier-1}.dbr',ext,tier,adb)
        except (OSError,ValueError): fail('DATA_DISK_FAIL','初始化数据盘失败','检查连接后重跑第 3 步')
        save(work,m)
    else:
        length = BLOCK*(1+((tier-1)*(GIB//BLOCK)+8*BLOCK-1)//(8*BLOCK))
        h = su(f"{paths.PIN} rawreadat {files['macos-data0']['file']} {DEV} {GIB-length} {length}",binary=True)
        if sha256(h)!=done['macos-data0']: fail('WRITE_VERIFY','数据头与上次校验不一致','保留文件，停止操作')
    for name in reversed(names(m)):
        path, target = files[name]['file'], f'{paths.DIR}/{name}.img'
        if path!=target:
            su(f'sync && [ ! -e {target} ] && [ ! -L {target} ] && mv -n {path} {target} && [ ! -e {path} ] && sync')
        files[name] = live_file(target,dict(files[name],file=target))
        atomic_write(ext/f'{name}.json',json.dumps(files[name]))
        save(work,m)
    m['ready'] = True
    save(work,m)
    print(f'已安装 {tier} GiB 数据盘。下一步',command(ns,'4-pack.py',f' --first --data-gib {tier}'))

if __name__ == '__main__': cli(main)
