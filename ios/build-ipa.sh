#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KinoDrop"
VERSION="${APP_VERSION:-2.0.22}"
BUILD_DIR="$ROOT_DIR/.build"
PAYLOAD_DIR="$BUILD_DIR/Payload"
APP_DIR="$PAYLOAD_DIR/$APP_NAME.app"
IPA_PATH="$ROOT_DIR/KinoDrop-iOS.ipa"
VENDOR_XCF="$ROOT_DIR/Vendor/xcframeworks"

if [ ! -d "$VENDOR_XCF/TorrServerKit.xcframework" ] || [ ! -d "$VENDOR_XCF/Libmpv.xcframework" ]; then
  echo "❌ Missing Vendor XCFrameworks in $VENDOR_XCF. Run dependency download first."
  exit 1
fi

IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
IOS_SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version)"

echo "🔨 Compiling $APP_NAME $VERSION for iOS & iPadOS (arm64, minOS 18.0 / SDK $IOS_SDK_VER Liquid Glass)..."
echo "   • Embedded TorrServerKit (in-process Go BitTorrent engine)"
echo "   • Native libmpv + FFmpeg + MoltenVK + libplacebo + libass + libdovi"
rm -rf "$BUILD_DIR" "$IPA_PATH"
mkdir -p "$APP_DIR"

SWIFT_FILES=()
while IFS= read -r -d '' file; do
  SWIFT_FILES+=("$file")
done < <(find "$ROOT_DIR/Sources" -name '*.swift' -print0 | sort -z)

FRAMEWORK_NAMES=(
  TorrServerKit
  Libmpv
  Libavcodec
  Libavdevice
  Libavfilter
  Libavformat
  Libavutil
  Libswresample
  Libswscale
  Libssl
  Libcrypto
  Libass
  Libfreetype
  Libfribidi
  Libharfbuzz
  Libunibreak
  Libplacebo
  Libshaderc_combined
  lcms2
  Libdovi
  Libdav1d
  Libuavs3d
  Libbluray
  Libuchardet
  gmp
  nettle
  hogweed
  gnutls
)

FRAMEWORK_FLAGS=()
for fw in "${FRAMEWORK_NAMES[@]}"; do
  SLICE_DIR="$VENDOR_XCF/${fw}.xcframework/ios-arm64"
  if [ ! -d "$SLICE_DIR/${fw}.framework" ]; then
    echo "❌ Missing ios-arm64 framework: $SLICE_DIR/${fw}.framework"
    exit 1
  fi
  FRAMEWORK_FLAGS+=(-F "$SLICE_DIR" -framework "$fw")
done

MOLTENVK_LIB="$VENDOR_XCF/MoltenVK.xcframework/ios-arm64/libMoltenVK.a"
if [ ! -f "$MOLTENVK_LIB" ]; then
  echo "❌ Missing MoltenVK static archive: $MOLTENVK_LIB"
  exit 1
fi

xcrun --sdk iphoneos swiftc \
  -O \
  -parse-as-library \
  -module-name "$APP_NAME" \
  -sdk "$IOS_SDK" \
  -target arm64-apple-ios18.0 \
  -Xlinker -platform_version -Xlinker ios -Xlinker 18.0 -Xlinker "$IOS_SDK_VER" \
  -Xlinker -dead_strip \
  "${FRAMEWORK_FLAGS[@]}" \
  "$MOLTENVK_LIB" \
  -framework SwiftUI \
  -framework UIKit \
  -framework Foundation \
  -framework CryptoKit \
  -framework AVFoundation \
  -framework AVKit \
  -framework MediaPlayer \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework CoreVideo \
  -framework CoreMedia \
  -framework CoreFoundation \
  -framework CoreGraphics \
  -framework CoreText \
  -framework QuartzCore \
  -framework Metal \
  -framework IOSurface \
  -framework VideoToolbox \
  -framework Security \
  -framework SystemConfiguration \
  -framework Network \
  -framework ImageIO \
  -lbz2 \
  -liconv \
  -lexpat \
  -lresolv \
  -lxml2 \
  -lz \
  -lc++ \
  "${SWIFT_FILES[@]}" \
  -o "$APP_DIR/$APP_NAME"

chmod +x "$APP_DIR/$APP_NAME"

echo "✨ Compiling Liquid Glass AppIcon.icon for iPhone & iPad via actool..."
ACTOOL_PLIST="$BUILD_DIR/actool-info.plist"
xcrun actool "$ROOT_DIR/AppIcon.icon" \
  --compile "$APP_DIR" \
  --output-format human-readable-text \
  --notices --warnings --errors \
  --output-partial-info-plist "$ACTOOL_PLIST" \
  --app-icon AppIcon \
  --include-all-app-icons \
  --enable-on-demand-resources NO \
  --development-region ru \
  --target-device iphone \
  --target-device ipad \
  --minimum-deployment-target 18.0 \
  --platform iphoneos >/dev/null

printf 'APPL????' > "$APP_DIR/PkgInfo"

cat > "$APP_DIR/Info.plist" << EOF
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
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.kinodrop.ios</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>KinoDrop</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>22</string>
    <key>DTPlatformName</key>
    <string>iphoneos</string>
    <key>DTSDKName</key>
    <string>iphoneos${IOS_SDK_VER}</string>
    <key>LSRequiresIPhoneOS</key>
    <true/>
    <key>MinimumOSVersion</key>
    <string>18.0</string>
    <key>UIDeviceFamily</key>
    <array>
        <integer>1</integer>
        <integer>2</integer>
    </array>
    <key>UILaunchScreen</key>
    <dict/>
    <key>UIRequiredDeviceCapabilities</key>
    <array>
        <string>arm64</string>
    </array>
    <key>UIBackgroundModes</key>
    <array>
        <string>audio</string>
    </array>
    <key>UIStatusBarStyle</key>
    <string>UIStatusBarStyleLightContent</string>
    <key>UIUserInterfaceStyle</key>
    <string>Dark</string>
    <key>UIViewControllerBasedStatusBarAppearance</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Встроенный TorrServer использует локальную сеть для потокового воспроизведения торрентов внутри KinoDrop.</string>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
        <string>UIInterfaceOrientationLandscapeLeft</string>
        <string>UIInterfaceOrientationLandscapeRight</string>
    </array>
    <key>UISupportedInterfaceOrientations~ipad</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
        <string>UIInterfaceOrientationPortraitUpsideDown</string>
        <string>UIInterfaceOrientationLandscapeLeft</string>
        <string>UIInterfaceOrientationLandscapeRight</string>
    </array>
    <key>LSApplicationQueriesSchemes</key>
    <array>
        <string>outplayer</string>
        <string>vlc</string>
        <string>vlc-x-callback</string>
        <string>infuse</string>
        <string>SenPlayer</string>
        <string>open-vidhub</string>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

if [ -f "$ACTOOL_PLIST" ]; then
  /usr/libexec/PlistBuddy -c "Merge $ACTOOL_PLIST" "$APP_DIR/Info.plist" >/dev/null 2>&1 || true
fi

plutil -convert binary1 "$APP_DIR/Info.plist"

echo "📦 Packaging $IPA_PATH..."
cd "$BUILD_DIR"
zip -qr "$IPA_PATH" Payload

BIN_SIZE=$(du -sh "$APP_DIR/$APP_NAME" | awk '{print $1}')
IPA_SIZE=$(du -sh "$IPA_PATH" | awk '{print $1}')
echo "✅ Done! Universal iPhone + iPad IPA ready: $IPA_PATH (binary: $BIN_SIZE, IPA: $IPA_SIZE)"
