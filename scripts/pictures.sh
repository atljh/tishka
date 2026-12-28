#!/bin/bash
# Draws the README's pictures again, from the app's own code: docs/assets/*, but for the film (order.webp),
# the card for links (social.png) and the diagram (gate*.svg), which is written by hand.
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
finished() { local job; for job in $(jobs -p); do wait "$job"; done; }   # and stop if one of them failed
draw TISHKA_STORY "$work/en" en & draw TISHKA_STORY "$work/ru" ru & finished
draw TISHKA_LOOKS "$work/looks" en
draw TISHKA_BANNER "$work/banner" en
draw TISHKA_CARDS "$work/cards" en
draw TISHKA_CARDS "$work/cards.ru" ru

# Whole frames often (-kmax): where only the changes are kept, light that moves on leaves a trace behind.
film() { (cd "$1" && img2webp -loop 0 -lossy -q 80 -m 4 -kmin 3 -kmax 8 $(cat frames.txt) -o "$assets/$2"); }
film "$work/en" hero.webp & film "$work/ru" hero.ru.webp &
(cd "$work/looks" && img2webp -loop 0 -lossy -q 50 -m 4 -kmin 0 -kmax 1 -d 67 ./*.png -o "$assets/looks.webp") &
(cd "$work/banner" && img2webp -loop 0 -lossy -q 60 -m 4 -kmin 0 -kmax 1 -d 50 ./*.png -o "$assets/banner.webp") &
finished

for card in works asks shows instant talks watches; do
  img2webp -lossy -q 90 -m 6 "$work/cards/$card.png" -o "$assets/$card.webp"
  img2webp -lossy -q 90 -m 6 "$work/cards.ru/$card.png" -o "$assets/$card.ru.webp"
done
img2webp -lossy -q 92 -m 6 "$work/banner/00000.png" -o "$assets/banner-still.webp"   # for whoever wants nothing to move

.build/debug/tishka icon "$work/icon.iconset"
cp "$work/icon.iconset/icon_256x256@2x.png" "$assets/tishka.png"
ls -la "$assets"
