#!/bin/zsh
set -eu
cd "$(dirname "$0")"
dir=$(mktemp -d)
app="$dir/Redmi Control.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$dir/Icon.iconset"
cp ProtocolTests.swift "$dir/main.swift"
swiftc Wire.swift Curve.swift "$dir/main.swift" -o "$dir/test"
"$dir/test" TestVectors.txt
clang -mmacosx-version-min=14.2 -O3 -c Filter.c -o "$dir/filter.o"
clang -O3 "$dir/filter.o" ResponseTests.c -o "$dir/response"
"$dir/response"
clang -O3 "$dir/filter.o" StartupTests.c -o "$dir/startup"
"$dir/startup"
swiftc -target arm64-apple-macos14.2 -import-objc-header Filter.h Audio.swift Curve.swift Link.swift Wire.swift main.swift "$dir/filter.o" -o "$app/Contents/MacOS/RedmiControl"
swift Icon.swift "$dir/Icon.iconset" "$app/Contents/Resources/Icon.icns"
cp Info.plist "$app/Contents/"
cp LICENSE-*.txt "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
dest="${DESTDIR:-$HOME/Applications}/Redmi Control.app"
mkdir -p "$(dirname "$dest")"
if [[ -d "$dest" ]]; then
    mkdir -p Versions
    mv "$dest" "Versions/previous-$(date +%Y%m%d-%H%M%S).app"
fi
mv "$app" "$dest"
