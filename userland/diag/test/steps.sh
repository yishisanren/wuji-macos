#!/bin/sh
# steps.sh [ROOT]: the screen sizes the Displays settings offer (steps.plist). WindowServer reads the file when it starts, so a new one counts from the
# next start on. Without wuji-fb-scale=2 the display driver allows no scaling and WindowServer drops the steps.
here=$(cd "$(dirname "$0")" && pwd); keep=${1:-}/private/var/db/wuji-steps
f=${1:-}/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-610/DisplayProductID-756e6b6e
[ ! -e "$keep/off" ] || { echo "wuji-steps: switched off by mode.sh rescue"; exit 0; }
cmp -s "$here/steps.plist" "$f" && exit 0
plutil -lint "$here/steps.plist" > /dev/null || { echo "wuji-steps: steps.plist is damaged, nothing changed"; exit 1; }
mkdir -p "$keep" "${f%/*}" || exit 1
[ ! -e "$f" ] || cp -p "$f" "$keep/before-$(date +%Y%m%d-%H%M%S)" || exit 1
cp "$here/steps.plist" "$keep/new" && chmod 644 "$keep/new" && cmp -s "$here/steps.plist" "$keep/new" && mv -f "$keep/new" "$f" || { echo "wuji-steps: not installed"; exit 1; }
echo "wuji-steps: installed, from the next start on"
