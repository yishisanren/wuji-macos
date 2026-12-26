#!/usr/bin/env python3
"""Add the programs of this package to an add-on of your own, and trust them.

usage: add-programs.py PROGRAMS IN OUT
  PROGRAMS   the directory programs/ of the install package, or the same tree with what you have built
  IN         a directory with your gpuaddon.bin and owner-trust.bundle, made by UniXNU's own build; only read
  OUT        a new directory for the two files with the programs in them

Needs $WUJI_ROOT (framework/fetch-sources.sh). The kernel puts the files on the Data volume at the next start; delete one from PROGRAMS
beforehand and it is not installed.
"""
import importlib.util, os, plistlib, subprocess, sys
sys.dont_write_bytecode = True
from pathlib import Path

HERE = Path(__file__).resolve().parent


def load(path):
    spec = importlib.util.spec_from_file_location('m', path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def main():
    if len(sys.argv) != 4 or 'WUJI_ROOT' not in os.environ:
        sys.exit(__doc__)
    programs, old, new = map(Path, sys.argv[1:])
    tools = Path(os.environ['WUJI_ROOT']) / 'build/src/UniXNU/scripts'
    signed = load(HERE.parent / 'userland/host/signed.py')
    if new.exists():
        sys.exit(f'{new} is there already')
    hashes = []
    for p in sorted(programs.rglob('*')):
        if p.is_file() and p.open('rb').read(4) == b'\xcf\xfa\xed\xfe':
            contents = next((d for d in p.parents if d.name == 'Contents'), None)
            if contents and plistlib.loads((contents / 'Info.plist').read_bytes())['CFBundleExecutable'] != p.name:
                contents = None      # only a bundle's main program is signed together with its Info.plist
            hashes.append(signed.cdhash(p, contents, p.name))      # stops when the program was changed after signing
    if not hashes:
        sys.exit(f'no program in {programs}')
    new.mkdir(parents=True)
    tops = [x for d in sorted(programs.iterdir()) if d.is_dir() for x in (d.name, str(d))]
    subprocess.run([sys.executable, '-IB', str(tools / 'addon-add-dir.py'), str(old / 'gpuaddon.bin'), str(new / 'gpuaddon.bin'), *tops], check=True)
    subprocess.run([sys.executable, '-IB', str(tools / 'trust-append-module.py'), str(old / 'owner-trust.bundle'), str(new / 'owner-trust.bundle'), *hashes], check=True)
    trust = (new / 'owner-trust.bundle').read_bytes()
    assert all(bytes.fromhex(h) in trust for h in hashes), 'a program is not trusted'
    print(f'{new}: {len(hashes)} programs added and trusted')


main()
