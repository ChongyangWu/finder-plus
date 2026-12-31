#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="0.1.0"
mkdir -p dist
# Build each architecture separately; combine Mach-O slices with Apple's lipo.
swift build -c release --arch arm64
arm="$(swift build -c release --arch arm64 --show-bin-path)/MacFinder"
swift build -c release --arch x86_64
intel="$(swift build -c release --arch x86_64 --show-bin-path)/MacFinder"
app="dist/MacFinder.app"
mkdir -p "$app/Contents/MacOS"
lipo -create "$arm" "$intel" -output "$app/Contents/MacOS/MacFinder"
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/MacFinder"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.alwaysme.macfinder</string>
<key>CFBundleName</key><string>Mac Finder</string>
<key>CFBundleDisplayName</key><string>Mac Finder</string>
<key>CFBundleExecutable</key><string>MacFinder</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/MacFinder.app"
ln -s /Applications "$stage/Applications"
dmg="dist/MacFinder-${version}-universal.dmg"
hdiutil create -volname "Mac Finder" -srcfolder "$stage" -format UDZO -ov "$dmg"
hdiutil verify "$dmg"
shasum -a 256 "$dmg" > "dist/MacFinder-${version}-universal.dmg.sha256"
echo "打包完成: $dmg"
