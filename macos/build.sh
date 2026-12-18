#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
[[ "$(uname -s)" = Darwin ]] || { echo "Building the Mac app requires macOS and Xcode Command Line Tools." >&2; exit 1; }
PYTHON="${PYTHON:-python3}"
ARCH="$(uname -m)"
VERSION="$("$PYTHON" -c 'import update; print(update.VERSION)')"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/council-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$ROOT/dist/macos"
APP="$ROOT/dist/macos/AI Council.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
"$PYTHON" -m PyInstaller --noconfirm --clean --onedir --name council-engine \
  --target-arch "$ARCH" --add-data "$ROOT/index.html:." --collect-data certifi \
  --distpath "$WORK/dist" --workpath "$WORK/build" --specpath "$WORK" "$ROOT/bridge.py"
ditto "$WORK/dist/council-engine" "$APP/Contents/Resources/engine"
xcrun swiftc -swift-version 5 -target "$ARCH-apple-macosx13.0" \
  -O -parse-as-library "$ROOT/macos/CouncilApp.swift" -framework AppKit -framework SwiftUI -framework WebKit \
  -o "$APP/Contents/MacOS/AI Council"
cp "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
xcrun swift "$ROOT/macos/Icon.swift" "$WORK/icon.png"
mkdir "$WORK/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size*2))
  sips -z "$double" "$double" "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
# Ad-hoc signing for local testing. Not Apple Developer ID/notarized distribution.
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$PYTHON" "$ROOT/macos/smoke_test.py" "$APP/Contents/Resources/engine/council-engine"
ZIP="$ROOT/dist/macos/AI_Council_Mac_${VERSION}_${ARCH}.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
(cd "$ROOT/dist/macos" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "Built $ZIP"
