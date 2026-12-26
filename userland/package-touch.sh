#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# package.sh BUILD IN OUT
#   BUILD  the directory made by build.sh, or t241-build.tgz unpacked
#   IN     the addon directory to build on (gpuaddon.bin, owner-trust.bundle), only read
#   OUT    a new directory for the next one; it is OUT.unchecked until everything has been checked
# WujiTouch.app and wuji-curtain are replaced, their launchd jobs are in IN already. New: opd-colorspace with the job that runs it once after a start.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$here/../..
scripts=${SCRIPTS:-$root/build/src/UniXNU/scripts}
build=${1:?"build directory?"} in=${2:?"addon to build on?"} out=${3:?"new directory?"}
for d in "$out" "$out.unchecked"; do [ ! -e "$d" ] || { echo "$d is already there" >&2; exit 1; }; done
final=$out out=$out.unchecked
hashes=$(awk '{ print $1 }' "$build/cdhashes.txt")
# Before anything is written: every signature fits its files, and cdhashes.txt names these three, and the engine's two if there is one.
python3 -IB - "$here/host" "$build" <<'P'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import signed
signed.PRODUCTS = {'opd-colorspace': 'opd-colorspace', 'wuji-curtain': 'wuji-curtain', 'WujiTouch.app': 'WujiTouch.app/Contents/MacOS/WujiTouch'}
for engine in ('engine/', 'WujiTouch.app/Contents/Resources/engine/'):   # since T478: what the keyboard loads has to be trusted as it is itself (engine/ lives on data volume, not in gpuaddon.bin)
    if Path(sys.argv[2], engine).is_dir():
        signed.PRODUCTS.update({'librime': engine + 'librime.1.dylib', 'librime-lua': engine + 'rime-plugins/librime-lua.dylib'})
        break
signed.main(Path(sys.argv[2]))
P

mkdir -p "$out/files/Applications" "$out/files/Library/LaunchDaemons" "$out/files/bin"
cp -R "$build/WujiTouch.app" "$out/files/Applications/"
cp "$here/colorspace/org.unixnu.opd-colorspace.plist" "$out/files/Library/LaunchDaemons/"
cp "$build/opd-colorspace" "$build/wuji-curtain" "$here/colorspace/opd-colorspace-boot.sh" "$out/files/bin/"
# The execute bit decides between 0755 and 0644 on the tablet.
find "$out/files" -type f -exec chmod 644 {} +
chmod 755 "$out/files/Applications/WujiTouch.app/Contents/MacOS/WujiTouch" "$out/files/bin/"*

python3 -IB "$scripts/addon-add-dir.py" "$in/gpuaddon.bin" "$out/gpuaddon.bin" \
    Applications "$out/files/Applications" Library "$out/files/Library" bin "$out/files/bin"
# shellcheck disable=SC2086
python3 -IB "$scripts/trust-append-module.py" "$in/owner-trust.bundle" "$out/owner-trust.bundle" $hashes

python3 -IB - "$scripts" "$in" "$out" $hashes <<'P'
import hashlib, importlib.util, struct, sys
from pathlib import Path
scripts, old, new, *hashes = sys.argv[1:]
spec = importlib.util.spec_from_file_location('addon', scripts + '/addon-add-dir.py')
addon = importlib.util.module_from_spec(spec); spec.loader.exec_module(addon)
read = lambda d: {n: (m, b) for n, m, b in addon.read(d + '/gpuaddon.bin')}
a, b = read(old), read(new)
files = {p.relative_to(new + '/files').as_posix(): p for p in Path(new, 'files').rglob('*') if p.is_file()}
for n, (m, body) in b.items():
    if a.get(n) != (m, body):
        print('%-7s %o %9d %s %s' % ('new' if n not in a else 'changed', m, len(body), hashlib.sha256(body).hexdigest()[:12], n))
assert not [n for n in a if n not in b], 'files went missing'
assert {n for n in b if a.get(n) != b[n]} <= set(files), 'something else changed'
assert all(b[n][1] == p.read_bytes() and b[n][0] == (0o755 if p.stat().st_mode & 0o111 else 0o644) for n, p in files.items()), 'not what was put in'
def modules(d):   # the layout of trust-append-module.py: how many, where each starts, then the modules
    b = Path(d, 'owner-trust.bundle').read_bytes()
    n, = struct.unpack_from('<I', b)
    starts = [*struct.unpack_from('<%dI' % n, b, 4), len(b)]
    assert starts[0] == 4 + 4 * n and all(x < y for x, y in zip(starts, starts[1:])), d + ': not a trust bundle'
    return [b[x:y] for x, y in zip(starts, starts[1:])]
was, trust = modules(old), modules(new)
assert trust[:-1] == was, 'what was trusted before is not all there, unchanged'
version, _, n = struct.unpack_from('<I16sI', trust[-1])
assert version == 2 and n == len(hashes) and trust[-1][24:] == b''.join(bytes.fromhex(h) + bytes([2, 0, 0, 0]) for h in sorted(hashes)), 'not exactly cdhashes.txt is new in the trust bundle'
print('PASS: %d -> %d files, %d modules trusted as before and %d new hashes' % (len(a), len(b), len(was), n))
P
mv "$out" "$final"
