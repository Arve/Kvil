#!/bin/bash
# Builds "Needlecam Test.app" beside this file.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Needlecam
app="Needlecam Test.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Needlecam" "$app/Contents/MacOS/Needlecam"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.kvil.needlecam-test</string><key>CFBundleName</key><string>Needlecam Test</string><key>CFBundleExecutable</key><string>Needlecam</string><key>CFBundlePackageType</key><string>APPL</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force --sign - "$app"
