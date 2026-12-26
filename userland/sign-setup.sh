#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# sign-setup.sh DIR    once, on the Mac: makes a certificate for signing WujiTouch, in a keychain file of its own in DIR (no spaces in the path)
# Nothing else on the Mac changes: not the login keychain, not the trust settings, not the list of keychains. The key never leaves DIR and is only
# ever written encrypted. Keep DIR: with another certificate the user has to allow the program again.
set -eu
dir=${1:?"which directory? for example ~/.wuji-sign"}
[ ! -e "$dir" ] || { echo "$dir is already there; a new certificate would undo what the user allowed" >&2; exit 1; }
umask 077
mkdir -p "$dir"
cd "$dir"
openssl=${OPENSSL:-/usr/bin/openssl}   # the system's own; a newer one writes a .p12 that security does not read
pw=$("$openssl" rand -hex 24)
export pw
printf %s "$pw" > password
cat > cert.conf <<'C'
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = Wuji Local Signing
[use]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
C
"$openssl" req -x509 -newkey rsa:2048 -sha256 -days 7300 -config cert.conf -passout env:pw -keyout key.pem -out cert.pem
"$openssl" pkcs12 -export -name "Wuji Local Signing" -inkey key.pem -in cert.pem -passin env:pw -passout env:pw -out both.p12
"$openssl" x509 -in cert.pem -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > sha1
keychain=$PWD/signing.keychain-db
security create-keychain -p "$pw" "$keychain"
security set-keychain-settings "$keychain"   # does not lock by itself in the middle of a build
security unlock-keychain -p "$pw" "$keychain"
security import both.p12 -f pkcs12 -k "$keychain" -P "$pw" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pw" "$keychain" > /dev/null   # or codesign would ask in a window
security lock-keychain "$keychain"
echo "PASS: $dir, certificate $(cat sha1)"
