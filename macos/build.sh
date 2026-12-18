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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
SPARKLE="${SPARKLE_DIST:-$WORK/sparkle}"
if [[ -z "${SPARKLE_DIST:-}" ]]; then bash "$ROOT/macos/fetch_sparkle.sh" "$SPARKLE"; fi
ditto "$SPARKLE/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
"$PYTHON" -m PyInstaller --noconfirm --clean --onedir --name council-engine \
  --target-arch "$ARCH" --add-data "$ROOT/index.html:." --collect-data certifi \
  --distpath "$WORK/dist" --workpath "$WORK/build" --specpath "$WORK" "$ROOT/bridge.py"
ditto "$WORK/dist/council-engine" "$APP/Contents/Resources/engine"
xcrun swiftc -swift-version 5 -target "$ARCH-apple-macosx13.0" \
  -O -parse-as-library "$ROOT/macos/CouncilApp.swift" "$ROOT/macos/MacUpdates.swift" -framework AppKit -framework SwiftUI -framework WebKit \
  -F "$APP/Contents/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$APP/Contents/MacOS/AI Council"
cp "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
"$PYTHON" "$ROOT/macos/configure_updates.py" "$APP/Contents/Info.plist" "$VERSION"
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
ZIP="$ROOT/dist/macos/AI_Council_Mac_${VERSION}_${ARCH}.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
# Test the *exact* distributable ZIP: extraction, framework symlinks, signing,
# architecture, executable path with spaces, and real engine health/demo.
EXTRACT="$WORK/Verified Extract"
mkdir "$EXTRACT"
ditto -x -k "$ZIP" "$EXTRACT"
VERIFIED="$EXTRACT/AI Council.app"
test -L "$VERIFIED/Contents/Frameworks/Sparkle.framework/Sparkle"
codesign --verify --deep --strict "$VERIFIED"
lipo "$VERIFIED/Contents/MacOS/AI Council" -verify_arch "$ARCH"
"$PYTHON" "$ROOT/macos/smoke_test.py" "$VERIFIED/Contents/Resources/engine/council-engine"
AI_COUNCIL_HOME="$WORK/native-smoke-home" "$VERIFIED/Contents/MacOS/AI Council" --native-smoke-test
(cd "$ROOT/dist/macos" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "Built $ZIP"
