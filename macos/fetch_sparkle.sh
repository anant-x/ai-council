#!/usr/bin/env bash
# Download exactly the upstream release verified against its published SHA-256.
set -euo pipefail
[[ "$(uname -s)" = Darwin ]] || { echo "Sparkle tools require macOS." >&2; exit 1; }
DEST="$1"
VERSION=2.11.0
SHA=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
mkdir -p "$DEST"
ARCHIVE="$DEST/Sparkle-$VERSION.tar.xz"
curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --retry 2 --output "$ARCHIVE" \
  "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
printf '%s  %s\n' "$SHA" "$ARCHIVE" | shasum -a 256 -c - >&2
tar -xJf "$ARCHIVE" -C "$DEST"
test -d "$DEST/Sparkle.framework"
test -x "$DEST/bin/sign_update"
test -x "$DEST/bin/generate_keys"
