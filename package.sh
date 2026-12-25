#!/bin/bash
set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

echo "🔨 Kompilacja wersji produkcyjnej (Release + dead_strip)..."
BUILD_FLAGS=(-c release -Xswiftc -Osize -Xlinker -dead_strip)
swift build "${BUILD_FLAGS[@]}"
BIN_PATH="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)/CoreDeck"

APP_NAME="CoreDeck.app"
APP_DIR="$DIR/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "📦 Tworzenie struktury paczki macOS $APP_NAME..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/CoreDeck"
chmod +x "$MACOS_DIR/CoreDeck"

# Usunięcie niepotrzebnych symboli debug/LINKEDIT (redukcja ~3.4 MB -> ~840 KB)
echo "✂️ Stripping symboli z binarki Release..."
strip -S -x "$MACOS_DIR/CoreDeck"
strip "$MACOS_DIR/CoreDeck" || true
echo "📏 Rozmiar binarki po strip:"
ls -lh "$MACOS_DIR/CoreDeck"

# Kopiowanie ikony aplikacji
if [ -f "$DIR/AppIcon.icns" ]; then
    echo "🎨 Instalacja AppIcon.icns..."
    cp "$DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

# Tworzenie Info.plist
cat << 'EOF' > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>CoreDeck</string>
    <key>CFBundleIdentifier</key>
    <string>com.arielkap.CoreDeck</string>
    <key>CFBundleName</key>
    <string>CoreDeck</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.2.0</string>
    <key>CFBundleVersion</key>
    <string>220</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

SIGN_ID=$(security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -n 1 | tr -d '"' || true)
if [ -z "$SIGN_ID" ]; then
    SIGN_ID=$(security find-identity -v -p codesigning | grep -o '"Apple Development: [^"]*"' | head -n 1 | tr -d '"' || true)
fi

if [ -n "$SIGN_ID" ]; then
    echo "✍️ Podpisywanie oficjalnym certyfikatem Apple ($SIGN_ID)..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
    echo "✍️ Podpisywanie ad-hoc..."
    codesign --force --deep --sign - "$APP_DIR"
fi

echo "✅ Sukces! Aplikacja $APP_NAME jest gotowa w $APP_DIR"

# Tworzenie profesjonalnego instalatora DMG
echo "💿 Tworzenie instalatora .DMG..."
DMG_NAME="CoreDeck-Installer.dmg"
DMG_ROOT="$(mktemp -d /tmp/coredeck_dmg_staging.XXXXXX)"
trap 'rm -rf "$DMG_ROOT"' EXIT

hdiutil detach /Volumes/CoreDeck -force 2>/dev/null || true
rm -f "$DIR/$DMG_NAME"

cp -R "$APP_DIR" "$DMG_ROOT/"
ln -s /Applications "$DMG_ROOT/Applications"

hdiutil create -volname "CoreDeck" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DIR/$DMG_NAME" >/dev/null

echo "🎉 Gotowy instalator DMG: $DIR/$DMG_NAME"
ls -lh "$DIR/$DMG_NAME"
shasum -a 256 "$DIR/$DMG_NAME"
