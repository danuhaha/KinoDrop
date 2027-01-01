#!/bin/bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: ./release.sh v1.2.1"
  exit 1
fi

TAG="$1"
VER="${TAG#v}"
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

echo "🚀 Building local Liquid Glass DMG for $TAG..."
APP_VERSION="$VER" ./build-dmg.sh

DMG="$ROOT_DIR/KinoDrop-${VER}-AppleSilicon.dmg"
git tag -f "$TAG"
git push origin "$TAG" --force

if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "$DMG" --clobber
else
  gh release create "$TAG" "$DMG" --title "KinoDrop $TAG" --generate-notes
fi

echo "✅ Released $TAG with $DMG"
