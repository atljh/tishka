#!/bin/bash
# Draws the README's pictures again, all of them from the app's own code: docs/assets/*.
# Needs img2webp (brew install webp).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v img2webp >/dev/null || { echo "img2webp is needed: brew install webp" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p docs/assets
assets=$PWD/docs/assets

swift build
swift build --build-tests
# draw <variable> <folder> <language>: one run of a test in ReadmePictures.swift, which fills the folder with frames
draw() {
  mkdir -p "$2"
  env "$1=$2" TISHKA_LANG="$3" swift test --skip-build --filter ReadmePictures >"$2/log.txt" 2>&1 || { cat "$2/log.txt" >&2; exit 1; }
}
languages="en ru"
suffix() { [ "$1" = en ] || echo ".$1"; }
finished() { local job; for job in $(jobs -p); do wait "$job"; done; }   # and stop if one of them failed
for language in $languages; do draw TISHKA_STORY "$work/story$language" "$language" & done; finished
for language in $languages; do draw TISHKA_LOOKS "$work/looks$language" "$language" & done; finished
# Whole frames often (-kmax): where only the changes are kept, light that moves on leaves a trace behind.
for language in $languages; do
  (cd "$work/story$language" && img2webp -loop 0 -lossy -q 80 -m 4 -kmin 3 -kmax 8 $(cat frames.txt) -o "$assets/hero$(suffix "$language").webp") &
  (cd "$work/looks$language" && img2webp -loop 0 -lossy -q 50 -m 4 -kmin 0 -kmax 1 -d 50 ./*.png -o "$assets/looks$(suffix "$language").webp") &
done
finished

.build/debug/tishka icon "$work/icon.iconset"
cp "$work/icon.iconset/icon_256x256@2x.png" "$assets/tishka.png"
ls -la "$assets"
