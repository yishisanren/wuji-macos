#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On an Apple silicon Mac with Xcode (macOS 26 SDK or later): ./build.sh OUT, a new directory. Runs the tests first. Signed ad hoc.
# OUT/cdhashes.txt has the hash for the trust bundle. WINDOW=1 also opens the probe's window here for a second.
set -euo pipefail
cd "$(dirname "$0")"
out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
./test.sh
mkdir -p "$out"
out=$(cd "$out" && pwd) p=$out/scroll-probe

echo "==> scroll-probe"
private=()                              # not in the SDK's list of IOKit's functions, or not surely; the system has them
for f in ClientCreateWithType ClientSetMatching ClientRegisterEventCallback ClientScheduleWithRunLoop; do private+=("-Wl,-U,_IOHIDEventSystem$f"); done
for f in GetType GetIntegerValue GetFloatValue GetChildren; do private+=("-Wl,-U,_IOHIDEvent$f"); done
for f in CreateWithOptions HandleReport; do private+=("-Wl,-U,_IOHIDUserDevice$f"); done
clang -arch arm64 -mmacosx-version-min=26.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations \
    scroll-probe.m -framework AppKit -framework IOKit "${private[@]}" -o "$p"
plutil -lint scroll-probe.entitlements

# Before the entitlement goes in: a Mac kills an ad hoc program that has it. No mode: it only has to load, with every function found, and explain itself.
rc=0; "$p" 2> "$out/run.log" || rc=$?
[ $rc = 64 ] || { cat "$out/run.log"; echo "FAIL: it does not start here: $rc" >&2; exit 1; }
if [ -n "${WINDOW:-}" ]; then
    { sleep 1; printf 'show\nread\ntell\ntype\ntell\n'; sleep 1; } | "$p" window | tee "$out/window.log"
    [ "$(grep -c '^wheel=0 ' "$out/window.log")" = 2 ] || { echo "FAIL: the window did not answer twice" >&2; exit 1; }
fi

codesign --force --sign - -i org.unixnu.scroll-probe --entitlements scroll-probe.entitlements "$p"
codesign --verify --strict "$p"
codesign -d --entitlements - --xml "$p" 2> /dev/null | tr -d '[:space:]' > "$out/entitlements.xml"
for key in com.apple.private.hid.client.event-monitor com.apple.hid.manager.user-access-device; do grep -q "<key>$key</key><true/>" "$out/entitlements.xml"; done
[ "$(grep -o '<key>' "$out/entitlements.xml" | wc -l | tr -d ' ')" = 2 ]
printf '%s scroll-probe\n' "$(codesign -dvvv "$p" 2>&1 | sed -n 's/^CDHash=//p')" | tee "$out/cdhashes.txt"
grep -Eq '^[0-9a-f]{40} ' "$out/cdhashes.txt"
COPYFILE_DISABLE=1 tar -C "$out" -czf "$out/scroll-probe-out.tgz" scroll-probe cdhashes.txt
echo "PASS: $out/scroll-probe-out.tgz"
