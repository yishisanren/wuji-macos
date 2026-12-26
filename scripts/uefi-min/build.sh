#!/bin/bash
# Pack the minimal wuji UEFI test image: firmware + menu that cold-resets after MENU_TIMEOUT (20) s. No kernel, no storage driver.
set -euo pipefail
R=${WUJI_ROOT:?}; . $R/build/env.sh; O=${OUT:-$R/out/uefi-min}; T=${MENU_TIMEOUT:-20}; P=$O/menu.fat; mkdir -p $O
rm -f $P; mformat -C -F -T 81920 -v WUJITEST -N 57554a49 -i $P ::
E=$(mktemp -d); trap 'rm -rf "$E"' EXIT; cp -r $R/scripts/uefi-min/EFI "$E/"
sed -i "s/^timeout = .*/timeout = $T/; s/in 20 s/in $T s/" "$E/EFI/UniXNU/unixnu.toml"
mcopy -i $P -s -Q -m "$E/EFI" ::/
mtype -i $P ::/EFI/UniXNU/unixnu.toml | tee /dev/stderr | cmp - "$E/EFI/UniXNU/unixnu.toml"
FV=$R/build/src/uefi-wuji/Build/wujiPkg/DEBUG_CLANGPDB/FV
# A storage driver would make this image able to write the tablet: refuse to pack it.
! grep -qiE '(Ufs|Sdcc)[A-Za-z]*Dxe' $FV/FVMAIN.inf || { echo "storage driver in firmware"; exit 1; }
cd $R/build/src/UniXNU
./unixnu bootimg --uefi ../uefi-wuji --dtb ../UniXNU-wuji/package/wuji.dtb --ramdisk $P -o $O/wuji-uefi-min-boot.img
(cd $O && sha256sum wuji-uefi-min-boot.img menu.fat > SHA256SUMS && cat SHA256SUMS)
