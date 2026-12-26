#!/bin/sh
# RIME_PREFIX=DIR ./build.sh OUT    builds OUT/WujiTouch.app and OUT/cdhashes.txt; OUT must not be there yet. DIR has librime's include/ and lib/
# ENGINE_CHECK=1 …  the same with tests/engine_check.swift in it, only for the tablet's first try
# ./build.sh test   runs the tests; no window, no virtual keyboard
# RIME_PREFIX=DIR ./build.sh engine DICTIONARY   the engine with a made-up text field; about half a minute. No event is posted
# ./build.sh windows   only graphics_test. It puts a keyboard over the whole screen, all but transparent, a few times: never while somebody uses this Mac
# WUJI_SIGN_DIR=DIR ./build.sh OUT   signs with the certificate ../sign-setup.sh made in DIR, so that the user's permissions outlive a new version.
#                                    Without it the signature is ad hoc, and the system takes every new version for another program.
set -eu
cd "$(dirname "$0")"
target=arm64-apple-macos26.0

# engine DIR INSTALL_DIR: librime and its plug-in into DIR with fixed absolute install names under INSTALL_DIR, and build/OPDRimeBridge.o. The program is not linked to them
engine() {
    dir=$1 prefix=$2
    mkdir -p build "$dir/rime-plugins"
    for f in librime.1.dylib rime-plugins/librime-lua.dylib; do lipo "$RIME_PREFIX/lib/$f" -thin arm64 -output "$dir/$f"; done
    install_name_tool -id "$prefix/librime.1.dylib" "$dir/librime.1.dylib"
    install_name_tool -id "$prefix/rime-plugins/librime-lua.dylib" -change @rpath/librime.1.dylib "$prefix/librime.1.dylib" "$dir/rime-plugins/librime-lua.dylib"
    for f in "$dir/librime.1.dylib" "$dir/rime-plugins/librime-lua.dylib"; do
        ! otool -L "$f" | grep -q '@' || { echo "FAIL: @ path left in $f" >&2; exit 1; }
        ! otool -l "$f" | grep -q 'LC_RPATH' || { echo "FAIL: LC_RPATH left in $f" >&2; exit 1; }
    done
    clang++ -target $target -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -std=c++17 -fobjc-arc -O2 -Wall -Wextra -I"$RIME_PREFIX/include" -c ../OPDInputMethod/OPDRimeBridge.mm -o build/OPDRimeBridge.o
}

if [ "${1:-}" = engine ]; then
    dictionary=$(cd "${2:?"the dictionary?"}" && pwd)
    work=build/engine-$$
    mkdir -p "$work/engine" "$work/nolua" "$work/badlib" "$work/badver" "$work/missfile" "$work/baddict/build"
    abs_engine=$(cd "$work/engine" && pwd -P)
    abs_nolua=$(cd "$work/nolua" && pwd -P)
    abs_badlib=$(cd "$work/badlib" && pwd -P)
    engine "$work/engine" "$abs_engine"
    codesign -s - --force "$work/engine/librime.1.dylib" "$work/engine/rime-plugins/librime-lua.dylib"
    lipo "$RIME_PREFIX/lib/librime.1.dylib" -thin arm64 -output "$work/nolua/librime.1.dylib"
    install_name_tool -id "$abs_nolua/librime.1.dylib" "$work/nolua/librime.1.dylib"
    codesign -s - --force "$work/nolua/librime.1.dylib"
    printf 'not a mach-o\n' > "$work/badlib/librime.1.dylib"
    printf '{"version":99,"schema":"t9","files":{"build/t9.schema.yaml":"00"}}\n' > "$work/badver/manifest.json"
    printf '{"version":1,"schema":"t9","files":{"build/missing.bin":"00"}}\n' > "$work/missfile/manifest.json"
    for name in baddict wrongname nosyllables; do
        mkdir -p "$work/$name/build"
        for f in build/default.yaml build/t9.schema.yaml build/t9.prism.bin build/rime_ice.table.bin build/rime_ice.reverse.bin syllables.txt; do
            [ "$name" = baddict ] && [ "$f" = build/t9.schema.yaml ] && continue
            ln -s "$dictionary/$f" "$work/$name/$f"
        done
    done
    printf 'not yaml\n' > "$work/baddict/build/t9.schema.yaml"
    printf '{"version":1,"schema":"t9","files":{"syllables.txt":"00","build/t9.schema.yaml":"00","build/default.yaml":"00","build/t9.prism.bin":"00","build/rime_ice.table.bin":"00","build/rime_ice.reverse.bin":"00"}}\n' > "$work/baddict/manifest.json"
    sed 's/"t9"/"other"/' "$work/baddict/manifest.json" > "$work/wrongname/manifest.json"
    sed 's/"syllables.txt":"00",//' "$work/baddict/manifest.json" > "$work/nosyllables/manifest.json"
    # Nothing is posted: whoever uses this Mac would find it in his text.
    perl -pe 's/event\.post\(tap: \.cgSessionEventTap\)/FakeApp.post(event)/; s/\bIsSecureEventInputEnabled\b/FakeIsSecureEventInputEnabled/' WujiEngine.swift > "$work/WujiEngine_faked.swift"
    ! grep -q '\.post(tap' "$work/WujiEngine_faked.swift" || { echo "FAIL: the test could type" >&2; exit 1; }
    swiftc -target $target -parse-as-library -import-objc-header WujiHid.h Keyboard/OPDKeyboardIPC.swift "$work/WujiEngine_faked.swift" tests/engine_check.swift tests/engine_test.swift build/OPDRimeBridge.o -lc++ -o "$work/engine_test"
    ! otool -L "$work/engine_test" | grep -Eq 'rime|@' || { echo "FAIL: rime or @ path in engine_test" >&2; exit 1; }
    ! otool -l "$work/engine_test" | grep -q 'LC_RPATH' || { echo "FAIL: LC_RPATH in engine_test" >&2; exit 1; }
    bad=0
    "$work/engine_test" none /nowhere "$dictionary" > "$work/none.log" 2>&1 || bad=1
    "$work/engine_test" nolua "$abs_nolua" "$dictionary" > "$work/nolua.log" 2>&1 || bad=1
    "$work/engine_test" badlib "$abs_badlib" "$dictionary" > "$work/badlib.log" 2>&1 || bad=1
    "$work/engine_test" nodict "$abs_engine" /nowhere > "$work/nodict.log" 2>&1 || bad=1
    "$work/engine_test" badver "$abs_engine" "$work/badver" > "$work/badver.log" 2>&1 || bad=1
    "$work/engine_test" missfile "$abs_engine" "$work/missfile" > "$work/missfile.log" 2>&1 || bad=1
    for name in baddict wrongname nosyllables; do
        "$work/engine_test" "$name" "$abs_engine" "$work/$name" > "$work/$name.log" 2>&1 || bad=1
    done
    "$work/engine_test" "$abs_engine" "$dictionary" "$work/words" > "$work/whole.log" 2>&1 & whole=$!
    "$work/engine_test" "$abs_engine" "$dictionary" "$work/words-2" order > "$work/order.log" 2>&1 & order=$!
    wait $whole || bad=1
    wait $order || bad=1
    # Full nine-key UI + state machine + real-engine offscreen test (no window, no real events)
    perl -pe 's/super\.orderFrontRegardless\(\)//; s/NSEvent\.addGlobalMonitorForEvents\(/noMonitor(/' Keyboard/OPDKeyboardPanel.swift > "$work/Panel_faked.swift"
    echo 'func noMonitor(matching: NSEvent.EventTypeMask, _: @escaping (NSEvent) -> Void) -> Any? { nil }' >> "$work/Panel_faked.swift"
    [ "$(grep -c 'super\.orderFront\|makeKeyAndOrderFront\|NSEvent\.add' "$work/Panel_faked.swift")" = 0 ] || { echo "FAIL: nine_test could open a window" >&2; exit 1; }
    kb="$(ls Keyboard/*.swift | grep -vx Keyboard/OPDKeyboardPanel.swift) $work/Panel_faked.swift OPDTouchBridge.swift WujiRotation.swift"
    swiftc -target $target -parse-as-library -import-objc-header WujiHid.h $kb "$work/WujiEngine_faked.swift" tests/nine_test.swift build/OPDRimeBridge.o -lc++ -o "$work/nine_test"
    "$work/nine_test" "$abs_engine" "$dictionary" "$work/nine-words" > "$work/nine.log" 2>&1 || bad=1
    cat "$work"/*.log
    exit $bad
fi

if [ "${1:-}" = windows ]; then
    mkdir -p build
    swiftc -target $target -parse-as-library -import-objc-header WujiFnKey.h Keyboard/*.swift OPDTouchBridge.swift WujiRotation.swift WujiGraphics.swift tests/graphics_test.swift -o build/windows_test
    # The same without a graphics device, as the tablet had it, has to see the empty keyboard.
    sandbox-exec -f tests/no_graphics.sb build/windows_test > build/no_graphics.log 2>&1 || true
    [ "$(grep -cE '^EMPTY desktop, after a change of screens: (OPDMultiTouchKeyView|OPDTopBarView) ' build/no_graphics.log)" = 2 ] ||
        { echo "FAIL: graphics_test does not notice an empty keyboard"; cat build/no_graphics.log; exit 1; }
    exec build/windows_test
fi

if [ "${1:-}" = test ]; then
    mkdir -p build/shots
    both() {
        ok=0
        wait "$1" || ok=1
        wait "$2" || ok=1
        return "$ok"
    }
    # The tests get a keyboard that cannot open a window, and does not listen to the mouse outside it: somebody may be using this Mac.
    perl -pe 's/super\.orderFrontRegardless\(\)//; s/NSEvent\.addGlobalMonitorForEvents\(/noMonitor(/' Keyboard/OPDKeyboardPanel.swift > build/OPDKeyboardPanel_faked.swift
    echo 'func noMonitor(matching: NSEvent.EventTypeMask, _: @escaping (NSEvent) -> Void) -> Any? { nil }' >> build/OPDKeyboardPanel_faked.swift
    [ "$(grep -c 'super\.orderFront\|makeKeyAndOrderFront\|NSEvent\.add' build/OPDKeyboardPanel_faked.swift)" = 0 ] || { echo "FAIL: the tests could open a window" >&2; exit 1; }
    keyboard="-import-objc-header WujiFnKey.h $(ls Keyboard/*.swift | grep -vx Keyboard/OPDKeyboardPanel.swift) build/OPDKeyboardPanel_faked.swift OPDTouchBridge.swift WujiRotation.swift"
    swiftc -target $target -parse-as-library Keyboard/OPDKeyboardEngine.swift tests/kbd_engine_swift_test.swift -o build/engine_test & first=$!
    swiftc -target $target -parse-as-library $keyboard tests/kbd_ui_render_test.swift -o build/ui_test & second=$!
    both "$first" "$second"
    swiftc -target $target -parse-as-library $keyboard tests/hid_send_test.swift -o build/hid_test & first=$!
    swiftc -target $target -parse-as-library $keyboard tests/lock_screen_test.swift -o build/lock_test & second=$!
    both "$first" "$second"
    # The one with the real windows; here it is only asked how the app starts over, before it opens any.
    swiftc -target $target -parse-as-library $keyboard WujiGraphics.swift tests/graphics_test.swift -o build/graphics_test & first=$!
    swiftc -target $target -parse-as-library OPDInteractionCore.swift tests/interaction_core_swift_test.swift -o build/core_test & second=$!
    both "$first" "$second"
    # The pop-up's own source, and the one that fits the front window after a turn, with every call to the system leading to the made-up one in the test.
    for f in WujiAutoKeyboard OPDRotationWindowAdapter; do
        perl -pe 's/\b(AXUIElement(?:CopyAttributeValue|CopyMultipleAttributeValues|CopyElementAtPosition|SetAttributeValue|SetMessagingTimeout|IsAttributeSettable|GetPid)|AXObserver(?:Create|AddNotification|GetRunLoopSource)?|AXIsProcessTrusted(?:WithOptions)?|WujiTouch(?:Start|Stop|Allowed|AskUser|Spot)|WujiKeyboardConnected|WujiRotation|IsSecureEventInputEnabled|CGEventSource|CGDisplay(?:Bounds|Rotation|ScreenSize)|CGMainDisplayID|CGGetDisplaysWithPoint|CGSessionCopyCurrentDictionary|CGWindowListCopyWindowInfo|NSScreen|NSWorkspace|NSRunningApplication|NSApp|NSEvent|UserDefaults)\b/Fake$1/g' \
            $f.swift > build/${f}_faked.swift
    done
    swiftc -target $target -parse-as-library -import-objc-header WujiHid.h build/WujiAutoKeyboard_faked.swift tests/auto_keyboard_test.swift -o build/auto_test & first=$!
    swiftc -target $target -parse-as-library OPDInteractionCore.swift build/OPDRotationWindowAdapter_faked.swift tests/window_adapter_test.swift -o build/window_test & second=$!
    both "$first" "$second"
    build/engine_test
    build/core_test
    build/window_test
    build/ui_test build/shots
    build/lock_test
    bad=0   # at most 2 in parallel
    for pair in ":1" "2:3" "4:5" "6:7" "8:"; do
        p1=${pair%%:*} p2=${pair##*:}
        build/auto_test $p1 > build/auto$p1.log 2>&1 & a1=$!
        a2=; if [ -n "$p2" ]; then build/auto_test $p2 > build/auto$p2.log 2>&1 & a2=$!; fi
        wait $a1 || bad=1; [ -z "$a2" ] || wait $a2 || bad=1
    done
    # Without a graphics device the app starts over three times, not for ever.
    sandbox-exec -f tests/no_graphics.sb build/graphics_test starts > build/starts.log 2>&1 || bad=1
    build/hid_test || bad=1
    cat build/auto.log build/auto[1-8].log
    [ "$(grep -c 'graphics device: 0' build/starts.log)" = 4 ] && grep -q 'started over: 3$' build/starts.log || { echo "FAIL: starting over"; cat build/starts.log; bad=1; }
    exit $bad
fi

out=${1:?"where to? a new directory"}
[ ! -e "$out" ] || { echo "$out is already there" >&2; exit 1; }
app=$out/WujiTouch.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
mkdir -p build
clang -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -target $target -O2 -Wall -Wextra -c WujiTouchScreen.c -o build/WujiTouchScreen.o
engine "$out/engine" "/Library/Application Support/WujiTouch/engine"   # outside the app: installed on data volume, still trusted via owner-trust.bundle
# shellcheck disable=SC2086
swiftc -O -target $target -parse-as-library -import-objc-header WujiHid.h -framework IOKit ${ENGINE_CHECK:+-D ENGINE_CHECK tests/engine_check.swift} \
    *.swift Keyboard/*.swift build/WujiTouchScreen.o build/OPDRimeBridge.o -lc++ -o "$app/Contents/MacOS/WujiTouch"
! otool -L "$app/Contents/MacOS/WujiTouch" | grep -Eq 'rime|@' || { echo "linked to the engine or @ path: refused, it would keep the keyboard from starting" >&2; exit 1; }
! otool -l "$app/Contents/MacOS/WujiTouch" | grep -q 'LC_RPATH' || { echo "LC_RPATH left in WujiTouch: refused" >&2; exit 1; }
[ -n "${ENGINE_CHECK:-}" ] || ! strings -a "$app/Contents/MacOS/WujiTouch" | grep -q 'engine-check' || { echo "engine-check found in release binary: refused" >&2; exit 1; }
libraries="$out/engine/librime.1.dylib $out/engine/rime-plugins/librime-lua.dylib"
if [ -n "${WUJI_SIGN_DIR:-}" ]; then
    keychain=$WUJI_SIGN_DIR/signing.keychain-db sha=$(cat "$WUJI_SIGN_DIR/sha1")
    trap 'security lock-keychain "$keychain"' EXIT
    security unlock-keychain -p "$(cat "$WUJI_SIGN_DIR/password")" "$keychain"
    # shellcheck disable=SC2086
    codesign -s "$sha" --keychain "$keychain" --timestamp=none --force $libraries
    codesign -s "$sha" --keychain "$keychain" --timestamp=none --force --entitlements WujiTouch.entitlements "$app"
    # What the tablet will remember the user's permission by.
    codesign -d -r- "$app" 2>&1 | grep -Ei "^(# )?designated => .*certificate (leaf|root) = H\"$sha\"" ||
        { echo "the program is not known by its certificate; without WUJI_SIGN_DIR it is signed as before" >&2; exit 1; }
else
    # shellcheck disable=SC2086
    codesign -s - --force $libraries
    codesign -s - --force --entitlements WujiTouch.entitlements "$app"
fi
# shellcheck disable=SC2086
codesign --verify --strict "$app" $libraries
for f in "$app/Contents/MacOS/WujiTouch" $libraries; do codesign -dvvv "$f" 2>&1 | sed -n "s|^CDHash=\(.*\)|\1 ${f#"$out/"}|p"; done > "$out/cdhashes.txt"
[ "$(grep -c '^[0-9a-f]\{40\} ' "$out/cdhashes.txt")" = 3 ]
cat "$out/cdhashes.txt"
