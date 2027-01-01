#!/bin/zsh
# Double-click: builds Sette, runs every test on an iPhone simulator, and saves the results beside this file.
# It changes nothing else: nothing is pushed, installed on a phone or sent to TestFlight.
cd "$(dirname "$0")" || exit 1
OUT="$PWD/check-results"
mkdir -p "$OUT"
LOG="$OUT/log.txt"
RESULT="$OUT/tests-$(date +%H%M%S).xcresult"
exec > >(tee "$OUT/summary.txt") 2>&1
echo "RUNNING $(git log --oneline -1)"
xcodebuild -version
ID="$(xcrun simctl list devices available | grep -E 'iPhone (1[5-9]|Air)' | tail -1 | grep -oE '[0-9A-F-]{36}')"
echo "Simulator: $ID"
xcodebuild test -project Sette.xcodeproj -scheme Sette -destination "platform=iOS Simulator,id=$ID" \
  -resultBundlePath "$RESULT" CODE_SIGNING_ALLOWED=NO > "$LOG" 2>&1
grep -E "error:|Test Case.*(passed|failed)|Executed|TEST (SUCCEEDED|FAILED)" "$LOG" | sort -u
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT/screens-$(date +%H%M%S)" > /dev/null 2>&1
echo "Building for a phone…"
xcodebuild build -project Sette.xcodeproj -scheme Sette -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO > "$OUT/release.txt" 2>&1
grep -E "error:|BUILD (SUCCEEDED|FAILED)" "$OUT/release.txt" | sort -u
echo "DONE"
