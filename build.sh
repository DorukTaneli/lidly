#!/bin/zsh
set -eu
cd "${0:A:h}"
bundle="${1:-.build/lidly.app}"
mkdir -p "$bundle/Contents/MacOS"
mkdir -p "$bundle/Contents/Resources"
install -m 644 LICENSE BRANDING.md "$bundle/Contents/Resources/"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/lidly.iconset"
swiftc Icon.swift tools/AppIcon.swift -o "$tmp/app-icon"
"$tmp/app-icon" "$tmp/lidly.iconset"
iconutil -c icns "$tmp/lidly.iconset" -o "$bundle/Contents/Resources/lidly.icns"
swiftc -O main.swift Icon.swift -o lidly
install -m 755 lidly "$bundle/Contents/MacOS/lidly"
cp Info.plist "$bundle/Contents/Info.plist"
if [[ -n "${2:-}" ]]; then
    plutil -insert LidlyLoginExecutable -string "$2" "$bundle/Contents/Info.plist"
fi
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
