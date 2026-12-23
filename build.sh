#!/bin/bash
# Compile Explorateur.app. Utilisation :
#   ./build.sh            -> build/Explorateur.app
#   ./build.sh --install  -> copie dans ~/Applications et lance l'app
#   ./build.sh --release  -> app universelle (Apple et Intel) + build/Explorateur.dmg
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Explorateur.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Compilation…"
rm -rf build/strings; mkdir -p build/strings
if [ "${1:-}" = "--release" ]; then ARCHS="arm64 x86_64"; else ARCHS="$(uname -m)"; fi
BINS=()
for A in $ARCHS; do
  swiftc -O -swift-version 5 -target "$A-apple-macos14.0" \
    Sources/*.swift -o "build/Explorateur-$A" \
    -emit-localized-strings -emit-localized-strings-path build/strings
  BINS+=("build/Explorateur-$A")
done
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Explorateur"
rm -f "${BINS[@]}"

echo "→ Traductions…"
# Ajoute au catalogue les nouveaux textes du code (à traduire ensuite), puis
# produit les fichiers .lproj (20 langues) dans l'app.
xcrun xcstringstool sync Resources/Localizable.xcstrings --stringsdata build/strings/*.stringsdata
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources"

cp Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
  echo "→ Génération de l'icône…"
  swift tools/make_icon.swift build/icon_1024.png
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# « runtime » : empêche un autre programme d'injecter du code dans l'app et de profiter de ses autorisations
codesign --force --options runtime --sign - "$APP" >/dev/null 2>&1
echo "✓ $APP"

if [ "${1:-}" = "--release" ]; then
  echo "→ Image disque…"
  DMG=build/Explorateur.dmg
  STAGE=build/dmg
  rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Explorateur" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  echo "✓ $DMG"
  # Signature exigée par la mise à jour automatique : à publier avec le .dmg
  swift tools/sign-update.swift sign "$DMG" "$(plutil -extract CFBundleShortVersionString raw Info.plist)"
fi

if [ "${1:-}" = "--install" ]; then
  DEST="$HOME/Applications/Explorateur.app"
  pkill -x Explorateur 2>/dev/null || true
  sleep 0.5
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "✓ Installé dans $DEST et lancé. Appuyez sur ⌘E (touche Windows + E) !"
fi
