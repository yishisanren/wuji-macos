#!/usr/bin/env python3
"""Fetch one (possibly compressed) entry of the macOS IPSW with ipsw-direct.py's transport. usage: ipsw-entry.py NAME OUT"""
import sys, struct, zlib, pathlib, concurrent.futures as cf
exec(pathlib.Path(__file__).with_name('ipsw-direct.py').read_text().split('\nout, names =')[0])
i = {x.filename: x for x in zipfile.ZipFile(Remote()).infolist()}[sys.argv[1]]
n, x = struct.unpack('<HH', get(i.header_offset + 26, 4)); base = i.header_offset + 30 + n + x
parts = [(base + o, min(SEG, i.compress_size - o)) for o in range(0, i.compress_size, SEG)]
with cf.ThreadPoolExecutor(4) as pool: data = b''.join(pool.map(lambda p: get(*p), parts))
data = data if i.compress_type == 0 else zlib.decompress(data, -15)
assert len(data) == i.file_size and zlib.crc32(data) == i.CRC, 'CRC'
pathlib.Path(sys.argv[2]).write_bytes(data); print(sys.argv[1], len(data), 'crc ok')
