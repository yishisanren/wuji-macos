#!/bin/bash
# shot.sh OUT.jpg [LONG-SIDE=1280]: the running macOS image's screen, landscape, over the USB console (UF: the console's log).
set -eu
cd "$(dirname "$0")/../.."
b=$(base64 -w0 scripts/macos/shot.js)
python3 -I scripts/ios/usbcon.py run "$UF" "test -s /var/tmp/shot.js || echo $b | base64 -d > /var/tmp/shot.js; osascript -l JavaScript /var/tmp/shot.js /var/tmp/shot.bmp; sips -r 90 -s format jpeg -s formatOptions 70 -Z ${2:-1280} /var/tmp/shot.bmp --out /var/tmp/shot.jpg >/dev/null 2>&1" 40
python3 -I scripts/ios/usbcon.py get "$UF" /var/tmp/shot.jpg "$1"
