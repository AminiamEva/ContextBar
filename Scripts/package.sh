#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Run packaging on an Apple Silicon macOS runner." >&2
    exit 1
fi

output_dir="${1:?Pass an absolute output directory}"
[[ "$output_dir" = /* ]]
version="${CONTEXTBAR_VERSION:-0.1.0}"
build_number="${GITHUB_RUN_NUMBER:-1}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$build_number" =~ ^[0-9]+$ ]]; then
    echo "Expected a numeric app version and build number." >&2
    exit 1
fi

swift build --configuration release --arch arm64 -Xswiftc -warnings-as-errors
binary_dir="$(swift build --configuration release --arch arm64 --show-bin-path)"

app="$output_dir/ContextBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Resources/EdgeMedia "$app/Contents/Resources/"
install -m 755 "$binary_dir/ContextBar" "$app/Contents/MacOS/ContextBar"
icon_temp="$(mktemp -d)"
trap 'rm -rf "$icon_temp"' EXIT
mkdir "$icon_temp/AppIcon.iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/AppIcon.png \
        --out "$icon_temp/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" Resources/AppIcon.png \
        --out "$icon_temp/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$icon_temp/AppIcon.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build_number" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"

[[ "$(lipo -archs "$app/Contents/MacOS/ContextBar")" == arm64 ]]
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"

rm -f "$output_dir/ContextBar-arm64.zip"
ditto -c -k --keepParent "$app" "$output_dir/ContextBar-arm64.zip"
