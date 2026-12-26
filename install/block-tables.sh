#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# usage: WUJI_ROOT=/your/workspace install/block-tables.sh EXTENTS_DIR VUD_DIR
# Puts your tablet's block tables into the driver repository, in place of the placeholder patches/xnu-12377/macos-0081-wuji-extents.patch.
#   EXTENTS_DIR   the JSON files of "pinfile extents FILE --json"
#   VUD_DIR       what wuji-vud.py made from them
# Run "unixnu fetch" first: this takes Apple's XNU source from there, puts on every patch that comes before the tables, and has
# scripts/gen-extent-patch.py write the tables on top.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
ext=$(realpath "${1:?EXTENTS_DIR}") vud=$(realpath "${2:?VUD_DIR}")
src=${WUJI_ROOT:?}/build/src last=macos-0081-wuji-extents.patch
profile=$src/UniXNU/profiles dev=$src/UniXNU-wuji/patches/xnu-12377
feed=("$src"/UniXNU/out/feeds/xnu-*/)
[ ${#feed[@]} = 1 ] && [ -d "${feed[0]}" ] || { echo "no XNU source, or more than one, in $src/UniXNU/out/feeds: run unixnu fetch"; exit 1; }

tree=$(mktemp -d "$WUJI_ROOT/build/xnu-tables.XXXXXX")
git -c advice.detachedHead=false clone -q --shared "${feed[0]}" "$tree"
patches() {       # the four series of board.toml, in its order
    local series line
    for series in "$profile/arch/arm64e/patches/xnu/series" "$dev/pre-os-series" \
                  "$profile/os/macos-27.3-26C5035r/patches/xnu/series" "$dev/macos-series"; do
        while read -r line _; do
            case $line in
                ''|'#'*) ;;
                arch:*) echo "$profile/arch/arm64e/${line#arch:}" ;;
                *) echo "$(dirname "$series")/$line" ;;
            esac
        done < "$series"
    done
}
n=0 found=
while read -r p; do
    [ "${p##*/}" != "$last" ] || { found=1; break; }
    git -C "$tree" apply "$(realpath "$p")"
    n=$((n + 1))
done < <(patches)
[ -n "$found" ] || { echo "$last is not in macos-series"; exit 1; }
git -C "$tree" add -A
git -C "$tree" -c user.name=wuji -c user.email=wuji@localhost commit -q -m base
python3 -I "$here/scripts/gen-extent-patch.py" "$ext" "$vud" "$tree" "$tree.patch" macos-root
mv "$tree.patch" "$dev/$last"
echo "$n patches, then your tables: $dev/$last"
echo "$tree is not needed any more"
