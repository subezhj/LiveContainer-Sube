#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild -version
xcodebuild archive -quiet -project LiveContainer.xcodeproj -scheme LiveContainer \
  -archivePath "$work/archive.xcarchive" -sdk iphoneos -arch arm64 \
  -configuration Release
mv "$work/archive.xcarchive/Products/Applications" "$work/Payload"
app="$work/Payload/LiveContainer.app"
test -x "$app/LiveContainer"
test -x "$app/PlugIns/LiveProcess.appex/LiveProcess"
if [[ -d "$app/Frameworks/SideStoreSupport.framework" ]]; then
  mv "$app/Frameworks/SideStoreSupport.framework" "$work/"
fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist").${GITHUB_RUN_NUMBER:-1}
for key in CFBundleVersion CFBundleShortVersionString; do
  /usr/libexec/PlistBuddy -c "Set :$key $version" "$app/Info.plist"
done
plutil -extract CFBundleDisplayName raw "$app/Info.plist"
# A downstream signer needs the original entitlement declarations on both targets.
for target in "$app" "$app/PlugIns/LiveProcess.appex"; do
  codesign -d --entitlements - "$target" > "$work/$(basename "$target").plist"
done
python3 - "$work" <<'PY'
from pathlib import Path
import plistlib, sys
def groups(target):
    source = Path(sys.argv[1], target + ".plist")
    with source.open("rb") as f:
        return set(plistlib.load(f).get("com.apple.security.application-groups", []))
common = groups("LiveContainer.app") & groups("LiveProcess.appex")
if not common:
    sys.exit("Host and LiveProcess have no shared App Group declarations")
print("Common App Group declarations:", len(common))
PY
(cd "$work" && zip -qry Sube-LC.ipa Payload -x '*/.DS_Store' '*/._*')
unzip -tq "$work/Sube-LC.ipa"
mv "$work/Sube-LC.ipa" .
