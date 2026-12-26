#!/usr/bin/env python3
"""Decrypt an Apple Encrypted Archive (profile 1, IPSW disk images) on Linux: stdlib + the system libcrypto.

usage: aea-decrypt.py IN.aea OUT      aea-decrypt.py --head IN.aea   (key + root header only; works on a partial file)

The key comes from the public URL in the archive's own header, as `ipsw fw aea --key` gets it, and is never printed.
Every header and segment MAC is checked, so a wrong key, a damaged download or a mistake here stops the run.
"""
import base64
import ctypes
import ctypes.util
import hashlib
import hmac
import json
import os
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zlib
from concurrent.futures import ProcessPoolExecutor

C = ctypes.CDLL(ctypes.util.find_library('crypto'))
for f in ('EVP_CIPHER_CTX_new', 'EVP_aes_256_ctr', 'EVP_aes_256_gcm'):
    getattr(C, f).restype = ctypes.c_void_p


def aes256(kind, key, iv, data, tag=None):
    ctx, out, n = ctypes.c_void_p(C.EVP_CIPHER_CTX_new()), ctypes.create_string_buffer(len(data) + 16), ctypes.c_int()
    try:
        ok = C.EVP_DecryptInit_ex(ctx, ctypes.c_void_p(getattr(C, 'EVP_aes_256_' + kind)()), None, key, iv) == 1
        ok = ok and C.EVP_DecryptUpdate(ctx, out, ctypes.byref(n), data, len(data)) == 1 and n.value == len(data)
        if tag is not None:
            ok = ok and C.EVP_CIPHER_CTX_ctrl(ctx, 0x11, 16, tag) == 1      # EVP_CTRL_AEAD_SET_TAG
            ok = ok and C.EVP_DecryptFinal_ex(ctx, ctypes.create_string_buffer(16), ctypes.byref(ctypes.c_int())) == 1
    finally:
        C.EVP_CIPHER_CTX_free(ctx)
    if not ok:
        sys.exit(f'AES-{kind} failed or its tag does not match')
    return out.raw[:len(data)]


def mac(key, *parts):
    return hmac.new(key, b''.join(parts), hashlib.sha256).digest()


def extract(salt, ikm):
    return mac(salt or bytes(32), ikm)


def expand(prk, info, size):
    out, block, i = b'', b'', 1
    while len(out) < size:
        block = mac(prk, block, info, bytes([i]))
        out, i = out + block, i + 1
    return out[:size]


def hkdf(key, info, size, salt=b''):
    return expand(extract(salt, key), info, size)


def archive_key(fields):
    """RFC 9180 base mode, DHKEM(P-256, HKDF-SHA256) / HKDF-SHA256 / AES-256-GCM."""
    response = json.loads(fields['com.apple.wkms.fcs-response'])
    enc, wrapped = base64.b64decode(response['enc-request']), base64.b64decode(response['wrapped-key'])
    url = fields['com.apple.wkms.fcs-key-url'].decode()
    if not url.startswith('https://wkms-public.apple.com/'):
        sys.exit('unexpected key URL')
    pem = urllib.request.urlopen(url, timeout=60).read()
    with tempfile.TemporaryDirectory() as d:
        def openssl(*args):
            return subprocess.run(['openssl', *args], check=True, capture_output=True, cwd=d).stdout
        with open(os.open(d + '/k', os.O_CREAT | os.O_WRONLY, 0o600), 'wb') as f:
            f.write(pem)
        # SubjectPublicKeyInfo of an uncompressed P-256 point
        with open(d + '/p', 'wb') as f:
            f.write(bytes.fromhex('3059301306072a8648ce3d020106082a8648ce3d030107034200') + enc)
        dh = openssl('pkeyutl', '-derive', '-inkey', 'k', '-peerkey', 'p', '-peerform', 'DER')
        recipient = openssl('pkey', '-in', 'k', '-pubout', '-outform', 'DER')[-65:]

    def l_extract(suite, salt, label, ikm):
        return extract(salt, b'HPKE-v1' + suite + label + ikm)

    def l_expand(suite, prk, label, info, size):
        return expand(prk, struct.pack('>H', size) + b'HPKE-v1' + suite + label + info, size)
    kem, suite = b'KEM\x00\x10', b'HPKE\x00\x10\x00\x01\x00\x02'
    shared = l_expand(kem, l_extract(kem, b'', b'eae_prk', dh), b'shared_secret', enc + recipient, 32)
    context = b'\0' + l_extract(suite, b'', b'psk_id_hash', b'') + l_extract(suite, b'', b'info_hash', b'')
    secret = l_extract(suite, shared, b'secret', b'')
    key, nonce = l_expand(suite, secret, b'key', context, 32), l_expand(suite, secret, b'base_nonce', context, 12)
    return aes256('gcm', key, nonce, wrapped[:-16], wrapped[-16:])


def unseal(key80, data, tag, aad=b''):
    if not hmac.compare_digest(mac(key80[:32], aad, data, struct.pack('<Q', len(aad))), tag):
        sys.exit('MAC mismatch: wrong key or damaged file')
    return aes256('ctr', key80[32:64], key80[64:], data)


def segment(job):
    path, out, at, stored, raw, tag, check, key80, algo, to = job
    with open(path, 'rb') as f:
        f.seek(at)
        data = unseal(key80, f.read(stored), tag)
    if stored != raw:
        if algo == 'e':
            data = subprocess.run(['lzfse', '-decode'], input=data, capture_output=True, check=True).stdout
        elif algo == 'z':
            data = zlib.decompress(data)
        else:
            sys.exit(f'segment compression {algo!r} is not handled')
    if len(data) != raw or (check and hashlib.sha256(data).digest() != check):
        sys.exit('segment size or checksum mismatch')
    fd = os.open(out, os.O_WRONLY)
    os.pwrite(fd, data, to)
    os.close(fd)
    return raw


def jobs(f, path, out, amk, at, tag, root):
    size, _, seg_size, per_cluster, algo, checksum = root
    check_len = {0: 0, 1: 8, 2: 32}[checksum]
    entry, done, cluster = 8 + check_len, 0, 0
    while done < size:
        ck = hkdf(amk, b'AEA_CK' + struct.pack('<I', cluster), 32)
        f.seek(at)
        blob = f.read(per_cluster * entry + 32 + 32 * per_cluster)
        table, tail = blob[:per_cluster * entry], blob[per_cluster * entry:]
        heads = unseal(hkdf(ck, b'AEA_CHEK', 80), table, tag, tail)
        tag, at = tail[:32], at + len(blob)
        for i in range(per_cluster):
            raw, stored = struct.unpack_from('<II', heads, i * entry)
            if done >= size or not raw:
                break
            if raw != min(seg_size, size - done):
                sys.exit('unexpected segment size')
            digest = heads[i * entry + 8:(i + 1) * entry] if check_len == 32 else b''
            yield (path, out, at, stored, raw, tail[32 + 32 * i:64 + 32 * i], digest,
                   hkdf(ck, b'AEA_SK' + struct.pack('<I', i), 80), algo, done)
            at, done = at + stored, done + raw
        cluster += 1


def main():
    head = sys.argv[1] == '--head'
    path = sys.argv[2] if head else sys.argv[1]
    f = open(path, 'rb')
    magic, profile, auth_len = struct.unpack('<4sII', f.read(12))
    if magic != b'AEA1' or profile != 1:
        sys.exit('not an AEA1 profile 1 archive')
    auth, fields, at = f.read(auth_len), {}, 0
    while at < auth_len:
        size = struct.unpack_from('<I', auth, at)[0]
        name, _, value = auth[at + 4:at + size].partition(b'\0')
        fields[name.decode()], at = value, at + size
    salt, root_tag, sealed, first_tag = f.read(32), f.read(32), f.read(48), f.read(32)
    amk = hkdf(archive_key(fields), b'AEA_AMK' + struct.pack('<I', profile), 32, salt)
    plain = unseal(hkdf(amk, b'AEA_RHEK', 80), sealed, root_tag, first_tag + auth)
    size, stored, seg, per, algo, checksum = struct.unpack_from('<QQIIBB', plain)
    root = (size, stored, seg, per, chr(algo), checksum)
    print('root header ok: raw %d stored %d segment %d x %d compression %r checksum %d' % root, flush=True)
    if head:
        return
    if os.path.getsize(path) != stored:
        sys.exit(f'the file is {os.path.getsize(path)} bytes, its header says {stored}')
    part, done = sys.argv[2] + '.partial', 0
    with open(part, 'wb') as out:
        out.truncate(size)
    with ProcessPoolExecutor(8) as pool:
        batch = list(jobs(f, path, part, amk, f.tell(), first_tag, root))
        for raw in pool.map(segment, batch, chunksize=16):
            done += raw
    if done != size:
        sys.exit(f'{done} of {size} bytes')
    os.rename(part, sys.argv[2])
    print('ok', sys.argv[2], size)


if __name__ == '__main__':
    main()
