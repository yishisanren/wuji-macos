#!/bin/sh
# Set next boot to macOS once WindowServer and loginwindow stay up as the same pair for 60 s.
e=$(/usr/sbin/sysctl -n kern.wuji_next 2>&1) || case "$e" in *"Input/output"*|*EIO*|*busy*|*EBUSY*) ;; *) exit 0;; esac
p=; n=0
while :; do
	w=$(/usr/bin/pgrep -x WindowServer 2>/dev/null)
	l=$(/usr/bin/pgrep -x loginwindow 2>/dev/null)
	if [ -n "$w" ] && [ -n "$l" ] && [ "$w:$l" = "$p" ]; then n=$((n + 1))
	elif [ -n "$w" ] && [ -n "$l" ]; then p="$w:$l"; n=0
	else p=; n=0; fi
	[ "$n" -eq 12 ] && break
	/bin/sleep 5
done
nl='
'
seen=$nl; i=0
while :; do
	e=$(/usr/sbin/sysctl kern.wuji_next=1 2>&1 >/dev/null)
	v=$(/usr/sbin/sysctl -n kern.wuji_next 2>&1) && [ "$v" = 1 ] && exit 0
	m=${e:-readback=$v}
	case "$seen" in *"$nl$m$nl"*) ;; *) printf 'wuji-next: %s\n' "$m"; seen="$seen$m$nl";; esac
	[ "$i" -eq 120 ] && exit 0
	i=$((i + 1)); /bin/sleep 5
done
