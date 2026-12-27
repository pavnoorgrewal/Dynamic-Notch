#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--universal" ]]; then
    options=(-c release --arch arm64 --arch x86_64)
elif [[ $# == 0 ]]; then
    options=(-c release)
else
    echo "Usage: Scripts/build.sh [--universal]" >&2
    exit 2
fi

identity="${DYNAMIC_NOTCH_SIGN_IDENTITY:-}"
profile="${DYNAMIC_NOTCH_NOTARY_PROFILE:-}"
if [[ -n "$identity" || -n "$profile" ]]; then
    if [[ -z "$identity" || -z "$profile" ]]; then
        echo "Set both DYNAMIC_NOTCH_SIGN_IDENTITY and DYNAMIC_NOTCH_NOTARY_PROFILE." >&2
        exit 2
    fi
    if ! security find-identity -v -p codesigning | grep -F 'Developer ID Application:' | grep -F -- "$identity" >/dev/null; then
        echo "The requested Developer ID Application signing identity is unavailable." >&2
        exit 2
    fi
fi

swift build "${options[@]}"
bin="$(swift build "${options[@]}" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "${TMPDIR:-/tmp}/dynamic-notch-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Dynamic Notch.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin/DynamicNotch" "$bundle/Contents/MacOS/DynamicNotch"
install -m 644 Scripts/Info.plist "$bundle/Contents/Info.plist"

browser="$bundle/Contents/Resources/Browser Extension"
mkdir -p "$browser/Chromium" "$browser/Firefox" "$browser/Safari"
install -m 644 BrowserExtension/media.js "$browser/Safari/media.js"
for family in Chromium Firefox; do
    for script in media content background; do
        install -m 644 "BrowserExtension/$script.js" "$browser/$family/$script.js"
    done
done
install -m 644 BrowserExtension/manifest.chromium.json "$browser/Chromium/manifest.json"
install -m 644 BrowserExtension/manifest.firefox.json "$browser/Firefox/manifest.json"
install -m 644 BrowserExtension/chromium-id.txt "$browser/chromium-id.txt"
for browser_id in com.google.Chrome com.microsoft.edgemac org.mozilla.firefox; do
    install -m 755 BrowserExtension/native-host.sh "$browser/host-$browser_id"
done

mkdir "$stage/DynamicNotch.iconset"
swift Scripts/MakeIcon.swift "$stage/DynamicNotch.iconset" "$PWD/Assets/Dynamic Notch Icon.png"
iconutil -c icns "$stage/DynamicNotch.iconset" -o "$bundle/Contents/Resources/DynamicNotch.icns"

xattr -cr "$bundle"
if [[ -n "$identity" ]]; then
    codesign --force --options runtime --timestamp --entitlements Scripts/Distribution.entitlements --sign "$identity" "$bundle"
    codesign --verify --strict "$bundle"
    ditto -c -k --keepParent "$bundle" "$stage/Notarization.zip"
    xcrun notarytool submit "$stage/Notarization.zip" --keychain-profile "$profile" --wait
    xcrun stapler staple "$bundle"
    ditto -c -k --keepParent "$bundle" "$stage/Dynamic-Notch-macOS.zip"
else
    codesign --force --sign - "$bundle"
    ditto -c -k --keepParent --norsrc --noextattr "$bundle" "$stage/Dynamic-Notch-macOS.zip"
fi

# Verify the copy delivered to users, including any stapled notarization ticket.
ditto -x -k "$stage/Dynamic-Notch-macOS.zip" "$stage/Verification"
archived_bundle="$stage/Verification/Dynamic Notch.app"
codesign --verify --deep --strict "$archived_bundle"
if [[ -n "$identity" ]]; then
    xcrun stapler validate "$archived_bundle"
    spctl --assess --type execute --verbose "$archived_bundle"
fi

destination="$PWD/dist/Dynamic Notch.app"
if [[ -e "$destination" ]]; then
    mv "$destination" "$stage/Previous.app"
fi
if ! mv "$bundle" "$destination"; then
    if [[ -e "$stage/Previous.app" ]]; then
        mv "$stage/Previous.app" "$destination"
    fi
    exit 1
fi
mv -f "$stage/Dynamic-Notch-macOS.zip" "$PWD/dist/Dynamic-Notch-macOS.zip"
printf '%s\n' "$destination" "$PWD/dist/Dynamic-Notch-macOS.zip"
