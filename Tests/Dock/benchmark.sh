#!/usr/bin/env bash
# Compile the shipping UIKit class and the last working IPA's class into one simulator app.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
app="$work/DockBench.app"
mkdir "$app"
src=LiveContainerSwiftUI/MultitaskSupport/MultitaskDockView.swift
{
  echo 'import UIKit'
  git show "fc95f78d8d4d47453cc4d828ca457ef667b85287:$src" | sed -n '/^private final class LCDockQuickSwitchView:/,$p' | sed 's/LCDockQuickSwitchView/PreviousSwitcher/g'
  echo
  sed -n '/^private final class LCDockQuickSwitchView:/,$p' "$src"
  echo
  cat Tests/Dock/Benchmark.swift
} > "$work/DockBench.swift"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -O -swift-version 5 -parse-as-library -sdk "$sdk" \
  -target "$(uname -m)-apple-ios16.0-simulator" "$work/DockBench.swift" -o "$app/DockBench"
id=local.sube.DockBench
python3 - "$app/Info.plist" "$id" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(dict(CFBundleIdentifier=sys.argv[2], CFBundleExecutable="DockBench",
        CFBundleName="DockBench", CFBundleVersion="1", CFBundleShortVersionString="1.0",
        CFBundlePackageType="APPL", MinimumOSVersion="16.0", UIDeviceFamily=[1],
        CFBundleSupportedPlatforms=["iPhoneSimulator"], UILaunchScreen={}), f)
PY
codesign --force --sign - "$app"
udid=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
print(next(d["udid"] for runtime,devices in json.load(sys.stdin)["devices"].items()
           if ".iOS-" in runtime for d in devices if d["name"].startswith("iPhone") and d["state"]=="Shutdown"))')
trap 'xcrun simctl shutdown "$udid" || true' EXIT
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
data=$(xcrun simctl get_app_container "$udid" "$id" data)
xcrun simctl launch "$udid" "$id"
for _ in {1..90}; do
  if test -s "$data/Documents/measurements.txt"; then
    cat "$data/Documents/measurements.txt"
    exit 0
  fi
  sleep 1
done
echo 'Simulator did not report results' >&2
exit 1
