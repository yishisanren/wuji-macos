set -e
P=/data/local/tmp/pinfile; D=/dev/block/by-name/userdata; F=/data/unixnu/rehearsal.img
sample() { sync; echo 3 > /proc/sys/vm/drop_caches; find /data/app -name '*.apk' -size +4M 2>/dev/null | sort | head -40 | xargs sha256sum | sha256sum; }
mkdir -p /data/unixnu; chmod 700 /data/unixnu
echo "before $(sample)"
$P create $F 64; $P status $F; $P extents $F; sync
$P rawtest $F $D all --yes; $P rawcheck $F $D; $P fsread $F || true
echo "after  $(sample)"
dmesg 2>/dev/null | grep -iE 'f2fs.*(err|warn|inconsist|corrupt)' | tail -5 || true
