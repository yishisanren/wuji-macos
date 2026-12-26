#!/bin/sh
# Wi-Fi power and service state as System Settings sees it. No addresses.
osascript -l JavaScript /private/var/ngpu/test/cw.js "$@"
for f in preferences NetworkInterfaces; do echo "== $f"; plutil -convert json -o - /Library/Preferences/SystemConfiguration/$f.plist | tr ',' '\n' | grep -viE 'MACAddress|"[0-9A-Za-z+/]{8}="' | head -60; done
defaults read /Library/Preferences/com.apple.wifi.known-networks 2>/dev/null | grep -c SSID
