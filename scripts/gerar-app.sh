#!/bin/bash
# Gera dist/Meu REST.app (assinatura local, para uso neste Mac).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product RESTMac
BIN="$(swift build -c release --show-bin-path)/RESTMac"
APP="dist/Meu REST.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RESTMac"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/AppIcon.iconset"; swift scripts/icone.swift "$T/AppIcon.iconset"
iconutil -c icns "$T/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
# NSAllowsArbitraryLoads: sem isso o macOS bloqueia http://, comum em servidor interno.
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RESTMac</string>
<key>CFBundleIdentifier</key><string>local.meurest</string>
<key>CFBundleName</key><string>Meu REST</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
<key>NSLocalNetworkUsageDescription</key><string>Para enviar requisições a servidores da sua rede.</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Gerado: $APP"
