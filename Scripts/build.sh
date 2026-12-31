#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--universal" ]]; then
    options=(-c release --arch arm64 --arch x86_64)
    architectures=(arm64 x86_64)
elif [[ $# == 0 ]]; then
    options=(-c release)
    architectures=("$(uname -m)")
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

group="${DYNAMIC_NOTCH_SAFARI_GROUP:-}"
app_provision="${DYNAMIC_NOTCH_APP_PROVISIONING_PROFILE:-}"
extension_provision="${DYNAMIC_NOTCH_SAFARI_PROVISIONING_PROFILE:-}"
chrome_id="${DYNAMIC_NOTCH_CHROME_STORE_ID:-}"
edge_id="${DYNAMIC_NOTCH_EDGE_STORE_ID:-}"
firefox_listing="${DYNAMIC_NOTCH_FIREFOX_LISTING:-}"
if [[ -n "$group" ]]; then
    if [[ -z "$identity" || ! "$group" =~ ^(group|[A-Z0-9]{10})[.][a-zA-Z0-9.-]+$ ]]; then
        echo "Safari needs a valid app group and Developer ID signing."
        exit 2
    fi
    if [[ "$group" == group.* && ( ! -f "$app_provision" || ! -f "$extension_provision" ) ]]; then
        echo "Supply both Developer ID provisioning profiles for a provisioned Safari app group."
        exit 2
    fi
fi
for id in "$chrome_id" "$edge_id"; do
    if [[ -n "$id" && ! "$id" =~ ^[a-p]{32}$ ]]; then
        echo "An extension store ID is invalid."
        exit 2
    fi
done
if [[ -n "$firefox_listing" && ! "$firefox_listing" =~ ^[a-z0-9-]{1,80}$ ]]; then
    echo "The Firefox add-on listing slug is invalid."
    exit 2
fi

swift build "${options[@]}"
bin="$(swift build "${options[@]}" --show-bin-path)"
mkdir -p dist .build
stage="$(mktemp -d "$PWD/.build/notch-staging.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Dynamic Notch.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin/DynamicNotch" "$bundle/Contents/MacOS/DynamicNotch"
install -m 644 Scripts/Info.plist "$bundle/Contents/Info.plist"

browser="$bundle/Contents/Resources/Browser Extension"
mkdir -p "$browser/Chromium" "$browser/Firefox"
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

extension="$bundle/Contents/PlugIns/Safari Media.appex"
mkdir -p "$extension/Contents/MacOS" "$extension/Contents/Resources"
install -m 644 SafariExtension/Info.plist "$extension/Contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$bundle/Contents/Info.plist")
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$extension/Contents/Info.plist"
done
install -m 644 SafariExtension/manifest.json SafariExtension/safari-background.html \
    BrowserExtension/media.js BrowserExtension/content.js BrowserExtension/background.js "$extension/Contents/Resources/"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
slices=()
for arch in "${architectures[@]}"; do
    slice="$stage/SafariMediaExtension-$arch"
    xcrun swiftc -O -sdk "$sdk" -target "$arch-apple-macos14.0" -module-name SafariMediaExtension \
        -application-extension -parse-as-library -Xlinker -e -Xlinker _NSExtensionMain \
        SafariExtension/SafariWebExtensionHandler.swift Sources/Dynamic-Notch/SafariMailbox.swift \
        Sources/Dynamic-Notch/BrowserProtocol.swift -o "$slice"
    slices+=("$slice")
done
if [[ ${#slices[@]} == 1 ]]; then
    install -m 755 "${slices[0]}" "$extension/Contents/MacOS/SafariMediaExtension"
else
    lipo -create "${slices[@]}" -output "$extension/Contents/MacOS/SafariMediaExtension"
fi

app_entitlements="$stage/app.entitlements"
extension_entitlements="$stage/safari.entitlements"
cp Scripts/Distribution.entitlements "$app_entitlements"
cp SafariExtension/Sandbox.entitlements "$extension_entitlements"
if [[ -n "$group" ]]; then
    for file in "$bundle/Contents/Info.plist" "$extension/Contents/Info.plist"; do
        /usr/libexec/PlistBuddy -c "Add :DynamicNotchSafariAppGroup string $group" "$file"
    done
    for entitlements in "$app_entitlements" "$extension_entitlements"; do
        /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" \
            -c "Add :com.apple.security.application-groups:0 string $group" "$entitlements"
    done
    if [[ "$group" == group.* ]]; then
        install -m 644 "$app_provision" "$bundle/Contents/embedded.provisionprofile"
        install -m 644 "$extension_provision" "$extension/Contents/embedded.provisionprofile"
    fi
fi
if [[ -n "$chrome_id" ]]; then
    /usr/libexec/PlistBuddy -c "Add :DynamicNotchChromeStoreID string $chrome_id" "$bundle/Contents/Info.plist"
fi
if [[ -n "$edge_id" ]]; then
    /usr/libexec/PlistBuddy -c "Add :DynamicNotchEdgeStoreID string $edge_id" "$bundle/Contents/Info.plist"
fi
if [[ -n "$firefox_listing" ]]; then
    /usr/libexec/PlistBuddy -c "Add :DynamicNotchFirefoxListing string $firefox_listing" "$bundle/Contents/Info.plist"
fi

mkdir "$stage/DynamicNotch.iconset"
swift Scripts/MakeIcon.swift "$stage/DynamicNotch.iconset" "$PWD/Assets/Dynamic Notch Icon.png"
iconutil -c icns "$stage/DynamicNotch.iconset" -o "$bundle/Contents/Resources/DynamicNotch.icns"

xattr -cr "$bundle"
if [[ -n "$identity" ]]; then
    codesign --force --options runtime --timestamp --entitlements "$extension_entitlements" --sign "$identity" "$extension"
    xattr -cr "$bundle"
    codesign --force --options runtime --timestamp --entitlements "$app_entitlements" --sign "$identity" "$bundle"
    codesign --verify --deep --strict "$bundle"
    if [[ -n "$group" && "$group" != group.* ]]; then
        team=$(codesign -dv --verbose=2 "$bundle" 2>&1 | sed -n 's/^TeamIdentifier=//p')
        if [[ -z "$team" || "${group%%.*}" != "$team" ]]; then
            echo "The Safari app group prefix must match the signing team."
            exit 2
        fi
    fi
    ditto -c -k --keepParent "$bundle" "$stage/Notarization.zip"
    xcrun notarytool submit "$stage/Notarization.zip" --keychain-profile "$profile" --wait
    xcrun stapler staple "$bundle"
    ditto -c -k --keepParent "$bundle" "$stage/Dynamic-Notch-macOS.zip"
else
    codesign --force --entitlements "$extension_entitlements" --sign - "$extension"
    xattr -cr "$bundle"
    codesign --force --sign - "$bundle"
    ditto -c -k --keepParent --norsrc --noextattr "$bundle" "$stage/Dynamic-Notch-macOS.zip"
fi

# Verify the copy delivered to users, including any stapled notarization ticket.
ditto -x -k "$stage/Dynamic-Notch-macOS.zip" "$stage/Verification"
archived_bundle="$stage/Verification/Dynamic Notch.app"
xattr -cr "$archived_bundle"
# Finder can add a bundle flag to an extracted app while packaging. Retry strict
# verification after removing only that generated attribute from the temporary copy.
verification=""
for attempt in 1 2 3 4; do
    if verification="$(codesign --verify --deep --strict --verbose=2 "$archived_bundle" 2>&1)"; then
        break
    fi
    if [[ "$attempt" == 4 || "$verification" != *"Disallowed xattr com.apple.FinderInfo"* ]]; then
        printf '%s\n' "$verification" >&2
        exit 1
    fi
    xattr -rd com.apple.FinderInfo "$archived_bundle"
done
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
