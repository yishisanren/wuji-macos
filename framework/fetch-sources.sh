#!/bin/bash
# usage: WUJI_ROOT=/new/workspace framework/fetch-sources.sh
# Makes $WUJI_ROOT/build/src from this repository and the public ones in sources.lock, with our patches on them: what the scripts expect.
# Each directory is made once; one that is there already is left alone. qcom_iris is GPL-2.0-only and is therefore fetched, not kept here.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); src=${WUJI_ROOT:?}/build/src; mkdir -p "$src"
git() { command git -c advice.detachedHead=false -c user.name=wuji -c user.email=wuji@localhost "$@"; }

grep -v '^#' "$here/sources.lock" | while IFS=$'\t' read -r dir url commit patches; do
    to=$src/$dir
    [ ! -e "$to/.wuji-done" ] || { echo "$dir: there already"; continue; }
    path=${commit#*:} commit=${commit%%:*}
    if [ "$path" != "$commit" ]; then      # some files of a repository, no history
        tmp=$(mktemp -d "$src/.fetch.XXXXXX")
        git clone -q --filter=blob:none --no-checkout "$url" "$tmp"
        (cd "$tmp" && git sparse-checkout set --no-cone "/$path/" && git checkout -q "$commit")
        while read -r f; do install -D -m 644 "$tmp/$path/$f" "$to/$f"; done < "$here/patches/$patches.files"
        (cd "$to" && command git apply --unsafe-paths -p1 "$here/patches/$patches" 2> /dev/null || patch -s -p1 < "$here/patches/$patches")
    else
        if [ "$url" = submodule ]; then
            [ "$(git -C "$to" rev-parse HEAD)" = "$commit" ] || { echo "$dir: not at $commit"; exit 1; }
        else
            [ ! -e "$to" ] || { echo "$to is from a run that did not finish: move it away and start again"; exit 1; }
            git clone -q --no-checkout "$url" "$to"
            git -C "$to" checkout -q "$commit"
            git -C "$to" submodule --quiet update --init --recursive
        fi
        for p in $patches; do for f in "$here"/patches/$p; do
            if grep -q '^From ' "$f"; then git -C "$to" am -q --3way "$f"; else git -C "$to" apply "$f"; fi
        done; done
    fi
    touch "$to/.wuji-done"; echo "$dir: $commit and our patches"
done
for f in "$src"/UniXNU-wuji/patches/xnu-12377/*0081-wuji-*extents.patch; do
    ! grep -q '^Placeholder' "$f" || echo "NOTE: $(basename "$f") is a placeholder: make your own before you build a kernel that writes (README.md)"
done
