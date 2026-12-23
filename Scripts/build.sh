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

swift build "${options[@]}"
bin="$(swift build "${options[@]}" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "${TMPDIR:-/tmp}/dynamic-notch-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Dynamic Notch.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin/DynamicNotch" "$bundle/Contents/MacOS/DynamicNotch"
install -m 644 Scripts/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Scripts/agent-status.py "$bundle/Contents/Resources/agent-status.py"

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
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto -c -k --keepParent --norsrc --noextattr "$bundle" "$stage/Dynamic-Notch-macOS.zip"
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
