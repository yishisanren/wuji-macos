#!/bin/bash
# Check the daemon and the plugin with clang on Linux, against the declarations in stubs/. The Mac build has the last word.
set -eu
cd "$(dirname "$0")"
o=${OPD:-../OPDUnlock}
for f in "$o/opd-unlockd.mm" "$o/Plugin/OPDUnlockMechanism.mm"; do
    clang++ -fsyntax-only -x objective-c++ -std=c++17 -fobjc-arc -fblocks -fobjc-runtime=macosx-26.0 -Wall -Wextra -Werror \
        -Wno-objc-root-class -include stubs/darwin_only.h -Istubs -I"$o" -I"$o/Plugin" "$f"
done
echo "syntax: PASS (against stub headers)"
