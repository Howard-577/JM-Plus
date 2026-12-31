#!/bin/bash
# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
set -euo pipefail
mkdir -p artifacts
exec > >(tee artifacts/build.log) 2>&1
git rev-parse HEAD > artifacts/commit.txt
xc=$(find /Applications -maxdepth 1 -name 'Xcode_26*.app' | sort -V | tail -1)
if [ -n "$xc" ]; then export DEVELOPER_DIR="$xc/Contents/Developer"; fi
xcodebuild -version
tmp=$(mktemp -d)
swiftc JMReader/Features/Reader/ReaderLayout.swift JMReader/Core/Storage/CBZ.swift Tests/main.swift -o "$tmp/test"
"$tmp/test" "$tmp"
unzip -t "$tmp/test.cbz"
args=(-project JMReader.xcodeproj -scheme JMReader -derivedDataPath "$tmp/build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
udid=$(xcrun simctl list devices available -j | python3 -c 'import sys,json;ds=[d for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if "iPad" in d["name"]];print(min(ds,key=lambda d:0 if "Air 11" in d["name"] else 1)["udid"])')
xcrun simctl bootstatus "$udid" -b
xcodebuild "${args[@]}" -sdk iphonesimulator -configuration Debug -destination "platform=iOS Simulator,id=$udid" build
appID=app.private.jmreaderplus
mkdir "$tmp/old"
git archive 3782ab26cd2d319cebd95029c570d4bf135ef359 JMReader JMReader.xcodeproj | tar -xf - -C "$tmp/old"
# Only seed a setting inside the isolated 125 debug fixture.
sed -i '' '/if library.journal.marks.isEmpty {/a\
                UserDefaults.standard.set(1,forKey:"plus.appearance")
' "$tmp/old/JMReader/JMReaderApp.swift"
(cd "$tmp/old"  && xcodebuild -quiet -project JMReader.xcodeproj -scheme JMReader -derivedDataPath "$tmp/legacy" CODE_SIGNING_ALLOWED=NO -sdk iphonesimulator -configuration Debug -destination "platform=iOS Simulator,id=$udid" build)
old="$tmp/legacy/Build/Products/Debug-iphonesimulator/JMReader.app"
test "$(plutil -extract CFBundleVersion raw "$old/Info.plist")" = 125
new="$tmp/build/Build/Products/Debug-iphonesimulator/JMReader.app"
xcrun simctl install "$udid" "$old"
xcrun simctl launch "$udid" "$appID" --sweep-test
sleep 10
xcrun simctl terminate "$udid" "$appID"
data=$(xcrun simctl get_app_container "$udid" "$appID" data)

xcrun simctl install "$udid" "$new"
xcrun simctl launch "$udid" "$appID" --verify-upgrade
data=$(xcrun simctl get_app_container "$udid" "$appID" data)
for i in {1..20}; do test -f "$data/Documents/upgrade-result" && break; sleep 1; done
grep -q OK "$data/Documents/upgrade-result"
echo "126 upgrade from 125 with favorites, history, bookmarks and settings OK"
xcrun simctl terminate "$udid" "$appID"
xcrun simctl uninstall "$udid" "$appID"
xcrun simctl install "$udid" "$new"
xcrun simctl launch "$udid" app.private.jmreaderplus --plus-smoke
appdata=$(xcrun simctl get_app_container "$udid" app.private.jmreaderplus data)
for attempt in {1..20}; do
    if [ -f "$appdata/Documents/smoke-result" ]; then break; fi
    sleep 1
done
cat "$appdata/Documents/smoke-progress" || true
if ! grep -q OK "$appdata/Documents/smoke-result"; then
    xcrun simctl spawn "$udid" log show --last 45s --predicate 'process == "JMReader"' | tail -35 || true
    exit 1
fi

xcrun simctl terminate "$udid" app.private.jmreaderplus
# Add a UI test target to a temporary project copy only.
cp -R JMReader.xcodeproj Rotation.xcodeproj
plutil -convert xml1 Rotation.xcodeproj/project.pbxproj
python3 Tests/rotation.py
xcodebuild -project Rotation.xcodeproj -scheme JMReader -derivedDataPath "$tmp/rotation" -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test || { cat "$appdata/Documents/rotation" || true; exit 1; }
appdata=$(xcrun simctl get_app_container "$udid" app.private.jmreaderplus data)
cat "$appdata/Documents/rotation"
grep -q 'intermediate frame' "$appdata/Documents/history-motion"
echo "124 history animation intermediate frame OK"
xcrun simctl shutdown "$udid"
xcodebuild "${args[@]}" -sdk iphoneos -configuration Release -destination 'generic/platform=iOS' build
mkdir -p Payload
cp -R "$tmp/build/Build/Products/Release-iphoneos/JMReader.app" Payload/
xcrun assetutil --info Payload/JMReader.app/Assets.car > artifacts/assets.json
python3 Tests/check.py
ditto -c -k --keepParent Payload artifacts/JMReader-Plus-unsigned.ipa
cd artifacts
unzip -tq JMReader-Plus-unsigned.ipa
shasum -a 256 JMReader-Plus-unsigned.ipa > SHA256.txt
