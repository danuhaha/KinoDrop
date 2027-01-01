#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KinoDrop"
VERSION="${APP_VERSION:-1.2.0}"
DMG_NAME="$APP_NAME-$VERSION-AppleSilicon.dmg"
DMG_PATH="$ROOT_DIR/$DMG_NAME"
STAGE_DIR="$ROOT_DIR/.build/dmg-stage"

# 1. Build fresh self-contained KinoDrop.app (with embedded TorrServer)
APP_VERSION="$VERSION" "$ROOT_DIR/build-app.sh"

echo "💿 Staging DMG contents..."
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"

cp -R "$ROOT_DIR/$APP_NAME.app" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/Как установить.txt" << 'EOF'
KinoDrop (macOS Apple Silicon M1–M4, macOS 14+)

Установка:
1. Перетащите KinoDrop.app в папку Applications (Программы).
2. Если macOS ругается на подпись, выполните в Терминале:

    xattr -cr /Applications/KinoDrop.app

Что нужно дополнительно:
- Для просмотра онлайн (▶): плеер IINA (https://iina.io) или VLC (TorrServer уже встроен).
- Для скачивания (↓): qBittorrent, Free Download Manager или Transmission.
EOF

echo "🗜️ Creating compressed DMG ($DMG_NAME)..."
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH" >/dev/null

rm -rf "$STAGE_DIR"

SIZE=$(du -sh "$DMG_PATH" | awk '{print $1}')
echo "✅ Shareable DMG ready: $DMG_PATH ($SIZE)"
