#!/usr/bin/env python3
"""Independently check a thin Mach-O's embedded signature: SHA-256 only, every page hash, CDHash."""
import hashlib, struct, sys

data = open(sys.argv[1], "rb").read()
magic, cputype, subtype, _, ncmds = struct.unpack_from("<5I", data)
assert magic == 0xFEEDFACF and cputype == 0x100000C and subtype & 0xFFFFFF == 0, "not thin arm64"
off = 32
sig = None
for _ in range(ncmds):
    cmd, size = struct.unpack_from("<2I", data, off)
    if cmd == 0x1D:  # LC_CODE_SIGNATURE
        sig = struct.unpack_from("<I", data, off + 8)[0]
    off += size
assert sig is not None, "no signature"
assert struct.unpack_from(">I", data, sig)[0] == 0xFADE0CC0, "bad SuperBlob"
count = struct.unpack_from(">I", data, sig + 8)[0]
blobs = [struct.unpack_from(">2I", data, sig + 12 + 8 * i) for i in range(count)]
cds = [(t, sig + o) for t, o in blobs if t == 0 or 0x1000 <= t < 0x1005]
assert len(cds) == 1, f"expected one CodeDirectory, got {len(cds)}"
cd = cds[0][1]
magic, length, version, flags, hash_off, _, _, slots, limit = struct.unpack_from(">9I", data, cd)
hash_size, hash_type, _, page_log = struct.unpack_from("4B", data, cd + 36)
assert magic == 0xFADE0C02 and (hash_type, hash_size) == (2, 32), "CodeDirectory is not SHA-256"
assert limit == sig, "signature does not cover the whole image"
page = 1 << page_log
assert slots == -(-limit // page), "wrong page count"
for i in range(slots):
    want = data[cd + hash_off + 32 * i : cd + hash_off + 32 * (i + 1)]
    got = hashlib.sha256(data[i * page : min((i + 1) * page, limit)]).digest()
    assert got == want, f"page {i} hash mismatch"
cdhash = hashlib.sha256(data[cd : cd + length]).hexdigest()[:40]
assert cdhash == sys.argv[2], f"CDHash mismatch: {cdhash}"
print(f"{cdhash} sha256 pages={slots}x{page} flags={flags:#x} OK")
