#!/bin/bash
# Builds dist/Tishka.app (and, with --dmg, dist/Tishka-<version>.dmg) with nothing but the
# Command Line Tools: no Xcode, no dependencies.
#
#   scripts/build-app.sh            release build for this Mac's architecture
#   scripts/build-app.sh --universal   arm64 + x86_64
#   scripts/build-app.sh --dmg         also package a disk image
#
# Signing: ad hoc by default, which is enough to run it on your own Mac. macOS ties privacy
# permissions (Accessibility, Screen Recording, Microphone) to the signature, so an ad hoc build
# asks again after every rebuild. Set TISHKA_SIGN_IDENTITY to a code-signing identity to keep them: one you make
# yourself will do (CONTRIBUTING.md, "Permissions that outlive a rebuild").
set -euo pipefail
cd "$(dirname "$0")/.."

universal=false; dmg=false
for arg in "$@"; do
  case "$arg" in
    --universal) universal=true ;;
    --dmg) dmg=true ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

flags=(-c release)
if $universal; then flags+=(--arch arm64 --arch x86_64); fi
swift build "${flags[@]}"

app=dist/Tishka.app
rm -rf dist/Tishka.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${flags[@]}" --show-bin-path)/tishka" "$app/Contents/MacOS/tishka"
strip -x "$app/Contents/MacOS/tishka"

version=$("$app/Contents/MacOS/tishka" version | awk '{print $NF}')
build_number=$(git rev-list --count HEAD 2>/dev/null || echo 1)
sed -e "s/__VERSION__/$version/" -e "s/__BUILD__/$build_number/" Resources/Info.plist > "$app/Contents/Info.plist"

# The icon is drawn by the app itself: the mascot is code, not a picture.
iconset=$(mktemp -d)/AppIcon.iconset
"$app/Contents/MacOS/tishka" icon "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$iconset")"
cp -R Resources/ru.lproj "$app/Contents/Resources/"

# The hardened runtime for an ad hoc signature too: without it any program could load its own code into Tishka
# and with that see the screen, press keys and listen as he is allowed to.
identity=${TISHKA_SIGN_IDENTITY:--}
timestamp=--timestamp
if [ "$identity" = "-" ]; then timestamp=--timestamp=none; fi
codesign --force --options runtime "$timestamp" --entitlements Resources/Tishka.entitlements --sign "$identity" "$app"

echo "Built $app ($version), $(du -sh "$app" | cut -f1)"

if $dmg; then
  stage=$(mktemp -d)
  cp -R "$app" "$stage/"
  ln -s /Applications "$stage/Applications"
  image="dist/Tishka-$version.dmg"
  rm -f "$image"
  hdiutil create -volname Tishka -srcfolder "$stage" -ov -format UDZO "$image" >/dev/null
  rm -rf "$stage"
  echo "Packaged $image, $(du -sh "$image" | cut -f1)"
fi
