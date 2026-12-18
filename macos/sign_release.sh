#!/usr/bin/env bash
# Offline signing/verification only. Publishing is a separate gated CI step.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(python3 -c 'import update; print(update.VERSION)')"
ZIP="$PWD/dist/macos/AI_Council_Mac_${VERSION}_arm64.zip"
KEY="$1"
SPARKLE="$2"
APPCAST="$3"
: "${COUNCIL_SPARKLE_PUBLIC_KEY:?Signing public key must be configured}"
test -s "$ZIP"
test -s "$KEY"
DERIVED="$(xcrun swift macos/public_key.swift "$KEY")"
test "$DERIVED" = "$COUNCIL_SPARKLE_PUBLIC_KEY" || { echo "Signing key does not match the app's pinned public key." >&2; exit 1; }
ACTUAL="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' 'dist/macos/AI Council.app/Contents/Info.plist')"
test "$ACTUAL" = "$COUNCIL_SPARKLE_PUBLIC_KEY"
SIGN="$SPARKLE/bin/sign_update"
SIGNATURE="$("$SIGN" --ed-key-file "$KEY" -p "$ZIP")"
"$SIGN" --ed-key-file "$KEY" --verify "$ZIP" "$SIGNATURE"
python3 macos/appcast.py "$VERSION" "$ZIP" "$SIGNATURE" "$APPCAST"
"$SIGN" --ed-key-file "$KEY" "$APPCAST"
"$SIGN" --ed-key-file "$KEY" --verify "$APPCAST"
echo "Signed and verified the archive and appcast."
