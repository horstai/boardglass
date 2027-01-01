#!/bin/bash
# Builds dist/Boardglass.app: the app, the boardglass command and the demo simulator, for Apple silicon and Intel.
#   scripts/build-app.sh            signed for this Mac only
#   scripts/release.sh              for everybody: signed, notarized, and able to update itself
#   FAST=1 scripts/build-app.sh     this Mac's processor only
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/.*version = "\(.*\)".*/\1/p' Sources/BoardglassKit/Boardglass.swift | head -1)
archs=(--arch arm64 --arch x86_64) cmake_archs="arm64;x86_64"
if [ -n "${FAST:-}" ]; then archs=() cmake_archs=$(uname -m); fi
swift build -c release ${archs[@]+"${archs[@]}"}
bin=$(swift build -c release ${archs[@]+"${archs[@]}"} --show-bin-path)
cmake -B build/demo-release examples/demo -DCMAKE_BUILD_TYPE=Release "-DCMAKE_OSX_ARCHITECTURES=$cmake_archs" -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 ${LVGL_DIR:+-DLVGL_DIR=$LVGL_DIR} >/dev/null
cmake --build build/demo-release -j "$(sysctl -n hw.ncpu)" >/dev/null

app=dist/Boardglass.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bin" "$app/Contents/Frameworks"
cp "$bin/BoardglassApp" "$app/Contents/MacOS/Boardglass"
cp "$bin/boardglass-cli" "$app/Contents/Resources/bin/boardglass"
cp build/demo-release/boardglass-demo "$app/Contents/Resources/bin/"
cp -R "$bin/Sparkle.framework" "$app/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Boardglass"
# Only a release looks for updates: a copy built from source would be replaced by somebody else's build.
updates=
if [ -n "${UPDATE_KEY:-}" ]; then
    updates="<key>SUFeedURL</key><string>https://horstai.com/boardglass/appcast.xml</string><key>SUPublicEDKey</key><string>$UPDATE_KEY</string><key>SUVerifyUpdateBeforeExtraction</key><true/>"
fi
cp design/Boardglass.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Boardglass</string>
<key>CFBundleIdentifier</key><string>dev.boardglass.app</string>
<key>CFBundleExecutable</key><string>Boardglass</string>
<key>CFBundleIconFile</key><string>Boardglass</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
$updates
</dict></plist>
PLIST
sign=${SIGN:--}
if [ "$sign" = - ]; then options=(); else options=(--options runtime --timestamp); fi
sparkle="$app/Contents/Frameworks/Sparkle.framework"
for file in "$sparkle/Versions/B/XPCServices/"*.xpc "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle" "$app/Contents/Resources/bin/"* "$app"; do codesign --force --sign "$sign" ${options[@]+"${options[@]}"} "$file"; done
codesign --verify --deep --strict "$app"
echo "$app ($version)"
