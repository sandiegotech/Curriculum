#!/bin/bash
# Build the App Store package: build/export/Curriculum.ipa, signed by the SDIT team.
#
#   tools/appstore_build.sh            build and export
#   tools/appstore_build.sh --upload   build, export and send to App Store Connect
#
# The same three steps as Lectio's script, for the same reasons. Automatic signing asks
# for a development profile at archive time, and a team with no registered device cannot
# have one, so the archive is built unsigned, given its entitlements with an ad hoc
# signature, and re-signed at export with the team's distribution certificate. Xcode's
# sign-in signs but cannot upload for this team, and an App Manager key uploads but
# cannot cloud-sign, so Xcode's sign-in signs the package and the key sends it.
#
# Version and build number come from project.yml (MARKETING_VERSION,
# CURRENT_PROJECT_VERSION). Raise the build number for every upload.
set -euo pipefail

TEAM="926H9QR62L"                      # San Diego Institute of Technology
BUNDLE="org.sandiegotech.Curriculum"
# SDIT's App Store Connect API key (App Manager). The .p8 is not in the repo.
KEY_ID="YRP7562FQ5"
KEY_ISSUER="9b59b4f7-d91b-428e-b41d-7f334cf79eac"
KEY_FILE="$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE="$HERE/build/Curriculum.xcarchive"
OUT="$HERE/build/export"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cd "$HERE"
grep -q "DEVELOPMENT_TEAM: \"$TEAM\"" project.yml || { echo "project.yml is not on team $TEAM"; exit 1; }
xcodegen generate >/dev/null

echo "→ Archiving"
rm -rf "$ARCHIVE" "$OUT"
xcodebuild -project Curriculum.xcodeproj -scheme Curriculum -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive >"$TMP/archive.log" 2>&1 \
  || { grep -E 'error:' "$TMP/archive.log"; exit 1; }

cat >"$TMP/entitlements.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>$TEAM.$BUNDLE</string>
<key>com.apple.developer.team-identifier</key><string>$TEAM</string>
</dict></plist>
EOF
codesign -s - --force --entitlements "$TMP/entitlements.plist" "$ARCHIVE/Products/Applications/Curriculum.app"

cat >"$TMP/export.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>teamID</key><string>$TEAM</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF

echo "→ Signing for the App Store"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT" \
  -exportOptionsPlist "$TMP/export.plist" -allowProvisioningUpdates >"$TMP/export.log" 2>&1 \
  || { grep -E 'error' "$TMP/export.log"; exit 1; }

unzip -q "$OUT/Curriculum.ipa" -d "$TMP/ipa"
SIGNED="$TMP/ipa/Payload/Curriculum.app"
codesign --verify --deep --strict "$SIGNED"
# Captured first: under pipefail, `codesign | grep -q` fails when grep exits early.
SIGNATURE="$(codesign -dvv "$SIGNED" 2>&1)"
grep -q "TeamIdentifier=$TEAM" <<<"$SIGNATURE" || { echo "signed by the wrong team"; exit 1; }
echo "Signed: $OUT/Curriculum.ipa ($(du -h "$OUT/Curriculum.ipa" | cut -f1)), team $TEAM"

if [ "${1:-}" = "--upload" ]; then
  [ -f "$KEY_FILE" ] || { echo "missing $KEY_FILE"; exit 1; }
  echo "→ Uploading to App Store Connect"
  xcrun altool --upload-app -f "$OUT/Curriculum.ipa" -t ios \
    --apiKey "$KEY_ID" --apiIssuer "$KEY_ISSUER" >"$TMP/upload.log" 2>&1 \
    || { cat "$TMP/upload.log"; exit 1; }
  echo "Done: uploaded to App Store Connect"
fi
