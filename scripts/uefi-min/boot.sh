#!/bin/bash
# RAM-only test of the minimal UEFI image. Needs a valid `phone` lease (PHONE_LEASE_TOKEN_FILE, ANDROID_SERIAL) and the USB port on the left long edge (portrait).
# Only `fastboot getvar`, `boot` and `reboot` are used: nothing is flashed.
set -euo pipefail
R=${WUJI_ROOT:?}; O=${OUT:-$R/out/uefi-min}; IMG=$O/wuji-uefi-min-boot.img; S=${ANDROID_SERIAL:?lease the tablet first}
: "${PHONE_LEASE_TOKEN_FILE:?lease the tablet first}"
(cd $O && sha256sum -c --quiet SHA256SUMS)
L=$O/boot-$(date +%Y%m%d-%H%M%S).log; exec > >(tee "$L") 2>&1
fb() { timeout 60 fastboot -s "$S" "$@"; }
var() { fb getvar "$1" 2>&1 | tr -d '\r' | sed -n "s/^$1: *//p" | head -1; }
adb -s "$S" reboot bootloader
for _ in $(seq 60); do fastboot devices | grep -q "^$S" && break; sleep 1; done
fastboot devices | grep -q "^$S" || { echo "no fastboot in 60 s: use the USB port on the left long edge; if unresponsive and no writes are in progress, hold Power and Volume Down together for at least 8 seconds to force power off, then release and start normally"; exit 2; }
p=$(var product); u=$(var unlocked)
echo "product=$p unlocked=$u slot=$(var current-slot) max-download=$(var max-download-size)"
if [ "${p,,}" != wuji ] || [ "$u" != yes ]; then echo "not an unlocked wuji: back to Android without booting"; fb reboot; exit 3; fi
fb boot "$IMG" || { echo "fastboot boot refused"; fb reboot; exit 4; }
echo "sent; expect the menu, then a cold reset"
date +"sent-at %s"
# the adb wrapper errors out instead of waiting while the device is away
back() { for _ in $(seq 90); do [ "$(timeout 5 adb -s "$S" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && return; sleep 2; done; return 1; }
back || { echo "Android not back in 180 s: if unresponsive and no writes are in progress, hold Power and Volume Down together for at least 8 seconds to force power off, then release and start normally"; exit 5; }
echo "Android is back"
