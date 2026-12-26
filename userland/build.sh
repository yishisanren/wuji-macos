#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On a Mac with Xcode (macOS 26 SDK or later):
#   ./build.sh OUT     builds everything that goes on the tablet into OUT, a new directory
#   ./build.sh test    runs the tests; no window, no virtual keyboard, nothing on this Mac is changed
# From UniXNU tools/tablet/OPDUnlock/build_and_install.sh, without its deployment. Signed ad hoc.
# OUT/cdhashes.txt has the three hashes package.sh puts into the trust bundle.
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = test ]; then
    tmp=$(mktemp -d)
    for t in unlock_host_test flow_test; do
        clang++ -std=c++17 -O1 -Wall -Wextra -fsanitize=address,undefined -IOPDUnlock host/$t.cpp -o "$tmp/$t"
        "$tmp/$t"
    done
    exec WujiTouch/build.sh test
fi

out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
bundle=$out/OPDUnlockPlugin.bundle
mkdir -p "$bundle/Contents/MacOS" "$out/obj"
out=$(cd "$out" && pwd) bundle=$out/OPDUnlockPlugin.bundle

sdk=$(xcrun --sdk macosx --show-sdk-path)
target=arm64-apple-macos26.0
flags=(-arch arm64 -mmacosx-version-min=26.0 -isysroot "$sdk" -std=c++17 -fobjc-arc -O2 -Wall -Wextra -Werror
       -IOPDUnlock -IOPDUnlock/Plugin)
# SwiftUI's macros (@State and so on) may need the plug-in server named by hand.
toolchain=$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain
plugins=$(cd "$sdk/../../usr/lib/swift/host/plugins" 2>/dev/null && pwd || true)
macros=()
if [ -n "$plugins" ] && [ -x "$toolchain/usr/bin/swift-plugin-server" ]; then
    macros=(-external-plugin-path "$plugins#$toolchain/usr/bin/swift-plugin-server")
fi

echo "==> opd-unlockd"
clang++ "${flags[@]}" OPDUnlock/opd-unlockd.mm \
    -framework Foundation -framework OpenDirectory -framework Security -framework IOKit -framework SystemConfiguration -lbsm \
    -o "$out/opd-unlockd"

echo "==> OPDUnlockPlugin.bundle"
clang++ "${flags[@]}" -c OPDUnlock/Plugin/OPDUnlockMechanism.mm -o "$out/obj/mechanism.o"
swiftc -parse-as-library -whole-module-optimization -target $target -sdk "$sdk" ${macros[@]+"${macros[@]}"} -O \
    -module-name OPDUnlockPlugin -emit-object \
    OPDUnlock/Plugin/OPDPatternGridView.swift OPDUnlock/Plugin/OPDPinPadView.swift -o "$out/obj/view.o"
swiftc -target $target -sdk "$sdk" -Xlinker -bundle "$out/obj/mechanism.o" "$out/obj/view.o" \
    -framework Cocoa -framework CoreGraphics -framework SwiftUI -framework Combine -framework ImageIO \
    -framework Security -framework OpenDirectory -framework CoreFoundation -Xlinker -lc++ \
    -o "$bundle/Contents/MacOS/OPDUnlockPlugin"
cp OPDUnlock/Plugin/Info.plist "$bundle/Contents/"

codesign --force --sign - -i org.unixnu.opd-unlockd "$out/opd-unlockd"
codesign --force --sign - "$bundle"
codesign --verify --strict "$out/opd-unlockd"
codesign --verify --strict "$bundle"

echo "==> WujiTouch.app"
WujiTouch/build.sh "$out/app"
mv "$out/app/WujiTouch.app" "$out/"

cp OPDUnlock/opd-unlock-guard.sh OPDUnlock/restore_authdb.sh OPDUnlock/*.plist "$out/"
for f in opd-unlockd OPDUnlockPlugin.bundle WujiTouch.app; do
    printf '%s %s\n' "$(codesign -dvvv "$out/$f" 2>&1 | sed -n 's/^CDHash=//p')" "$f"
done | tee "$out/cdhashes.txt"
du -sh "$bundle" "$out/WujiTouch.app" "$out/opd-unlockd"
COPYFILE_DISABLE=1 tar -C "$out" -czf "$out/t124-build.tgz" opd-unlockd OPDUnlockPlugin.bundle WujiTouch.app cdhashes.txt \
    opd-unlock-guard.sh restore_authdb.sh org.unixnu.opd-unlockd.plist org.unixnu.opd-unlock-guard.plist
echo "PASS: $out/t124-build.tgz"
