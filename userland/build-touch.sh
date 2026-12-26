#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On an Apple silicon Mac with Xcode (macOS 26 SDK or later):
#   ./build.sh test                      runs the tests; no window, no virtual keyboard, nothing on this Mac is changed
#   ./build.sh OUT                       builds WujiTouch.app, opd-colorspace and wuji-curtain into OUT, a new directory. Signed ad hoc.
#   WUJI_SIGN_DIR=DIR ./build.sh OUT     the same, WujiTouch.app signed with the certificate sign-setup.sh made in DIR
# OUT/cdhashes.txt has the hashes package.sh puts into the trust bundle.
set -euo pipefail
cd "$(dirname "$0")"
[ "${1:-}" != test ] || exec WujiTouch/build.sh test
out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
mkdir -p "$out"
out=$(cd "$out" && pwd)
WujiTouch/build.sh "$out/app"
mv "$out/app/WujiTouch.app" "$out/"
sed 's| .*| WujiTouch.app|' "$out/app/cdhashes.txt" > "$out/cdhashes.txt"
grep -Eqx '[0-9a-f]{40} WujiTouch.app' "$out/cdhashes.txt"
clang -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macos26.0 -O2 -Wall -Wextra \
    -framework ApplicationServices -framework ColorSync -framework CoreFoundation colorspace/opd-colorspace.c -o "$out/opd-colorspace"
codesign --force -s - "$out/opd-colorspace"
codesign --verify --strict "$out/opd-colorspace"
codesign -dvvv "$out/opd-colorspace" 2>&1 | sed -n 's/^CDHash=\(.*\)/\1 opd-colorspace/p' >> "$out/cdhashes.txt"
grep -Eqx '[0-9a-f]{40} opd-colorspace' "$out/cdhashes.txt"
wuji-rotated/build.sh "$out/rotated"   # its own tests first. wuji-rotated is as it was, so only the other one is taken
cp "$out/rotated/wuji-curtain" "$out/"
grep ' wuji-curtain$' "$out/rotated/cdhashes.txt" >> "$out/cdhashes.txt"
COPYFILE_DISABLE=1 tar -C "$out" -czf "$out/t241-build.tgz" WujiTouch.app opd-colorspace wuji-curtain cdhashes.txt
echo "PASS: $out/t241-build.tgz"
