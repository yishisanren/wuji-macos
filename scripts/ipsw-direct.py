#!/usr/bin/env python3
"""Download stored entries of the macOS IPSW over the physical interface (IPSW_IF), in resumable 32 MiB segments.

usage: ipsw-direct.py OUT_DIR [NAME ...]      without NAME: list the large entries (offset, size, compression)
OUT_DIR/NAME.parts records finished segments, so a rerun continues. TLS is verified as usual; the caller checks the content digests.
"""
import concurrent.futures as cf, json, os, re, struct, subprocess, sys, threading, time, zipfile, zlib
from pathlib import Path
URL = 'https://updates.cdn-apple.com/2026FallSeed/53df7654-4865-4259-8dae-30177b76f104/UniversalMac_27.3_26C5035r_Restore.ipsw'
IF, SEG = os.environ.get('IPSW_IF', 'enp5s0'), 32 << 20
ips = re.findall(r'"data":"([0-9.]+)"', subprocess.run(['curl', '-s', '--interface', IF, '--max-time', '8',
      'https://223.5.5.5/resolve?name=updates.cdn-apple.com&type=1'], capture_output=True, text=True).stdout)
score, lock = {ip: 1.0 for ip in ips}, threading.Lock()


def get(start, length, limit=60):
    """One range; servers that were slow are asked last."""
    for attempt in range(12):
        with lock:
            ip = max(score, key=lambda i: score[i] - 0.05 * attempt * (hash((i, attempt)) % 7))
            score[ip] -= 0.02      # spreads parallel requests
        t = time.time()
        r = subprocess.run(['curl', '-sf', '--interface', IF, '--resolve', f'updates.cdn-apple.com:443:{ip}', '--connect-timeout', '5',
                            '--max-time', str(limit), '--speed-limit', '500000', '--speed-time', '6', '-r', f'{start}-{start + length - 1}', URL],
                           capture_output=True)
        ok = r.returncode == 0 and len(r.stdout) == length
        with lock:
            score[ip] = 0.7 * score[ip] + 0.3 * (min(length / (time.time() - t) / 4e6, 3) if ok else -1)
        if ok:
            return r.stdout
    raise OSError(f'range {start}+{length} failed')


class Remote:
    """Enough of a file for zipfile to read the central directory."""
    def __init__(self):
        h = subprocess.run(['curl', '-sfI', '--interface', IF, '--resolve', f'updates.cdn-apple.com:443:{ips[1]}', '--max-time', '15', URL],
                           capture_output=True, text=True).stdout
        self.size, self.at = int(re.search(r'(?i)content-length: (\d+)', h)[1]), 0
    def seekable(self): return True
    def tell(self): return self.at
    def seek(self, n, whence=0): self.at = [0, self.at, self.size][whence] + n; return self.at
    def read(self, n=-1):
        n = min(self.size - self.at if n < 0 else n, self.size - self.at)
        data = get(self.at, n) if n else b''; self.at += n; return data


out, names = Path(sys.argv[1]), sys.argv[2:]
infos = {i.filename: i for i in zipfile.ZipFile(Remote()).infolist()}
if not names:
    for i in infos.values():
        if i.file_size > 30 << 20: print(i.filename, i.header_offset, i.file_size, i.compress_type)
    sys.exit()
for name in names:
    i = infos[name]
    assert i.compress_type == 0, 'stored entries only'
    n, x = struct.unpack('<HH', get(i.header_offset + 26, 4)); base = i.header_offset + 30 + n + x
    path, log = out / Path(name).name, out / (Path(name).name + '.parts')
    done = set(json.loads(log.read_text())) if log.exists() else set()
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o644); os.ftruncate(fd, i.file_size)
    todo = [s for s in range((i.file_size + SEG - 1) // SEG) if s not in done]; begun = time.time(); got = 0
    def job(s):
        data = get(base + s * SEG, min(SEG, i.file_size - s * SEG)); os.pwrite(fd, data, s * SEG); return s, len(data)
    with cf.ThreadPoolExecutor(8) as pool:
        for f in cf.as_completed([pool.submit(job, s) for s in todo]):
            s, k = f.result(); done.add(s); got += k; log.write_text(json.dumps(sorted(done)))
            print(f'{path.name} {len(done) * SEG >> 20}/{i.file_size >> 20} MiB {got / (time.time() - begun) / 1e6:.1f} MB/s', flush=True)
    os.fsync(fd); os.lseek(fd, 0, 0); crc = 0
    while b := os.read(fd, 8 << 20): crc = zlib.crc32(b, crc)
    os.close(fd); print(name, i.file_size, 'crc', 'ok' if crc == i.CRC else 'MISMATCH', flush=True)
    if crc != i.CRC: log.unlink(); sys.exit(1)
