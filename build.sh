#!/bin/bash
# Build LASERAPP.app từ mã nguồn (cần Xcode hoặc Command Line Tools: xcode-select --install)
set -e
cd "$(dirname "$0")"

echo "▶︎ Đang biên dịch (release)…"
swift build -c release

APP="LASERAPP.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/LaserDa" "$APP/Contents/MacOS/LASERAPP"
cp Tools/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>LASERAPP</string>
  <key>CFBundleDisplayName</key><string>LASERAPP</string>
  <key>CFBundleIdentifier</key><string>vn.hung.laserda</string>
  <key>CFBundleExecutable</key><string>LASERAPP</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# ký ad-hoc để macOS cho chạy trên máy của mình
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "✓ Xong: $(pwd)/$APP"
echo "  Kéo LASERAPP.app vào thư mục Applications, hoặc chạy: open $APP"
