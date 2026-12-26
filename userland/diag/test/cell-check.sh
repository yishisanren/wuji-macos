#!/bin/sh
# On the tablet, as root; the addon brings it: /private/var/ngpu/test/cell-check.sh COMMAND. Fixed words, numbers and the id of a start only, under a minute each.
#   status        everything in one line
#   choose NAME   off, any, card1 or card2, the way the menu does it
#   again         kills wuji-cell.sh: launchd runs it again, and nothing may be different after that
#   user          what the user at the screen may do and may not
#   cut TRIAL     writes record after record and says on the console which have landed, until the tablet is reset under it (a minute at most)
#   landed TRIAL  the last of that trial's records that is there now, the start it is of, and this one
#   web           Wi-Fi off for a moment: is the way out the modem's, and does the web answer?
set -uf
root=${WUJI_ROOT:-}   # tests only
PATH=${WUJI_PATH:-/usr/bin:/bin:/usr/sbin:/sbin} LC_ALL=C; export PATH LC_ALL
want=$root/Library/Preferences/org.unixnu.cell db=$root/private/var/db/wuji-cell job=system/org.unixnu.wuji-cell
tool=${0%/*}/../bin/wuji-cell-mark

pid() { launchctl print $job 2> /dev/null | sed -n 's/^[[:space:]]*pid = //p'; }
status() {
    boot=$(sysctl -n kern.bootsessionuuid) chosen=''
    for n in off any card1 card2; do [ ! -e "$want/$n" ] || chosen=$chosen${chosen:+,}$n; done
    set -- $("$tool" get "$db/mark" 2> /dev/null)
    if [ $# != 3 ]; then mark=none; [ ! -e "$db/mark" ] || mark=bad
    elif [ "$1" = "$boot" ]; then mark=$2,$3,this
    else mark=$2,$3,earlier; fi
    echo "chosen=${chosen:-none} now=$(tr ' ' , < "$db/now" 2> /dev/null || echo none) mark=$mark script=$([ -n "$(pid)" ] && echo runs || echo none) $(sysctl -n kern.wuji_cell 2> /dev/null || echo no-kernel)"
}
verdict() { if [ $bad = 0 ]; then echo "PASS: $1"; else echo "FAIL: $1"; exit 1; fi; }
must() { if "$@" > /dev/null 2>&1; then echo "ok: $what"; else echo "NOT: $what"; bad=1; fi; }
not() { ! "$@"; }

bad=0
case "${1:-}" in
status) status ;;
choose)
    case ${2:-} in off | any | card1 | card2) ;; *) echo "off, any, card1 or card2"; exit 64 ;; esac
    made=0
    for n in off any card1 card2; do [ $n = "$2" ] || [ ! -e "$want/$n" ] || { mv "$want/$n" "$want/$2" && made=1; }; done
    [ $made = 1 ] || : >> "$want/$2"
    status ;;
again)
    same() { status | sed 's/ radio=[0-9]*//; s/ now=on,[a-z0-9]*/ now=on/'; }   # the first the network changes by itself; the second run does not know the other
    old=$(pid) before=$(same)
    [ -n "$old" ] || { echo "FAIL: it does not run"; exit 1; }
    kill -9 "$old"
    n=0
    until new=$(pid) && [ -n "$new" ] && [ "$new" != "$old" ]; do
        n=$((n + 1)); [ $n -lt 25 ] || { echo "FAIL: not run again after 25 s"; exit 1; }
        sleep 1
    done
    sleep 8
    after=$(same)
    echo "before: $before"; echo "after:  $after"
    [ "$before" = "$after" ] || bad=1
    verdict "killed and run again: the same as before" ;;
user)
    u=$(stat -f %u /dev/console)
    [ "$u" -gt 500 ] || { echo "FAIL: nobody is logged in"; exit 1; }
    as() { sudo -u "#$u" "$@"; }
    denied() { as "$@" 2>&1 | grep -q 'not permitted'; }   # any other refusal is the modem's gate, which the user has got to then
    what="reads kern.wuji_cell"; must as sysctl -n kern.wuji_cell
    what="reads what the menu shows"; must as cat "$db/now"
    what="may change the choice"; must as test -w "$want"
    what="cannot choose the card in the kernel"; must denied sysctl kern.wuji_cell_want=3
    what="cannot start the modem"; must denied sysctl kern.wuji_mpss=1
    what="cannot read the mark"; must not as cat "$db/mark"
    what="cannot write the mark"; must not as test -w "$db"
    verdict "the user's rights" ;;
cut)
    boot=$(sysctl -n kern.bootsessionuuid) trial=${2:?"which trial?"} n=0
    [ -n "$boot" ] || exit 1
    echo "cell-check: trial $trial of $boot" >> "$root/dev/console"
    while [ $n -lt 400 ]; do
        n=$((n + 1))
        "$tool" put "$db/cut" "$boot cut-$trial $n" || { echo "cell-check: trial $trial NOT WRITTEN $n" >> "$root/dev/console"; exit 1; }
        echo "cell-check: trial $trial landed $n" >> "$root/dev/console"
        sleep 0.1
    done
    echo "cell-check: nobody has reset the tablet" >> "$root/dev/console" ;;
landed)
    boot=$(sysctl -n kern.bootsessionuuid) trial=${2:?"which trial?"}
    set -- $("$tool" get "$db/cut")
    if [ $# != 3 ]; then set -- '' '' bad
    elif [ "$2" != "cut-$trial" ]; then set -- "$1" '' another-trial; fi
    echo "landed=$3 of=$1 now=$boot" ;;
web)   # as T118f's m2web.sh does it
    wifi=$(networksetup -listallhardwareports | grep -A1 Wi-Fi | sed -n 's/Device: //p')
    [ -n "$wifi" ] || { echo "FAIL: which one is Wi-Fi?"; exit 1; }
    case $(networksetup -getairportpower "$wifi") in *On) trap 'networksetup -setairportpower "$wifi" on' EXIT ;; esac
    networksetup -setairportpower "$wifi" off
    cell=$(ioreg -r -c WujiCell -l -w0 | sed -n 's/.*"BSD Name" = "\([a-z0-9]*\)".*/\1/p' | head -1)
    over() {   # the modem
        case $(networksetup -getairportpower "$wifi") in *": Off") ;; *) return 1 ;; esac
        [ -n "$cell" ] && [ "$(route -n get default 2> /dev/null | sed -n 's/^ *interface: //p')" = "$cell" ]
    }
    n=0
    until over; do
        n=$((n + 1)); [ $n -lt 8 ] || { echo "FAIL: Wi-Fi is not off, or the way out is not the modem's"; exit 1; }
        sleep 2
    done
    answers=0
    for u in https://www.apple.com https://www.baidu.com; do
        code=$(curl -m 12 -sS -o /dev/null -w '%{http_code}' $u 2> /dev/null); ended=$?
        echo "$u ${code:-none}, curl $ended"
        [ "$ended $code" != "0 200" ] || answers=$((answers + 1))
    done
    [ $answers -gt 0 ] && over || bad=1
    verdict "the web over the modem" ;;
*) sed -n '2,9p' "$0"; exit 64 ;;
esac
