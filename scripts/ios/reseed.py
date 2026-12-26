"""reseed.py IN OUT: the same boot image with a random seed of its own (macOS and iPadOS take their first random numbers from it;
the packer writes it once, so every boot of an image had the same). Only the 256 seed bytes and the header's digest differ."""
import hashlib, os, struct, sys

NAME = b'random-seed'.ljust(32, b'\0') + struct.pack('<I', 256)


def digest(image):
    """The id of a version 0 header: SHA-1 over kernel, ramdisk and second stage, each with its size; and dt, when there is one."""
    sizes = struct.unpack_from('<I4xI4xI', image, 8)
    page = struct.unpack_from('<I', image, 36)[0]
    at, h = page, hashlib.sha1()
    for size in sizes:
        h.update(image[at:at + size])
        h.update(struct.pack('<I', size))
        at += -(-size // page) * page
    return h.digest()


def reseed(image, seed):
    image = memoryview(image)
    data = image.obj
    at = data.find(NAME)
    if data[:8] != b'ANDROID!' or at < 0 or data.find(NAME, at + 1) >= 0:
        raise SystemExit('reseed: not a boot image with one random-seed of 256 bytes')
    if data[576:596] != digest(image):
        raise SystemExit('reseed: the header has another digest than the image')
    data[at + 36:at + 36 + 256] = seed
    data[576:596] = digest(image)
    return data


if __name__ == '__main__':
    with open(sys.argv[1], 'rb') as f:
        data = bytearray(f.read())
    reseed(data, os.urandom(256))
    with open(os.open(sys.argv[2], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'wb') as f:
        f.write(data)
