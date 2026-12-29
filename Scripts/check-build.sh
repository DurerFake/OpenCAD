#!/bin/bash
set -euo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
build() {
  if [[ "$1" == test ]]; then
    bash Scripts/simulator.sh "${2:-all}"
  elif [[ "$1" == *Simulator* ]]; then
    xcodebuild -quiet -project OpenCAD.xcodeproj -scheme OpenCAD -destination "$1" ARCHS="$(uname -m)" CODE_SIGNING_ALLOWED=NO build
  else
    xcodebuild -quiet -project OpenCAD.xcodeproj -scheme OpenCAD -destination "$1" CODE_SIGNING_ALLOWED=NO build
  fi
}
summaries() {
  grep -E "Test Case .*ViewerJourneyTests.* (passed|failed|skipped)" "$log" || true
  grep -E "Test Case .*GradientTests.* (passed|failed|skipped)" "$log" || true
  grep -E "Test Suite .* (passed|failed)|Executed [0-9]+ tests|Test Case .*(ParagraphTests|GradientTests).* (passed|failed|skipped)|TEST (FAILED|SUCCEEDED)" "$log" | tail -24 || true
}
if ! build "$@" > "$log" 2>&1; then
  summaries
  grep -Ei 'error:|undefined symbol|failed|fatal|not found|cannot|ld: ' "$log" | cut -c 1-550 | sort -u | head -20 | sed 's/^/::error::/' || true
  tail -35 "$log" | cut -c 1-550
  exit 1
fi
summaries
tail -12 "$log"
