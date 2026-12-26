#!/usr/bin/env python3
"""extract_rule.py OS.dmg OUT.plist: the factory system.login.console rule of the macOS image, as the tests' fixture.
Uses the read-only APFS reader in work/t19; adds the one compression it lacks (LZVN, types 7 and 8)."""
import plistlib, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 't19/ref/ih/tools/apfs'))
import apfs


def lzvn(b):
    if b[:1] == b'\x06':
        return b[1:]
    out, i, d = bytearray(), 0, 0
    while True:
        op = b[i]
        if op == 0x06:
            return bytes(out)
        if op in (0x0e, 0x16):
            i += 1; continue
        m = 0
        if op >= 0xf0:
            m, n, i = (b[i + 1] + 16, 0, i + 2) if op == 0xf0 else (op & 15, 0, i + 1)
        elif op >= 0xe0:
            n, i = (b[i + 1] + 16, i + 2) if op == 0xe0 else (op & 15, i + 1)
        elif 0xa0 <= op < 0xc0:
            w = b[i + 1] | b[i + 2] << 8
            n, m, d, i = op >> 3 & 3, ((op & 7) << 2 | w & 3) + 3, w >> 2, i + 3
        else:
            n, m = op >> 6, (op >> 3 & 7) + 3
            if op & 7 == 7:
                d, i = b[i + 1] | b[i + 2] << 8, i + 3
            elif op & 7 == 6:
                i += 1
            else:
                d, i = (op & 7) << 8 | b[i + 1], i + 2
        out += b[i:i + n]; i += n
        for _ in range(m):
            out.append(out[-d])


c = apfs.Container(sys.argv[1])
v = apfs.pick_volume(c, None)
at = v.lookup('/System/Library/Security/authorization.plist')
ino = at if hasattr(at, 'obj_id') else v.inode(at[0] if isinstance(at, tuple) else at)
x = v.xattrs(ino.obj_id)
rsrc = v.xattr_bytes(ino.obj_id, 'com.apple.ResourceFork', x)
offs = struct.unpack_from('<%dI' % (struct.unpack_from('<I', rsrc)[0] // 4), rsrc)
text = b''.join(lzvn(rsrc[a:e]) for a, e in zip(offs, offs[1:]))
rights = plistlib.loads(text)['rights']
Path(sys.argv[2]).write_bytes(plistlib.dumps(rights['system.login.console'], sort_keys=False))
print(rights['system.login.console'])
print(rights['system.login.screensaver'])
