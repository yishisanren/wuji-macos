#!/bin/bash
# On the tablet, as root, somebody logged in and the screen unlocked:
#   probe.sh who              which programs have windows, and whether they bring Flutter
#   probe.sh auto             35 s, nobody needed
#   probe.sh touch            two minutes of a user's fingers, told on the screen
#   probe.sh follow BUNDLE    a minute in which two fingers scroll that program's windows
# Installs nothing and changes no setting. Everything it makes goes with the process: listening, the wheel, the window. scroll-probe.log, here, has what it said.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bin=${BIN:-/private/var/ngpu/bin/scroll-probe}
log=$here/scroll-probe.log
fail() { echo "FAIL: $*" >&2; exit 1; }
case "${1:-} $#" in "who 1" | "auto 1" | "touch 1" | "follow 2") ;; *) fail "probe.sh who | auto | touch | follow BUNDLE" ;; esac
[ "$(id -u)" = 0 ] || fail "needs root, for the simulated taps"
[ -x "$bin" ] || fail "no $bin"
uid=$(stat -f %u /dev/console) || fail "whose screen is it?"
[ "$uid" != 0 ] || fail "nobody is logged in"
! pgrep -x scroll-probe > /dev/null || fail "one is running"
echo "== $(date '+%F %T') $*" | tee -a "$log"
launchctl asuser "$uid" sudo -u "#$uid" "$bin" "$@" 2>&1 | while IFS= read -r l; do
    case $l in
    "tap "*) sysctl "kern.wuji_tap=${l#tap }" > /dev/null 2>&1 || echo "simulated tap refused: a finger is on the screen, or wuji-f lacks 0x10000000" | tee -a "$log" ;;
    *) printf '%s\n' "$l" | tee -a "$log" ;;
    esac
done
rc=${PIPESTATUS[0]}
case $rc in 0 | 1) ;; 137) echo "killed at the start: its hash is not in the trust bundle" ;; 142) echo "ended by its own alarm" ;; esac | tee -a "$log"
sleep 1
left=
! pgrep -x scroll-probe > /dev/null || left="a scroll-probe is still running"
! hidutil list | grep 'Wuji Scroll Probe' > /dev/null || left="${left:+$left, }the wheel is still there"
[ -z "$left" ] || rc=1
echo "left behind: ${left:-nothing}" | tee -a "$log"
echo "== exit $rc" | tee -a "$log"
exit "$rc"
