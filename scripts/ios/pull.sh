#!/bin/bash
# Pull and decode the last iPadOS run's logs from the pinned files. usage: pull.sh OUT_DIR
set -uo pipefail
R=${WUJI_ROOT:?}; O=$1; S=${ANDROID_SERIAL:?}; W=$R/build/src/UniXNU-wuji/scripts
su() { timeout 90 adb -s "$S" exec-out "su -c '$*'"; }
for f in log con; do su "/data/local/tmp/pinfile rawread /data/unixnu/wuji-$f.img /dev/block/by-name/userdata 2>/dev/null" > "$O/$f.bin"; done
adb -s "$S" shell 'getprop ro.boot.bootreason; getprop sys.boot.reason; getprop sys.boot.reason.last' > "$O/bootreason.txt"
su 'cat /sys/fs/pstore/* 2>/dev/null' > "$O/pstore.txt"
ANDROID_SERIAL=$S "$R/scripts/ios/pon.sh" "$O/pon" > "$O/pon-summary.txt" 2>&1
python3 -I "$W/wuji-log-read.py" "$O/con.bin" "$O/console-wuji.txt" > "$O/con-header.json"
if [ "$(head -c 8 "$O/log.bin" | tr -d '\0')" = SHLOG001 ]; then python3 -I "$W/read-sheng-log.py" --decode "$O/log.bin" --out "$O/decoded" > "$O/decode.txt" 2>&1; fi
ls -l "$O"; cat "$O/con-header.json" "$O/bootreason.txt"; tail -25 "$O/console-wuji.txt" 2>/dev/null
