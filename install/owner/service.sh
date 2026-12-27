#!/system/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Android's late step on every start (service.d): erase the stamp again, check every fixed file of this installation, and only then stamp the disk.
# Any failure ends here with the disk unstamped; "last" keeps the step it stopped at.
# A failed command inside a pipe, a test or a "for" list does not stop the script. So values are taken one by one, and sha() gives a full digest or fails.
set -eu
export LC_ALL=C
BASE=/data/adb/wuji-owner
REF=$BASE/ref
DATA=/data/unixnu
DEV=/dev/block/by-name/userdata
PIN=$BASE/pinfile
CON=$DATA/wuji-con.img
OFF=33550336      # block 8191 of wuji-con.img
TMP=$BASE/.block
BOOT=$(cat /proc/sys/kernel/random/boot_id)
mark() { printf '%s %s\n' "$1" "$BOOT" > "$BASE/last" 2>/dev/null || true; }
flush() { blockdev --flushbufs "$DEV" 2>/dev/null || true; }
sha() {
  s=$(sha256sum) || return 1
  s=${s%% *}
  case $s in *[!0-9a-f]*) return 1;; esac
  [ "${#s}" -eq 64 ] || return 1
  printf '%s\n' "$s"
}
exec 8<"$BASE"
# Another copy is at work, its result counts. Or there is no flock at all, and the computer has to be told.
flock -n 0 <&8 || { [ $? -lt 126 ] || mark svc:no-flock; exit 1; }
sh /data/adb/post-fs-data.d/wuji-owner-clear.sh again
mark svc:ref
HAVE=$(cat "$REF"/* | sha)
WANT=$(cat "$BASE/ref.sha256")
[ "$HAVE" = "$WANT" ] || exit 1
FILES=$(cat "$REF/files")
[ -n "$FILES" ] || exit 1
mark svc:thresh
DM=$(readlink -f /dev/block/mapper/userdata)
T=/sys/fs/f2fs/${DM##*/}/gc_pin_file_thresh      # above it, f2fs unpins a file its cleaner could not move
printf '65535\n' > "$T"
[ "$(tr -d ' \t\r\n' < "$T")" = 65535 ] || exit 1
for f in $FILES; do
  mark "svc:$f"
  S=$("$PIN" status "$DATA/$f.img")
  case $S in *': pinned '*) ;; *) exit 1;; esac
  "$PIN" extents "$DATA/$f.img" --json > "$TMP"
  cmp -s "$TMP" "$REF/$f.json" || exit 1
done
flush
for f in macos-root macos-vroot; do
  mark "svc:$f:first-block"
  "$PIN" rawreadat "$DATA/$f.img" "$DEV" 0 4096 > "$TMP" 2>/dev/null
  HAVE=$(sha < "$TMP")
  WANT=$(cat "$REF/$f.sha256")
  [ "$HAVE" = "$WANT" ] || exit 1
done
mark svc:head
flush
dd if="$DEV" bs=4096 count=1 2>/dev/null > "$TMP"      # not of=, which might leave the block before in the file
[ "$(wc -c < "$TMP" | tr -d ' \t\r\n')" = 4096 ] || exit 1
HEAD=$(sha < "$TMP")
mark svc:stamp
"$PIN" rawreadat "$CON" "$DEV" "$OFF" 4096 > "$TMP" 2>/dev/null
OLD=$(sha < "$TMP")
TABLE=$(cat "$REF/table.sha256")
sh "$BASE/stamp.sh" "$TABLE" "$HEAD" > "$TMP"
NEW=$(sha < "$TMP")
"$PIN" rawwriteat "$CON" "$DEV" "$OFF" "$OLD" --yes < "$TMP" > /dev/null
flush
"$PIN" rawreadat "$CON" "$DEV" "$OFF" 4096 > "$TMP" 2>/dev/null
HAVE=$(sha < "$TMP")
[ "$HAVE" = "$NEW" ] || exit 1
mark svc:ok
