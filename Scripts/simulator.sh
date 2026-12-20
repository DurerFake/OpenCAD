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

if [[ "${OPENCAD_VERIFY_DXF:-}" == 1 ]]; then
  # xcodebuild shuts down devices it started. Boot only for the CI audit.
  xcrun simctl bootstatus "$device" -b
  container=$(xcrun simctl get_app_container "$device" org.opencad.viewer data)
  python3 -m venv .build/dxf-check
  .build/dxf-check/bin/python -m pip install --quiet --only-binary=:all: ezdxf==1.4.5
  .build/dxf-check/bin/python Tests/verify_hatches.py "$container/Library/Caches/HatchProbes"
fi
