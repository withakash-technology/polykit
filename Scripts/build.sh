#!/bin/zsh
# Builds dist/Polykit.app. Signs with the "Polykit Dev" certificate if it exists, so macOS keeps
# the Screen Recording permission between builds. Without it, macOS asks again after each build.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)/Polykit"
app=dist/Polykit.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Polykit"
strip -x "$app/Contents/MacOS/Polykit"
if [[ ! -f dist/Polykit.icns || Sources/Polykit/UI/Glyph.swift -nt dist/Polykit.icns ]]; then
  swiftc Scripts/icon/main.swift Sources/Polykit/UI/Glyph.swift -o dist/make-icon
  dist/make-icon dist/Polykit.iconset
  iconutil -c icns dist/Polykit.iconset -o dist/Polykit.icns
fi
cp dist/Polykit.icns "$app/Contents/Resources/Polykit.icns"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.akash.polykit</string>
<key>CFBundleName</key><string>Polykit</string>
<key>CFBundleExecutable</key><string>Polykit</string>
<key>CFBundleIconFile</key><string>Polykit</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>15.4</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
if security find-certificate -c "Polykit Dev" >/dev/null 2>&1; then id="Polykit Dev"; else id="-"; fi
codesign --force --sign "$id" "$app"
codesign --verify --strict "$app"
echo "Built $app (signed with: $id)"
