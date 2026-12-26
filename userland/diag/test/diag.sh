#!/bin/sh
# Bring-up only: writes the state of the desktop to the kernel console (BootLog and the USB serial port).
# No addresses: "ether" and link-local lines are derived from the tablet's own seed.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec >/dev/console 2>&1
say() { echo "wdiag: $*"; }
shot() {
    u=$(stat -f %u /dev/console); f=/private/var/tmp/wdiag-$1
    [ "$u" -gt 500 ] || { say "shot $1: nobody logged in"; return; }
    launchctl asuser "$u" screencapture -x -t png "$f.png" 2>&1 | head -2
    [ -s "$f.png" ] || { say "shot $1: no image"; return; }
    sips -s format jpeg -s formatOptions 45 -Z 800 "$f.png" --out "$f.jpg" >/dev/null 2>&1
    say "shot $1 begin $(stat -f %z "$f.jpg")"
    base64 -b 100 -i "$f.jpg" | sed "s/^/wshot$1: /"
    say "shot $1 end"
    rm -f "$f.png" "$f.jpg"
}
state() {
    say "== $1: up $(sysctl -n kern.boottime | sed 's/.*} //') / console user $(stat -f %u /dev/console)"
    ps -axo pid,uid,etime,pcpu,rss,comm -r | head -28 | sed 's/^/wdiag: /'
    for p in WindowServer loginwindow Dock Finder ControlCenter SystemUIServer WallpaperAgent NotificationCenter "Setup Assistant"; do
        say "$p: $(pgrep -x "$p" | tr '\n' ' ')"
    done
    vm_stat | head -8 | sed 's/^/wdiag: /'; sysctl vm.swapusage vm.loadavg | sed 's/^/wdiag: /'
    df -h /System/Volumes/Data | sed 's/^/wdiag: /'
    ifconfig -a | grep -E '^[a-z]|inet ' | sed 's/^/wdiag: /'
    ls -t /Library/Logs/DiagnosticReports 2>/dev/null | head -12 | sed 's/^/wdiag: report /'
}
sleep 30; state 1; shot 1
system_profiler SPDisplaysDataType 2>&1 | sed 's/^/wdiag: /'
sleep 60; state 2; shot 2
log show --last 3m --style compact --predicate 'messageType >= error AND (process == "WindowServer" OR process == "loginwindow" OR process == "Dock" OR process == "Finder")' 2>/dev/null | tail -60 | cut -c1-300 | sed 's/^/wdiag: /'
sleep 120; state 3; shot 3
