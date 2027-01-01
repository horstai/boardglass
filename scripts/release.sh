#!/bin/bash
# Makes what people download: dist/release/Boardglass.dmg, signed and notarized, and appcast.xml, where installed copies look for updates.
# It publishes nothing. Needs, in this Mac's keychain:
#   a Developer ID Application certificate                 SIGN="Developer ID Application: ..." if there is more than one
#   notarization credentials, under the name boardglass     xcrun notarytool store-credentials boardglass ...
#   the key that signs updates, also under boardglass       .build/artifacts/sparkle/Sparkle/bin/generate_keys --account boardglass
# Keep a copy of that last key somewhere safe (generate_keys --account boardglass -x FILE): without it, installed copies can't be updated.
set -euo pipefail
cd "$(dirname "$0")/.."
git diff --quiet HEAD || { echo "Commit your changes first: a release is built from a commit." >&2; exit 1; }
version=$(sed -n 's/.*version = "\(.*\)".*/\1/p' Sources/BoardglassKit/Boardglass.swift | head -1)
[ -z "$(git tag -l "v$version")" ] || { echo "v$version is out already. Raise the version in Sources/BoardglassKit/Boardglass.swift." >&2; exit 1; }
sign=${SIGN:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}
[ -n "$sign" ] || { echo "There is no Developer ID Application certificate in this keychain. Xcode > Settings > Accounts > Manage Certificates makes one." >&2; exit 1; }
swift package resolve
tools=.build/artifacts/sparkle/Sparkle/bin
key=$("$tools/generate_keys" --account boardglass -p)

SIGN="$sign" UPDATE_KEY="$key" scripts/build-app.sh
out=dist/release
rm -rf "$out"
mkdir -p "$out/disk"
ditto dist/Boardglass.app "$out/disk/Boardglass.app"
notarize() {     # the answer names what Apple didn't like
    local answer; answer=$(xcrun notarytool submit "$1" --keychain-profile boardglass --wait --output-format json)
    case "$answer" in *'"Accepted"'*) ;; *) echo "$answer" >&2; exit 1 ;; esac
}
ditto -c -k --keepParent "$out/disk/Boardglass.app" "$out/app.zip"
notarize "$out/app.zip"
xcrun stapler staple -q "$out/disk/Boardglass.app"     # so it also opens without a connection
rm "$out/app.zip"
ln -s /Applications "$out/disk/Applications"
hdiutil create -quiet -volname Boardglass -srcfolder "$out/disk" -fs HFS+ -format ULFO "$out/Boardglass.dmg"
rm -rf "$out/disk"
codesign --sign "$sign" --timestamp "$out/Boardglass.dmg"
notarize "$out/Boardglass.dmg"
xcrun stapler staple -q "$out/Boardglass.dmg"
"$tools/generate_appcast" --account boardglass --maximum-deltas 0 --link https://horstai.com/boardglass \
    --download-url-prefix "https://github.com/horstai/boardglass/releases/download/v$version/" "$out"

spctl --assess --type open --context context:primary-signature --verbose "$out/Boardglass.dmg"
echo "Boardglass $version, $(stat -f %z "$out/Boardglass.dmg") bytes, SHA-256 $(shasum -a 256 "$out/Boardglass.dmg" | cut -d' ' -f1)"
echo "To publish: gh release create v$version $out/Boardglass.dmg $out/appcast.xml"
