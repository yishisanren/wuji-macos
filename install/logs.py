#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""logs.py: pull wuji-con/wuji-log/bootreason/pstore from Android and decode (cross-platform, stdlib only)."""
from __future__ import annotations
import datetime, json, re, struct, sys, tempfile
from pathlib import Path

_HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(_HERE))
import wuji_common as paths
from wuji_common import cli, BLOCK, DEV, adb, args, atomic_write, check_live, fail, record, release_json, su

CON_HDR, SH_HDR = struct.Struct('<8sIIQQQQII32s'), struct.Struct('<8sIIQQ8I6I32s')
SH_FIELDS = ('magic', 'version', 'header_bytes', 'boot_id', 'first_lba', 'window_blocks', 'msg_first', 'msg_blocks',
             'msg_bytes', 'slot_first', 'slot_blocks', 'slot_count', 'slots_written', 'uptime_s', 'rounds',
             'write_errors', 'gpt_open', 'gpt_last', 'state', 'tag')


def decode_con(raw: bytes, out_dir: Path) -> dict:
    hdr: dict = {'valid': False}
    if len(raw) >= BLOCK:
        magic, ver, ring_b, total, seq, bid, lost, errs, final, tag = CON_HDR.unpack_from(raw, 0)
        if magic == b'WUJILOG1' and BLOCK + ring_b <= len(raw):
            ring = raw[BLOCK:BLOCK + ring_b]
            hdr = {'valid': True, 'version': ver, 'ring_bytes': ring_b, 'total': total, 'seq': seq, 'boot_id': bid,
                   'lost': lost, 'errors': errs, 'final': bool(final), 'tag': tag.split(b'\0')[0].decode('utf-8', 'replace'), 'wrapped': total > ring_b}
            atomic_write(out_dir / 'console-wuji.txt', ring[:total] if total <= ring_b else ring[total % ring_b:] + ring[:total % ring_b])
    atomic_write(out_dir / 'con-header.json', json.dumps(hdr, indent=2) + '\n'); return hdr

def decode_shlog(raw: bytes, out_dir: Path) -> dict | None:
    if len(raw) < BLOCK or raw[:8] != b'SHLOG001': return None
    h, at = dict(zip(SH_FIELDS, SH_HDR.unpack_from(raw, 0))), SH_HDR.size
    if h['version'] >= 2: h.update(zip(('export_first', 'export_blocks', 'export_bytes', 'export_generation'), struct.unpack_from('<4I', raw, at))); at += 16
    if h['version'] >= 3: h['export_below'] = struct.unpack_from('<I', raw, at)[0]; at += 4
    if h['version'] >= 4: h['diag_first'], h['diag_bytes'] = struct.unpack_from('<II', raw, at); at += 8
    if h['version'] >= 5:
        h['msg_mode'], h['msg_resyncs'], lo, hi = struct.unpack_from('<4I', raw, at); h['msg_head'] = lo | (hi << 32)
    tag = h['tag'].split(b'\0')[0].decode('utf-8', 'replace') or 'untagged'
    tag = re.sub('[^a-zA-Z0-9_-]', '_', tag)
    run = out_dir / 'decoded' / f'{tag}-{h["boot_id"]:x}'; run.mkdir(parents=True, exist_ok=True)
    atomic_write(run / 'header.txt', '\n'.join(f'{k}={v.split(b"\0")[0].decode("utf-8", "replace") if isinstance(v, bytes) else v}' for k, v in h.items()) + '\n')
    area = raw[h['msg_first'] * BLOCK:(h['msg_first'] + h['msg_blocks']) * BLOCK]
    msg = (area[:h['msg_head']] if h['msg_head'] <= len(area) else area[h['msg_head'] % len(area):] + area[:h['msg_head'] % len(area)]) if (h.get('msg_mode') == 1 and area) else area[:h['msg_bytes']]
    atomic_write(run / 'msgbuf.txt', msg)
    cnt, written = h['slot_count'], h['slots_written']
    if cnt and (not h['slot_blocks'] or h['slot_first'] + cnt*h['slot_blocks'] > len(raw)//BLOCK):
        fail('LOG_FORMAT','日志槽位范围无效，已保留原件','检查日志格式后重试')
    slots = [raw[(h['slot_first'] + (n % cnt) * h['slot_blocks']) * BLOCK:(h['slot_first'] + (n % cnt + 1) * h['slot_blocks']) * BLOCK].split(b'\0')[0].decode('utf-8', 'replace')
             for n in range(max(0, written - cnt), written)] if cnt else []
    atomic_write(run / 'slots.txt', '\n'.join(slots)); atomic_write(run / 'latest.txt', slots[-1] if slots else '')
    cps = sorted([(int(dict(ln.split('=', 1) for ln in rec.decode('utf-8', 'replace').splitlines() if '=' in ln).get('sequence', 0)), rec)
                  for blk in range(h['slot_first'] + cnt * h['slot_blocks'], min(h['window_blocks'], len(raw) // BLOCK))
                  if (rec := raw[blk * BLOCK:(blk + 1) * BLOCK].split(b'\0', 1)[0]).startswith(b'SHSTG001\n')], key=lambda x: x[0])
    if cps:
        atomic_write(run / 'startup-checkpoints.txt', b'\n\n'.join(r for _, r in cps) + b'\n')
        atomic_write(run / 'startup-checkpoint.txt', cps[-1][1] + b'\n')
    return {'dir': str(run), 'tag': tag, 'uptime_s': h['uptime_s'], 'slots': written, 'msg_bytes': len(msg)}

def pull_and_decode(release: Path, work: Path, serial=None, out_dir=None, *, archive_only=False) -> Path:
    m = record(work,complete=True)
    check_live(release,m)
    if out_dir is None:
        root = work/'logs'
        root.mkdir(mode=0o700,exist_ok=True)
        root.chmod(0o700)
        out_dir = Path(tempfile.mkdtemp(prefix=datetime.datetime.now().strftime('run-%Y%m%d-%H%M%S-'),dir=root))
    elif out_dir.exists():
        fail('LOGS_EXISTS','日志目录已存在','请另选新目录')
    else: out_dir.mkdir(mode=0o700,parents=True)
    for kind in ('log','con'):
        data = su(f'{paths.PIN} rawread {paths.DIR}/wuji-{kind}.img {DEV}', binary=True,timeout=180)
        if len(data) != m['files'][f'wuji-{kind}']['size']: fail('LOG_SHORT','日志读取不完整，已保留原件','重试 logs.py')
        atomic_write(out_dir/f'{kind}.bin',data,secret=True)
    if not archive_only:
        atomic_write(out_dir/'bootreason.txt','\n'.join(adb('shell','getprop',k).strip() for k in ('ro.boot.bootreason','sys.boot.reason','sys.boot.reason.last'))+'\n')
        atomic_write(out_dir/'pstore.txt',su('for f in /sys/fs/pstore/*; do [ -f "$f" ] || continue; cat "$f" || exit 1; done',binary=True))
        decode_con((out_dir/'con.bin').read_bytes(),out_dir)
        decode_shlog((out_dir/'log.bin').read_bytes(),out_dir)
    print(f'日志已保存到 {out_dir}')
    return out_dir

def main():
    def _extra(p):
        p.add_argument('--out', type=Path, default=None, help='日志输出目录')
        p.add_argument('--decode-dir', type=Path, default=None, help='离线解码已有 con.bin / log.bin 的目录')
    ns = args('从安卓拉取并解码 wuji-con 与 wuji-log 日志', _extra)
    if ns.decode_dir:
        d = ns.decode_dir.resolve()
        if not (d / 'con.bin').is_file() and not (d / 'log.bin').is_file(): fail('LOGS_MISSING', f'{d} 缺少 con.bin 或 log.bin', '检查目录路径')
        if (d / 'con.bin').is_file(): decode_con((d / 'con.bin').read_bytes(), d)
        if (d / 'log.bin').is_file(): decode_shlog((d / 'log.bin').read_bytes(),d)
        print(f'日志已保存到 {d}')
        return
    release_json()
    pull_and_decode(ns.release, ns.work, None, ns.out)

if __name__ == '__main__': cli(main)
