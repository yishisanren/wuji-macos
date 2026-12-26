#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On an Apple silicon Mac with Xcode (macOS 26 SDK or later): ./build.sh OUT, a new directory. Runs the tests first. Signed ad hoc.
# OUT/cdhashes.txt has the hash for the trust bundle.
set -euo pipefail
cd "$(dirname "$0")"
out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
./test.sh
mkdir -p "$out"
out=$(cd "$out" && pwd) p=$out/wuji-alsd

echo "==> wuji-alsd"
clang -arch arm64 -mmacosx-version-min=26.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -O2 -Wall -Wextra -Werror \
    wuji-alsd.m -framework Foundation -framework IOKit -Wl,-U,_IOHIDEventCreateAmbientLightSensorEvent -o "$p"
plutil -lint org.unixnu.wuji-alsd.plist wuji-alsd.entitlements

# Before the entitlement goes in: a Mac kills an ad hoc program that has it. Here there is no kern.wuji_lux, so it only waits.
rc=0; "$p" --fake 2> /dev/null || rc=$?
[ $rc = 64 ] || { echo "FAIL: --fake without a value: $rc" >&2; exit 1; }
"$p" 2> "$out/run.log" & pid=$!
sleep 2
kill $pid || { cat "$out/run.log"; echo "FAIL: it did not keep running" >&2; exit 1; }
wait $pid 2> /dev/null || true
cat "$out/run.log"
grep -q 'light sensor: no sample yet' "$out/run.log"
if grep -q 'service:' "$out/run.log"; then echo "FAIL: it made a service without a sensor" >&2; exit 1; fi

codesign --force --sign - -i org.unixnu.wuji-alsd --entitlements wuji-alsd.entitlements "$p"
codesign --verify --strict "$p"
codesign -d --entitlements - --xml "$p" 2> /dev/null | tr -d '[:space:]' > "$out/entitlements.xml"
grep -q '<key>com.apple.private.hid.client.event-dispatch</key><true/>' "$out/entitlements.xml"
cp org.unixnu.wuji-alsd.plist "$out/"
printf '%s wuji-alsd\n' "$(codesign -dvvv "$p" 2>&1 | sed -n 's/^CDHash=//p')" | tee "$out/cdhashes.txt"
grep -Eq '^[0-9a-f]{40} ' "$out/cdhashes.txt"
COPYFILE_DISABLE=1 tar -C "$out" -czf "$out/wuji-alsd-out.tgz" wuji-alsd org.unixnu.wuji-alsd.plist cdhashes.txt
echo "PASS: $out/wuji-alsd-out.tgz"
