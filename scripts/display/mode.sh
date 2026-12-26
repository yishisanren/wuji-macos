#!/bin/bash
# On the tablet's macOS, as root (run.sh sends it). The sizes of the tablet's own screen:
#   mode.sh list                                every mode against what must be there, the scaling limits, what is saved
#   mode.sh try W H [SECONDS] [stuck|exit]      shows W x H points at 2x for 15 s, at the refresh rate in use. Nothing is saved, so a restart also ends it. stuck: the process that
#                                               holds the mode stops answering; exit: it is killed at once. Both must end in the old mode
#   mode.sh try W H SECONDS run COMMAND...      holds it while COMMAND runs, SECONDS at most
#   mode.sh rescue                              takes our steps away and saves 1280 x 800 at 2x and 120 Hz for the user. ok: both changes were taken, and the settings have it
#   mode.sh resume                              puts the steps back, for the next start
T=$(cd "$(dirname "$0")" && pwd); L=org.unixnu.mode-guard; K=/private/var/db/wuji-steps
F=/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-610/DisplayProductID-756e6b6e
u=$(stat -f %u /dev/console)
js() { launchctl asuser "$u" sudo -u "#$u" osascript -l JavaScript "$T/mode.js" "$@" 2>&1 | grep --line-buffered -v ATTENTION; }
mode() { local m; m=$(js now); echo "${m% turned*}"; }       # turning the tablet meanwhile is no other mode
die() { echo "RESULT: FAILED, $*"; exit 1; }
step() { local i r; for i in 1 2 3; do r=$(js "$@"); echo "$*: $r"; [ "$r" = "returned 0,0,0, now $2x$3 px $4x$5 @$6" ] && return; sleep 2; done; die "$1 $2 $3 was not taken"; }   # 1014: the screen is dark
user() { [ "$u" -ge 500 ] || die "nobody is logged in"; }
P1=/Library/Preferences/com.apple.windowserver.displays.plist P2=Library/Preferences/ByHost/com.apple.windowserver.displays.*.plist; P="$P1 /Users/*/$P2" P2=/Users/$(id -un "$u")/$P2
saved() { for f in $P; do
	[ -e "$f" ] && plutil -p "$f" | grep -E '"(Wide|High|Scale|Hz)"' | tr -d ' "' | sed 's/=>/ /' | sort | uniq -c | tr -s ' \n' ' '; echo; done; }   # sizes only, no names
case $1 in
list)
	user; b=$(sysctl -n kern.bootargs | tr ' ' '\n'); echo "boot argument: $(grep '^wuji-fb-scale=' <<< "$b" || echo 'no wuji-fb-scale')"
	r=$(sed -n 's/^wuji-rates=//p' <<< "$b" | head -1); hz=(120); if ((r & 32)); then ((r & 2)) && hz+=(144); ((r & 4)) && hz+=(165); ((r & 8)) && hz+=(60); fi     # kRates and kOffered of WujiDisplayStandby.cpp
	echo "refresh rates to be there: ${hz[*]} (wuji-rates=${r:-none})"
	p=$(ioreg -r -d 1 -c NativeLegacyDisplay -l -w0 | grep '"IOMFBScalingLimits"'); max=$(sed 's/.*MaxScale"=\([0-9]*\).*/\1/' <<< "$p"); min=$(sed 's/.*MinScaleFraction"=\([0-9]*\).*/\1/' <<< "$p")
	echo "scaling limits: up to $max times larger, down to 1/$min"; [ -n "$max" ] && [ -n "$min" ] || die "the display driver publishes no limits"
	cmp -s "$T/steps.plist" "$F" && echo "steps file: ours" || echo "steps file: none, or not the one we ship"
	echo "saved: $(saved | tr '\n' ';')"
	js list "$max" "$min" "$F" "${hz[@]}" ;;
try)
	user; W=$2 H=$3 S=${4:-15} how=${5:-}; [ "$W" -gt 0 ] && [ "$H" -gt 0 ] && [ "$S" -gt 0 ] || die "try W H [SECONDS]"
	old=$(mode); want=$(js find "$W" "$H"); before=$(saved)
	case $old in *x*' px '*) ;; *) die "cannot read the mode: $old";; esac; case $want in *x*' px '*) ;; *) die "$W x $H: $want";; esac
	O=$T/try-$(date +%m%d-%H%M%S); mkdir "$O" && echo "$old" > "$O/old" || die "cannot write $O"
	cat > "$O/job.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>$L</string><key>ProcessType</key><string>Interactive</string><key>RunAtLoad</key><true/>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$T/mode.sh</string><string>guard</string><string>$O</string><string>$S</string></array></dict></plist>
P
	chmod 644 "$O/job.plist"; launchctl bootout "system/$L" 2>/dev/null; launchctl bootstrap system "$O/job.plist"
	for i in {1..50}; do [ -e "$O/armed" ] && break; sleep 0.1; done; [ -e "$O/armed" ] || die "the guard did not start, so nothing was changed"
	caffeinate -d -u -t $((S + 30)) > /dev/null 2>&1 & c=$!
	js hold "$S" "$want" > "$O/hold.txt" 2>&1 &
	for i in {1..10}; do now=$(mode); [ "$now" = "$want" ] && break; sleep 0.5; done; later=$now
	echo "was $old, wanted $want, is $now; the call $(cat "$O/hold.txt")"
	if [ "$now" != "$want" ]; then touch "$O/end"
	elif [ "$how" = stuck ]; then pkill -STOP -f 'mode.js hold'; echo "the process is stopped, the guard must end it"
	elif [ "$how" = exit ]; then pkill -9 -f 'mode.js hold'; sleep 2; echo "2 s after the process was killed: $(mode)"; touch "$O/end"
	elif [ "$how" = run ]; then shift 5; "$@"; later=$(mode); echo "after the command: $later"; touch "$O/end"
	else sleep 3; later=$(mode); echo "3 s later: $later"; osascript -l JavaScript "$T/shot.js" "$O/shot.bmp" && sips -r 90 -s format jpeg "$O/shot.bmp" --out "$O/shot.jpg" > /dev/null && echo "SHOT $O/shot.jpg"; fi
	for ((i = 0; i < S + 120; i++)); do [ -e "$O/done" ] && break; sleep 1; done
	kill $c 2>/dev/null; launchctl bootout "system/$L" 2>/dev/null
	after=$(saved); [ "$after" = "$before" ] && echo "saved settings: unchanged" || printf 'saved settings: CHANGED, from\n%s\nto\n%s\n' "$before" "$after"
	r=$(cat "$O/done" 2>/dev/null); case $r in back*) ;; *) die "${r:-the guard has not reported}";; esac
	[ "$now" = "$want" ] && [ "$later" = "$want" ] || die "the mode was $now and then $later; $r"
	[ "$after" = "$before" ] || die "something was saved; $r"
	echo "RESULT: ok, $r" ;;
guard)	# launchd runs this, so it needs neither the SSH session nor the process that holds the mode
	O=$2 old=$(cat "$2/old"); touch "$O/armed"
	for ((i = 0; i < $3 * 2; i++)); do [ -e "$O/end" ] && break; sleep 0.5; done
	pkill -9 -f 'mode.js hold'; r=
	for i in 1 2 3 4; do sleep 1; [ "$(mode)" = "$old" ] && { r="back to $old by itself"; break; }; done
	[ -n "$r" ] || { js set "$old"; [ "$(mode)" = "$old" ] && r="back to $old, but only after the guard asked for it"; }
	echo "${r:-the mode is '$(mode)', not $old: restart the tablet}" > "$O/done.new"; mv "$O/done.new" "$O/done" ;;
rescue)
	mkdir -p "$K" && touch "$K/off" || die "cannot write $K"      # steps.sh leaves the file alone from now on
	if [ -e "$F" ]; then mv "$F" "$K/taken-$(date +%Y%m%d-%H%M%S)" || die "cannot move $F"; echo "our steps are in $K now"; else echo "there was no steps file"; fi
	echo "next: start with wuji-fb-scale=1, or with an image without that argument, and run this again there"
	user; caffeinate -d -u -t 80 > /dev/null 2>&1 & c=$!; trap 'kill $c 2>/dev/null' EXIT; sleep 1
	step set 2560 1600 2560 1600 120; step keep 1280 800 2560 1600 120         # 1x first, so that the second one is a change: else nothing is written
	for i in 1 2 3; do sleep 2; k=$(js kept 1280 800 120 $P1 $P2); [[ $k = ok* ]] && break; done
	now=$(mode); echo "saved: $(saved | tr '\n' ';')"; echo "saved for the tablet's own screen: $k"
	[ "$now" = "1280x800 px 2560x1600 @120" ] || die "the mode is $now"; [[ $k = ok* ]] || die "the settings do not have it: $k"; echo "RESULT: ok, $now" ;;
resume)
	[ ! -e "$K/off" ] || mv "$K/off" "$K/on-$(date +%Y%m%d-%H%M%S)"; sh "$T/steps.sh" && cmp -s "$T/steps.plist" "$F" && echo "RESULT: ok, from the next start on" || die "the steps file is not in place" ;;
*) sed -n 2,10p "$0"; exit 2 ;;
esac
