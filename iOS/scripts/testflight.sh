#!/bin/bash
# Archives the app, signs it in Apple's cloud and uploads it to TestFlight. No certificate or device is needed on this Mac.
# Usage: testflight.sh <build number>   (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY and TEAM in the environment)
set -euo pipefail
cd "$(dirname "$0")/.."
KEY=$(mktemp -d)/key.p8
trap 'rm -rf "$(dirname "$KEY")"' EXIT
(umask 077; printf '%s\n' "$ASC_KEY" > "$KEY")
fail() { grep -E "error:" "$1" | sort -u | head -8 | while read -r l; do echo "::$2::${l/$PWD\//}"; done; }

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
