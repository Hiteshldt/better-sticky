#!/bin/zsh
# Builds Better Sticky.app and zips it to dist/Better-Sticky-<version>.zip for a release.
# `zsh scripts/build-app.sh --install` puts it in /Applications and opens it instead.
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
# Universal: runs on Apple silicon and Intel Macs.
swift build --disable-sandbox -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/BetterSticky"

NAME="Better Sticky"
BUNDLE_ID="local.better.sticky"
VERSION="1.3.0"
BUILD="5"
# Assemble where Spotlight never looks (.noindex), so a build copy is never listed beside the installed app.
APP="$PWD/.build/app.noindex/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Replace the binary atomically so a copy that's still running isn't corrupted mid-flight.
cp "$BIN" "$APP/Contents/MacOS/BetterSticky.new"
mv -f "$APP/Contents/MacOS/BetterSticky.new" "$APP/Contents/MacOS/BetterSticky"

rm -rf .build/BetterSticky.iconset
swift scripts/make-icon.swift "$PWD/.build/BetterSticky.iconset"
iconutil -c icns .build/BetterSticky.iconset -o "$APP/Contents/Resources/BetterSticky.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleExecutable</key><string>BetterSticky</string>
<key>CFBundleIconFile</key><string>BetterSticky</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>Free and open source (MIT)</string>
<key>NSDocumentsFolderUsageDescription</key><string>Better Sticky saves backups and exports to the folder you pick.</string>
<key>NSDesktopFolderUsageDescription</key><string>Better Sticky saves backups and exports to the folder you pick.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Better Sticky saves backups and exports to the folder you pick.</string>
<key>NSFileProviderDomainUsageDescription</key><string>Better Sticky copies its daily backup into the cloud folder you choose (iCloud Drive, Google Drive, OneDrive or Dropbox).</string>
</dict></plist>
PLIST

# For your own install, sign with your local Apple Development identity when there is one, so macOS keeps
# the login item across updates. A release is signed ad hoc: a development certificate's name is your Apple ID
# email, which shouldn't ship to everyone, and it doesn't help other Macs open the app anyway.
# A Developer ID identity (from the paid Apple Developer Program) is used for releases when present.
if [[ "${1:-}" == "--install" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/ { print $2; exit }')
else
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ { print $2; exit }')
fi
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
echo "Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  sleep 1
  rm -rf "/Applications/$NAME.app.new"
  ditto "$APP" "/Applications/$NAME.app.new"
  rm -rf "/Applications/$NAME.app"
  mv "/Applications/$NAME.app.new" "/Applications/$NAME.app"
  rm -rf "$APP"
  echo "Installed: /Applications/$NAME.app"
  open "/Applications/$NAME.app"
else
  mkdir -p dist
  ZIP="$PWD/dist/Better-Sticky-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  # The same zip under a fixed name, so .../releases/latest/download/Better-Sticky.zip always works.
  cp "$ZIP" "$PWD/dist/Better-Sticky.zip"
  rm -rf "$APP"
  echo "Zipped: $ZIP (and dist/Better-Sticky.zip)"
fi
