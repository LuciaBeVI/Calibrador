#!/bin/bash
# Compila Calibrador y arma build/Calibrador.app (solo necesita las Command Line Tools).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/Calibrador.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Calibrador "$APP/Contents/MacOS/Calibrador"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.calibrador.app</string>
  <key>CFBundleName</key><string>Calibrador</string>
  <key>CFBundleDisplayName</key><string>Calibrador</string>
  <key>CFBundleExecutable</key><string>Calibrador</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# Runtime reforzado: sin inyección de código ni bibliotecas sin firmar, y sin permisos extra (ni red).
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Listo: $(pwd)/$APP"
