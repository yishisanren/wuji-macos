#!/bin/bash
# RAM-boot an iPadOS (or, with SET=macos, a macOS) image on the leased tablet and pull its logs. Needs PHONE_LEASE_TOKEN_FILE and ANDROID_SERIAL.
# usage: boot.sh BOOT_IMG LIMIT_SECONDS OUT_DIR      (LIMIT = wuji-autoreset + about 180)
# A trial image (build-image.sh STAGE=) gets the memory check of its own board checkout, one that knows this protocol, and none boots without the
# files that say what it is.
# Nothing is flashed. Refuses to boot unless the pinned files still have the block positions compiled into the kernel.
set -euo pipefail
PATH=$(dirname "$(realpath "$0")")/viamac:$PATH      # adb and fastboot of the computer the cable is in
R=${WUJI_ROOT:?}; IMG=$(realpath "$1"); LIMIT=$2; O=$3; S=${ANDROID_SERIAL:?lease the tablet first}
: "${PHONE_LEASE_TOKEN_FILE:?lease the tablet first}"
case ${SET:-ios} in
  ios) X=$R/out/extents; VROOT=wuji-vroot; V=$R/out/vud; ROOT=ipados27-root; FILES="ipados27-root wuji-data wuji-export wuji-vroot wuji-log wuji-con";;
  macos) X=$R/out/extents-macos; VROOT=macos-vroot; V=$R/out/vud-macos; ROOT=macos-root; FILES="macos-root macos-vroot macos-data0 macos-data1 macos-data2 macos-data3 wuji-export wuji-log wuji-con";;
  t417) X=$R/out/extents-t417; VROOT=macos-vroot; V=$R/out/vud-macos; ROOT=macos-root; FILES="macos-root macos-vroot t417-data0 wuji-export wuji-log wuji-con";;   # a trial Data disk, not the daily one
  *) echo "SET is ios, macos or t417"; exit 1;;
esac
# The block tables compiled into the image's kernel must be those of the files checked below.
python3 -I "$R/scripts/ios/check-image-tables.py" "$IMG" "${SET:-ios}" || exit 6
P=/data/local/tmp/pinfile; D=/dev/block/by-name/userdata
B=$R/build/src/UniXNU-wuji; I=$(dirname "$IMG"); KNOWS=()
if LC_ALL=C grep -qaE '^args = "([^"]* )?wuji-stage=' "$IMG" || [ -e "$I/board" ] || [ -e "$I/stage.json" ]; then    # each of the three alone says it is a trial image
  B=$(cat "$I/board") && [ -s "$I/stage.json" ] && [ -s "$B/scripts/wuji-memory-check.py" ] ||
    { echo "REFUSED: a trial image, and board or stage.json beside it, from build-image.sh STAGE=, is missing"; exit 6; }
  KNOWS=(--protocol=2)      # a check from before that word refuses it, and ours refuses a trial image without it
fi
W=$B/scripts
[ ! -e "$O" ] || { echo "$O exists"; exit 1; }
mkdir -p "$O"; exec > >(tee "$O/cycle.log") 2>&1
log() { echo "$(date +%T) $*"; }
su() { timeout "${T:-60}" adb -s "$S" exec-out "su -c '$*'"; }
fb() { timeout 120 fastboot -s "$S" "$@"; }
var() { fb getvar "$1" 2>&1 | tr -d '\r' | sed -n "s/^$1: *//p" | head -1; }
sha256sum "$IMG"
[ "$(su sha256sum $P | cut -c1-64)" = "$(sha256sum < $R/out/pinfile/pinfile | cut -c1-64)" ] || { log "pinfile differs"; exit 6; }
for f in $FILES; do
  su $P extents /data/unixnu/$f.img --json | cmp - "$X/$f.json" || { log "REFUSED: $f.img moved, the kernel's block table is stale"; exit 6; }
  su $P status /data/unixnu/$f.img | grep -q ': pinned ' || { log "REFUSED: $f.img is not pinned"; exit 6; }
done
[ "$(su "$P rawreadat /data/unixnu/$ROOT.img $D 0 4096 2>/dev/null" | sha256sum | cut -c1-64)" = "$(sha256sum < $X/$ROOT.manifest.bin | cut -c1-64)" ] ||
  { log "REFUSED: root manifest differs"; exit 6; }
[ "$(su "$P rawreadat /data/unixnu/$VROOT.img $D 0 4096 2>/dev/null" | sha256sum | cut -c1-64)" = "$(head -c 4096 $V/vroot.img | sha256sum | cut -c1-64)" ] ||
  { log "REFUSED: hash table manifest differs"; exit 6; }
log "block tables current"
# An image that uses the whole high bank: is that memory really free on this tablet, now? memory.json: what this start then has to show, for verdict.sh.
MEMORY_JSON=$O/memory.json python3 -I "$W/wuji-memory-check.py" "${KNOWS[@]}" --boot --serial "$S" "$IMG" || { log "REFUSED: memory map"; exit 6; }
Z=$(head -c 4096 /dev/zero | sha256sum | cut -c1-64)
for f in wuji-log wuji-con; do
  old=$(su "$P rawreadat /data/unixnu/$f.img $D 0 4096 2>/dev/null" | sha256sum | cut -c1-64)
  [ "$old" = "$Z" ] && continue
  head -c 4096 /dev/zero | timeout 60 adb -s "$S" shell -T "su -c '$P rawwriteat /data/unixnu/$f.img $D 0 $old --yes'"
  [ "$(su "$P rawreadat /data/unixnu/$f.img $D 0 4096 2>/dev/null" | sha256sum | cut -c1-64)" = "$Z" ] || { log "$f header not cleared"; exit 6; }
done
# The packer writes the random seed once: this boot gets one of its own. Sent to the other computer, if the cable is there, while Android still runs.
SEND=$R/out/boot-fresh.img; python3 -I "$R/scripts/ios/reseed.py" "$IMG" "$SEND" || { log "random seed as packed"; SEND=$IMG; }
fastboot stage "$SEND" || { log "the image did not get to the other computer: nothing is booted"; exit 6; }
adb -s "$S" shell sync
adb -s "$S" reboot bootloader
for _ in $(seq 90); do fastboot devices | grep -q "^$S" && break; sleep 1; done
fastboot devices | grep -q "^$S" || { log "no fastboot in 90 s"; exit 2; }
if [ "$(var product | tr A-Z a-z)" != wuji ] || [ "$(var unlocked)" != yes ]; then log "not an unlocked wuji"; fb reboot; exit 3; fi
fb boot "$SEND" || { log "fastboot boot refused"; fb reboot; exit 4; }
start=$(date +%s); log "sent"
while [ "$(timeout 15 adb -s "$S" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" != 1 ]; do
  [ $(($(date +%s) - start)) -lt "$LIMIT" ] || { log "Android not back in $LIMIT s: if unresponsive and no writes are in progress, hold Power and Volume Down together for at least 8 seconds to force power off, then release and start normally, then run pull.sh $O"; exit 5; }
  sleep 3
done
log "Android back after $(($(date +%s) - start)) s"
exec "$R/scripts/ios/pull.sh" "$O"
