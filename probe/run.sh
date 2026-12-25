#!/bin/bash
# 実験用サイトをこの Mac の中だけで動かし、実験用アプリをシミュレーターで開いて、測った結果を表示する
set -euo pipefail
cd "$(dirname "$0")"
WORK=$(mktemp -d)
printf '[req]\ndistinguished_name=name\nx509_extensions=ca\nprompt=no\n[name]\nCN=KeyChanger Probe CA\n[ca]\nbasicConstraints=critical,CA:TRUE\n' > "$WORK/ca.cnf"
openssl req -x509 -newkey rsa:2048 -nodes -config "$WORK/ca.cnf" -keyout "$WORK/ca.key" -out "$WORK/ca.pem" -days 30
openssl req -newkey rsa:2048 -nodes -keyout "$WORK/site.key" -out "$WORK/site.csr" -subj "/CN=page.test"
printf 'subjectAltName=DNS:page.test,DNS:cdn.test,DNS:cors.test\nextendedKeyUsage=serverAuth\n' > "$WORK/site.ext"
openssl x509 -req -in "$WORK/site.csr" -CA "$WORK/ca.pem" -CAkey "$WORK/ca.key" -CAcreateserial -out "$WORK/site.pem" -days 30 -extfile "$WORK/site.ext"
echo "127.0.0.1 page.test cdn.test cors.test" | sudo tee -a /etc/hosts > /dev/null
xcrun simctl keychain "$UDID" add-root-cert "$WORK/ca.pem"
sudo nohup python3 server.py "$WORK/site.pem" "$WORK/site.key" > "$WORK/site.log" 2>&1 &
curl -s --retry 60 --retry-delay 1 --retry-connrefused --cacert "$WORK/ca.pem" -o /dev/null -w "site %{http_code}\n" https://page.test/probe.html

APP="$WORK/Probe.app"
mkdir "$APP"
cp strict.js "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.keychanger.probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundleName</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSRequiresIPhoneOS</key><true/>
<key>MinimumOSVersion</key><string>17.1</string>
<key>UILaunchScreen</key><dict/>
</dict></plist>
PLIST
swiftc -parse-as-library -target "$(uname -m)-apple-ios17.1-simulator" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" Probe.swift -o "$APP/Probe"
codesign -s - --force "$APP"
xcrun simctl install "$UDID" "$APP"
xcrun simctl launch --console-pty --terminate-running-process "$UDID" test.keychanger.probe > "$WORK/out.log" 2>&1 &
for _ in $(seq 220); do sleep 2; grep -q "PROBE END" "$WORK/out.log" && break; done
grep "PROBE" "$WORK/out.log" || cat "$WORK/out.log"
xcrun simctl io "$UDID" screenshot "$WORK/shot.png" > /dev/null 2>&1 || true
grep -v " 206 \| 200 " "$WORK/site.log" | tail -20 || true
