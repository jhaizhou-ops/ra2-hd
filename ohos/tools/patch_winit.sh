#!/usr/bin/env bash
# Fetch the winit OpenHarmony backend at its pinned commit into
# ohos/lib_main/patched/winit and apply ohos/patches/winit-*.patch;
# ohos/lib_main's [patch.crates-io] builds against it.
#
# winit arms the next frame's VSync before it draws the current one. When a
# frame outlasts the VSync period, the wake lands in the N-API queue that is
# being drained, so frames and loading steps follow one another inside one
# task of the main handler. The system's own check gets no answer meanwhile
# and ends the app after 6 seconds (THREAD_BLOCK_6S). The patch sends such a
# wake from another thread, so the handler runs in between.
#
# winit also passed on the touch that ArkUI sends with every left click of a
# mouse, so each click counted twice. The mouse-touch patch drops it.
#
# The zinput-and-focus patch (last, as it builds on that one's file) sets image
# cursors through the NDK instead of byte by byte through ArkTS, sends the soft
# keyboard's deletions as keys, and keeps the window active while a text field
# over the game's view has the view's focus.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
repository=https://github.com/richerfu/winit
commit=3b4a92749d0a167665c1805f0db9138b177e4ba8
dest="$root/ohos/lib_main/patched/winit"
stamp="$dest/.vera20k-patched"
patches=("$root"/ohos/patches/winit-${commit:0:8}-*.patch)
want="$commit $(cat "${patches[@]}" | sha256sum | cut -d' ' -f1)"
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ]; then
  exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git init -q "$work/winit"
git -C "$work/winit" config core.autocrlf false
# A commit id names its content, so the fetch needs no other hash.
git -C "$work/winit" fetch -q --depth 1 "$repository" "$commit"
git -C "$work/winit" checkout -q FETCH_HEAD
for patch in "${patches[@]}"; do
  patch -d "$work/winit" -p1 --quiet < "$patch"
done
rm -rf "$work/winit/.git" "$dest"
mkdir -p "$(dirname "$dest")"
mv "$work/winit" "$dest"
echo "$want" > "$stamp"
echo "patched winit ${commit:0:8} -> $dest"
