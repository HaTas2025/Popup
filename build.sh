#!/bin/sh
# Baut Popup.app. Aufruf: sh build.sh <Zielordner>
# Ohne Zertifikat (Ad-hoc-Signatur) muss "Bedienungshilfen" nach jedem Neubau neu erlaubt werden.
set -e
SRC="$(cd "$(dirname "$0")" && pwd)"
APP="${1:?Zielordner fehlt}/Popup.app"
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
# Mit dem Zertifikat "Popup Signatur" bleibt die Erlaubnis bei Neubauten erhalten (macOS fragt beim Signieren).
if security find-certificate -c "Popup Signatur" >/dev/null 2>&1; then ID="Popup Signatur"; else ID="-"; fi
codesign --force --sign "$ID" "$APP"
echo "$APP"
