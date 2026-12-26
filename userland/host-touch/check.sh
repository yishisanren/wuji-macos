#!/bin/bash
# check.sh [WujiTouch directory]: every test that runs on Linux, side by side, in a few seconds. Leaves nothing behind but its logs in a new directory.
set -uo pipefail
cd "$(dirname "$0")"
src=$(cd "${1:-../WujiTouch}" && pwd) out=$(mktemp -d ~/.cache/wujitouch-check.XXXXXX)
one() { local name=$1; shift; ( "$@" ) > "$out/$name.log" 2>&1; local r=$?; echo "$([ $r = 0 ] && echo ok || echo FAIL) $name: $(tail -n 1 "$out/$name.log")"; return $r; }
c() { local cc=$1 std=$2 test=$3; shift 3; "$cc" -std="$std" -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover "$@" -I"$src" "$test.c" -o "$out/$test.$cc" -lm && "$out/$test.$cc"; }
beside=$(dirname "$src")   # colorspace/ and rotated/
colour() { clang -std=gnu11 -g -Wall -Wextra -Werror -fsanitize=address,undefined -Istubs_color -I"$1" colorspace_test.c -o "$1/colorspace_test" && "$1/colorspace_test"; }
colorspace() {   # as it is, then with any display taken for the built-in one
    mkdir "$out/colour" "$out/any"
    cp "$beside/colorspace/opd-colorspace.c" "$out/colour/"
    sed 's/if (CGDisplayIsBuiltin(ids\[i\]))/if (CGDisplayIsBuiltin(ids[i]) || true)/' "$out/colour/opd-colorspace.c" > "$out/any/opd-colorspace.c"
    ! cmp -s "$out/colour/opd-colorspace.c" "$out/any/opd-colorspace.c" || { echo "FAIL: nothing to break"; return 1; }
    ! colour "$out/any" > "$out/any/log" 2>&1 && grep -q '^FAIL: colorspace_test' "$out/any/log" || { echo "FAIL: another display is given the profile, and nobody notices"; return 1; }
    colour "$out/colour"
}
notice() {   # what wuji-curtain says before the turn is what WujiTouch listens for, and it says so once its window is there and before the first step
    local name; name=$(sed -n 's/^ *notify_post("\(.*\)");.*/\1/p' "$beside/wuji-rotated/wuji-curtain.m")
    [ -n "$name" ] && grep -qF "notify_register_dispatch(\"$name\"" "$src/WujiTouchMain.swift" &&
        [ "$(grep -oE 'orderFrontRegardless|notify_post|scheduledTimerWithTimeInterval' "$beside/wuji-rotated/wuji-curtain.m" | tr '\n' ' ')" = "orderFrontRegardless notify_post scheduledTimerWithTimeInterval " ] &&
        echo "PASS: $name" || { echo "FAIL: the notice before the turn"; return 1; }
}
one fn_test-clang c clang gnu11 fn_test -Werror & a=$!
one fn_test-gcc c gcc gnu11 fn_test -Werror & b=$!
one auto_test-clang c clang gnu11 auto_test & d=$!
one auto_test-gcc c gcc gnu11 auto_test & e=$!
bad=0; for p in $a $b $d $e; do wait $p || bad=1; done
one touch_test-clang c clang gnu11 touch_test -Istubs & a=$!
one colorspace_test colorspace & f=$!
one notice notice & g=$!
one window_order c clang gnu11 window_order -Werror & e=$!   # T255's counterexample, as it came
one hid_test python3 -IB hid_test.py "$src" & b=$!
: & d=$!   # package_test.py wants an add-on and a build of your own: package_test.py OUT ADDON BUILD
for p in $a $b $d $e $f $g; do wait $p || bad=1; done
[ $bad = 0 ] && gio trash "$out" || echo "logs: $out"
exit $bad
