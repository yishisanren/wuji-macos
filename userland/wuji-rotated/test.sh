#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Tests the decisions (shared.h) on any host with a C compiler, then breaks each rule in turn: the tests have to notice every time.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
build() { ${CC:-cc} -O1 -g -Wall -Wextra ${2:--Werror} -fsanitize=address,undefined -I"$1" -o "$1/t" "$1/test.c"; }
cp shared.h test.c "$tmp/"
slower() { perl -i -pe 's/kPollMs = \d+, kHoldMs = \d+/kPollMs = 300, kHoldMs = 500/' "$1/shared.h"; }   # the pace until version 4: some rules show only at it
build "$tmp"
"$tmp/t"
slower "$tmp"; build "$tmp"
"$tmp/t" > /dev/null || { echo "FAIL: at the slower pace"; exit 1; }
one() {                                 # DIRECTORY WHAT FROM TO
    mkdir "$1"
    cp test.c "$1/"
    FROM=$3 TO=$4 perl -0pe 'BEGIN {s/\\n/\n/g for @ENV{qw(FROM TO)}} s/\Q$ENV{FROM}\E/$ENV{TO}/' shared.h > "$1/shared.h"
    if cmp -s shared.h "$1/shared.h"; then echo "FAIL: nothing to break for: $2"
    elif ! build "$1" -w; then echo "FAIL: does not compile: $2"
    elif "$1/t" > "$1/log" 2>&1 && slower "$1" && build "$1" -w && "$1/t" > "$1/log" 2>&1; then echo "FAIL: not noticed: $2"
    elif ! grep -q '^FAIL ' "$1/log"; then echo "FAIL: broke in some other way: $2"
    else echo "ok  noticed: $2 ($(sed -n 's/^FAIL \([^ ]*\) .*/\1/p' "$1/log"))"
    fi > "$1/said" 2>&1
}
n=0
while IFS='@' read -r what from to; do
    n=$((n + 1))
    one "$tmp/$n" "$what" "$from" "$to" &
    [ $((n % 4)) != 0 ] || wait         # four at a time
done <<'M'
a direction not held@now - f->since >= kHoldMs@true
a reading that is no direction@reading % 90 == 0 && @
the first direction after the dark held again@now - f->dark < kLitMs@false
the first direction soon after the start taken at once@ && f->dark && now@ && now
the sensors given less time after the dark@kLitMs = 1000@kLitMs = 600
the sensors given more time after the dark@kLitMs = 1000@kLitMs = 2000
every direction after the dark taken at once@ f->dark = 0;@
the dark remembered from its start@if (reading == kDark) f->dark = now;@if (reading == kDark && f->seen != kDark) f->dark = now;
flat after the dark, the first direction taken at once@ && now - f->dark < kLitMs@
a direction that is none taken for the first@if (reading >= 0 && f->dark@if (f->dark
the same direction taken up again@ && reading != posture;@;
a choice by hand undone@else if (on != f->asked && on != f->on) {f->left = 0; f->on = on;}@else f->on = on;
our own late turn taken for a choice by hand@if (on != f->asked && on != f->on)@if (on != f->on)
arrival believed at one look@(f->there || !busy)@true
arrival never believed while the process lives@(f->there || !busy)@!busy
arrival needs a second look though the process is gone@(f->there || !busy)@f->there
one wrong look and back taken for a choice by hand@f->there = on == f->asked;@f->there = on == f->asked; if (f->there) f->on = on;
one look remembered for ever@f->there = on == f->asked;@f->there |= on == f->asked;
a lost request believed in for ever@if (!busy && now - f->at >= kSettleMs) f->asked = -1;@
not waited for@now - f->at >= kSettleMs@true
no longer waited for while the process lives@if (!busy && now - f->at@if (now - f->at
waited for from the start of the process, not from its end@f->at = now;\n    if (f->left@if (f->left
two processes at a time@if (busy || f->asked >= 0)@if (f->asked >= 0)
asked again while the first may still come@if (busy || f->asked >= 0)@if (busy)
taken up in the dark or locked@if (moved && may)@if (moved)
turned in the dark or locked@return f->left && may && @return f->left && 
turned while the tablet is on its way@ && !otherwise(f->seen, f->posture);@;
turned though it is there@if (on == f->posture) f->left = 0;@
no new tries for a new posture@f->left = kTries; f->fresh@f->fresh
never tried again@kTries = 2@kTries = 1
tried for ever@!f->fresh) --f->left;@!f->fresh) {}
a request for the posture before counted for this one@if (f->left && !f->fresh)@if (f->left)
fewer than none left@if (f->left && !f->fresh)@if (!f->fresh)
never a curtain again@ f->fresh = true;@
the curtain again for the second try@f->fresh && displays@displays
the curtain next to another display@displays == 1 && front@front
the curtain on a lock screen@ && front@
the curtain not to be switched off@ && !plain@
the curtain though it hangs@ && f->failures < kFailures@
a process that always dies started for ever@if (!f->died) return kPlain;@return kPlain;
one that died never tried again@--f->died;@
one that ends in some other way taken for sound@result < 0 || result > kByHand@result < 0
wuji-rotated itself in a call that hangs@signal == SIGALRM || @
wuji-rotated itself after it had to kill the process@ || (signal == SIGKILL && now - f->at > kStuckMs)@
killed by the system at once taken for a hang@ && now - f->at > kStuckMs@
the time looked at once it is overwritten@    const int signal =@    f->at = now; const int signal =
failures add up for ever@result == kDone ? 0 : f->failures@f->failures
a try without a window ends the row of failures@if (f->window) f->failures@if (f->window || result == kDone) f->failures
a try without a window counted as a failure@if (f->window) f->failures@if (f->window || failed) f->failures
killed not counted@f->failures + failed@f->failures
a cancelled turn waited for@if (result != kDone) f->asked = -1;@
a cancelled turn counted@if (failed || result == kSent)@if (result != kDone && result != kByHand)
a cancelled turn given up@if (result != kCancelled && !f->fresh)@if (!f->fresh)
what the process said of a choice by hand forgotten@if (result != kCancelled && !f->fresh)@if (result == kDone && !f->fresh)
what the process saw arrive forgotten@if (result != kCancelled && !f->fresh)@if (result == kByHand && !f->fresh)
the new posture settled with the one before@if (result != kCancelled && !f->fresh)@if (result != kCancelled)
arrival believed though it was only asked for@c->stage > kTurning || there ? kDone : kSent@kDone
interrupted taken for gone@if (got >= 0 || error != ECHILD) return false;@if (got >= 0) return false;
a lost process waited for for ever@if (got >= 0 || error != ECHILD) return false;@return false;
a living process taken for gone@if (got >= 0 || error@if (got > 0 || error
a lost process taken for one that did not ask@*status = kSent << 8;@*status = kCancelled << 8;
turned though dark or locked meanwhile@kByHand : may && @kByHand : 
turned though the tablet was turned back meanwhile@may && !otherwise(reading, to)@may
not turned for want of a reading@may && !otherwise(reading, to)@may && reading == to
turned though somebody else has turned it@on != from ? kByHand : @
a choice by hand told as a cancelled turn@on != from ? kByHand@on != from ? kCancelled
the window longer than its watchdog allows@kWindowMs = 1600@kWindowMs = 2600
a hanging second try left to run@kStartMs = 3000@kStartMs = 5000
stays over a lock screen, in the dark, next to a new display@if (!clear || now@if (now
asked again after it had to go@c->stage < kTurning ? kCancelled@true ? kCancelled
stays while the display does not turn@ || now >= kMostMs@
turns before it is closed@c->alpha < 1) return kWait@false) return kWait
turns before the panel shows it closed@now - c->since < kOpaqueMs@false
opens before the display is there@if (!there) return kWait;@
opens at once@now - c->since < kRedrawMs@false
no window past the top or the bottom@s.y - less, side, side + less@s.y, side, side
a wish at the first look@last >= 0 && now != last@now != last
the same wish again and again@ && now != last@
a wish taken back granted@ && !(now & 1 << 30)@
another display taken for ours@s[i].vendor == 0x55D8@true
M
wait
for ((i = 1; i <= n; ++i)); do cat "$tmp/$i/said"; done | tee "$tmp/said"
[ "$(grep -c '^ok  noticed: ' "$tmp/said")" = $n ] || { echo "FAIL: not all of $n broken rules noticed"; exit 1; }
echo "PASS: $n broken rules, all noticed"
