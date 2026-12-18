#!/usr/bin/env bash
# Test a real signed archive/feed using a disposable key. Never upload this test app.
set -euo pipefail
cd "$(dirname "$0")/.."
SPARKLE="$1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/council-sign-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
umask 077
openssl rand 32 | base64 > "$WORK/test.key"
PUBLIC="$(xcrun swift macos/public_key.swift "$WORK/test.key")"
VERSION="$(python3 -c 'import update; print(update.VERSION)')"
NAME="AI_Council_Mac_${VERSION}_arm64.zip"
APP="$WORK/AI Council.app"
ditto "dist/macos/AI Council.app" "$APP"
COUNCIL_SPARKLE_PUBLIC_KEY="$PUBLIC" python3 macos/configure_updates.py "$APP/Contents/Info.plist" "$VERSION"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/$NAME"
SIGN="$SPARKLE/bin/sign_update"
SIG="$("$SIGN" --ed-key-file "$WORK/test.key" -p "$WORK/$NAME")"
"$SIGN" --ed-key-file "$WORK/test.key" --verify "$WORK/$NAME" "$SIG"
python3 macos/appcast.py "$VERSION" "$WORK/$NAME" "$SIG" "$WORK/appcast.xml"
"$SIGN" --ed-key-file "$WORK/test.key" "$WORK/appcast.xml"
"$SIGN" --ed-key-file "$WORK/test.key" --verify "$WORK/appcast.xml"
cp "$WORK/appcast.xml" "$WORK/tampered.xml"
# Change a signed field without re-signing.
sed -i '' 's/AI Council Stable/Altered Feed/' "$WORK/tampered.xml"
if "$SIGN" --ed-key-file "$WORK/test.key" --verify "$WORK/tampered.xml"; then
  echo "Tampered feed unexpectedly verified." >&2; exit 1
fi
printf 'tampered' >> "$WORK/$NAME"
if "$SIGN" --ed-key-file "$WORK/test.key" --verify "$WORK/$NAME" "$SIG"; then
  echo "Tampered archive unexpectedly verified." >&2; exit 1
fi
echo "Signed update archive/feed validated; tampered feed and archive rejected."
