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
signing_keychain=""
cleanup() {
    if [[ -n "$signing_keychain" ]]; then
        security delete-keychain "$signing_keychain" >/dev/null 2>&1 || true
    fi
    rm -rf "$icon_temp"
}
trap cleanup EXIT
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
signing_identity="${CONTEXTBAR_SIGN_IDENTITY:-}"
if [[ -n "${CONTEXTBAR_DEVELOPER_ID_P12:-}" ]]; then
    signing_keychain="$icon_temp/contextbar-signing.keychain-db"
    keychain_password="$(openssl rand -hex 24)"
    security create-keychain -p "$keychain_password" "$signing_keychain"
    security unlock-keychain -p "$keychain_password" "$signing_keychain"
    printf '%s' "$CONTEXTBAR_DEVELOPER_ID_P12" | base64 -D > "$icon_temp/developer-id.p12"
    security import "$icon_temp/developer-id.p12" -k "$signing_keychain" -f pkcs12 \
        -P "${CONTEXTBAR_DEVELOPER_ID_PASSWORD:-}" -T /usr/bin/codesign
    security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$signing_keychain"
    signing_identity="$(security find-identity -v -p codesigning "$signing_keychain" \
        | awk '/"Developer ID Application:/ && !found { print $2; found=1 }')"
    if [[ -z "$signing_identity" ]]; then
        echo "The configured signing archive must contain a Developer ID Application identity." >&2
        exit 1
    fi
fi

if [[ -n "$signing_identity" ]]; then
    if [[ -n "$signing_keychain" ]]; then
        codesign --force --options runtime --timestamp --keychain "$signing_keychain" --sign "$signing_identity" "$app"
    else
        codesign --force --options runtime --timestamp --sign "$signing_identity" "$app"
    fi
    codesign --verify --test-requirement='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"

rm -f "$output_dir/ContextBar-arm64.zip"
ditto -c -k --keepParent "$app" "$output_dir/ContextBar-arm64.zip"
