#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
groups=json.load(sys.stdin)["devices"]
phones=[p for runtime,devices in groups.items() if "iOS" in runtime for p in devices if p["name"].startswith("iPhone")]
phones.sort(key=lambda p:p["name"]!="iPhone 13")
print(phones[0]["udid"])')
echo "Testing on simulator $device"
xcodebuild -project OpenCAD.xcodeproj -scheme OpenCAD -destination "platform=iOS Simulator,id=$device" \
  ARCHS="$(uname -m)" -parallel-testing-enabled NO -only-testing:OpenCADTests test
