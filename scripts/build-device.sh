#!/bin/bash
# Builds the mygo-music iOS device app (arm64) on a Mac with Xcode,
# replicating egoist/mygo's internal/mobile/ios buildApp (cmd/mygo/ios.go)
# without its provisioning-profile step: the .app is ad-hoc signed, and
# SideStore/AltStore re-signs it with the user's own Apple ID on install.
# Output: dist/ios-arm64/mygo-music-<version>.ipa
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/.*version: "\(.*\)",/\1/p' mygo.config.ts | head -1)
IDENTIFIER="dev.egoist.music"
NAME="MyGo Music"
MIN="17.0"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --sdk iphoneos --find clang)
TARGET="arm64-apple-ios${MIN}"
WORK=$(mktemp -d)
STAGE=""
cleanup() { rm -rf "$WORK" "$STAGE" 2>/dev/null || true; }
trap cleanup EXIT
BUNDLE="dist/ios-arm64/${NAME}.app"
mkdir -p "$BUNDLE"

echo "==> Compiling Go (c-archive, GOOS=ios)"
CGO_ENABLED=1 GOOS=ios GOARCH=arm64 CC="$CLANG -target $TARGET -isysroot $SDK" \
  go build -trimpath -buildmode=c-archive \
  -ldflags "-s -w -X 'github.com/egoist/mygo.packageName=${NAME}' \
            -X 'github.com/egoist/mygo.packageVersion=${VERSION}' \
            -X 'github.com/egoist/mygo.packageIdentifier=${IDENTIFIER}' \
            -X 'github.com/egoist/mygo.packageURLSchemes=mygo-music' \
            -X github.com/egoist/mygo.production=1" \
  -tags mygo_nodownload,mygo_noinspector \
  -o "$WORK/libapp.a" .

echo "==> Compiling the Swift host"
MODDIR=$(go list -m -f '{{.Dir}}' github.com/egoist/mygo)
HOST="$WORK/host"
mkdir -p "$HOST"
cp "$MODDIR/internal/mobile/ios/MyGo.h" "$HOST/"
cp -R "$MODDIR/internal/mobile/ios/Sources" "$HOST/"
SWIFT=()
while IFS= read -r f; do SWIFT+=("$f"); done < <(find "$HOST/Sources" -name '*.swift')

echo "==> Linking"
xcrun --sdk iphoneos swiftc -parse-as-library -module-name MyGoHost \
  -target "$TARGET" -sdk "$SDK" -import-objc-header "$HOST/MyGo.h" \
  -wmo -c -O -o "$WORK/host.o" "${SWIFT[@]}"
xcrun --sdk iphoneos swiftc -target "$TARGET" -sdk "$SDK" \
  "$WORK/host.o" "$WORK/libapp.a" \
  -o "$BUNDLE/${NAME}" -Xlinker -dead_strip -lresolv \
  -framework UIKit -framework WebKit -framework Metal -framework QuartzCore \
  -framework CoreText -framework CoreGraphics -framework Security \
  -framework CoreFoundation -framework UserNotifications \
  -framework UniformTypeIdentifiers -framework Network -framework AVFoundation

echo "==> Resources"
cp resources/icon.png resources/icon-dev.png "$BUNDLE/"

echo "==> Asset catalog (icon)"
CATALOG="$WORK/Assets.xcassets"
mkdir -p "$CATALOG/AppIcon.appiconset"
cp resources/icon.png "$CATALOG/AppIcon.appiconset/icon.png"
printf '%s' '{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"mygo","version":1}}' \
  > "$CATALOG/AppIcon.appiconset/Contents.json"
printf '%s' '{"info":{"author":"mygo","version":1}}' > "$CATALOG/Contents.json"
xcrun actool --compile "$BUNDLE" --platform iphoneos \
  --minimum-deployment-target "$MIN" --target-device iphone --target-device ipad \
  --app-icon AppIcon "$CATALOG" > /dev/null

echo "==> Info.plist"
cat > "$BUNDLE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>${IDENTIFIER}</string>
  <key>CFBundleExecutable</key><string>${NAME}</string>
  <key>CFBundleName</key><string>${NAME}</string>
  <key>CFBundleDisplayName</key><string>${NAME}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>${MIN}</string>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>UIDeviceFamily</key><array><real>1</real><real>2</real></array>
  <key>UILaunchScreen</key><dict/>
  <key>CADisableMinimumFrameDurationOnPhone</key><true/>
  <key>UIApplicationSupportsIndirectInputEvents</key><true/>
  <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
  <key>UISupportedInterfaceOrientations</key><array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
  <key>UISupportedInterfaceOrientations~ipad</key><array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>${IDENTIFIER}</string>
    <key>CFBundleURLSchemes</key><array><string>mygo-music</string></array>
  </dict></array>
</dict>
</plist>
PLIST

echo "==> PrivacyInfo.xcprivacy"
cat > "$BUNDLE/PrivacyInfo.xcprivacy" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key><false/>
  <key>NSPrivacyTrackingDomains</key><array/>
  <key>NSPrivacyCollectedDataTypes</key><array/>
  <key>NSPrivacyAccessedAPITypes</key><array>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategorySystemBootTime</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>35F9.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryDiskSpace</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>E174.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryUserDefaults</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>CA92.1</string></array></dict>
  </array>
</dict>
</plist>
PLIST

echo "==> Ad-hoc sign"
codesign --force --sign - "$BUNDLE"

echo "==> Packing IPA"
STAGE=$(mktemp -d)
mkdir -p "$STAGE/Payload"
cp -R "$BUNDLE" "$STAGE/Payload/"
IPA="dist/ios-arm64/mygo-music-${VERSION}.ipa"
ditto -c -k --sequesterRsrc --keepParent "$STAGE/Payload" "$IPA"
echo "Built: $IPA ($(du -h "$IPA" | cut -f1))"
exit 0
