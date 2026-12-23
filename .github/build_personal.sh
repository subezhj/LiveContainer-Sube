#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild -version
xcodebuild archive -quiet -project LiveContainer.xcodeproj -scheme LiveContainer \
  -archivePath "$work/archive.xcarchive" -sdk iphoneos -arch arm64 \
  -configuration Release CODE_SIGNING_ALLOWED=NO
mv "$work/archive.xcarchive/Products/Applications" "$work/Payload"
app="$work/Payload/LiveContainer.app"
test -x "$app/LiveContainer"
if [[ -d "$app/Frameworks/SideStoreSupport.framework" ]]; then
  mv "$app/Frameworks/SideStoreSupport.framework" "$work/"
fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist").${GITHUB_RUN_NUMBER:-1}
for key in CFBundleVersion CFBundleShortVersionString; do
  /usr/libexec/PlistBuddy -c "Set :$key $version" "$app/Info.plist"
done
plutil -extract CFBundleDisplayName raw "$app/Info.plist"
(cd "$work" && zip -qry Sube-LC.ipa Payload -x '*/.DS_Store' '*/._*')
unzip -tq "$work/Sube-LC.ipa"
mv "$work/Sube-LC.ipa" .
