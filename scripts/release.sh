#!/bin/bash
# Builds, notarizes and publishes a Yonder release on GitHub, with the Sparkle appcast installed copies update from.
#
#   scripts/release.sh            (clean main, pushed; MARKETING_VERSION in project.yml is the new version)
#
# Version: MARKETING_VERSION from project.yml; build number: the commit count (Sparkle orders updates by it).
# Needs:
#   - the "Developer ID Application" identity for team 8G65S9KX9U in the Keychain;
#   - notarization: the asc CLI signed in (`asc auth status`), or NOTARY_PROFILE=<notarytool store-credentials profile>;
#   - Sparkle's EdDSA private key: SPARKLE_KEY_FILE (default ~/.asc/signing/yonder/sparkle-ed25519.key; also in the
#     login Keychain, account eu.magicsk.yonder). Its public half is SUPublicEDKey in project.yml;
#   - gh, logged in with push access to magicsk/Yonder; python3 with `cryptography`; xmllint.
# Safe to rerun after a failure: nothing is public until the final `gh release create`, which also creates the tag.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=magicsk/Yonder
SPARKLE_KEY_FILE=${SPARKLE_KEY_FILE:-$HOME/.asc/signing/yonder/sparkle-ed25519.key}
OUT=build/release
fail() { echo "error: $*" >&2; exit 1; }

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}$/\1/p' project.yml | head -1)
MIN_MACOS=$(sed -n 's/^ *macOS: *"\{0,1\}\([0-9.]*\)"\{0,1\}$/\1/p' project.yml | head -1)
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "no MARKETING_VERSION in project.yml"
[ -n "$MIN_MACOS" ] || fail "no macOS deployment target in project.yml"
TAG="v$VERSION"

# --- Preflight: everything that can fail cheaply, before the long build ------------------------------------------
[ -z "$(git status --porcelain)" ] || fail "commit or stash your changes first"
[ "$(git branch --show-current)" = main ] || fail "release from main"
[ "$(git rev-parse --is-shallow-repository)" = false ] || fail "shallow clone: the commit count (build number) is wrong"
git fetch -q --tags origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "push main first"
BUILD=$(git rev-list --count HEAD)
gh auth status >/dev/null 2>&1 || fail "gh isn't logged in"
command -v xmllint >/dev/null || fail "xmllint is missing"
python3 -I -c 'import cryptography' 2>/dev/null || fail "python3 needs the cryptography package"
[ -r "$SPARKLE_KEY_FILE" ] || fail "missing Sparkle key: $SPARKLE_KEY_FILE"
if [ -z "${NOTARY_PROFILE:-}" ]; then
  asc auth status --output json 2>/dev/null \
    | python3 -I -c 'import json, sys; sys.exit(not json.load(sys.stdin).get("credentials"))' \
    || fail "asc isn't signed in (or set NOTARY_PROFILE)"
fi

# A published release for this version means it's time for a new version; a draft is a failed earlier run.
if STATE=$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null); then
  [ "$STATE" = true ] || fail "$TAG is already released: raise MARKETING_VERSION"
  echo "==> Deleting the draft $TAG left by an earlier run"
  gh release delete "$TAG" --repo "$REPO" --yes
fi
REMOTE_TAG=$(git ls-remote --tags origin "refs/tags/$TAG" | cut -f1)
[ -z "$REMOTE_TAG" ] || [ "$REMOTE_TAG" = "$(git rev-parse HEAD)" ] || fail "tag $TAG exists on another commit"

# Sparkle only offers a higher build number than the one installed: compare with the latest release's appcast. Once
# a release exists, its build must be readable (a failed lookup must not wave a lower build through).
# GitHub's designated latest release is the one releases/latest/download (Sparkle's feed) serves; 404 means none yet.
if LOOKUP=$(gh api "repos/$REPO/releases/latest" --jq .tag_name 2>&1); then
  LATEST_TAG=$LOOKUP
elif [[ "$LOOKUP" == *"HTTP 404"* ]]; then
  LATEST_TAG=""
else
  fail "couldn't look up the latest release: $LOOKUP"
fi
if [ -n "$LATEST_TAG" ]; then
  LATEST_BUILD=$(gh release download "$LATEST_TAG" --repo "$REPO" --pattern appcast.xml --output - \
    | sed -n 's/.*<sparkle:version>\([0-9]*\)<\/sparkle:version>.*/\1/p' | head -1)
  [ -n "$LATEST_BUILD" ] || fail "couldn't read the build number of $LATEST_TAG's appcast"
  [ "$BUILD" -gt "$LATEST_BUILD" ] || fail "build $BUILD isn't above the released $LATEST_BUILD"
fi

# --- Build -------------------------------------------------------------------------------------------------------
echo "==> Yonder $VERSION ($BUILD)"
rm -rf "$OUT" && mkdir -p "$OUT"
xcodegen generate >/dev/null
xcodebuild -project Yonder.xcodeproj -scheme Yonder -configuration Release -derivedDataPath "$OUT/dd" \
  -archivePath "$OUT/Yonder.xcarchive" CURRENT_PROJECT_VERSION="$BUILD" archive -quiet

# Developer ID export re-signs everything inside, Sparkle's helpers included, for notarization.
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
  <key>teamID</key><string>8G65S9KX9U</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$OUT/Yonder.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -quiet
APP="$OUT/export/Yonder.app"
codesign --verify --deep --strict "$APP"
SIGNING=$(codesign -dv "$APP" 2>&1)
[[ "$(grep '^CodeDirectory' <<<"$SIGNING")" == *runtime* ]] || fail "the app lacks the hardened runtime"
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")" = "$BUILD" ] || fail "wrong build number"

# --- Notarize ----------------------------------------------------------------------------------------------------
echo "==> Notarizing"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
# Both tools exit nonzero on a rejection: keep going to show Apple's log.
if [ -n "${NOTARY_PROFILE:-}" ]; then
  RESULT=$(xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait \
    --output-format json 2>&1) || true
else
  RESULT=$(asc notarization submit --file "$OUT/notarize.zip" --wait --timeout 1h --output json 2>&1) || true
fi
if [[ "$RESULT" != *'"Accepted"'* ]]; then
  ID=$(python3 -I -c 'import json, re, sys; t = sys.stdin.read(); m = re.search(r"[0-9a-f]{8}-[0-9a-f-]{27}", t); print(m.group(0) if m else "")' <<<"$RESULT")
  if [ -n "$ID" ]; then
    if [ -n "${NOTARY_PROFILE:-}" ]; then xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" || true
    else asc notarization log --id "$ID" --fetch --pretty || true; fi
  fi
  fail "notarization wasn't accepted: $RESULT"
fi
xcrun stapler staple -q "$APP"
spctl --assess --type execute --verbose=2 "$APP"

ZIP_NAME="Yonder-$VERSION.zip"
ZIP="$OUT/$ZIP_NAME"
ditto -c -k --keepParent "$APP" "$ZIP"

# --- Appcast -----------------------------------------------------------------------------------------------------
SPARKLE_BIN="$OUT/dd/SourcePackages/artifacts/sparkle/Sparkle/bin"
SIGNATURE=$("$SPARKLE_BIN/sign_update" --ed-key-file "$SPARKLE_KEY_FILE" -p "$ZIP")
# The signature must verify against the key the app trusts, or every installed copy rejects the update.
PUBLIC_KEY=$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$APP/Contents/Info.plist")
python3 -I - "$PUBLIC_KEY" "$SIGNATURE" "$ZIP" <<'EOF' || fail "the Sparkle key doesn't match SUPublicEDKey"
import base64, sys
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
key, signature, path = sys.argv[1:4]
Ed25519PublicKey.from_public_bytes(base64.b64decode(key)).verify(base64.b64decode(signature), open(path, "rb").read())
EOF

# Release notes: the commit subjects since the previous release.
PREVIOUS=$(git describe --tags --abbrev=0 --match 'v*' --exclude "$TAG" 2>/dev/null || true)
NOTES=$(git log --no-merges --format='- %s' ${PREVIOUS:+"$PREVIOUS"..}HEAD)
[ -n "$PREVIOUS" ] || NOTES="First release."

# Written with Python so the notes are XML-escaped whatever the commit subjects contain.
python3 -I - "$OUT/appcast.xml" "$VERSION" "$BUILD" "$MIN_MACOS" "$NOTES" \
  "https://github.com/$REPO/releases/download/$TAG/$ZIP_NAME" "$(stat -f%z "$ZIP")" "$SIGNATURE" <<'EOF'
import sys
from email.utils import formatdate
from xml.sax.saxutils import escape, quoteattr
path, version, build, min_macos, notes, url, length, signature = sys.argv[1:9]
open(path, "w").write(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Yonder</title>
    <item>
      <title>{escape(version)}</title>
      <pubDate>{formatdate()}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(min_macos)}</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown">{escape(notes)}</description>
      <enclosure url={quoteattr(url)} length={quoteattr(length)} type="application/octet-stream" sparkle:edSignature={quoteattr(signature)}/>
    </item>
  </channel>
</rss>
""")
EOF
xmllint --noout "$OUT/appcast.xml"

# --- Publish -----------------------------------------------------------------------------------------------------
# gh creates the tag together with the release, so a failure here leaves at most a draft for the next run to clear.
echo "==> Publishing $TAG"
gh release create "$TAG" "$ZIP" "$OUT/appcast.xml" --repo "$REPO" --target "$(git rev-parse HEAD)" \
  --title "Yonder $VERSION" --notes "$NOTES"
git fetch -q origin --tags || true
echo "==> Done: https://github.com/$REPO/releases/tag/$TAG"
