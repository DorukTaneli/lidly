#!/bin/zsh
set -eu
cd "${0:A:h}"
bundle="$HOME/Applications/Remote Wake.app"
mkdir -p "$bundle/Contents/MacOS"
swiftc -O main.swift -o RemoteWake
install -m 755 RemoteWake "$bundle/Contents/MacOS/RemoteWake"
cp Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
