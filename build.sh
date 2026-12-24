#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP_NAME="FinderCut"
APP="$ROOT/dist/$APP_NAME.app"

echo "▸ Compilation…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "▸ Icône…"
if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
    swift "$ROOT/scripts/make_icon.swift" "$ICONSET_DIR"
    iconutil -c icns "$ICONSET_DIR" -o "$ROOT/Resources/AppIcon.icns"
fi

echo "▸ Assemblage de l'application…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FinderCut" "$APP/Contents/MacOS/FinderCut"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

echo "▸ Suppression des symboles de débogage (chemins locaux)…"
strip -S -x "$APP/Contents/MacOS/$APP_NAME"

echo "▸ Signature ad hoc…"
codesign --force --sign - --identifier "com.island.findercut" "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"

echo "✅ Application prête : $APP"
