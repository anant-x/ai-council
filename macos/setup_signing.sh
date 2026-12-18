#!/usr/bin/env bash
# One-time publisher setup. Private key stays in the user's login Keychain
# and the repository Actions secret. Never echo or commit it.
set -euo pipefail
[[ "$(uname -s)" = Darwin ]] || { echo "Run this on your Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
command -v gh >/dev/null || { echo "Install GitHub CLI from https://cli.github.com/ then run gh auth login." >&2; exit 1; }
gh auth status >/dev/null
REPO=anant-x/ai-council
ACCOUNT=com.anantx.aicouncil
umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/council-keys.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
bash macos/fetch_sparkle.sh "$WORK/sparkle"
KEYGEN="$WORK/sparkle/bin/generate_keys"
"$KEYGEN" --account "$ACCOUNT" >/dev/null
PUBLIC="$("$KEYGEN" --account "$ACCOUNT" -p | tr -d '[:space:]')"
# Avoid accidentally rotating a deployed public key, and never replace a secret
# if the existing repository variable cannot be verified.
EXISTING="$(gh variable list --repo "$REPO" --json name,value --jq '.[] | select(.name=="COUNCIL_SPARKLE_PUBLIC_KEY") | .value')"
if [[ -n "$EXISTING" && "$EXISTING" != "$PUBLIC" ]]; then
  echo "A different public signing key is already configured. Restore the existing Keychain key; do not rotate it." >&2
  exit 1
fi
if [[ -z "$EXISTING" ]] && gh secret list --repo "$REPO" --json name --jq '.[].name' | grep -qx COUNCIL_SPARKLE_PRIVATE_KEY; then
  echo "A signing secret already exists without its public key. Restore its matching public key before proceeding." >&2
  exit 1
fi
"$KEYGEN" --account "$ACCOUNT" -x "$WORK/private.key" >/dev/null
test -s "$WORK/private.key"
gh variable set COUNCIL_SPARKLE_PUBLIC_KEY --repo "$REPO" --body "$PUBLIC"
gh secret set COUNCIL_SPARKLE_PRIVATE_KEY --repo "$REPO" < "$WORK/private.key"
echo "Signed update publishing configured. Private key retained in your Mac Keychain."
echo "After the Mac release workflow is merged to main, run: gh workflow run macos-release.yml --repo $REPO --ref main"
