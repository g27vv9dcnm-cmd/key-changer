#!/bin/bash
# 使う Xcode に合う版の iOS で、iPhone のシミュレーターを作って起動する。番号は UDID として続きの手順へ渡す。
set -euo pipefail
xcodebuild -version
SDK=$(xcrun --sdk iphonesimulator --show-sdk-version)
RUNTIMES=$(xcrun simctl list runtimes -j)
RUNTIME=$(jq -r --arg v "${SDK%%.*}." '[.runtimes[] | select(.platform=="iOS" and .isAvailable and (.version | startswith($v)))] | last | .identifier' <<< "$RUNTIMES")
TYPE=$(jq -r --arg r "$RUNTIME" '[.runtimes[] | select(.identifier==$r) | .supportedDeviceTypes[] | select(.productFamily=="iPhone")] | last | .identifier' <<< "$RUNTIMES")
echo "$RUNTIME / $TYPE"
UDID=$(xcrun simctl create KeyChanger "$TYPE" "$RUNTIME")
echo "UDID=$UDID" >> "$GITHUB_ENV"
xcrun simctl bootstatus "$UDID" -b
