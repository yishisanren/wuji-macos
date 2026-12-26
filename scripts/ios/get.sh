#!/bin/bash
# Fetch a small, non-secret file from the running image over the LAN (nc 5998). usage: get.sh LOG REMOTE LOCAL
set -uo pipefail
cd "$(dirname "$0")/../.."; L=$1 R=$2 O=$3
N="(nc -l 5998 < $R >/dev/null 2>&1 &); sleep 1"; [ ! -e out/usb-on-mac ] || N=:
OUT=$(timeout 20 python3 -I scripts/ios/usbcon.py run "$L" "echo IP=\$(ipconfig getifaddr en0); echo SUM=\$(shasum -a 256 $R | cut -c1-64); $N" 15)
IP=$(grep -aoE 'IP=[0-9.]+' <<<"$OUT" | tail -1 | cut -c4-); SUM=$(grep -aoE 'SUM=[0-9a-f]{64}' <<<"$OUT" | tail -1 | cut -c5-)
[ "$IP" ] && [ "$SUM" ] || { echo "no address or no file" >&2; exit 1; }
if [ -e out/usb-on-mac ]; then      # the tablet is in the Mac's network, not in this one
  bash ${WUJI_ROOT:?}/scripts/session/s.sh "cat $R" 90 < /dev/null > "$O"      # up.sh has to have been run once
else timeout 60 python3 -I -c "import socket,sys,shutil; s=socket.create_connection((sys.argv[1],5998),20); shutil.copyfileobj(s.makefile(\"rb\"),open(sys.argv[2],\"wb\"))" "$IP" "$O"; fi
[ "$(sha256sum "$O" | cut -c1-64)" = "$SUM" ] && echo "got $O" || { echo "broken: $(stat -c %s "$O") bytes" >&2; exit 2; }
