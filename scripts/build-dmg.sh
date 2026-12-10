#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Meeting Transcriber"
EXE_NAME="MeetingTranscriber"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/MeetingTranscriber.dmg"
DMG_STAGE="$DIST_DIR/dmg-stage"

echo "==> Building release binary with SwiftPM..."
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
EXE_PATH="$BIN_DIR/$EXE_NAME"
if [ ! -x "$EXE_PATH" ]; then
    echo "error: release binary not found at $EXE_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE" "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"

cp "$EXE_PATH" "$APP_BUNDLE/Contents/MacOS/$EXE_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

# Copy any SwiftPM resource bundles (e.g., FluidAudio_LuxTtsG2pResources.bundle)
shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

echo "==> Stripping extended attributes and ad-hoc codesigning..."
xattr -cr "$APP_BUNDLE" || true
codesign --force --sign - --deep --identifier local.meetingtranscriber.app "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Packaging $DMG_PATH..."
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$DMG_STAGE"
hdiutil verify "$DMG_PATH"

echo "==> Done:"
echo "  App: $APP_BUNDLE"
echo "  DMG: $DMG_PATH"
