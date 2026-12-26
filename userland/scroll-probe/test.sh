#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Tests probe_logic.h on any host with a C compiler, then breaks what must not break: the tests have to notice every time.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
build() { ${CC:-cc} -g -Wall -Wextra ${2:--Werror} -fsanitize=address,undefined -I"$1" -o "$1/t" "$1/probe_test.c" -lm; }
cp probe_logic.h probe_test.c "$tmp/"
build "$tmp"
"$tmp/t"
one() {                                 # DIRECTORY WHAT FROM TO
    mkdir "$1"
    cp probe_test.c "$1/"
    FROM=$3 TO=$4 perl -0pe 's/\Q$ENV{FROM}\E/$ENV{TO}/' probe_logic.h > "$1/probe_logic.h"
    ! cmp -s probe_logic.h "$1/probe_logic.h" || { echo "FAIL: nothing to break for: $2"; return 1; }
    build "$1" -w
    if "$1/t" > "$1/log" 2>&1; then echo "FAIL: not noticed: $2"; return 1; fi
    grep -q '^FAIL ' "$1/log" || { echo "FAIL: broke in some other way: $2"; cat "$1/log"; return 1; }
    echo "ok  noticed: $2"
}
n=0
while IFS='@' read -r what from to; do
    n=$((n + 1))
    one "$tmp/$n" "$what" "$from" "$to"
done <<'M'
the collection counted as a finger@if (branch || @if (
a finger known by Identity@kDigIndex), IOHID@kDigIndex + 1), IOHID
an empty slot counted@IOHIDEventGetIntegerValue(e, kDigType) != kDigFinger@false
fingers matched by their place in the report@if (h->f[i].id == id) return i@if (i == (int)id - 1) return i
a cancelled touch kept@if (f->cancel) {h->n = 0; return;}@
any order of lifting accepted@const int stays = s->kind == kFirstUpFirst ? b : a;@const int stays = 0; (void)b;
both moving counted as one held@way[i] > .12 && way[!i] < .04@way[i] > .12
two fingers counted as three@s->kind == kThree ? s->stage == 3@s->kind == kThree ? s->stage >= 2
a map from too few taps or one place@if (way >= 0) return -1; way = i;@way = i;
the axes of the report swapped@r[1] = (uint8_t)v@r[1] = (uint8_t)h
the gain without 96/67@kGain = 1536@kGain = 2201
M
echo "PASS: $n broken rules, all noticed"
