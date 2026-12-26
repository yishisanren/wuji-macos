#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Tests the decisions (alsd_logic.h) on any host with a C compiler, then breaks each rule in turn: the tests have to notice every time.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
build() { ${CC:-cc} -g -Wall -Wextra -Werror -Wno-unused-parameter -fsanitize=address,undefined -I"$1" -o "$1/t" "$1/alsd_test.c"; }
cp alsd_logic.h alsd_test.c "$tmp/"
build "$tmp"
"$tmp/t"
n=0
while IFS='@' read -r what from to; do
    [ -n "$what" ] || continue
    n=$((n + 1)) d=$tmp/$n
    mkdir "$d"
    cp alsd_test.c "$d/"
    FROM=$from TO=$to perl -0pe 'BEGIN {s/\\n/\n/g for @ENV{qw(FROM TO)}} s/\Q$ENV{FROM}\E/$ENV{TO}/' alsd_logic.h > "$d/alsd_logic.h"
    ! cmp -s alsd_logic.h "$d/alsd_logic.h" || { echo "FAIL: nothing to break for: $what"; exit 1; }
    build "$d"
    if "$d/t" > "$d/log" 2>&1; then echo "FAIL: not noticed: $what"; exit 1; fi
    grep -q '^FAIL ' "$d/log" || { echo "FAIL: broke in some other way: $what"; cat "$d/log"; exit 1; }
    echo "ok  noticed: $what ($(sed -n 's/^FAIL \([^ ]*\) .*/\1/p' "$d/log"))"
done <<'M'
no sample taken for 0 lux@ || !samples@
no rounding@ + 500) / 1000@) / 1000
a negative reading not 0@milli <= 0@!milli
a service before the first sample@if (a->valid) t = a->retryAt;@t = a->retryAt;
sent before it is open@a->state = AlsWaiting;@a->state = AlsOpen;
a refused value counted as sent@a->sent = ok;@a->sent = true;
a refused value retried without a pause@now + ((uint64_t)kResendMs << a->refused++)@now + 0 * a->refused++
a refused value retried at the same pace@(uint64_t)kResendMs << a->refused++@(uint64_t)kResendMs << 0 * a->refused++
a service that refuses for ever kept@a->refused < kRefusals ? AlsSend : AlsDrop@AlsSend
hiccups add up to a dead service@    a->refused = 0;\n    if (!a->takenAt)@    if (!a->takenAt)
the next service inherits the refusals@    a->refused = 0;\n    a->sent@    a->sent
the next service waits for the pause of the old@a->readAt = a->retryAt = a->sendAt = now + wait;@a->readAt = a->retryAt = now + wait;
the same value sent on every reading@a->lux != a->sentLux@true
a changed value not sent@a->lux != a->sentLux@false
the value sent before the reading@if (t >= *at)@if (t > *at)
a new service not given the unchanged value@    a->sent = false;                            // the next@    // the next
a new service forgets that the display is off@    a->sent = false;                            // the next@    a->sent = a->unwanted = false; // the next
reading with nobody to read for@a->readAt = a->retryAt = a->sendAt@a->retryAt = a->sendAt
notices from an old service believed@!service || service != a->service || @
an interval from an old service believed@if (service != a->service || wanted@if (wanted
opened twice, sent twice@ || (opened && a->state != AlsWaiting)@
a repeated interval starts the wait again@if (service != a->service || wanted == !a->unwanted) return false;@if (service != a->service) return false;
after display off, the value not said again@    a->sent = false;\n    a->readAt@    a->readAt
after display off, an old value first@    if (a->sendAt < a->readAt) a->sendAt = a->readAt;\n@
after display off, read inside the call@a->readAt = now + kPollMs;@a->readAt = now;
reading with the display off@a->unwanted ? UINT64_MAX : a->readAt@a->readAt
sending with the display off@!a->unwanted && (!a->sent@(!a->sent
with the display off, for ever to open@t = a->openedBy;@t = a->unwanted ? UINT64_MAX : a->openedBy;
fast reading without a sensor@ok ? kPollMs : kNoSensorMs@kPollMs
no longer waits between retries@if (a->losses < 8) ++a->losses;@
waits grow without end@if (wait > kRetryMaxMs) wait = kRetryMaxMs;@
an old failure slows a later restart@if (a->takenAt && now - a->takenAt >= kSteadyMs) a->losses = 0;@
a service that takes one value counts as fine@now - a->takenAt >= kSteadyMs@true
a service that is only open counts as fine@    a->state = AlsOpen;@    a->state = AlsOpen, a->takenAt = now;
waits for ever to be opened@now + kOpenMs@UINT64_MAX
the same line written again@!strncmp(l->last, text, sizeof l->last - 1) || @
lines without end@l->lines >= kLogLines && now - l->at < kLogMs@false
no line at all after many@ && now - l->at < kLogMs@
M
echo "PASS: $n broken rules, all noticed"
