#!/bin/bash
# usage: make-addon.sh PLUGIN_DIR OUT_DIR   (PLUGIN_DIR holds NativeAdrenoMetal.bundle as signed on the Mac)
# Packs the GPU addon and the trust bundle for it; the CDHashes are computed here from the signed files. Local only.
set -euo pipefail
R=${WUJI_ROOT:?}; U=$R/build/src/UniXNU
P=$(realpath "$1"); O=$(realpath -m "$2"); [ ! -e "$O" ] || { echo "$O exists"; exit 1; }; mkdir -p "$O"
ADRENO_PLUGIN_DIR=$P python3 -IB $U/scripts/make-gpu-addon.py --publish --no-daemon "$O/gpuaddon.bin"
python3 -IB - "$P"/NativeAdrenoMetal.bundle/{NativeAdrenoMetal,libvulkan_freedreno.dylib} > "$O/cdhashes.txt" <<'P'
import hashlib, struct, sys
for path in sys.argv[1:]:
    d = open(path, 'rb').read()
    magic, _, sub, _, n = struct.unpack_from('<5I', d)
    assert magic == 0xFEEDFACF and sub & 0xFF == 2, f'{path}: not a thin arm64e Mach-O'
    at, sig = 32, None
    for _ in range(n):
        cmd, size = struct.unpack_from('<II', d, at)
        if cmd == 0x1D: sig = struct.unpack_from('<I', d, at + 8)[0]
        at += size
    assert sig, f'{path}: unsigned'
    blobs = struct.unpack_from('>I', d, sig + 8)[0]
    cds = []
    for i in range(blobs):
        off = sig + struct.unpack_from('>I', d, sig + 16 + 8 * i)[0]
        m, length = struct.unpack_from('>II', d, off)
        if m == 0xFADE0C02: cds.append((off, d[off:off + length]))
    assert len(cds) == 1, f'{path}: {len(cds)} code directories'
    cd = cds[0][1]
    hoff, _, _, slots, limit = struct.unpack_from('>5I', cd, 16)
    hs, ht, _, ps = cd[36:40]
    assert (hs, ht, limit) == (32, 2, sig), f'{path}: {hs, ht, limit}'
    # every page must still match its signature: catches any change after signing
    for i in range(slots):
        page = d[i << ps:min((i + 1) << ps, limit)]
        assert hashlib.sha256(page).digest() == cd[hoff + 32 * i:hoff + 32 * i + 32], f'{path}: page {i} changed after signing'
    print(hashlib.sha256(cd).hexdigest()[:40])
P
cat "$O/cdhashes.txt"
python3 -IB $U/scripts/trust-append-module.py $R/out/trust-24A446.bundle "$O/owner-trust.bundle" $(cat "$O/cdhashes.txt")
(cd "$O" && sha256sum gpuaddon.bin owner-trust.bundle | tee SHA256SUMS)
