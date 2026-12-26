#!/bin/bash
# Send a small, non-secret file to the running image over the LAN (nc 5999). usage: put.sh LOG LOCAL REMOTE
set -uo pipefail
cd ${WUJI_ROOT:?}; L=$1 F=$2 R=$3
if [ -e out/usb-on-mac ]; then      # the tablet is in the Mac's network, not in this one
  bash ${WUJI_ROOT:?}/scripts/session/s.sh "cat > $R" 90 < "$F"      # up.sh has to have been run once
else
  IP=$(timeout 20 python3 -I scripts/ios/usbcon.py run "$L" "echo IP=\$(ipconfig getifaddr en0); (nc -l 5999 > $R </dev/null &); sleep 1" 15 | grep -aoE 'IP=[0-9.]+' | tail -1 | cut -c4-)
python3 -I -c 'import socket,sys
s=socket.create_connection((sys.argv[1],5999),20); s.settimeout(60); s.sendall(open(sys.argv[2],"rb").read()); s.shutdown(1); s.settimeout(5); s.recv(1); s.close()' "$IP" "$F"
fi
timeout 15 python3 -I scripts/ios/usbcon.py run "$L" "md5 -q $R" 10 | grep -aq "$(md5sum < "$F" | cut -c1-32)" && echo "sent $R" || { echo "MD5 differs: $R"; exit 1; }
