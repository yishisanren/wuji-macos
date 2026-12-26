# source me: user-space build environment, nothing installed system-wide
_B=${WUJI_ROOT:?}/build
export PATH=$_B/venv/bin:$_B/toolchain/root/usr/bin:/usr/bin:$PATH LD_LIBRARY_PATH=$_B/toolchain/root/usr/lib
export UNIXNU_UEFI=$_B/src/uefi-wuji UNIXNU_DEVICE=$_B/src/UniXNU-wuji CLANG_BIN=/usr/bin CLANGPDB_AARCH64_PREFIX=aarch64-linux-gnu-
