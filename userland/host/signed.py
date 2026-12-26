#!/usr/bin/env python3
"""signed.py BUILD    are the three products whole, does each signature fit its files, and are cdhashes.txt their hashes?
What codesign --verify does on a Mac, as far as our ad hoc signatures go: one arm64 slice, SHA-256, no nested code."""
import hashlib, plistlib, struct, sys
from pathlib import Path

sha = lambda b: hashlib.sha256(b).digest()
PRODUCTS = {'opd-unlockd': 'opd-unlockd', 'OPDUnlockPlugin.bundle': 'OPDUnlockPlugin.bundle/Contents/MacOS/OPDUnlockPlugin', 'WujiTouch.app': 'WujiTouch.app/Contents/MacOS/WujiTouch'}


def need(ok, what):
    if not ok: sys.exit('signed.py: ' + what)


def signature(b, name):
    need(b[:4] == b'\xcf\xfa\xed\xfe' and b[4:8] == b'\x0c\0\0\1', name + ' is not an arm64 Mach-O')
    at = 32
    for _ in range(struct.unpack_from('<I', b, 16)[0]):
        cmd, size, off, length = struct.unpack_from('<4I', b, at)
        if cmd == 0x1d: return off, b[off:off + length]
        at += size
    need(False, name + ' is not signed')


def cdhash(exe, contents, name):
    b = exe.read_bytes()
    start, sig = signature(b, name)
    slots = {}
    for i in range(struct.unpack_from('>I', sig, 8)[0]):
        kind, off = struct.unpack_from('>2I', sig, 12 + 8 * i)
        slots[kind] = sig[off:off + struct.unpack_from('>I', sig, off + 4)[0]]
    cd = slots[0]
    hashes, _, special, pages, limit = struct.unpack_from('>5I', cd, 16)
    size, kind, _, page = cd[36:40]
    need((size, kind) == (32, 2) and limit == start, name + ': not the kind of signature we make')
    slot = lambda i: cd[hashes + 32 * i:hashes + 32 * i + 32]
    step = 1 << page
    need(pages == -(-limit // step) and all(slot(i) == sha(b[i * step:min((i + 1) * step, limit)]) for i in range(pages)), name + ': the program was changed after signing')
    holds = {2: slots.get(2), 5: slots.get(5), 7: slots.get(7)}   # requirements, entitlements twice
    if contents: holds.update({1: (contents / 'Info.plist').read_bytes(), 3: (contents / '_CodeSignature/CodeResources').read_bytes()})
    for i, body in holds.items():
        want = slot(-i) if i <= special else bytes(32)
        need(want == (sha(body) if body else bytes(32)), '%s: signed part %d does not fit' % (name, i))
    return sha(cd)[:20].hex()


def main(build):
    for f in [*PRODUCTS.values(), 'cdhashes.txt'] + [n + '/Contents/' + f for n in PRODUCTS if '.' in n for f in ('Info.plist', '_CodeSignature/CodeResources')]:
        need((build / f).is_file() and (build / f).stat().st_size, 'missing in %s: %s' % (build, f))
    got = {}
    for name, exe in PRODUCTS.items():
        contents = build / name / 'Contents' if '.' in name else None
        if contents:
            listed = {f: h['hash2'] for f, h in plistlib.loads((contents / '_CodeSignature/CodeResources').read_bytes())['files2'].items()}
            there = {f.relative_to(contents).as_posix(): sha(f.read_bytes()) for f in contents.rglob('*') if f.is_file()}
            for f in ('Info.plist', '_CodeSignature/CodeResources', exe.split('Contents/')[1]): del there[f]
            need(there == listed, '%s: files missing, changed or not signed: %s' % (name, sorted(f for f in {*there, *listed} if there.get(f) != listed.get(f))))
        got[cdhash(build / exe, contents, name)] = name
    need(sorted((build / 'cdhashes.txt').read_text().split('\n')) == sorted(['', *(h + ' ' + n for h, n in got.items())]), 'cdhashes.txt is not about these files')
    print('PASS: %d products, whole and signed as cdhashes.txt says' % len(got))


if __name__ == '__main__': main(Path(sys.argv[1]))
