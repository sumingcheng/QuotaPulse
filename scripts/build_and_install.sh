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
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
mkdir -p "$INSTALL_DIR"
INSTALL_DIR="$(cd "$INSTALL_DIR" && pwd)"
if [[ ! -w "$INSTALL_DIR" ]]; then
    echo "ERROR: Install directory is not writable: $INSTALL_DIR (override with INSTALL_DIR=~/Applications)" >&2
    exit 1
fi

BUILD_DIR="$PROJECT_DIR/build"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_PATH="$INSTALL_DIR/$APP_NAME.app"
STAGING_PATH="$INSTALL_DIR/.${APP_NAME}.app.staging.$$"
BACKUP_PATH="$INSTALL_DIR/.${APP_NAME}.app.backup.$$"

cleanup_on_error() {
    local code=$?
    (( code == 0 )) && code=1
    rm -rf "$ICONSET_DIR" "$STAGING_PATH" 2>/dev/null || true
    if [[ -d "$BACKUP_PATH" && ! -d "$INSTALL_PATH" ]]; then
        echo "==> Restoring previous $INSTALL_PATH after failed install..." >&2
        mv "$BACKUP_PATH" "$INSTALL_PATH" || true
    fi
    exit "$code"
}
trap cleanup_on_error ERR INT TERM

echo "==> Building $APP_NAME v$VERSION (build $BUILD_NUMBER, release arm64)..."
cd "$PROJECT_DIR"
swift build -c release --arch arm64
BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/$APP_NAME"

if [[ ! -x "$BIN_PATH" ]]; then
    echo "ERROR: Release binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Generating AppIcon.icns..."
mkdir -p "$BUILD_DIR"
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

echo "==> Code signing and pre-verifying bundle..."
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Staging verified replacement alongside $INSTALL_PATH..."
rm -rf "$STAGING_PATH" "$BACKUP_PATH"
ditto "$APP_BUNDLE" "$STAGING_PATH"
codesign --verify --deep --strict "$STAGING_PATH"

echo "==> Stopping existing installed $APP_NAME instance (targeted path)..."
ESCAPED_EXEC="$(printf '%s' "$INSTALL_PATH/Contents/MacOS/$APP_NAME" | sed 's/[][\.^$*+?(){}|]/\\&/g')"
pkill -f "^${ESCAPED_EXEC}($| )" 2>/dev/null || true
sleep 0.3

echo "==> Swapping verified bundle into $INSTALL_PATH (with rollback on error)..."
if [[ -d "$INSTALL_PATH" ]]; then
    mv "$INSTALL_PATH" "$BACKUP_PATH"
fi
mv "$STAGING_PATH" "$INSTALL_PATH"
trap - ERR INT TERM
rm -rf "$BACKUP_PATH" || true

echo "==> Installed successfully: $INSTALL_PATH (v$VERSION build $BUILD_NUMBER)"
