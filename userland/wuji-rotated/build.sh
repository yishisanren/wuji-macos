#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On an Apple silicon Mac with Xcode (macOS 26 SDK or later): ./build.sh OUT, a new directory. Tests first. Signed ad hoc, no entitlements.
set -euo pipefail
cd "$(dirname "$0")"
out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
./test.sh
mkdir -p "$out"
out=$(cd "$out" && pwd)
one() {                                 # PROGRAM FRAMEWORKS...
    local p=$1; shift
    clang -arch arm64 -mmacosx-version-min=26.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
        "$p.m" "$@" -o "$out/$p"
    codesign --force --sign - -i "org.unixnu.$p" "$out/$p"
    codesign --verify --strict "$out/$p"
    printf '%s %s\n' "$(codesign -dvvv "$out/$p" 2>&1 | sed -n 's/^CDHash=//p')" "$p" >> "$out/cdhashes.txt"
}
one wuji-rotated -framework CoreGraphics -framework Foundation
one wuji-curtain -framework AppKit -framework CoreGraphics -framework Foundation
rc=0; "$out/wuji-curtain" 2> /dev/null || rc=$?       # signed as it will be: it has to load, and without its arguments to do nothing
[ $rc = 64 ] || { echo "FAIL: wuji-curtain does not start here: $rc" >&2; exit 1; }
cat "$out/cdhashes.txt"
[ "$(grep -Ec '^[0-9a-f]{40} wuji-(rotated|curtain)$' "$out/cdhashes.txt")" = 2 ]
COPYFILE_DISABLE=1 tar -C "$out" -czf "$out/t150-out.tgz" wuji-rotated wuji-curtain cdhashes.txt
echo "PASS: $out/t150-out.tgz"
