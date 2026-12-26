#!/usr/bin/env python3
"""hid_test.py WUJITOUCH_DIR: reads the report descriptor out of WujiHidDevice.swift and checks what each report holds. The Swift is not run."""
import re, sys
at = sys.argv[1]
swift, bridge = (open(f'{at}/{name}.swift').read() for name in ('WujiHidDevice', 'OPDTouchBridge'))
ids = {name: int(n) for name, n in re.findall(r'static let (\w+ReportID): UInt8 = (\d+)', bridge)}
body = re.sub(r'//.*', '', re.search(r'descriptor: \[UInt8\] = \[(.*?)\n    \]', swift, re.S)[1])
d = [ids[w.split('.')[1]] if w.startswith('OPD') else int(w, 0) for w in re.findall(r'OPD[\w.]+|0x[0-9a-f]+', body)]
g, local, depth, reports, tops, i = {}, {}, 0, {}, [], 0
while i < len(d):
    tag, size = d[i] & 0xfc, (0, 1, 2, 4)[d[i] & 3]
    value = int.from_bytes(bytes(d[i + 1:i + 1 + size]), 'little'); i += 1 + size
    if tag in (0x04, 0x14, 0x24, 0x74, 0x84, 0x94): g[tag] = value
    elif tag in (0x08, 0x18, 0x28): local[tag] = value
    else:
        if tag == 0xa0:
            if not depth: tops.append((g[0x04], local[0x08]))
            depth += 1
        elif tag == 0xc0: depth -= 1
        elif tag == 0x80:
            uses = (local.get(0x18, local.get(0x08)), local.get(0x28, local.get(0x08)))
            reports.setdefault(g[0x84], []).append((None if value & 1 else (g[0x04], *uses), 'one by one' if value & 2 else 'list', g[0x74], g[0x94], g[0x14], g[0x24]))
        local = {}
bits = {n: sum(f[2] * f[3] for f in fields) for n, fields in reports.items()}
def check(what, message):
    if not what: sys.exit(f'FAIL {message}')
check(depth == 0, 'a collection is not closed')
check(tops == [(1, 6), (12, 1)], f'the system would see another kind of device: {tops}')
check(reports[1] == [((7, 0xe0, 0xe7), 'one by one', 1, 8, 0, 1), (None, 'list', 8, 1, 0, 1), ((7, 0, 0xff), 'list', 8, 6, 0, 0xff)], f'the keys changed: {reports[1]}')
check(reports[2] == [((12, 0, 0x3ff), 'list', 16, 1, 0, 0x3ff)], f'the consumer keys changed: {reports[2]}')
check(3 in reports, 'no FN')
check(reports[3][0] == ((0xff, 3, 3), 'one by one', 1, 1, 0, 1), f'FN is not usage 3 of page 0x00ff, one bit: {reports[3]}')
check(bits == {1: 64, 2: 16, 3: 8}, f'reports of other lengths than OPDTouchBridge sends: {bits}')
check('"AppleVendorSupported": true' in swift, 'without AppleVendorSupported the driver passes over FN')
print('PASS: hid_test, FN is bit 0 of report 3, the keys and the kind of device are as before')
