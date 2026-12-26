#!/usr/bin/env python3
"""usage: make-root-image.py OS.dmg SystemOS.dmg [App.dmg] POLICY_DIR OUT.img

UniXNU scripts/unixnu/userdata.py's version 1 SHNGROOT image from already decrypted raw disk images, plus OUT.manifest.bin
(block 0, which wuji-vud.py wants). Every window must match the size and SHA-256 of its signed policy header.
"""
import hashlib, struct, sys
from pathlib import Path

MIB, CHUNK = 1 << 20, 8 << 20
*images, policies, out = map(Path, sys.argv[1:])
sources = list(zip(('OS', 'SystemOS', 'App'), images))
entries, at = [], MIB
with out.open('wb') as target:
    for name, path in sources:
        head = struct.Struct('<8s4I2Q16s32s32s32sQ').unpack((policies / name / 'manifest.header.bin').read_bytes()[:160])
        size, want = path.stat().st_size, head[8]
        if head[0] != b'VROOT01\0' or size != head[5]:
            sys.exit(f'{path}: {size} bytes, the signed policy covers {head[5]}')
        digest = hashlib.sha256()
        target.seek(at)
        with path.open('rb') as f:
            while data := f.read(CHUNK):
                digest.update(data)
                target.write(data)
        if digest.digest() != want:
            sys.exit(f'{path}: not the image the policy signed')
        print(name, hex(at), size, digest.hexdigest(), flush=True)
        entries.append((name, at, size, want))
        at += (size + MIB - 1) // MIB * MIB
    header = bytearray(4096)
    header[:8] = b'SHNGROOT'
    struct.pack_into('<IIQ', header, 8, 1, len(entries), at)
    for i, (name, offset, size, digest) in enumerate(entries):
        struct.pack_into('<32sQQII32s40s', header, 24 + 128 * i, name.encode(), offset, size, 512, 1, digest, bytes(40))
    header[4064:] = hashlib.sha256(bytes(header[:4064])).digest()
    target.seek(0)
    target.write(header)
    target.truncate(at)
out.with_suffix('.manifest.bin').write_bytes(header)
print('image', at, 'bytes', at / MIB, 'MiB')
