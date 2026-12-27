#!/bin/sh
# Builds Popup.app. Usage: sh build.sh <target folder>
# Without a certificate (ad-hoc signature) Accessibility must be granted again after every rebuild.
set -e
SRC="$(cd "$(dirname "$0")" && pwd)"
APP="${1:?target folder missing}/Popup.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 "$SRC/main.swift" -o "$APP/Contents/MacOS/Popup"
[ "$SRC" = "$(cd "$APP/Contents/Resources" && pwd)" ] || cp "$SRC/main.swift" "$SRC/build.sh" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Popup</string>
  <key>CFBundleIdentifier</key><string>local.popup</string>
  <key>CFBundleExecutable</key><string>Popup</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
# With a certificate named "Popup Signing" the permission survives rebuilds (macOS asks when signing).
ID="-"
for name in "Popup Signing" "Popup Signatur"; do
  if security find-certificate -c "$name" >/dev/null 2>&1; then ID="$name"; break; fi
done
codesign --force --sign "$ID" "$APP"
echo "$APP"
