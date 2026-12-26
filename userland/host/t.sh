#!/bin/bash
# build and run one C++ host test: t.sh NAME [extra compiler flags…]
set -eu
cd "$(dirname "$0")"
out=${TMPDIR:-/tmp}/t124-host; mkdir -p "$out"
t=$1; shift
g++ -std=c++17 -O1 -g -Wall -Wextra ${SAN--fsanitize=address,undefined -fno-sanitize-recover=all} -I"${OPD:-../OPDUnlock}" "$@" "$t.cpp" -o "$out/$t"
"$out/$t"
