#!/usr/bin/env python3
"""package_test.py DIR IN BUILD: runs package.sh with a trust-append-module.py that loses or adds something, in DIR, a new directory.
The addon to build on has the trust bundle of IN, WujiTouch.app and a few small files.
BUILD has WujiTouch.app only; two other programs that were signed the same way stand in for opd-colorspace and wuji-curtain."""
import importlib.util, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

here = Path(__file__).resolve().parent.parent
work, addon, build = (Path(a).resolve() for a in sys.argv[1:])
real = here.parent.parent / 'build/src/UniXNU/scripts'
HEAD = 'import struct, sys\nfrom pathlib import Path\nold, new, *hashes = sys.argv[1:]\nhashes = [bytes.fromhex(h) for h in hashes]\nb = Path(old).read_bytes()\n' \
       'n, = struct.unpack_from("<I", b)\nat = [*struct.unpack_from("<%dI" % n, b, 4), len(b)]\nm = [b[x:y] for x, y in zip(at, at[1:])]\n' \
       'add = lambda *h: struct.pack("<I16sI", 2, bytes(16), len(h)) + b"".join(x + bytes([2, 0, 0, 0]) for x in h)\n'
TAIL = '\nat = [4 + 4 * len(m)]\nfor x in m: at.append(at[-1] + len(x))\nPath(new).write_bytes(struct.pack("<%dI" % (len(m) + 1), len(m), *at[:-1]) + b"".join(m))\n'
CASES = {   # what the bundle becomes, and whether that may pass
    'as it should be': (HEAD + 'm.append(add(*hashes))' + TAIL, True),
    'empty': (HEAD + 'Path(new).write_bytes(b"")', False),
    'only the 20 bytes of the hash': (HEAD + 'Path(new).write_bytes(hashes[0])', False),
    'only the new module': (HEAD + 'm = [add(*hashes)]' + TAIL, False),
    'an old module is gone': (HEAD + 'm.pop(3); m.append(add(*hashes))' + TAIL, False),
    'one bit of an old module': (HEAD + 'm[5] = m[5][:-9] + bytes([m[5][-9] ^ 1]) + m[5][-8:]; m.append(add(*hashes))' + TAIL, False),
    'one hash too many': (HEAD + 'm.append(add(*hashes, bytes(20)))' + TAIL, False),
    'the hash is not there': (HEAD + 'm.append(add(bytes(20)))' + TAIL, False),
    'only one of the hashes': (HEAD + 'm.append(add(hashes[0]))' + TAIL, False),
    'nothing is new': (HEAD + TAIL, False),
}


def run(case):
    number, (name, (program, good)) = case
    d = work / str(number)
    (d / 'scripts').mkdir(parents=True)
    shutil.copy(real / 'addon-add-dir.py', d / 'scripts')
    (d / 'scripts/trust-append-module.py').write_text(program)
    p = subprocess.run([here / 'package.sh', build, addon, d / 'out'], env={'SCRIPTS': str(d / 'scripts'), 'PATH': '/usr/bin:/bin'}, capture_output=True, text=True)
    ok = (p.returncode == 0) == good == (d / 'out').exists()
    return ok, '%s %s: %s' % ('ok  ' if ok else 'FAIL', name, ((p.stdout if p.returncode == 0 else p.stderr).strip().splitlines() or ['said nothing'])[-1])


work.mkdir()
build = Path(shutil.copytree(build, work / 'build'))
with open(build / 'cdhashes.txt', 'a') as f:
    for place, name, new in ('t118g/built2', 'wuji-cell-mark', 'opd-colorspace'), ('t238/rotated/built', 'wuji-curtain', 'wuji-curtain'):
        shutil.copy(here.parent / place / name, build / new)
        f.write(next(line for line in (here.parent / place / 'cdhashes.txt').read_text().splitlines() if line.endswith(' ' + name)).split()[0] + ' ' + new + '\n')
spec = importlib.util.spec_from_file_location('addon', real / 'addon-add-dir.py')
tool = importlib.util.module_from_spec(spec); spec.loader.exec_module(tool)
few = [f for f in tool.read(addon / 'gpuaddon.bin') if 'WujiTouch.app' in f[0] or len(f[2]) < 2000]
addon = work / 'in'
addon.mkdir()
tool.write(addon / 'gpuaddon.bin', few)
shutil.copy(Path(sys.argv[2]) / 'owner-trust.bundle', addon)
with ThreadPoolExecutor(4) as pool: results = list(pool.map(run, enumerate(CASES.items())))
print(*(line for _, line in results), sep='\n')
bad = sum(not ok for ok, _ in results)
print('%s: %d cases, %d failures' % ('FAIL' if bad else 'PASS', len(results), bad))
sys.exit(bad != 0)
