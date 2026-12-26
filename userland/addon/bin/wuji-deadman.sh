#!/bin/sh
# When wuji-autoreset > 14400 (BootReset.c deadline > 14430), the kernel arms kern.wuji_deadman for 3600 s.
# launchd runs this every 10 minutes to extend it by an hour while WindowServer is alive.
args=$(/usr/sbin/sysctl -n kern.bootargs) || exit 0
case " $args " in *" wuji-sleep=1 "*|*" wuji-sleep=2 "*) exit 0;; esac
n=$(printf '%s\n' "$args" | /usr/bin/tr ' \t' '\n\n' | /usr/bin/sed -n 's/^wuji-autoreset=\([0-9][0-9]*\)$/\1/p' | /usr/bin/tail -1)
[ -n "$n" ] && [ "$n" -gt 14400 ] || exit 0
/usr/bin/pgrep -x WindowServer > /dev/null || { echo "$(/bin/date '+%F %T') no WindowServer"; exit 0; }
/usr/sbin/sysctl kern.wuji_deadman=3600 > /dev/null || echo "$(/bin/date '+%F %T') not armed"
