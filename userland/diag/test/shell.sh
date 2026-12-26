#!/bin/sh
# Bring-up only: runs the lines the host sends over the USB serial port ("SEQ BASE64", see takeInput in package/WujiUsb.cpp).
# /dev/console is opened again for every line: an open one can be revoked at login, and then nothing runs any more.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec </dev/null >/dev/console 2>&1
echo "wsh: ready"
last=
while :; do
    l=$(ioreg -rd1 -c IOResources -k wuji-usb-line 2>/dev/null | sed -n 's/.*"wuji-usb-line" = "\(.*\)"$/\1/p')
    if [ -n "$l" ] && [ "$l" != "$last" ]; then
        last=$l
        exec >/dev/console 2>&1
        (n=${l%% *}; echo "wsh: begin $n"; echo "${l#* }" | base64 -d | /bin/sh 2>&1 | sed "s/^/wsh$n: /"; echo "wsh: end $n") &
    fi
    sleep 1
done
