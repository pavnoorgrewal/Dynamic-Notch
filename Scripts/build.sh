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

mkdir "$stage/DynamicNotch.iconset"
swift Scripts/MakeIcon.swift "$stage/DynamicNotch.iconset"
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
