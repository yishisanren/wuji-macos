#!/bin/sh
# Single source of truth for the 4096-byte little-endian owner stamp.
# Layout: [0..7] "WUJISTMP", [8..11] version=1 (LE u32), [12..15] 0,
#         [16..47] table_sha256, [48..79] head_sha256, [80..111] self_sha256=SHA256([0..79]), [112..4095] 0.
set -eu
h2b() {
  h=${1:?}
  [ "${#h}" -eq 64 ] || exit 1
  case "$h" in *[!0-9a-f]*) exit 1;; esac
  s=""
  while [ -n "$h" ]; do
    b=${h%"${h#??}"}; h=${h#??}
    o=$(printf '%03o' "$((0x$b))") && [ "${#o}" -eq 3 ] || exit 1
    s="${s}\\0$o"
  done
  printf '%b' "$s" || exit 1
}
p() { printf 'WUJISTMP\001\000\000\000\000\000\000\000' || exit 1; h2b "${1:?}"; h2b "${2:?}"; }
# "ok" says that p got to its end: inside a pipe its failure would go unseen, and the digest would be one of half the bytes.
self=$({ { p "${1:?}" "${2:?}"; printf 'ok ' >&3; } | sha256sum | cut -c1-64; } 3>&1)
case $self in 'ok '*) self=${self#ok };; *) exit 1;; esac
[ "${#self}" -eq 64 ] || exit 1
p "${1:?}" "${2:?}"
h2b "${self:?}"
dd if=/dev/zero bs=3984 count=1 2>/dev/null
