#!/bin/bash
# Archives the app, signs it in Apple's cloud and uploads it to TestFlight. No certificate or device is needed on this Mac.
# Usage: testflight.sh <build number>   (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY and TEAM in the environment)
set -euo pipefail
cd "$(dirname "$0")/.."
KEY=$(mktemp -d)/key.p8
trap 'rm -rf "$(dirname "$KEY")"' EXIT
# xcodebuild is strict about both: no stray spaces around the IDs, and a cleanly wrapped key
trimmed() { tr -d '[:space:]' <<< "$1"; }
ASC_KEY_ID=$(trimmed "$ASC_KEY_ID"); ASC_ISSUER_ID=$(trimmed "$ASC_ISSUER_ID")
(umask 077; "${PYTHON:-python3}" - > "$KEY" <<'P'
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

upload() {   # $1: plist lines about iCloud
    cat > build/export.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string><key>destination</key><string>upload</string>
<key>teamID</key><string>$TEAM</string><key>signingStyle</key><string>automatic</string>
<key>testFlightInternalTestingOnly</key><true/><key>manageAppVersionAndBuildNumber</key><false/>$1
</dict></plist>
P
    xcodebuild -exportArchive -archivePath build/MeetingNotes.xcarchive -exportPath build/export -exportOptionsPlist build/export.plist \
        -allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" > export.log 2>&1
}

# The export keeps the entitlements of the existing signature, so sign locally first.
codesign --force --sign - "$APP/PlugIns/MeetingNotesWidget.appex"
codesign --force --sign - --entitlements Config/App.entitlements "$APP"
if upload '<key>iCloudContainerEnvironment</key><string>Production</string>'; then
    echo "::notice title=TestFlight::build $1 uploaded, with iCloud sync"
elif grep -qi "icloud\|container\|entitlement" export.log; then   # the container doesn't exist yet: better a build without sync than none
    fail export.log warning
    codesign --force --sign - "$APP"
    upload "" || { fail export.log error; exit 1; }
    echo "::notice title=TestFlight::build $1 uploaded, WITHOUT iCloud sync"
else
    fail export.log error; exit 1
fi
