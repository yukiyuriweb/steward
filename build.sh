#!/bin/sh
# Builds Steward.app into ./build.
#   ./build.sh            build build/Steward.app
#   ./build.sh --install  also copy it to ~/Applications and relaunch it
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Steward.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Steward "$APP/Contents/MacOS/Steward"

# App icon
ICONSET=.build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
swift scripts/make-icon.swift .build/icon_1024.png
for s in 16 32 128 256 512; do
    sips -z $s $s .build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) .build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# UI strings are English in code; other languages live in Localization/*.lproj
cp -R Localization/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Steward</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>ja</string></array>
    <key>CFBundleIdentifier</key><string>local.steward</string>
    <key>CFBundleExecutable</key><string>Steward</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
    DEST=~/Applications/Steward.app
    # Quit your running copy so the new one opens in its place. Wait up to 5 seconds for it
    # to quit (it may be showing a dialog), then stop it.
    me=$(id -u)
    if pgrep -u "$me" -x Steward >/dev/null; then
        osascript -e 'quit app id "local.steward"' >/dev/null 2>&1 || true
        i=0
        while pgrep -u "$me" -x Steward >/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 25 ]; then
                pkill -u "$me" -x Steward || true
                sleep 0.5
                break
            fi
            sleep 0.2
        done
    fi
    mkdir -p ~/Applications
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    open "$DEST"
    echo "Installed $DEST"
fi
