#!/bin/bash
# On the tablet, as root:
#   alsd.sh status            what is there; fails when anything is
#   alsd.sh start [LUX ...]   runs wuji-alsd by hand, until stop or the next start of the tablet; LUX: no sensor, these values in turn, 10 s each
#   alsd.sh stop              ends that one
#   alsd.sh log               what the last one said
# At every start it runs by itself once an image's addon brings the plist in Library/LaunchDaemons, as for opd-unlockd. Nothing here installs it.
# Each can be given twice, and stops at the first thing that is not as expected. The curve the system learned and the switch stay as they are.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
name=org.unixnu.wuji-alsd
bin=${ROOT:-}/private/var/ngpu/bin
plist=${ROOT:-}/Library/LaunchDaemons/$name.plist
log=${ROOT:-}/var/log/wuji-alsd.err     # StandardErrorPath in the plist

fail() { echo "FAIL: $*" >&2; exit 1; }
look() {                                # job: its pid, "loaded" without one, or nothing. pids: of every wuji-alsd. No clear answer: the end.
    local rc=0 text
    text=$(launchctl print "system/$name" 2>&1) || rc=$?
    case $rc in
    0) job=$(sed -n 's/^[[:space:]]*pid = //p' <<< "$text") job=${job:-loaded}
        [[ $text == *"path = $plist"* ]] || job="$job from another plist" ;;
    113) job= ;;                        # could not find service
    *) fail "stopped here, launchctl print says $rc: $text" ;;
    esac
    rc=0
    pids=$(pgrep -x wuji-alsd 2>&1) || rc=$?
    [ $rc -le 1 ] || fail "stopped here, pgrep says $rc: $pids"
    there="job: ${job:-none}, running: ${pids:-none}, plist: $(if [ ! -e "$plist" ]; then echo none; elif cmp -s "$bin/$name.plist" "$plist"; then echo ours; else echo another; fi)"
}
nothing() { [ -z "$job$pids" ] && [ ! -e "$plist" ]; }
ended() { look; ! grep -qx "$1" <<< "$pids"; }
mark() { file=$1; : >> "$file"; from=$(wc -l < "$file"); }
since() { tail -n "+$((from + 1))" "$file"; }
opened() { since | grep 'service: open$' > /dev/null; }
within() {                              # SECONDS COMMAND ...: until it succeeds
    local n=$1; shift
    until "$@"; do [ $((n--)) -gt 0 ] || return 1; sleep 1; done
}

case "${1:-}" in
status) look; echo "$there"; nothing ;;
start)
    shift; look
    [ -z "$job$pids" ] || fail "nothing changed, there is one: $there"
    mark "$here/alsd.log"
    [ $# = 0 ] || set -- --fake "$@"
    (trap '' HUP; exec "$bin/wuji-alsd" "$@") < /dev/null >> "$file" 2>&1 &
    pid=$!
    echo $pid > "$here/alsd.pid"
    within 10 opened || { since; fail "no open service after 10 s"; }
    since
    ! ended $pid || fail "it has ended"
    echo "running as $pid" ;;
stop)
    pid=$(cat "$here/alsd.pid" 2> /dev/null) || pid=none
    if ended "$pid"; then echo "none started by hand"; exit 0; fi
    [ "$pid" != "${job%% *}" ] || fail "$pid is the one of every start"
    kill "$pid"
    within 10 ended "$pid" || fail "$pid is still running"
    echo "stopped $pid" ;;
log) look; [ -n "$job" ] || log=$here/alsd.log; tail -n 60 "$log" ;;
*) sed -n '2,/^set /p' "$0" | sed '$d'; exit 64 ;;
esac
