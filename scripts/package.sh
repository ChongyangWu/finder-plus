#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(cat VERSION)"
build_number="${GITHUB_RUN_NUMBER:-1}"
minimum_macos="12.0"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
  echo "Invalid version or build number." >&2
  exit 1
fi

mkdir -p dist
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Compile each Swift architecture once. The universal image reuses both binaries.
swift build -c release --arch arm64
arm_binary="$(swift build -c release --arch arm64 --show-bin-path)/FinderPlus"
swift build -c release --arch x86_64
intel_binary="$(swift build -c release --arch x86_64 --show-bin-path)/FinderPlus"

create_icon() {
  local iconset="$work/AppIcon.iconset"
  mkdir -p "$iconset"
  for size in 16 32 128 256 512; do
    local double=$((size * 2))
    sips -z "$size" "$size" resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$iconset" -o "$work/AppIcon.icns"
}

write_info_plist() {
  local plist="$1"
  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>org.alwaysme.finderplus</string>
    <key>CFBundleName</key>
    <string>FinderPlus</string>
    <key>CFBundleDisplayName</key>
    <string>FinderPlus</string>
    <key>CFBundleExecutable</key>
    <string>FinderPlus</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${version}</string>
    <key>CFBundleVersion</key>
    <string>${build_number}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${minimum_macos}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
  plutil -lint "$plist"
}

verify_architecture() {
  local binary="$1"
  local architecture="$2"
  local expected
  case "$architecture" in
    arm64) expected="arm64" ;;
    x86_64) expected="x86_64" ;;
    universal) expected="arm64 x86_64" ;;
    *) echo "Unsupported architecture: $architecture" >&2; return 1 ;;
  esac

  local -a slices
  read -r -a slices <<< "$expected"
  lipo "$binary" -verify_arch "${slices[@]}"
  local actual
  actual="$(lipo -archs "$binary")"
  if [[ "$(wc -w <<< "$actual" | tr -d ' ')" -ne "${#slices[@]}" ]]; then
    echo "Unexpected architecture slices: $actual" >&2
    return 1
  fi

  for slice in "${slices[@]}"; do
    local details
    details="$(xcrun vtool -arch "$slice" -show-build "$binary")"
    echo "$details"
    grep -Eq 'minos[[:space:]]+12\.0(\.0)?([[:space:]]|$)' <<< "$details"
  done
}

package_variant() {
  local architecture="$1"
  local stage="$work/stage-$architecture"
  local app="$stage/FinderPlus.app"
  local executable="$app/Contents/MacOS/FinderPlus"
  local filename="FinderPlus-${version}-${architecture}.dmg"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  case "$architecture" in
    arm64) cp "$arm_binary" "$executable" ;;
    x86_64) cp "$intel_binary" "$executable" ;;
    universal) lipo -create "$arm_binary" "$intel_binary" -output "$executable" ;;
  esac

  verify_architecture "$executable" "$architecture"
  write_info_plist "$app/Contents/Info.plist"
  cp "$work/AppIcon.icns" "$app/Contents/Resources/"
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
  ln -s /Applications "$stage/Applications"

  hdiutil create -volname "FinderPlus" -srcfolder "$stage" -format UDZO -ov "dist/$filename"
  hdiutil verify "dist/$filename"
  (
    cd dist
    shasum -a 256 "$filename" > "$filename.sha256"
    shasum -a 256 -c "$filename.sha256"
  )
  echo "Packaged dist/$filename"
}

create_icon
for architecture in arm64 x86_64 universal; do
  package_variant "$architecture"
done
