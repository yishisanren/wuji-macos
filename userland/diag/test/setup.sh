#!/bin/sh
# First start of a new Data volume: what a Mac's setup would have asked, and the tablet's screen (landscape, 1280 x 800 points at 2x).
PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec >/dev/console 2>&1
pmset -a sleep 0 disksleep 0 standby 0 powernap 0   # nothing wakes the tablet from system sleep yet
done=/private/var/db/.wuji-setup
[ -e $done-display ] || { pmset -a displaysleep 10 && touch $done-display; }   # once: what the user sets later stays
sysctl -N kern.vt_paravirt >/dev/null 2>&1 && sysctl kern.wuji_video=1 >/dev/null 2>&1 && sysctl kern.vt_paravirt=1 >/dev/null 2>&1 || echo "wuji-setup: no video core, films are decoded in software"
/bin/sh "$(dirname "$0")/steps.sh"
[ -e $done ] && exit 0
defaults write /Library/Preferences/com.apple.keyboardtype keyboardtype -dict 0-0-0 -int 40 1-1575-0 -int 40   # ANSI: no Keyboard Setup Assistant
ln -sf /var/db/timezone/zoneinfo/Asia/Shanghai /etc/localtime
while u=$(stat -f %u /dev/console); [ "$u" -le 500 ] || ! pgrep -x Dock >/dev/null; do sleep 2; done
sleep 3
as() { launchctl asuser "$u" sudo -u "#$u" osascript -l JavaScript "$@" 2>&1 | grep -v ATTENTION | sed 's/^/wuji-setup: /'; }
as /private/var/ngpu/test/displaymode.js 800 1280 1600 2560
as /private/var/ngpu/test/rotate.js 90
user() { launchctl asuser "$u" sudo -u "#$u" "$@"; }
user defaults write -g NSTableViewDefaultSizeMode -int 3   # large sidebar rows
user defaults write com.apple.dock tilesize -int 56
user defaults write com.apple.dock persistent-apps -array-add '<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>/Applications/Rotate Screen.app</string><key>_CFURLStringType</key><integer>0</integer></dict></dict></dict>'
killall Dock
killall KeyboardSetupAssistant 2>/dev/null
touch $done
echo "wuji-setup: done"
