#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild -version
xcodebuild archive -quiet -project LiveContainer.xcodeproj -scheme LiveContainer \
  -archivePath "$work/archive.xcarchive" -sdk iphoneos -arch arm64 \
  -derivedDataPath "$work/DerivedData" -configuration Release
mv "$work/archive.xcarchive/Products/Applications" "$work/Payload"
app="$work/Payload/LiveContainer.app"
test -x "$app/LiveContainer"
test -x "$app/PlugIns/LiveProcess.appex/LiveProcess"
if [[ -d "$app/Frameworks/SideStoreSupport.framework" ]]; then
  mv "$app/Frameworks/SideStoreSupport.framework" "$work/"
fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist").${GITHUB_RUN_NUMBER:-1}
# Update nested bundles before the host. Seal the modified plists with the
# original Xcode entitlements. A device signing identity is still required.
for target in "$app"/PlugIns/*.appex "$app"; do
  for key in CFBundleVersion CFBundleShortVersionString; do
    /usr/libexec/PlistBuddy -c "Set :$key $version" "$target/Info.plist"
  done
  xcent=$(find "$work/DerivedData/Build/Intermediates.noindex" -name "$(basename "$target").xcent" -type f -print | sed -n '1p')
  if [[ -n "$xcent" ]]; then
    codesign --force --sign - --entitlements "$xcent" "$target"
  else
    codesign --force --sign - --preserve-metadata=entitlements "$target"
  fi
done
test "$(plutil -extract CFBundleDisplayName raw "$app/Info.plist")" = LiveContainer
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.kdt.livecontainer
# Read the XML entitlement slot of the actual arm64 executables in the payload.
python3 - "$app" <<'PY'
from pathlib import Path
import plistlib, struct, sys
def groups(target):
    data = Path(sys.argv[1], target).read_bytes()
    if struct.unpack_from("<II", data) != (0xfeedfacf, 0x0100000c):
        sys.exit(f"{target}: expected a thin arm64 executable")
    pos = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, pos)
        if cmd == 0x1d:  # LC_CODE_SIGNATURE
            offset, length = struct.unpack_from("<II", data, pos + 8)
            signature = data[offset:offset + length]
            magic, total, count = struct.unpack_from(">III", signature)
            if magic != 0xfade0cc0 or total > len(signature):
                sys.exit(f"{target}: invalid code signature container")
            for index in range(count):
                slot, start = struct.unpack_from(">II", signature, 12 + 8 * index)
                if slot != 5:  # CSSLOT_ENTITLEMENTS
                    continue
                kind, length = struct.unpack_from(">II", signature, start)
                if kind != 0xfade7171 or length < 8 or start + length > total:
                    sys.exit(f"{target}: invalid XML entitlements")
                entitlements = plistlib.loads(signature[start + 8:start + length])
                return set(entitlements.get("com.apple.security.application-groups", []))
        pos += size
    sys.exit(f"{target}: no embedded XML entitlements")
common = groups("LiveContainer") & groups("PlugIns/LiveProcess.appex/LiveProcess")
if not common:
    sys.exit("Host and LiveProcess have no shared App Group declarations")
print("Common App Group declarations:", len(common))
PY
(cd "$work" && zip -qry Sube-LC.ipa Payload -x '*/.DS_Store' '*/._*')
unzip -tq "$work/Sube-LC.ipa"
mv "$work/Sube-LC.ipa" .
