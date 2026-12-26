#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# wuji-cell.sh, root LaunchDaemon: the mobile network, up by itself at every start of the tablet, on the card the user has chosen.
# The user's choice is the name of the one file in $want: off, any, card1 (the tray), card2 (the eSIM). It counts from the next start on; only
# "off" is obeyed at once, and it stays a request until $db/now says "off" as well: before that the menu (WujiCellMenu.h) takes no other choice.
# $db/now is worked out anew in every round, from the record, the choice and the kernel's line, never from what it said before:
#   waiting     what is asked for is on its way         on CHOICE   it runs, started with that; after a second run of this script only "on"
#   off         off is chosen, all of it done           stuck       off is chosen, and it could not be done
#   failed      not at this start: it could not be      next        not at this start: the choice came too late, or there is none
#   blocked     not until "off" has been chosen once
# The modem is started once a start of the tablet, by nobody but the first run of this script; =8 comes back after about 5 s, and how long the
# network then takes is not judged here. A tablet that dies of it twice must not try a third time. So before the modem is touched $db/mark says
# "THIS-START open DEATHS", on the flash (wuji-cell-mark), and that becomes "idle" only when the modem is known to be down, everything of it taken
# back, or when the tablet has lived with it for ten minutes. An "open" of an earlier start is a death; two are "blocked", and so is a record that
# is missing or cannot be read. Ten minutes, or "off", and they are forgotten. Without a record that was written there is no modem.
set -uf
root=${WUJI_ROOT:-}   # tests only
PATH=${WUJI_PATH:-/usr/bin:/bin:/usr/sbin:/sbin} LC_ALL=C; export PATH LC_ALL
umask 022
want=$root/Library/Preferences/org.unixnu.cell
db=$root/private/var/db/wuji-cell
mark=${0%/*}/wuji-cell-mark

say() { echo "wuji-cell: $*" >> "$root/dev/console"; }   # opened every time: an open one can be revoked at login
now() { [ "$shown" = "$*" ] || { echo "$*" > "$db/now.new" && mv -f "$db/now.new" "$db/now" && shown=$*; }; }
# Rounds are the clock: the date jumps at a start. One that did not last does not count. In the background, or TERM would wait for it.
nap() { sleep 3 & wait $! && rounds=$((rounds + 1)); }
set_to() { why=$(sysctl "$1=$2" 2>&1 > /dev/null); }

save() {   # $state and $deaths, of this start. Not written: saved is 0, and every round tries again
    if "$mark" put "$db/mark" "$boot $state $deaths" 2> /dev/null; then saved=1; return 0; fi
    [ $saved = 0 ] || say "the mark cannot be written"
    saved=0
    return 1
}

item() {   # $v: the value of $1 in the kernel's line; nothing unless it is there exactly once
    v='' n=0
    for word in $(sysctl -n kern.wuji_cell 2> /dev/null); do
        case $word in "$1="*) v=${word#*=} n=$((n + 1)) ;; esac
    done
    [ $n = 1 ] || v=''
}

choice() {   # $chosen; bad: none, or more than one. That starts nothing, stops nothing and forgives nothing.
    chosen=bad n=0
    for name in off any card1 card2; do
        if [ -e "$want/$name" ] || [ -L "$want/$name" ]; then chosen=$name n=$((n + 1)); fi
    done
    [ $n = 1 ] || chosen=bad
}

over() {   # the modem is down and nothing of it is left. "off" says so; after "failed" the kernel's gate knows, and changes nothing by being asked
    item stage
    [ "$v" != off ] || return 0
    [ "$v" = failed ] || return 1
    if [ -z "$gate" ]; then
        set_to kern.wuji_mpss 1
        case $why in
        *'already in progress'*) gate=clean ;;
        *'not permitted'*) gate=stuck; say "the modem could not be taken back" ;;
        esac
    fi
    [ "$gate" = clean ]
}

bye() {   # TERM alone proves nothing. After the ten minutes the kernel stops the modem on its way down.
    trap '' TERM
    if [ $state = open ] || [ -z "$boot" ]; then set_to kern.wuji_mpss 0; fi
    if [ $state = open ] && over; then state=idle saved=0; fi
    [ $saved = 1 ] || save
    say "told to end: $state"
    exit 0
}

know() {   # which start this is, and what the last record says. Before that nothing is started and nothing is written.
    boot=$(sysctl -n kern.bootsessionuuid 2> /dev/null)
    [ -n "$boot" ] || return
    rounds=0
    set -- $("$mark" get "$db/mark" 2> /dev/null)   # none is as bad as a damaged one: $db is not made without
    case $#,${2:-},${3:-} in
    3,idle,[0-9] | 3,open,[0-9]) ;;
    *) bad=1; say "the mark cannot be read: blocked until off is chosen"; return ;;
    esac
    deaths=$3
    if [ "$1" = "$boot" ]; then   # run again at the same start: looks after what there is, starts nothing
        state=$2
        say "run again: $state"
        save   # it can be read; whether it has landed nobody knows
        return
    fi
    [ "$2" != open ] || deaths=$(($3 + 1))   # $state is this start's: TERM must not take that "open" for its own
    say "chosen: $chosen, deaths: $deaths"
    if ! save; then error=1
    elif [ $deaths -ge 2 ]; then say "blocked until off is chosen"
    else todo=1; fi
}

try() {
    case $chosen in off | bad) todo=0; return ;; esac
    item audio   # The sound's firmware first: once the tablet went down in the seconds in which that is loaded.
    if [ "$v" != 1 ]; then
        [ $rounds -lt 60 ] || { todo=0 error=1; say "no word of the sound after 3 minutes: no modem"; }
        return
    fi
    todo=0 error=1 rounds=0 state=open
    save || { state=idle; save; return; }
    say "attempt open"
    set_to kern.wuji_mpss 1 || { say "the checks have failed: ${why##*: }"; return; }
    choice
    with=$chosen
    case $with in
    card1 | card2)   # any is the kernel's own way: the tray's card if there is one, else the eSIM
        set_to kern.wuji_cell_want "${with#card}" || { say "the card cannot be chosen: ${why##*: }"; return; } ;;
    esac
    choice   # as late as can be: what is started now is what the kernel keeps until the restart
    case $with,$chosen in
    any,any | card1,card1 | card2,card2) ;;
    *) error=0; say "the choice has changed: not at this start"; return ;;
    esac
    if set_to kern.wuji_mpss 8; then error=0; say "modem up, $with"; else say "the modem did not start: ${why##*: }"; fi
}

stop() {   # what has been counted is forgotten, whether the modem can be stopped or not
    item stage
    case $v in starting | waiting | online) say "off is chosen"; set_to kern.wuji_mpss 0 ;; esac
    if [ -n "$boot" ] && [ $bad$deaths != 00 ]; then
        [ $bad = 0 ] || cp -f "$db/mark" "$db/mark.bad" 2> /dev/null   # to be looked at; the record itself is replaced in one step
        bad=0 deaths=0
        ! save || say "off is chosen: counted afresh"
    fi
}

show() {
    if [ $chosen = off ]; then
        if [ $saved$bad$deaths = 100 ] && [ -n "$boot" ] && over; then now off
        elif [ $saved = 0 ] || [ "$gate" = stuck ]; then now stuck
        else now waiting; fi
    elif [ $bad = 1 ] || [ $deaths -ge 2 ]; then now blocked
    elif [ -z "$boot" ] || [ $todo = 1 ]; then now waiting
    elif [ $error = 1 ]; then now failed
    else
        item stage
        if [ "$v" = off ]; then now next; else now "on${with:+ $with}"; fi
    fi
}

# The very first time, and only then, the choice is "any" and no record is fine. Either directory gets its name once it is complete.
first=1; [ ! -e "$db" ] || first=0
if [ ! -d "$want" ]; then
    mkdir -p "$want.new" && { [ $first = 0 ] || : > "$want.new/any"; } && chown -R root:admin "$want.new" && chmod 770 "$want.new" && mv "$want.new" "$want"
fi
[ $first = 0 ] || { mkdir -p "$db.new" && "$mark" put "$db.new/mark" "none idle 0" 2> /dev/null && mv "$db.new" "$db"; }

shown='' boot='' state=idle deaths=0 bad=0 saved=1 rounds=0 todo=0 error=0 gate='' with=''
trap bye TERM
now waiting   # not what the last start has left there
while :; do
    [ $saved = 1 ] || save
    choice
    [ -n "$boot" ] || know
    [ $chosen != off ] || stop
    [ $todo = 0 ] || try
    if [ $state = open ]; then
        if [ $rounds -ge 200 ]; then state=idle deaths=0; ! save || say "settled"
        elif over; then state=idle; ! save || say "settled"; fi
    fi
    show
    nap
done
