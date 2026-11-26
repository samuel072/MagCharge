#!/bin/bash
set -euo pipefail

project=$(cd "$(dirname "$0")/.." && pwd)
cd "$project"
derived="$project/.build/magcharge-xcode"
for scheme in MagCharge MagChargeHelper; do
    /usr/bin/xcodebuild -quiet -scheme "$scheme" -configuration Release \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" build
done
products="$derived/Build/Products/Release"
destination="${MAGCHARGE_DIST:-$project/dist}"
mkdir -p "$destination"
stage=$(mktemp -d "$destination/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/MagCharge.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

# 从一份 1024 像素的源图生成 Finder 所需的标准与 Retina 尺寸。
iconset="$stage/MagCharge.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    retina=$((size * 2))
    /usr/bin/sips -z "$size" "$size" "$project/Resources/MagCharge.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    /usr/bin/sips -z "$retina" "$retina" "$project/Resources/MagCharge.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$app/Contents/Resources/MagCharge.icns"

/usr/bin/install -m 755 "$products/MagCharge" "$app/Contents/MacOS/MagCharge"
/usr/bin/install -m 755 "$products/MagChargeHelper" "$app/Contents/Helpers/MagChargeHelper"
/usr/bin/install -m 644 "$project/scripts/install-helper.sh" "$app/Contents/Resources/install-helper.sh"
/usr/bin/install -m 644 "$project/scripts/uninstall-helper.sh" "$app/Contents/Resources/uninstall-helper.sh"
/usr/bin/install -m 755 "$project/scripts/helper-command.sh" "$app/Contents/Resources/安装后台助手.command"
/usr/bin/install -m 755 "$project/scripts/helper-command.sh" "$app/Contents/Resources/卸载后台助手.command"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MagCharge</string>
    <key>CFBundleIdentifier</key><string>com.huang.MagCharge</string>
    <key>CFBundleName</key><string>MagCharge</string>
    <key>CFBundleIconFile</key><string>MagCharge.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.3.2</string>
    <key>CFBundleVersion</key><string>9</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
objects="$derived/Build/Intermediates.noindex/MagCharge.build/Release/MagCharge.build/Objects-normal/arm64"
find "$objects" -name '*.swiftconstvalues' -print > "$stage/intents-consts"
test -s "$stage/intents-consts"
/usr/bin/xcrun appintentsmetadataprocessor --toolchain-dir "$(/usr/bin/xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --module-name MagCharge --sdk-root "$(/usr/bin/xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(/usr/bin/xcodebuild -version | /usr/bin/sed -n 's/^Build version //p')" \
    --platform-family macOS --deployment-target 15.0 --bundle-identifier com.huang.MagCharge \
    --output "$app/Contents/Resources" --target-triple arm64-apple-macos15.0 \
    --binary-file "$app/Contents/MacOS/MagCharge" --source-file-list "$objects/MagCharge.SwiftFileList" \
    --swift-const-vals-list "$stage/intents-consts" --force --compile-time-extraction --no-app-shortcuts-localization
test -s "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --options runtime --identifier com.huang.MagCharge.helper "$app/Contents/Helpers/MagChargeHelper"
/usr/bin/codesign --force --sign - --options runtime "$app"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ -e "$destination/MagCharge.app" ]]; then
    mv "$destination/MagCharge.app" "$stage/previous.app"
fi
if ! mv "$app" "$destination/MagCharge.app"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination/MagCharge.app"; fi
    exit 1
fi
printf '%s\n' "$destination/MagCharge.app"
