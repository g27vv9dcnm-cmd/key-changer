#!/bin/bash
# 使う Xcode に合う版の iOS で、iPhone のシミュレーターを作って起動する。番号は UDID として続きの手順へ渡す。
set -euo pipefail
xcodebuild -version
SDK=$(xcrun --sdk iphonesimulator --show-sdk-version)
# 画面が 2 つある折りたたみの iPhone(Duo)は、画像を撮る命令が止まるので、ほかにないときだけ使う
read -r RUNTIME TYPE < <(xcrun simctl list runtimes -j | jq -r --arg v "${SDK%%.*}." '
  [.runtimes[] | select(.platform=="iOS" and .isAvailable and (.version | startswith($v))) | .identifier as $runtime
    | .supportedDeviceTypes[] | select(.productFamily=="iPhone") | [$runtime, .identifier]]
  | (map(select(.[1] | endswith("Duo") | not)) | last) // last | join(" ")')
echo "$RUNTIME / $TYPE"
UDID=$(xcrun simctl create KeyChanger "$TYPE" "$RUNTIME")
echo "UDID=$UDID" >> "$GITHUB_ENV"
xcrun simctl bootstatus "$UDID" -b
