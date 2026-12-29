#!/bin/bash
# Archives the app, signs it and uploads it to TestFlight. No certificate or device is needed on this Mac.
# Usage: testflight.sh <build number>   (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY and TEAM in the environment)
set -euo pipefail
cd "$(dirname "$0")/.."
PY=${PYTHON:-python3}
TMP=$(mktemp -d); KEY=$TMP/key.p8
cleanup() { [ ! -f "$TMP/made.json" ] || "$PY" scripts/appstore.py revoke "$TMP" || echo "::warning::the temporary certificate could not be revoked"; rm -rf "$TMP"; }
trap cleanup EXIT
# xcodebuild is strict about both: no stray spaces around the IDs, and a cleanly wrapped key
trimmed() { tr -d '[:space:]' <<< "$1"; }
ASC_KEY_ID=$(trimmed "$ASC_KEY_ID"); ASC_ISSUER_ID=$(trimmed "$ASC_ISSUER_ID")
(umask 077; "$PY" - > "$KEY" <<'P'
import os
from cryptography.hazmat.primitives import serialization as s
key = s.load_pem_private_key(os.environ["ASC_KEY"].strip().encode(), None)
print(key.private_bytes(s.Encoding.PEM, s.PrivateFormat.PKCS8, s.NoEncryption()).decode(), end="")
P
)
fail() { grep -iE "error:|statusCode|status code|underlying|not allowed|permission|forbidden" "$1" | sed "s/$TEAM/TEAM/g; s/[^ ]*@[^ ]*/…/g" | cut -c1-400 | sort -u | head -8 | while read -r l; do echo "::$2::${l/$PWD\//}"; done; }

xcodebuild archive -project MeetingNotes.xcodeproj -scheme MeetingNotes -destination 'generic/platform=iOS' -archivePath build/MeetingNotes \
    -derivedDataPath build CURRENT_PROJECT_VERSION="$1" DEVELOPMENT_TEAM="$TEAM" CODE_SIGNING_ALLOWED=NO -skipMacroValidation > archive.log 2>&1 || { fail archive.log error; exit 1; }
APP=build/MeetingNotes.xcarchive/Products/Applications/MeetingNotes.app

upload() {   # $1: signing style, $2: more plist lines
    cat > build/export.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string><key>destination</key><string>upload</string>
<key>teamID</key><string>$TEAM</string><key>signingStyle</key><string>$1</string>
<key>testFlightInternalTestingOnly</key><true/><key>manageAppVersionAndBuildNumber</key><false/>$2
</dict></plist>
P
    xcodebuild -exportArchive -archivePath build/MeetingNotes.xcarchive -exportPath build/export -exportOptionsPlist build/export.plist \
        -allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" > export.log 2>&1
}

# 1. Apple's cloud signing, with iCloud. The export keeps the entitlements of the existing signature, so sign locally first.
codesign --force --sign - "$APP/PlugIns/MeetingNotesWidget.appex"
codesign --force --sign - --entitlements Config/App.entitlements "$APP"
if upload automatic '<key>iCloudContainerEnvironment</key><string>Production</string>'; then
    echo "::notice title=TestFlight::build $1 uploaded, with iCloud sync"
    exit 0
fi
fail export.log warning

# 2. A certificate and profiles made for this run. Without iCloud: its container can't be set up through the API.
codesign --force --sign - "$APP"
"$PY" scripts/appstore.py signing "$TMP" 2> signing.log || { echo "::error::$(tail -1 signing.log)"; exit 1; }
CHAIN=$TMP/ci.keychain-db
security create-keychain -p ci "$CHAIN"; security set-keychain-settings "$CHAIN"; security unlock-keychain -p ci "$CHAIN"
security import "$TMP/key.pem" -k "$CHAIN" -T /usr/bin/codesign > /dev/null
security import "$TMP/cert.cer" -k "$CHAIN" > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k ci "$CHAIN" > /dev/null
security list-keychains -d user -s "$CHAIN" login.keychain-db
for d in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
    mkdir -p "$d"
    for p in app widget; do cp "$TMP/$p.mobileprovision" "$d/$(cat "$TMP/$p.uuid").mobileprovision"; done
done
ID=com.johankoller.MeetingNotes.mobile
upload manual "<key>signingCertificate</key><string>Apple Distribution</string><key>provisioningProfiles</key><dict>
<key>$ID</key><string>$(cat "$TMP/app.uuid")</string><key>$ID.widget</key><string>$(cat "$TMP/widget.uuid")</string></dict>" || { fail export.log error; exit 1; }
echo "::notice title=TestFlight::build $1 uploaded, WITHOUT iCloud sync"
