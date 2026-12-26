#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# package.sh BUILD IN OUT
#   BUILD  the directory made by build.sh, or t124-build.tgz unpacked
#   IN     the addon directory to build on (gpuaddon.bin, owner-trust.bundle), only read
#   OUT    a new directory for the next one
# The kernel copies the addon to the data volume before launchd starts, everything owned by root.
# Installing it changes nothing about how one logs in: that takes the switch in the settings.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
scripts=${SCRIPTS:-$here/../../build/src/UniXNU/scripts}
build=${1:?"build directory?"} in=${2:?"addon to build on?"} out=${3:?"new directory?"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
# The scripts and launchd jobs come from here, so that the package cannot hold older ones than were tested.
opd=$here/OPDUnlock
hashes=$(awk '{ print $1 }' "$build/cdhashes.txt")
# What the tablet will hold against us, before anything is written: every signature fits its files, and cdhashes.txt names these three.
python3 -IB "$here/host/signed.py" "$build"

mkdir -p "$out/files/Applications" "$out/files/bin" "$out/files/Library/LaunchDaemons" "$out/files/Library/Security/SecurityAgentPlugins"
cp -R "$build/WujiTouch.app" "$out/files/Applications/"
cp -R "$build/OPDUnlockPlugin.bundle" "$out/files/Library/Security/SecurityAgentPlugins/"
cp "$opd"/org.unixnu.opd-unlockd.plist "$opd"/org.unixnu.opd-unlock-guard.plist "$out/files/Library/LaunchDaemons/"
cp "$build/opd-unlockd" "$opd/opd-unlock-guard.sh" "$opd/restore_authdb.sh" "$out/files/bin/"
# The execute bit decides between 0755 and 0644 on the tablet.
find "$out/files" -type f -exec chmod 644 {} +
chmod 755 "$out/files/bin/"* "$out/files/Applications/WujiTouch.app/Contents/MacOS/WujiTouch" \
    "$out/files/Library/Security/SecurityAgentPlugins/OPDUnlockPlugin.bundle/Contents/MacOS/OPDUnlockPlugin"

python3 -IB "$scripts/addon-add-dir.py" "$in/gpuaddon.bin" "$out/gpuaddon.bin" \
    Applications "$out/files/Applications" Library "$out/files/Library" bin "$out/files/bin"
# shellcheck disable=SC2086
python3 -IB "$scripts/trust-append-module.py" "$in/owner-trust.bundle" "$out/owner-trust.bundle" $hashes

python3 -IB - "$scripts" "$in" "$out" $hashes <<'P'
import hashlib, importlib.util, sys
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
trust = Path(new, 'owner-trust.bundle').read_bytes()
assert all(bytes.fromhex(h) in trust for h in hashes), 'a hash is not in the trust bundle'
print('PASS: %d -> %d files, %d -> %d bytes, %d hashes trusted' % (len(a), len(b), Path(old, 'gpuaddon.bin').stat().st_size, Path(new, 'gpuaddon.bin').stat().st_size, len(hashes)))
P
