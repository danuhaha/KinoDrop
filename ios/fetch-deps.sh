#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor"
mkdir -p "$VENDOR_DIR/zips" "$VENDOR_DIR/xcframeworks"
cd "$VENDOR_DIR"

cat << 'EOF' > urls.txt
TorrServerKit https://github.com/YouROK/TorrServer/releases/download/MatriX.153/TorrServer-ios-TorrServerKit.xcframework.zip
Libmpv https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libmpv.xcframework.zip
Libavcodec https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libavcodec.xcframework.zip
Libavdevice https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libavdevice.xcframework.zip
Libavfilter https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libavfilter.xcframework.zip
Libavformat https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libavformat.xcframework.zip
Libavutil https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libavutil.xcframework.zip
Libswresample https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libswresample.xcframework.zip
Libswscale https://github.com/mpvkit/MPVKit/releases/download/1.1.1/Libswscale.xcframework.zip
Libssl https://github.com/mpvkit/openssl-build/releases/download/3.3.5/Libssl.xcframework.zip
Libcrypto https://github.com/mpvkit/openssl-build/releases/download/3.3.5/Libcrypto.xcframework.zip
gmp https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gmp.xcframework.zip
nettle https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/nettle.xcframework.zip
hogweed https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/hogweed.xcframework.zip
gnutls https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gnutls.xcframework.zip
Libunibreak https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libunibreak.xcframework.zip
Libfreetype https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libfreetype.xcframework.zip
Libfribidi https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libfribidi.xcframework.zip
Libharfbuzz https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libharfbuzz.xcframework.zip
Libass https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libass.xcframework.zip
Libbluray https://github.com/mpvkit/libbluray-build/releases/download/1.4.0/Libbluray.xcframework.zip
Libuavs3d https://github.com/mpvkit/libuavs3d-build/releases/download/1.2.1-fix/Libuavs3d.xcframework.zip
Libdovi https://github.com/mpvkit/libdovi-build/releases/download/3.3.2/Libdovi.xcframework.zip
MoltenVK https://github.com/mpvkit/moltenvk-build/releases/download/1.4.2/MoltenVK.xcframework.zip
Libshaderc_combined https://github.com/mpvkit/libshaderc-build/releases/download/2025.5.0/Libshaderc_combined.xcframework.zip
lcms2 https://github.com/mpvkit/lcms2-build/releases/download/2.17.0/lcms2.xcframework.zip
Libplacebo https://github.com/mpvkit/libplacebo-build/releases/download/7.387.0/Libplacebo.xcframework.zip
Libdav1d https://github.com/mpvkit/libdav1d-build/releases/download/1.5.3/Libdav1d.xcframework.zip
Libuchardet https://github.com/mpvkit/libuchardet-build/releases/download/0.0.8/Libuchardet.xcframework.zip
EOF

cat urls.txt | xargs -P 6 -n 2 sh -c '
  name="$1"; url="$2"
  if [ ! -d "xcframeworks/${name}.xcframework" ]; then
    echo "⬇️  Downloading ${name}..."
    curl -fsSL -L "$url" -o "zips/${name}.zip" && unzip -q -o "zips/${name}.zip" -d "xcframeworks/" && rm -f "zips/${name}.zip"
  fi
' _

echo "✅ All $(ls -d xcframeworks/*.xcframework | wc -l | tr -d ' ') XCFrameworks ready in $VENDOR_DIR/xcframeworks"
