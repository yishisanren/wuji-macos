#!/bin/bash
# Write the macOS root image and hash tables into their own pinned files and compare what the flash holds. usage: write-macos.sh
export PHONE_LEASE_TOKEN_FILE=/tmp/wuji-macos-uefi.tok; S=${ANDROID_SERIAL:?}; cd ${WUJI_ROOT:?}; D=/dev/block/by-name/userdata; P=/data/local/tmp/pinfile
w() { adb -s $S shell -T "su -c '$P rawwrite /data/unixnu/$1.img $D all --yes'" < "$2"; a=$(sha256sum < "$2" | cut -c1-64); b=$(adb -s $S shell "su -c '$P rawhash /data/unixnu/$1.img $D $(stat -c %s "$2")'" | grep -oE '[0-9a-f]{64}' | head -1)
  [ "$a" = "$b" ] && echo "$1 READBACK OK $a" || echo "$1 READBACK MISMATCH $a $b"; date +%T; }
date +%T; w macos-vroot out/vud-macos/vroot.img; w macos-root work/macos-26C5035r/macos-root.img
adb -s $S shell -T "su -c 'head -c 1207959552 /dev/zero | $P rawwrite /data/unixnu/macos-data0.img $D 294912 --yes'"; echo "data head zeroed"; date +%T
