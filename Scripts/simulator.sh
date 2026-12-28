#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=${1:-all}
case "$stage" in
  all|boot|test|verify|ui) ;;
  *) echo "Unknown simulator stage $stage" >&2; exit 2 ;;
esac
if [[ "$stage" == ui || "$stage" == test || "$stage" == verify ]]; then
  device=$(cat .build/test-udid)
else
  device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
groups=json.load(sys.stdin)["devices"]
phones=[p for runtime,devices in groups.items() if "iOS" in runtime for p in devices if p["name"].startswith("iPhone")]
phones.sort(key=lambda p:p["name"]!="iPhone 13")
print(phones[0]["udid"])')
fi
echo "Testing on simulator $device"
if [[ "$stage" == boot || ( "$stage" == all && "${OPENCAD_VERIFY_DXF:-}" == 1 ) ]]; then
  # Keep the test device booted until the independent reader has finished.
  xcrun simctl bootstatus "$device" -b
  printf '%s\n' "$device" > .build/test-udid
  touch .build/probes-start
fi
if [[ "$stage" == boot ]]; then exit 0; fi
if [[ "$stage" == ui || "$stage" == all ]]; then
  xcodebuild -project OpenCAD.xcodeproj -scheme OpenCAD -destination "platform=iOS Simulator,id=$device" \
    ARCHS="$(uname -m)" -parallel-testing-enabled NO -only-testing:OpenCADUITests test
  if [[ "$stage" == ui ]]; then exit 0; fi
fi
if [[ "$stage" != verify ]]; then
  xcodebuild -project OpenCAD.xcodeproj -scheme OpenCAD -destination "platform=iOS Simulator,id=$device" \
  ARCHS="$(uname -m)" -parallel-testing-enabled NO -only-testing:OpenCADTests test
fi

if [[ "$stage" == verify || ( "$stage" == all && "${OPENCAD_VERIFY_DXF:-}" == 1 ) ]]; then
  container=$(xcrun simctl get_app_container "$device" org.opencad.viewer data)
  python3 -m venv .build/dxf-check
  .build/dxf-check/bin/python -m pip install --quiet --only-binary=:all: ezdxf==1.4.5
  .build/dxf-check/bin/python Tests/verify_hatches.py "$container/Library/Application Support/HatchProbes" .build/probes-start
fi
