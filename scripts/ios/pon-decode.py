#!/usr/bin/env python3
"""Decode the PMIC PON log rings pon.sh saved (sdam-7400/7500.bin, bytes from 0x40 on). usage: pon-decode.py DIR...
Layout and names: work/t21/ref/pon/pmic-pon-log.c: push pointer at 0x46, data 0x4B..0xBF, here going on in the second one; 4-byte
entries (state, event, data1, data0). The order within one reset is kept, the wrap point is not marked."""
import sys
from pathlib import Path
TRIG = {0x80: 'KPDPWR_N_S2', 0x81: 'RESIN_N_S2', 0x82: 'KPDPWR+RESIN_S2', 0x83: 'PMIC_WATCHDOG', 0x84: 'PS_HOLD', 0x85: 'SW_RESET/HARD_RESET',
        0x21E3: 'SID2_BCL_ALARM', 0x31F5: 'SID3_BCL_ALARM', 0x11D0: 'SID1_OCP', 0x21D0: 'SID2_OCP', 0x41D0: 'SID4_OCP', 0x51D0: 'SID5_OCP'}
EV = {1: 'pon trigger', 6: 'reset trigger', 7: 'reset type', 9: 'FAULT 1/2', 10: 'FAULT 3', 11: 'PBS PC at fault', 12: 'FUNDAMENTAL RESET',
      16: 'SID1 FAULT', 17: 'SID2 FAULT', 18: 'SID3 FAULT', 19: 'SID4 FAULT', 20: 'SID5 FAULT', 21: 'VREG ready check'}
for d in sys.argv[1:]:
    data = b''
    for a in ('7400', '7500'):
        f = Path(d) / f'sdam-{a}.bin'
        raw = f.read_bytes() if f.exists() else b''
        data += raw[0x0B:]
        if raw:
            print(f'{d} {a}: {len(raw)} bytes, push {raw[6]:#x}')
        if len(raw) < 128:
            break   # a hole: do not join the two
    def entries(at):
        return [data[i:i + 4] for i in range(at, len(data) - 3, 4)]
    at = max(range(4), key=lambda k: sum(e[0] < 8 and 0 < e[1] < 0x16 for e in entries(k)))
    line = []
    for s, e, d1, d0 in entries(at):
        v = d1 << 8 | d0
        if e in EV:
            line.append(f'{EV[e]} ' + (TRIG.get(v, f'{v:#x}') if e in (1, 6) else {1: 'WARM', 4: 'SHUTDOWN', 7: 'HARD'}.get(v, f'{v:#x}') if e == 7 else f'{v:#x}'))
        if e == 0x0E:
            print('  ' + ', '.join(line) + ', on')
            line = []
    if line:
        print('  ' + ', '.join(line))
