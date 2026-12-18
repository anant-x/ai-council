#!/usr/bin/env bash
# Publish only from main in the upstream repository. The release asset is
# uploaded and re-verified before the public appcast pointer changes.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=anant-x/ai-council
[[ "${GITHUB_REPOSITORY:-}" = "$REPO" && "${GITHUB_REF:-}" = refs/heads/main ]] || { echo "Release from upstream main only." >&2; exit 1; }
VERSION="$(python3 -c 'import update; print(update.VERSION)')"
TAG="mac-v$VERSION"
NAME="AI_Council_Mac_${VERSION}_arm64.zip"
SIGN_KEY="$1"
SPARKLE="$2"
SIGN="$SPARKLE/bin/sign_update"
umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/council-publish.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FEED_ENDPOINT="repos/$REPO/contents/appcast.xml"
FEED_SHA=""
# The feed branch is independent of the source code's main and CLI release tag.
if ! gh api "repos/$REPO/git/ref/heads/mac-updates" >/dev/null 2>&1; then
  gh api -X POST "repos/$REPO/git/refs" -f ref=refs/heads/mac-updates -f sha="$GITHUB_SHA" >/dev/null
fi
if gh api "$FEED_ENDPOINT?ref=mac-updates" > "$WORK/old.json" 2>/dev/null; then
  python3 - "$WORK/old.json" "$WORK/old.xml" <<'PY'
import base64,json,sys
d=json.load(open(sys.argv[1]))
open(sys.argv[2],'wb').write(base64.b64decode(d['content']))
PY
  FEED_SHA="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha"])' "$WORK/old.json")"
  "$SIGN" --ed-key-file "$SIGN_KEY" --verify "$WORK/old.xml"
  if python3 - "$VERSION" "$WORK/old.xml" <<'PY'
import sys
from macos.appcast import latest,version_tuple
sys.exit(0 if latest(sys.argv[2])==version_tuple(sys.argv[1]) else 1)
PY
  then echo "Stable feed already points to this version."; exit 0; fi
  python3 macos/appcast.py check "$VERSION" "$WORK/old.xml"
fi
# If a previously published release exists, recover only its immutable
# published bytes, rather than overwriting them with a new build.
if gh release view "$TAG" --repo "$REPO" --json isDraft > "$WORK/release.json" 2>/dev/null; then
  DRAFT="$(python3 -c 'import json,sys; print(str(json.load(open(sys.argv[1]))["isDraft"]).lower())' "$WORK/release.json")"
else
  gh release create "$TAG" --repo "$REPO" --target "$GITHUB_SHA" --draft --latest=false \
    --title "AI Council Mac $VERSION" --notes "Apple Silicon Mac application. Signed Sparkle update. Ad-hoc code signed; not Apple Developer ID notarized."
  DRAFT=true
fi
if [[ "$DRAFT" = true ]]; then
  # Draft assets aren't live, so replacing an interrupted draft is safe.
  gh release upload "$TAG" --repo "$REPO" --clobber "dist/macos/$NAME" "dist/macos/$NAME.sha256" "dist/macos/appcast.xml"
  gh release edit "$TAG" --repo "$REPO" --draft=false --latest=false
fi
mkdir "$WORK/published"
gh release download "$TAG" --repo "$REPO" --pattern "$NAME" --pattern "$NAME.sha256" --pattern appcast.xml --dir "$WORK/published"
(cd "$WORK/published" && shasum -a 256 -c "$NAME.sha256")
"$SIGN" --ed-key-file "$SIGN_KEY" --verify "$WORK/published/appcast.xml"
SIGNATURE="$(python3 - "$VERSION" "$WORK/published/appcast.xml" "$WORK/published/$NAME" <<'PY'
import sys,xml.etree.ElementTree as E
from pathlib import Path
from macos.appcast import sp
v,path,archive=sys.argv[1:]; root=E.parse(path)
it=root.find('./channel/item')
assert it.find(sp('version')).text==v
assert root.find('./channel/'+sp('bundleIdentifier')).text=='com.anantx.aicouncil'
enc=it.find('enclosure')
assert enc.get('url')==f'https://github.com/anant-x/ai-council/releases/download/mac-v{v}/'+Path(archive).name
assert int(enc.get('length'))==Path(archive).stat().st_size
print(enc.get(sp('edSignature')))
PY
)"
"$SIGN" --ed-key-file "$SIGN_KEY" --verify "$WORK/published/$NAME" "$SIGNATURE"
# GitHub Contents API updates the one feed file atomically and rejects races
# via the previous blob SHA. No temporary deletion of the current appcast.
python3 - "$WORK/published/appcast.xml" "$FEED_SHA" "$VERSION" > "$WORK/request.json" <<'PY'
import sys,json,base64
file,sha,v=sys.argv[1:]
request={'message':'Publish signed Mac appcast '+v,'content':base64.b64encode(open(file,'rb').read()).decode(),'branch':'mac-updates'}
if sha: request['sha']=sha
print(json.dumps(request))
PY
gh api --method PUT "$FEED_ENDPOINT" --input "$WORK/request.json" >/dev/null
echo "Published signed stable Mac update $VERSION. CLI latest release unchanged."
