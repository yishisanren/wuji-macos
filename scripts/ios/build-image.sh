#!/bin/bash
# Pack kernel + root policies + Data seed + trust caches into a RAM-boot image. Nothing here touches the tablet.
# usage: build-image.sh KERNEL.macho ROOT-POLICIES.bin SEED.dbr OUT_DIR [NAME=VALUE ...]   (kernel arguments, replacing the board's)
# ADDON=DIR (gpuaddon.bin and owner-trust.bundle) adds the GPU addon and its trust caches.
# SET=macos builds the macOS 27.3 image (needs ADDON: the runtime step's addon and trust bundle).
# SET=t417 is macOS on the trial Data disk of T417; OUT_DIR/set says so to cycle.sh.
# DROP=NAME leaves out one of the board's own arguments (pandora_gpu_perf: the GPU then sets its frequency itself), DROP='(A|B)' several.
# STAGE=A..E packs a trial image of docs/2026-12-24-memory-16g.md with another board checkout, BOARD=DIR, and another built uefi-wuji, UEFI=DIR.
#   BOARD's memory check writes OUT_DIR/stage.json, what the image is to be, before it is packed; the image and boot.sh are held to that.
#   A has the device tree of build/src. D needs CHECKED=, what verdict.sh left of the C that passed: it keeps all that C did not check.
# The image holds values derived from this tablet's own seed: it stays local, mode 600.
set -euo pipefail
exec 9>/tmp/wuji-build-image.lock; flock 9   # one at a time: the runtime tree is rebuilt in place
R=${WUJI_ROOT:?}; . $R/build/env.sh
K=$(realpath "$1"); V=$(realpath "$2"); D=$(realpath "$3"); O=$(realpath -m "$4"); shift 4
U=$R/build/src/UniXNU; B=$R/build/src/UniXNU-wuji; FW=../uefi-wuji; FV=$R/build/src/uefi-wuji/Build/wujiPkg/DEBUG_CLANGPDB/FV
if [ -n "${STAGE:-}${BOARD:-}${UEFI:-}${CHECKED:-}" ]; then
  [ -n "${STAGE:-}" ] && [ -n "${BOARD:-}" ] && [ -n "${UEFI:-}" ] || { echo "error: a trial image needs STAGE=, BOARD= and UEFI="; exit 1; }
  there() { realpath -e "$1" || { echo "error: no $1" >&2; exit 1; }; }
  BOARD=$(there "$BOARD"); [ "$STAGE" = A ] || B=$BOARD
  FW=$(there "$UEFI"); FV=$FW/Build/wujiPkg/DEBUG_CLANGPDB/FV
  C=(python3 -I "$BOARD/scripts/wuji-memory-check.py" --protocol=2); set -- "$@" "wuji-stage=$STAGE"
  [ -z "${CHECKED:-}" ] || CHECKED=$(there "$CHECKED")
fi
case ${SET:-ios} in
  ios) PROFILE=ipados-27.0.1-24A446; W=$U/out/wuji/$PROFILE/wuji_ipados27;;
  macos|t417) PROFILE=macos-27.3-26C5035r; W=$U/out/wuji/$PROFILE/wuji_macos; : "${ADDON:?SET=macos needs ADDON}";;
  *) echo "SET is ios, macos or t417"; exit 1;;
esac
[ ! -e "$O" ] || { echo "$O exists"; exit 1; }
# A storage driver would let the menu itself write the tablet; the kernel is the only writer.
! grep -qiE '(Ufs|Sdcc)[A-Za-z]*Dxe' $FV/FVMAIN.inf || { echo "storage driver in firmware"; exit 1; }
# Safe set: no amplifiers, Wi-Fi, Bluetooth or GPU; Data is laid down fresh (iPadOS); the kernel resets by itself after 300 s.
A=(wuji-autoreset=300 data-reset=1 wuji-f=0x1 gpu-addon=0 wuji-gpu-metal=0 log-audio=0)
[ "${SET:-ios}" = ios ] || A=(wuji-autoreset=300 data-reset=0 wuji-f=0x1 log-audio=0)   # its Data is in use: check-image-tables.py lets no other data-reset through
[ "${STAGE:-A}" = A ] || unset 'A[-1]'   # log-audio=0 is the default anyway, and that board's line is full (1000 bytes)
ARGS=(); for a in "${A[@]}"; do for x in "$@"; do [ "${x%%=*}" = "${a%%=*}" ] && continue 2; done; ARGS+=(--kernel-arg "$a"); done
for x in "$@"; do ARGS+=(--kernel-arg "$x"); done
T=(--trust-cache $R/out/trust-24A446.bundle); TB=$R/out/trust-24A446.bundle
[ -z "${ADDON:-}" ] || { ADDON=$(realpath "$ADDON"); TB=$ADDON/owner-trust.bundle; T=(--owner-trust-cache "$TB" --gpu-addon "$ADDON/gpuaddon.bin"); }
umask 077; mkdir -p "$O" "$W/tree/build/sheng-source-storage"
cp "$V" "$W/tree/build/sheng-source-storage/root-policies.bin"
S=${WUJI_SEED_FILE:-$R/secrets/wuji-seed}; IFS= read -r UNIXNU_UNIQUE_CHIP_ID < "$S"; export UNIXNU_UNIQUE_CHIP_ID
if [ -n "${DROP:-}${CHECKED:-}" ]; then    # the same board, through links, with a board.toml of its own
  L=$(mktemp -d $R/build/src/drop.XXXXXX); trap 'gio trash "$L" || :' EXIT
  for f in $B/* $B/.git; do [ "$f" = "$B/board.toml" ] || ln -s "$f" "$L"/; done
  sed -E "${DROP:+s/\"$DROP=[^\"]*\", ?//g}" $B/board.toml > "$L/board.toml"
  [ -z "${DROP:-}" ] || ! cmp -s $B/board.toml "$L/board.toml" || { echo "the board has no $DROP"; exit 1; }
  [ -z "${CHECKED:-}" ] || { toml=$("${C[@]}" --keep --board "$L/board.toml" --checked "$CHECKED" 2>&1) || { echo "error: $toml"; exit 1; }; printf '%s\n' "$toml" > "$L/board.toml"; }
  B=$L
fi
[ -z "${STAGE:-}" ] || no=$("${C[@]}" --expect "$STAGE" --fd "$FV/SILICIUM_UEFI.fd" --kernel "$K" --board "$B/board.toml" ${CHECKED:+--checked "$CHECKED"} 2>&1 > "$O/stage.json") ||
  { echo "error: $no"; gio trash "$O"; exit 1; }
cd $U
./unixnu build payload -D $B --os $PROFILE --uefi $FW --kernel "$K" \
  "${T[@]}" --data-ramdisk "$D" "${ARGS[@]}"
./unixnu bootimg -D $B --os $PROFILE --uefi $FW --dtb $B/package/wuji.dtb --ramdisk $W/payload/payload.img -o "$O/boot.img"
cp $W/payload/*.json "$O/" 2>/dev/null || true
# what the image really carries
P=$W/payload/payload.img; ck() { local h; h=$(mcopy -n -i $P "::/EFI/UniXNU/Payloads/$1" - | sha256sum | cut -c1-64) && [ "$h" = "$(sha256sum < "$2" | cut -c1-64)" ] || { echo "error: $1 differs"; exit 1; }; echo "$1 ok"; }
python3 -I $R/scripts/ios/check-image-tables.py "$O/boot.img" "${SET:-ios}"
ck kernel.macho "$K"; ck kernel.macho.vroot "$V"; ck scratch-data.img "$D"; ck kernel.macho.trustcache "$TB"; [ -z "${ADDON:-}" ] || ck kernel.macho.gpuaddon "$ADDON/gpuaddon.bin"
mtype -i $P ::/EFI/UniXNU/unixnu.toml | grep '^args' | tee "$O/args.txt" | awk '{print length($0)-9 " bytes of arguments"}'
grep -oE '(wuji-f|gpu-addon|wuji-gpu-metal|data-reset|wuji-autoreset|log-audio|native-ufs-root|native-source-storage)=[^ "]*' "$O/args.txt"
# what is in the image against what it was to be. OUT_DIR/board: whose check boot.sh runs before it boots this image, and that all above passed
if [ -n "${STAGE:-}" ]; then
  echo "$BOARD" > "$O/board"
  no=$("${C[@]}" --image --fd "$FV/SILICIUM_UEFI.fd" "$O/boot.img" 2>&1 > "$O/memory.txt") || { echo "error: this image must not boot: $no"; exit 1; }
  cat "$O/memory.txt"
fi
[ "${SET:-ios}" != t417 ] || echo t417 > "$O/set"
(cd "$O" && sha256sum boot.img | tee SHA256SUMS && ls -la boot.img)
