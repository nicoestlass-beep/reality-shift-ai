#!/usr/bin/env bash
# CI build for the iOS app on a GitHub macOS runner (unsigned, simulator).
set -euo pipefail
# Use the newest installed Xcode (MediaPipe's package needs Swift tools >= 6.2, Foundation Models needs the iOS 26 SDK).
XCODE=$(ls -d /Applications/Xcode*.app | sort -V | tail -1)
echo "Using $XCODE"; ls -d /Applications/Xcode*.app
sudo xcode-select -s "$XCODE/Contents/Developer"
xcodebuild -version
cd "$(dirname "$0")/../ios"
xcodegen generate
SIM=$(xcrun simctl list devices available -j | python3 -c "import json,sys; d=json.load(sys.stdin)['devices']; print(next(x['udid'] for r,v in d.items() if 'iOS' in r for x in v if x['name'].startswith('iPhone')))")
echo "Simulator: $SIM"
xcodebuild -project RealityShift.xcodeproj -scheme RealityShift -destination "id=$SIM" \
  CODE_SIGNING_ALLOWED=NO test 2>&1 | tee build.log | grep -E "error:|warning: .*RealityShift|\*\* |Test Case .* (passed|failed)|Executed" || true
grep -q "\*\* TEST SUCCEEDED \*\*" build.log
