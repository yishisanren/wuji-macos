#!/system/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Android's first step on every start (post-fs-data.d): erase the owner stamp, so macOS stays locked until service.sh has checked the files.
# Only a block that carries the stamp's mark is written. service.sh runs this again with the argument "again".
# A block that could not be read for certain is a failure, never "no mark". A failed command inside a pipe does not stop the script,
# so whatever comes out of one is checked itself.
set -eu
BASE=/data/adb/wuji-owner
DEV=/dev/block/by-name/userdata
BOOT=$(cat /proc/sys/kernel/random/boot_id)
mark() { printf '%s %s\n' "$1" "$BOOT" > "$BASE/last" 2>/dev/null || true; }
mark clear:start
BLK=$(cat "$BASE/ref/stamp.block")
case $BLK in ''|*[!0-9]*) mark clear:bad-block; exit 1;; esac
M=b4a848693c21363685d66137c4cea57459310cba2f14f1753e49f98495722c18   # SHA-256 of "WUJISTMP"
E=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855   # SHA-256 of nothing
Z=ad7facb2586fc6e966c004d7d1d16b024f5805ff7cb47c7a85dabd8b48892ca7   # SHA-256 of 4096 zero bytes
mark clear:read
blockdev --flushbufs "$DEV" 2>/dev/null || true
H=$(dd if="$DEV" bs=4096 count=1 skip="$BLK" 2>/dev/null | {
  m=$(dd bs=8 count=1 2>/dev/null | sha256sum)
  n=$(wc -c)
  printf '%s %s\n' "${m%% *}" "${n##* }"
})
m=${H% *}
case $m in *[!0-9a-f]*|"$E") exit 1;; esac
[ "${#m}" -eq 64 ] && [ "${H##* }" = 4088 ] || exit 1
if [ "$m" = "$M" ]; then
  mark clear:zero
  dd if=/dev/zero of="$DEV" bs=4096 count=1 seek="$BLK" conv=notrunc,fsync 2>/dev/null
  blockdev --flushbufs "$DEV" 2>/dev/null || true
  [ "$(dd if="$DEV" bs=4096 count=1 skip="$BLK" 2>/dev/null | sha256sum | cut -c1-64)" = "$Z" ] || exit 1
  # Proof for the computer that erasing works this early. It stays until the guard is replaced.
  [ "${1:-}" = again ] || printf '%s\n' "$BOOT" > "$BASE/cleared"
fi
mark clear:ok
# Proof for the computer that the root manager ran this at the present start.
[ "${1:-}" = again ] || printf '%s\n' "$BOOT" > "$BASE/early"
