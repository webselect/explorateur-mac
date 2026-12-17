#!/bin/bash
# Compile Explorateur.app. Utilisation :
#   ./build.sh            -> build/Explorateur.app
#   ./build.sh --install  -> copie dans ~/Applications et lance l'app
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Explorateur.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Compilation…"
rm -rf build/strings; mkdir -p build/strings
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/Explorateur" \
  -emit-localized-strings -emit-localized-strings-path build/strings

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

codesign --force --sign - "$APP" >/dev/null 2>&1
echo "✓ $APP"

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
