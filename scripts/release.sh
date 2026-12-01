#!/bin/bash
# Builds, notarizes and publishes a Yonder release on GitHub, with the Sparkle appcast installed copies update from.
#
#   scripts/release.sh            (clean main, pushed; MARKETING_VERSION in project.yml is the new version)
#
# Version: MARKETING_VERSION from project.yml; build number: the commit count (Sparkle orders updates by it).
# Needs:
#   - the "Developer ID Application" identity for team 8G65S9KX9U in the Keychain;
#   - notarization: NOTARY_PROFILE=<notarytool store-credentials profile>, or else the App Store Connect API key in
#     ~/.asc/config.json (key_id, issuer_id, private_key_path);
#   - Sparkle's EdDSA private key: SPARKLE_KEY_FILE (default ~/.asc/signing/yonder/sparkle-ed25519.key; also in the
#     login Keychain, account eu.magicsk.yonder). Its public half is SUPublicEDKey in project.yml;
#   - gh, logged in with push access to magicsk/Yonder.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=magicsk/Yonder
SPARKLE_KEY_FILE=${SPARKLE_KEY_FILE:-$HOME/.asc/signing/yonder/sparkle-ed25519.key}
OUT=build/release

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}$/\1/p' project.yml | head -1)
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "No MARKETING_VERSION in project.yml" >&2; exit 1; }
BUILD=$(git rev-list --count HEAD)
TAG="v$VERSION"

# A release is exactly what's on origin/main.
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "Release from main." >&2; exit 1; }
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "Push main first." >&2; exit 1; }
! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "$TAG exists: raise MARKETING_VERSION." >&2; exit 1; }
[ -r "$SPARKLE_KEY_FILE" ] || { echo "Missing Sparkle key: $SPARKLE_KEY_FILE" >&2; exit 1; }

if [ -n "${NOTARY_PROFILE:-}" ]; then
  NOTARY=(--keychain-profile "$NOTARY_PROFILE")
else
  ASC=$HOME/.asc/config.json
  NOTARY=(--key "$(plutil -extract private_key_path raw -o - "$ASC")"
          --key-id "$(plutil -extract key_id raw -o - "$ASC")"
          --issuer "$(plutil -extract issuer_id raw -o - "$ASC")")
fi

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
codesign -dv "$APP" 2>&1 | grep -q 'flags=.*runtime' || { echo "No hardened runtime." >&2; exit 1; }

echo "==> Notarizing"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
RESULT=$(xcrun notarytool submit "$OUT/notarize.zip" "${NOTARY[@]}" --wait --output-format json)
if [ "$(plutil -extract status raw -o - - <<<"$RESULT")" != Accepted ]; then
  xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$RESULT")" "${NOTARY[@]}" || true
  echo "Notarization failed: $RESULT" >&2
  exit 1
fi
xcrun stapler staple -q "$APP"
spctl --assess --type execute --verbose=2 "$APP"

ZIP_NAME="Yonder-$VERSION.zip"
ZIP="$OUT/$ZIP_NAME"
ditto -c -k --keepParent "$APP" "$ZIP"

# Release notes: the commit subjects since the previous release.
PREVIOUS=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)
NOTES=$(git log --no-merges --format='- %s' ${PREVIOUS:+"$PREVIOUS"..}HEAD)
[ -n "$PREVIOUS" ] || NOTES="First release."

SPARKLE_BIN="$OUT/dd/SourcePackages/artifacts/sparkle/Sparkle/bin"
SIGNATURE=$("$SPARKLE_BIN/sign_update" --ed-key-file "$SPARKLE_KEY_FILE" -p "$ZIP")
cat > "$OUT/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Yonder</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -R)</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[$NOTES]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/$ZIP_NAME" length="$(stat -f%z "$ZIP")" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
EOF

echo "==> Publishing $TAG"
git tag "$TAG"
git push -q origin "$TAG"
gh release create "$TAG" "$ZIP" "$OUT/appcast.xml" --repo "$REPO" --verify-tag --title "Yonder $VERSION" --notes "$NOTES"
echo "==> Done: https://github.com/$REPO/releases/tag/$TAG"
