#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""3-tablet.py: rehearse pinfile, pull firmware/dtb/userdata/seed, create & write fixed files, create data disk."""
from __future__ import annotations
import gzip, io, json, re, struct, sys, tarfile, uuid
from fnmatch import fnmatchcase
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import wuji_common as paths
from wuji_common import (cli, BLOCK, DATA_TIERS, GIB, MIB, DEV, adb, args, atomic_write, check_android_root, discard, fail, build_vud,
    release_json, read_firmware, sha256, stream_in, su, record, save, inspect_tablet, command, live_file, check_ranges, names, staging, check_pin, first_boot, reclaim, inode)

from wuji_pack_lib import _derive_audio_amp, build_sensors_registry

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
    warnings, gpu_meta = [], {}
    firmware, optional_missing = read_firmware(release)
    log, amps = fw_dir / 'warnings.txt', [fw_dir / f'audio/aw882xx-{n}.txt' for n in (34, 37)]
    for p in (log, *amps): discard(p)      # of an earlier run, perhaps with another Android
    for rel_name in optional_missing:
        discard(fw_dir / rel_name)         # never package a previous tablet's optional firmware
        msg = f'WARN firmware missing {rel_name}'
        print(msg, file=sys.stderr); warnings.append(msg)
    for rel_name, want, data in firmware:
        dst = fw_dir / rel_name
        got = sha256(data)
        if got != want:
            msg = f'WARN firmware mismatch {rel_name}: got={got} want={want}'
            print(msg, file=sys.stderr); warnings.append(msg)
        atomic_write(dst, data)
        if rel_name.startswith('wuji-gpu/'):
            gpu_meta[Path(rel_name).name] = {'bytes': dst.stat().st_size, 'sha256': sha256(dst)}
    atomic_write(fw_dir / 'wuji-gpu/manifest.json', json.dumps({'files': gpu_meta}, indent=2) + '\n')
    acf = fw_dir / 'audio/aw882xx_acf.bin'
    if acf.is_file():
        try: _derive_audio_amp(acf)
        except Exception as e:
            for p in amps: discard(p)      # never half a pair
            warnings.append(f'WARN 音频功放脚本派生失败（不阻断）: {e}')
            print(warnings[-1], file=sys.stderr)
    if warnings: atomic_write(log, '\n'.join(warnings) + '\n')
    print(f'固件提取完成（告警 {len(warnings)} 项）')


class _RegistryMissing(Exception):
    pass


class _RegistryPath(ValueError):
    pass


def _registry_sums(directory: str, name: str, required: bool):
    cmd = f'cd {directory} && find -L {name} -type f -exec sha256sum {{}} +'
    for _ in range(2):
        r = su(cmd, check=False)
        if not r.returncode and r.stdout.strip(): break
        check_android_root()      # an absent path and a dropped connection are not the same thing
    if r.returncode or not r.stdout.strip():
        if required: raise _RegistryMissing(f'{directory}/{name}')
        print(f'设备上没有 {directory}/{name}，跳过')
        return {}
    sums = {}
    for line in r.stdout.splitlines():
        if line.startswith(b'\\') or len(line) < 67 or not re.fullmatch(rb'[0-9a-f]{64}', line[:64]) or line[64:66] not in (b'  ', b' *'):
            raise ValueError('sha256sum 输出含转义或无法解析的文件名')
        rel = line[66:].decode('utf-8', 'surrogateescape')
        if not rel or rel in sums: raise ValueError('sha256sum 输出有空或重复的文件名')
        sums[rel] = line[:64].decode()
    return sums


def _registry_tar_files(directory: str, name: str, allow_files: bool = False):
    r = su(f'cd {directory} && tar -chf - {name}', binary=True, check=False)
    if r.returncode:
        check_android_root()
        raise OSError(f'tar exit {r.returncode}')
    files = {}
    def checked(rel):
        parts = rel.split('/')
        if (len(parts) < 2 and not (allow_files and len(parts) == 1)) or rel.startswith('/') or '\\' in rel or any(p in ('', '.', '..') for p in parts) or not fnmatchcase(parts[0], name):
            raise _RegistryPath('预期目录之外的路径')
    with tarfile.open(fileobj=io.BytesIO(r.stdout), mode='r:') as tf:
        for member in tf:
            if member.isdir(): continue
            rel = member.name
            checked(rel)
            if rel in files: raise _RegistryPath('重复路径')
            if member.islnk():
                checked(member.linkname)
                if member.linkname not in files: raise _RegistryPath('链接目标不在包内已读普通文件中')
                files[rel] = files[member.linkname]
                continue
            if not member.isfile(): raise _RegistryPath('链接或其他非普通文件')
            src = tf.extractfile(member)
            data = src.read() if src else None
            if data is None or len(data) != member.size: raise ValueError('普通文件读取不完整')
            files[rel] = data
    return files


def _pull_registry_tree(directory: str, name: str, required: bool, allow_files: bool = False):
    for attempt in range(2):
        try:
            sums = _registry_sums(directory, name, required)
            if not sums: return {}
            files = _registry_tar_files(directory, name, allow_files)
            if files.keys() != sums.keys() or any(sha256(files[rel]) != sums[rel] for rel in files):
                raise ValueError('设备端与本机 SHA-256 不一致')
            print(f'{directory}/{name}：{len(files)} 个文件，校验一致')
            return {f'{directory.strip("/")}/{rel}': data for rel, data in files.items()}
        except _RegistryPath as e:
            fail('REGISTRY_PATH', f'{directory}/{name} 含不支持的成员：{e}', '检查安卓来源后重跑 3-tablet.py')
        except (tarfile.TarError, ValueError, EOFError, OSError) as e:
            if attempt:
                check_android_root()
                fail('REGISTRY_VERIFY', f'{directory}/{name} 两次拉取后校验不一致：{e}', '请重跑 3-tablet.py')
    raise AssertionError('unreachable')


def _registry_soc(name: str, required: bool):
    for _ in range(2):
        r = su(f'cat /sys/devices/soc0/{name}', binary=True, check=False)
        if not r.returncode and r.stdout: return r.stdout
        check_android_root()
    if required: raise _RegistryMissing(f'/sys/devices/soc0/{name}')
    print(f'注意：/sys/devices/soc0/{name} 读不到')
    return None


def _pull_registry(fw_dir: Path):
    """Pull with su(binary=True), validate each regular tar member, then share the packer with pull-registry.sh."""
    dst = fw_dir / 'sensors/sensors_registry.bin'
    discard(dst)                 # never package a previous tablet's calibration after a missing or failed pull
    files = {}
    try:
        for directory, name, required in (('/vendor/etc', 'sensors', True), ('/odm/etc', 'sensor*', False),
                                          ('/mnt/vendor/persist/sensors', 'registry', True)):
            pulled = _pull_registry_tree(directory, name, required)
            if files.keys() & pulled.keys(): fail('REGISTRY_PATH', '传感器来源路径重复', '检查安卓挂载后重跑第 3 步')
            files.update(pulled)
        for name in ('soc_id', 'hw_platform', 'platform_subtype', 'platform_subtype_id', 'platform_version', 'revision'):
            data = _registry_soc(name, name == 'soc_id')
            if data is not None: files[f'sys/devices/soc0/{name}'] = data
        pack, _, names = build_sensors_registry(files)
    except _RegistryMissing as e:
        print(f'警告: 缺少传感器注册表源 {e}，自动旋转和自动亮度不可用', file=sys.stderr)
        return
    except ValueError as e:
        if str(e).startswith('错误：缺 '):
            print(f'警告: {e}，自动旋转和自动亮度不可用', file=sys.stderr)
            return
        fail('REGISTRY_PACK', f'传感器注册表打包失败：{e}', '检查来源后重跑 3-tablet.py')
    atomic_write(dst, pack, secret=True)
    if dst.read_bytes() != pack: fail('REGISTRY_VERIFY', '传感器注册表写入后回读不符', '请重跑 3-tablet.py')
    print(f'传感器注册表提取完成（{len(names)} 项，{len(pack)} 字节，已回读核对）')


def _modem_archive(files: dict[str, bytes]) -> bytes:
    for rel in files:
        if not re.fullmatch(r'[A-Za-z0-9_+./@-]+', rel) or any(p in ('', '.', '..') for p in rel.split('/')):
            fail('MODEM_PATH', f'基带固件路径不安全: {rel!r}', '检查安卓来源后重跑第 3 步')
    manifest = ''.join(f'{sha256(data)}  modem/{rel}\n' for rel, data in sorted(files.items())).encode()
    directories = {'modem'}
    for rel in files:
        parts = rel.split('/')
        for i in range(1, len(parts)): directories.add('modem/' + '/'.join(parts[:i]))
    raw = io.BytesIO()
    with gzip.GzipFile(filename='', mode='wb', fileobj=raw, mtime=0) as gz:
        with tarfile.open(fileobj=gz, mode='w', format=tarfile.PAX_FORMAT) as tf:
            def add(name, data, mode):
                info = tarfile.TarInfo(name)
                info.uid = info.gid = info.mtime = 0
                info.uname = info.gname = ''
                info.mode = mode
                if data is None: info.type = tarfile.DIRTYPE
                else: info.size = len(data)
                tf.addfile(info, io.BytesIO(data) if data is not None else None)
            for name in sorted(directories, key=lambda n: (n.count('/'), n)): add(name, None, 0o700)
            add('modem/SHA256SUMS', manifest, 0o600)
            for rel, data in sorted(files.items()): add('modem/' + rel, data, 0o600)
    return raw.getvalue()


def _pull_modem(tablet_dir: Path):
    dst = tablet_dir / 'modem-firmware.tgz'
    discard(dst)                 # an incomplete pull must not leave another tablet's package behind
    files = {}
    try:
        for name in ('modem.*', 'modem_dtb.*', 'ipa_fws.*', 'modem_pr', 'modem_oem'):
            pulled = _pull_registry_tree('/vendor/firmware_mnt/image', name, True, allow_files=name not in ('modem_pr', 'modem_oem'))
            for key, data in pulled.items():
                rel = key.removeprefix('vendor/firmware_mnt/image/')
                if (name not in ('modem_pr', 'modem_oem') and '/' in rel) or rel in files:
                    fail('MODEM_PATH', f'基带固件路径重复或超出预期: {rel}', '检查安卓来源后重跑第 3 步')
                files[rel] = data
    except _RegistryMissing as e:
        print(f'警告: 缺少基带固件或配置 {e}，移动网络不可用，仍可继续安装', file=sys.stderr)
        return
    try: pack = _modem_archive(files)
    except (OSError, ValueError, tarfile.TarError) as e:
        fail('MODEM_PACK', f'基带固件打包失败：{e}', '检查来源后重跑第 3 步')
    atomic_write(dst, pack, secret=True)
    if dst.read_bytes() != pack: fail('MODEM_VERIFY', '基带固件包写入后回读不符', '请重跑第 3 步')
    print(f'基带固件提取完成（{len(files)} 个文件，包 {len(pack)} 字节，已回读核对）')
    print(f'包位置：{dst}（权限仅本人）')
    print('进 macOS 后，把该包和发布包 install/modem-install.sh 放到同一目录，在该目录运行：')
    print('sudo /bin/bash modem-install.sh install modem-firmware.tgz')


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
    _pull_registry(tab/'fw')
    _pull_modem(tab)
    _pull_dtb(tab,rel.get('wuji_dtb_sha256',DEFAULT_DTB_SHA),rom[1])
    m['rom'] = rom
    if not m['ready']: su(f'mkdir -p {paths.DIR} && [ ! -L {paths.DIR} ] && chmod 700 {paths.DIR}')
    allocate(ns,m,sizes,fb['layout'])
    if m['ready']:
        print('磁盘已完成，未写盘。重打镜像', command(ns,'4-pack.py'), '还没进过 macOS 的加上 --first，进过的不要加')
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
