#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KinoDrop"
VERSION="${APP_VERSION:-1.3.0}"
APP_DIR="$ROOT_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
LOCAL_TORRSERVER="$HOME/Library/Application Support/KinoDrop/TorrServer/TorrServer"
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 15.0)"

echo "🔨 Building $APP_NAME $VERSION (release, macOS 14+ / SDK $SDK_VERSION)..."
cd "$ROOT_DIR"
swift build -c release \
  -Xswiftc -target -Xswiftc arm64-apple-macosx14.0 \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"

BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
if [ ! -f "$BIN_PATH" ]; then
  echo "❌ Build binary not found at $BIN_PATH"
  exit 1
fi

echo "📦 Packaging $APP_NAME.app..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Embed TorrServer inside the .app bundle so users don't have to download anything separately
if [ -x "$LOCAL_TORRSERVER" ]; then
  echo "🎬 Embedding TorrServer into $APP_NAME.app/Contents/Resources/TorrServer..."
  cp "$LOCAL_TORRSERVER" "$RESOURCES_DIR/TorrServer"
  chmod +x "$RESOURCES_DIR/TorrServer"
else
  echo "⚠️ Local TorrServer not found at $LOCAL_TORRSERVER — app will auto-download it on first Play."
fi

# Compile native macOS Liquid Glass AppIcon.icon via Apple's actool (when supported by installed Xcode)
ACTOOL_PLIST="$ROOT_DIR/.build/actool-info.plist"
if xcrun actool "$ROOT_DIR/AppIcon.icon" \
  --compile "$RESOURCES_DIR" \
  --output-format human-readable-text \
  --notices --warnings --errors \
  --output-partial-info-plist "$ACTOOL_PLIST" \
  --app-icon AppIcon \
  --include-all-app-icons \
  --enable-on-demand-resources NO \
  --development-region ru \
  --target-device mac \
  --minimum-deployment-target 14.0 \
  --platform macosx >/dev/null 2>&1; then
  echo "✨ Compiled Liquid Glass AppIcon.icon with actool"
else
  echo "⚠️ actool could not compile .icon on this Xcode SDK; falling back to docs/icon.png"
  ICONSET_DIR="$ROOT_DIR/.build/$APP_NAME.iconset"
  rm -rf "$ICONSET_DIR" && mkdir -p "$ICONSET_DIR"
  for sz in 16 32 128 256; do
    sips -z $sz $sz "$ROOT_DIR/docs/icon.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null 2>&1 || true
  done
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns" >/dev/null 2>&1 || true
  rm -rf "$ICONSET_DIR"
fi

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleDisplayName</key>
    <string>KinoDrop</string>
    <key>CFBundleExecutable</key>
    <string>KinoDrop</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.kinodrop.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>KinoDrop</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

# Ad-hoc sign & refresh Finder/Dock icon cache
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
touch "$APP_DIR"

echo "✅ Done! App bundle created at: $APP_DIR"

INSTALL_APP=false
OPEN_APP=false
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_APP=true ;;
    --open) OPEN_APP=true ;;
  esac
done

TARGET_APP="$APP_DIR"

if [ "$INSTALL_APP" = true ]; then
  echo "📲 Installing to /Applications/$APP_NAME.app..."
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_DIR" "/Applications/$APP_NAME.app"
  codesign --force --deep --sign - "/Applications/$APP_NAME.app" >/dev/null 2>&1 || true
  touch "/Applications/$APP_NAME.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME.app" >/dev/null 2>&1 || true
  mdimport "/Applications/$APP_NAME.app" >/dev/null 2>&1 || true
  TARGET_APP="/Applications/$APP_NAME.app"
  echo "✅ Installed to $TARGET_APP (indexed for Raycast & Spotlight)"
fi

if [ "$OPEN_APP" = true ]; then
  echo "🚀 Launching $TARGET_APP..."
  open "$TARGET_APP"
fi
