#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd)"
DESTINATION="${1:-/Applications}"
SIGNING_DIR="$HOME/Library/Application Support/ClipShelf Signing"
KEYCHAIN="$SIGNING_DIR/signing.keychain-db"
if [[ "${ADHOC_SIGN:-0}" != 1 ]] && [[ ! -f "$KEYCHAIN" || ! -f "$SIGNING_DIR/password" ]]; then
    printf 'Set up the local signing identity first: bash "%s/scripts/create-signing-key.sh"\n' "$PROJECT_DIR" >&2
    exit 1
fi
mkdir -p "$DESTINATION"
DESTINATION="$(cd -- "$DESTINATION" && pwd)"
cd "$PROJECT_DIR"
swift build -c release --product ClipShelf --arch arm64
BINARY_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
STAGING_DIR="$(mktemp -d "$DESTINATION/.clipshelf-build.XXXXXXXX")"
trap 'rm -rf -- "$STAGING_DIR"' EXIT
APP="$STAGING_DIR/ClipShelf.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY_DIR/ClipShelf" "$APP/Contents/MacOS/ClipShelf"
# SwiftPM resource bundles must travel with the executable, including outside .build.
RESOURCE_BUNDLE="ClipShelf_ClipShelfCore.bundle"
cp -R "$BINARY_DIR/$RESOURCE_BUNDLE" "$APP/Contents/Resources/$RESOURCE_BUNDLE"
for LANGUAGE in en ru; do
    mkdir -p "$APP/Contents/Resources/$LANGUAGE.lproj"
    cp "$PROJECT_DIR/Resources/$LANGUAGE.lproj/InfoPlist.strings" "$APP/Contents/Resources/$LANGUAGE.lproj/InfoPlist.strings"
done
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.clipshelf.mac</string>
<key>CFBundleName</key><string>ClipShelf</string>
<key>CFBundleDisplayName</key><string>ClipShelf</string>
<key>CFBundleExecutable</key><string>ClipShelf</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.1</string>
<key>CFBundleVersion</key><string>4</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPasteboardUsageDescription</key><string>ClipShelf saves a local history of copied text, links, and images.</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
</dict></plist>
PLIST
swift "$PROJECT_DIR/scripts/MakeIcon.swift" "$APP/Contents/Resources/AppIcon.icns"
if [[ "${ADHOC_SIGN:-0}" == 1 ]]; then
    /usr/bin/codesign --force --sign - --timestamp=none "$APP"
    /usr/bin/codesign --verify --strict "$APP"
    # Export only into an empty staging directory. Never replace an installed app.
    [[ ! -e "$DESTINATION/ClipShelf.app" ]] || exit 1
    mv "$APP" "$DESTINATION/"
    exit 0
fi
/usr/bin/security unlock-keychain -p "$(< "$SIGNING_DIR/password")" "$KEYCHAIN"
/usr/bin/codesign --force --keychain "$KEYCHAIN" --sign 'ClipShelf Local Code Signing' --timestamp=none "$APP"
/usr/bin/codesign --verify --strict "$APP"
plutil -lint "$APP/Contents/Info.plist"
swift "$PROJECT_DIR/scripts/InstallApp.swift" "$APP" "$DESTINATION"
printf 'Готово: %s\n' "$DESTINATION/ClipShelf.app"
