#!/bin/bash
# Checks scroll-probe.m with clang on Linux against the declarations in stubs/. The Mac build has the last word.
set -eu
cd "$(dirname "$0")"
clang -fsyntax-only -x objective-c -std=gnu17 -D_GNU_SOURCE -fobjc-arc -fblocks -fobjc-runtime=macosx-26.0 -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -include stubs/darwin_only.h -Istubs ../scroll-probe.m
echo "syntax: PASS (against stub headers)"
