#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="QuotaPulse"
BUNDLE_ID="io.github.sumingcheng.QuotaPulse"
if (( $# >= 1 )) && [[ -n "$1" ]]; then
    VERSION="$1"
else
    if [[ ! -f "$PROJECT_DIR/VERSION" ]]; then
        echo "ERROR: VERSION file not found at $PROJECT_DIR/VERSION" >&2
        exit 1
    fi
    VERSION="$(tr -d '[:space:]' < "$PROJECT_DIR/VERSION")"
fi
VERSION_REGEX='^[0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z.-]+)?([+][0-9A-Za-z.-]+)?$'
if [[ ! "$VERSION" =~ $VERSION_REGEX ]]; then
    echo "ERROR: Invalid version format: $VERSION" >&2
    exit 1
fi
BUILD_NUMBER="$(git -C "$PROJECT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
BUILD_DIR="$PROJECT_DIR/build"
DIST_DIR="$PROJECT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_NAME="${APP_NAME}-v${VERSION}-macos-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_BASENAME="${APP_NAME}-v${VERSION}-macos-arm64.sha256"
SHA_VERSIONED="$DIST_DIR/$SHA_BASENAME"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quotapulse-dmg.XXXXXX")"
ICONSET_DIR="$WORK_DIR/AppIcon.iconset"
DMG_STAGING="$WORK_DIR/dmg-staging"
WORK_DMG="$WORK_DIR/$DMG_NAME"
WORK_SHA="$WORK_DIR/$SHA_BASENAME"
WORK_SUMS="$WORK_DIR/SHA256SUMS.txt"

cleanup() {
    rm -rf "$WORK_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Building $APP_NAME v$VERSION (build $BUILD_NUMBER, Apple Silicon arm64 release)..."
cd "$PROJECT_DIR"
swift build -c release --arch arm64
BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/$APP_NAME"

if [[ ! -x "$BIN_PATH" ]]; then
    echo "ERROR: arm64 release binary not found at $BIN_PATH" >&2
    exit 1
fi

ARCHS="$(lipo -archs "$BIN_PATH")"
echo "==> Verified binary architectures: $ARCHS"
if [[ "$ARCHS" != "arm64" ]]; then
    echo "ERROR: Expected arm64-only binary, got: $ARCHS" >&2
    exit 1
fi

echo "==> Generating AppIcon.icns..."
mkdir -p "$BUILD_DIR" "$DIST_DIR"
ICNS_FILE="$BUILD_DIR/AppIcon.icns"
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_FILE"
rm -rf "$ICONSET_DIR"

echo "==> Assembling $APP_NAME.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
echo "==> Stripping debug-map and local symbols from bundled binary..."
strip -S -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ICNS_FILE" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh_CN</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSArchitecturePriority</key>
    <array>
        <string>arm64</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Code signing bundle..."
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Creating macOS DMG installer ($DMG_NAME)..."
rm -rf "$DMG_STAGING" "$WORK_DMG"
mkdir -p "$DMG_STAGING"
ditto "$APP_BUNDLE" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

DMG_CREATED=0
for attempt in 1 2 3; do
    rm -f "$WORK_DMG"
    if hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$DMG_STAGING" \
        -ov \
        -format UDZO \
        -imagekey zlib-level=9 \
        "$WORK_DMG"; then
        DMG_CREATED=1
        break
    fi
    if (( attempt < 3 )); then
        echo "==> hdiutil create attempt $attempt failed; retrying in 2s..." >&2
        sleep 2
    fi
done
if (( DMG_CREATED == 0 )); then
    echo "ERROR: hdiutil create failed after 3 attempts" >&2
    exit 1
fi

rm -rf "$DMG_STAGING"

echo "==> Verifying DMG integrity..."
hdiutil verify "$WORK_DMG"

echo "==> Writing versioned checksum and SHA256SUMS.txt..."
(cd "$WORK_DIR" && shasum -a 256 "$DMG_NAME" > "$SHA_BASENAME" && cp "$SHA_BASENAME" SHA256SUMS.txt)

echo "==> Publishing verified artifacts into $DIST_DIR..."
mv -f "$WORK_DMG" "$DMG_PATH"
mv -f "$WORK_SHA" "$SHA_VERSIONED"
mv -f "$WORK_SUMS" "$DIST_DIR/SHA256SUMS.txt"

echo "==> Package ready:"
ls -lh "$DMG_PATH" "$SHA_VERSIONED" "$DIST_DIR/SHA256SUMS.txt"
cat "$SHA_VERSIONED"
