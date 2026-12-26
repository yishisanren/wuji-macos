#!/bin/bash
# Build, self-test, ad-hoc sign and pack. Installs and registers nothing.
# Output: out/wuji-camera.tar.gz (paths = install prefixes), out/cdhashes.txt, out/SHA256SUMS
set -euo pipefail
cd "$(dirname "$0")"
rm -rf out
ROOT="$(mktemp -d)"
TESTS="$(mktemp -d)"
trap 'rm -rf "$ROOT" "$TESTS"' EXIT
EXT="$ROOT/Applications/WujiCamera.systemextension"
APP="$ROOT/Applications/WujiCamCheck.app"
umask 022
mkdir -p out "$ROOT/usr/local/bin" "$EXT/Contents/MacOS" "$APP/Contents/MacOS" "$ROOT/Library/LaunchAgents"
plutil -lint -s ./*.plist ./*.entitlements

FLAGS=(-O2 -fobjc-arc -Wall -Wextra -Werror -target arm64-apple-macos26.0)
# The conversion's NEON code against the plain one, byte for byte, and the exposure.
clang -O2 -Wall -Wextra -Werror -I../include test/convert.c -o "$TESTS/convert"
"$TESTS/convert" > out/convert.txt || { cat out/convert.txt; exit 1; }
grep -E 'ms a frame|PASS' out/convert.txt

clang++ "${FLAGS[@]}" -std=c++17 -I../include WujiCameraExtension.mm -framework Foundation -framework CoreMedia \
    -framework CoreMediaIO -framework CoreVideo -framework IOKit -o "$EXT/Contents/MacOS/WujiCamera"
clang "${FLAGS[@]}" camcheck.m -framework Foundation -framework AVFoundation -framework CoreMedia \
    -framework CoreVideo -framework CoreImage -framework CoreGraphics -o "$APP/Contents/MacOS/camcheck"

# Frames straight from the kernel, for the console (the kernel lets root and the extension watch, nobody else).
clang "${FLAGS[@]}" -I../include wuji-cam-grab.c -framework IOKit -o "$ROOT/usr/local/bin/wuji-cam-grab"

# Must run before signing: with the private entitlements a Mac's AMFI kills the binary.
"$EXT/Contents/MacOS/WujiCamera" --selftest

install -m 644 Info.plist "$EXT/Contents/Info.plist"
install -m 644 camcheck-Info.plist "$APP/Contents/Info.plist"
install -m 644 org.unixnu.wuji-camera.plist "$ROOT/Library/LaunchAgents/"

sign() { # bundle executable entitlements
    codesign --force -s - --timestamp=none --entitlements "$3" "$1"
    codesign --verify --strict "$1"
    local hash
    hash="$(codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p')"
    python3 -I verify_cd.py "$1/Contents/MacOS/$2" "$hash"
    echo "$hash $2" >> out/cdhashes.txt
}
sign "$EXT" WujiCamera WujiCamera.entitlements
sign "$APP" camcheck camcheck.entitlements
codesign --force -s - --timestamp=none "$ROOT/usr/local/bin/wuji-cam-grab"
echo "$(codesign -dvvv "$ROOT/usr/local/bin/wuji-cam-grab" 2>&1 | sed -n 's/^CDHash=//p') wuji-cam-grab" >> out/cdhashes.txt

COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -C "$ROOT" \
    -czf out/wuji-camera.tar.gz Applications/WujiCamera.systemextension Applications/WujiCamCheck.app \
    usr/local/bin/wuji-cam-grab Library/LaunchAgents/org.unixnu.wuji-camera.plist
(cd out && shasum -a 256 wuji-camera.tar.gz cdhashes.txt > SHA256SUMS)
tar -tvzf out/wuji-camera.tar.gz
cat out/cdhashes.txt
