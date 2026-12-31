#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="0.1.0"
mkdir -p dist
# Build each architecture separately; combine Mach-O slices with Apple's lipo.
swift build -c release --arch arm64
arm="$(swift build -c release --arch arm64 --show-bin-path)/FinderPlus"
swift build -c release --arch x86_64
intel="$(swift build -c release --arch x86_64 --show-bin-path)/FinderPlus"
app="dist/FinderPlus.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "$arm" "$intel" -output "$app/Contents/MacOS/FinderPlus"
lipo "$app/Contents/MacOS/FinderPlus" -verify_arch arm64 x86_64
for arch in arm64 x86_64; do
  echo "Verify deployment target: $arch"
  xcrun vtool -arch "$arch" -show-build "$app/Contents/MacOS/FinderPlus" | tee "dist/build-$arch.txt"
  grep -Eq 'minos[[:space:]]+12\.0(\.0)?([[:space:]]|$)' "dist/build-$arch.txt"
done
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.alwaysme.finderplus</string>
<key>CFBundleName</key><string>FinderPlus</string>
<key>CFBundleDisplayName</key><string>FinderPlus</string>
<key>CFBundleExecutable</key><string>FinderPlus</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>12.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
iconset="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$iconset")"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/FinderPlus.app"
ln -s /Applications "$stage/Applications"
dmg="dist/FinderPlus-${version}-universal.dmg"
hdiutil create -volname "FinderPlus" -srcfolder "$stage" -format UDZO -ov "$dmg"
hdiutil verify "$dmg"
shasum -a 256 "$dmg" > "dist/FinderPlus-${version}-universal.dmg.sha256"
echo "打包完成: $dmg"
