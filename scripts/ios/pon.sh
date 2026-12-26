#!/bin/bash
# Why the tablet last went down, read on Android (read only). usage: pon.sh OUT_DIR   Run it before the next reboot: the records are rings.
# pon.txt: the PMIC PON log lines of dmesg; sdam-7x00.bin: the raw records from 0x40 on, where the driver allows reads (ocp-log 0x7076+6, alarm-log 0x7176+6, pon_log 0x7446/0x7546..0xbf)
set -uo pipefail
O=$1; S=${ANDROID_SERIAL:?}; mkdir -p "$O"
su() { timeout 40 adb -s "$S" exec-out "su -c '$*'"; }
su 'dmesg | grep -iE "PMIC PON log|PON reason|ocp|bcl|watchdog|reset reason"' > "$O/pon.txt"
su 'cat /sys/kernel/debug/ipc_logging/pmic_pon/log 2>/dev/null' > "$O/pon-ipc.txt"
su 'for d in /sys/bus/nvmem/devices/*; do echo "$d $(readlink -f $d)"; done' > "$O/nvmem.txt"
su 'for f in reset log hyp_log general; do for d in /proc/tzdbg /sys/kernel/debug/tzdbg; do [ -r $d/$f ] && { echo "== $d/$f"; timeout 5 cat $d/$f | tail -c 60000; }; done; done' > "$O/tzdbg.txt"
for a in 7000 7100 7400 7500; do
  d=$(tr -d '\r' < "$O/nvmem.txt" | grep "sdam@$a" | head -1 | cut -d' ' -f1)
  [ -n "$d" ] && su "dd if=$d/nvmem bs=1 skip=64 count=128 2>/dev/null" > "$O/sdam-$a.bin"
done
python3 -I "$(dirname "$0")/pon-decode.py" "$O"; wc -c "$O"/pon* "$O"/tzdbg.txt "$O"/sdam* 2>/dev/null; tail -20 "$O/pon.txt" | cut -c1-200
for a in 7000 7100; do [ -s "$O/sdam-$a.bin" ] && { echo -n "sdam-$a 0x76: "; xxd -s 0x36 -l 6 -p "$O/sdam-$a.bin"; }; done
su 'echo offset $(( $(date +%s) - $(cat /sys/class/rtc/rtc0/since_epoch) ))' | tee "$O/rtc-offset.txt"     # the same at every boot: wuji-rtc-offset
F=${WUJI_ROOT:?}/out/android-facts; [ -e "$F/done" ] || "$(dirname "$0")/android-facts.sh" "$F"     # once
F=${WUJI_ROOT:?}/out/android-facts-2; [ -e "$F/done" ] || "$(dirname "$0")/android-facts-2.sh" "$F"     # once
F=${WUJI_ROOT:?}/out/android-facts-2/fdt-memrsv.txt; [ -s "$F" ] || (umask 077; timeout 20 adb -s "$ANDROID_SERIAL" exec-out "su -c 'cat /sys/firmware/fdt'" | python3 -I -c 'import sys,struct; d=sys.stdin.buffer.read(); at=struct.unpack_from(">I",d,16)[0]
while 1:
 a,n=struct.unpack_from(">QQ",d,at); print(hex(a),hex(n)); at+=16
 if not a|n: break' > "$F")     # once: the bootloader memory reservation block, ends with 0x0 0x0
F=${WUJI_ROOT:?}/out/android-facts-2/sensor-frame.txt; [ -s "$F" ] || (umask 077; timeout 25 adb -s "$ANDROID_SERIAL" exec-out "su -c 'dumpsys sensorservice | grep -iE -A14 \"accelerometer\" | head -80; echo ---; dumpsys display | grep -iE \"installOrientation|mRotation|rotation \" | head -8; echo ---; dumpsys window | grep -iE \"mRotation=|mUserRotation|accel\" | head -8'" > "$F") || true     # once: the accelerometer's axes against the panel's
# What the port gives under Android, screen off: to compare with "wuji power:" of macOS
su 'for i in 1 2 3; do for p in usb battery wireless; do grep -hE "STATUS|TYPE|CURRENT|VOLTAGE|CAPACITY=|TEMP=|ONLINE" /sys/class/power_supply/$p/uevent | tr "\\n" " "; echo; done; dumpsys power | grep -m1 mWakefulness=; sleep 5; done; cat /sys/class/typec/port*/power_operation_mode' > "$O/charge.txt"
F=${WUJI_ROOT:?}/out/android-facts-2/ddr-stats.txt; [ -s "$F" ] || su 'D=/sys/kernel/debug; ls -d $D/*stat* $D/interconnect /sys/kernel/*stat* 2>/dev/null; S() { for f in $D/qcom_stats/* $D/qcom_stats/ddr_stats/*; do [ -f $f ] && { echo "== $f"; timeout 3 cat $f; }; done; }; S; sleep 15; echo "== 15 s later"; S; echo "== interconnect"; timeout 5 cat $D/interconnect/interconnect_summary | head -400' > "$F"     # once: DDR frequencies and bus votes under Android, to compare with kern.wuji_rpmh
# After a run of kern.wuji_ipa=2 or 3: did the reset clear our IPA firmware ("loaded successfully") or not ("already loaded")
su 'for f in /sys/kernel/debug/ipc_logging/ipa*/log; do [ -r $f ] && timeout 5 cat $f | grep -iE "fw|gsi.*(enabl|load|init)" | head -12; done; dmesg | grep -E "IPA FW loaded successfully|IPA FW is already loaded"; dmesg | grep -iE "ipa|gsi" | grep -iE "fail|error|timeout|smmu|fault" | head -30' > "$O/ipa.txt"; head -2 "$O/ipa.txt" | cut -c1-160
su 'cat /data/local/tmp/wuji-early-ipa.txt 2>/dev/null' > "$O/ipa-early.txt"; grep -m3 'IPA FW' "$O/ipa-early.txt" | cut -c1-160     # wuji-early-log.sh in /data/adb/service.d: dmesg keeps 36 s only
F=${WUJI_ROOT:?}/pad-dumps/20261223-ipam.ko; [ -s "$F" ] || (umask 077; su 'cat $(find /vendor_dlkm/lib/modules /vendor/lib/modules /system_dlkm/lib/modules -name ipam.ko 2>/dev/null | head -1)' > "$F") || true     # once: what the driver prints of its firmware
su 'ip -o link 2>/dev/null | grep -oE "(rmnet[^:@ ]*|v4-rmnet[^:@ ]*).*state [A-Z]*" | cut -c1-90; cat /sys/class/net/rmnet_ipa0/statistics/rx_packets' > "$O/rmnet.txt"     # the data path works: only names, states, a count
# After a run of kern.wuji_mpss=2 or 3: whether Android's own modem still finds its card and network (states only, no identities)
su 'for i in 1 2 3 4 5 6 7 8; do s=$(dumpsys telephony.registry | grep -oE "m(Voice|Data)RegState=[0-9]\\([A-Z_]*\\)" | sort | uniq -c | tr "\\n" " "); echo "$i: sim $(getprop gsm.sim.state) net $(getprop gsm.network.type) $s"; echo "$s" | grep -q "DataRegState=0" && break; sleep 5; done; ls /sys/bus/rpmsg/devices | cut -c1-60 | grep -i -E "mpss|modem" | head -40' > "$O/cell.txt"; tail -3 "$O/cell.txt"
F=${WUJI_ROOT:?}/pad-dumps/20261223-modem-pr.tar; [ -s "$F" ] || (umask 077; su 'cd /vendor/firmware_mnt/image && tar -cf - modem_pr modem_oem 2>/dev/null' > "$F") || true     # once: what the modem asks tqftp for
F=${WUJI_ROOT:?}/pad-dumps/20261223-vpu-cam.tar; [ -s "$F" ] || (umask 077; su 'tar -chf - /vendor/firmware/vpu40_1v.mbn /vendor/firmware/vpu40_2v.mbn $(find /vendor/lib64/camera /odm/lib64/camera /vendor/etc/camera /odm/etc/camera -name "*sc820acs*" -o -name "*s5kjns*" 2>/dev/null) 2>/dev/null' > "$F") || true     # once: the video core's firmware and the camera modules' register tables
"$(dirname "$0")/android-facts-3.sh" ${WUJI_ROOT:?}/out/android-facts-3 || true
"$(dirname "$0")/android-facts-4.sh" ${WUJI_ROOT:?}/out/android-facts-4 || true
"$(dirname "$0")/android-facts-5.sh" ${WUJI_ROOT:?}/out/android-facts-5 || true
F=${WUJI_ROOT:?}/out/android-facts-5/modem-lun.txt; [ -s "$F" ] || su 'readlink -f /sys/block/sdf/device; cat /sys/block/sdf/queue/logical_block_size; for n in modemst1 modemst2 fsg fsc; do echo $n $(readlink -f /dev/block/by-name/$n) $(blockdev --getsize64 /dev/block/by-name/$n); done' > "$F"     # once: where the modem's four partitions are (T118), names and sizes only
# Only when asked for (out/want-efs) and last, so that it is the newest: the modem's four storage partitions, for kern.wuji_mpss=3 (put-efs.sh sends and
# deletes them). In memory only; never printed, never kept.
if [ -e ${WUJI_ROOT:?}/out/want-efs ]; then (umask 077; D=/dev/shm/wuji-efs; mkdir -p $D
  for p in modemst1:fs1 modemst2:fs2 fsg:fsg fsc:fsc; do timeout 25 adb -s "$ANDROID_SERIAL" exec-out "su -c 'cat /dev/block/by-name/${p%:*}'" > $D/${p#*:}; done
  stat -c '%n %s' $D/*); fi
