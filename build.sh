#!/bin/zsh
set -eu
cd "${0:A:h}"
bundle="$HOME/Applications/lidly.app"
mkdir -p "$bundle/Contents/MacOS"
swiftc -O main.swift -o lidly
install -m 755 lidly "$bundle/Contents/MacOS/lidly"
cp Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
