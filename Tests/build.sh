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
primary=$udid
for build in 125 126 127; do
echo "::group::Upgrade $build → 128"
revision=3782ab26cd2d319cebd95029c570d4bf135ef359
if [[ "$build" == 126 ]]; then revision=dc49ee09041850ee7b693b076e4336f038a120ab; fi
if [[ "$build" == 127 ]]; then revision=2e79b2730aa8ee0bd48e9d6c73a0209e557465a0; fi
mkdir "$tmp/old-$build"
git archive "$revision" JMReader JMReader.xcodeproj | tar -xf - -C "$tmp/old-$build"
# Only seed a setting inside the isolated legacy debug fixture.
sed -i '' '/if library.journal.marks.isEmpty {/a\
                UserDefaults.standard.set(1,forKey:"plus.appearance")
' "$tmp/old-$build/JMReader/JMReaderApp.swift"
python3 Tests/seed.py "$tmp/old-$build/JMReader" "$build"
(cd "$tmp/old-$build"  && xcodebuild -quiet -project JMReader.xcodeproj -scheme JMReader -derivedDataPath "$tmp/legacy-$build" CODE_SIGNING_ALLOWED=NO -sdk iphonesimulator -configuration Debug -destination "platform=iOS Simulator,id=$udid" build)
old="$tmp/legacy-$build/Build/Products/Debug-iphonesimulator/JMReader.app"
test "$(plutil -extract CFBundleVersion raw "$old/Info.plist")" = "$build"
new="$tmp/build/Build/Products/Debug-iphonesimulator/JMReader.app"
udid=$(xcrun simctl create "JM-Upgrade-$build" "$(xcrun simctl list devices -j | python3 -c 'import sys,json;print(next(d["deviceTypeIdentifier"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["udid"]==sys.argv[1]))' "$primary")" "$(xcrun simctl list devices -j | python3 -c 'import sys,json;print(next(k for k,ds in json.load(sys.stdin)["devices"].items() for d in ds if d["udid"]==sys.argv[1]))' "$primary")")
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$old"
xcrun simctl launch --stderr="$PWD/artifacts/seed-$build.log" "$udid" "$appID" --sweep-test
data=$(xcrun simctl get_app_container "$udid" "$appID" data)
for i in {1..60}; do test -f "$data/Documents/seed-ready" && break; sleep 1; done
grep -q OK "$data/Documents/seed-ready"
python3 - "$data/Library/Preferences/$appID.plist" <<'PY'
import sys,time,plistlib
from pathlib import Path
for step in range(60):
    path=Path(sys.argv[1])
    prefs=plistlib.loads(path.read_bytes()) if path.exists() else {}
    if prefs.get("plus.appearance")==1 and all(any(k.startswith(prefix) and prefs[k] for k in prefs) for prefix in ("jm.progress.v1","jm.journal.")):
        print("Legacy progress, journal and settings persisted")
        break
    time.sleep(1)
else:
    raise RuntimeError("Fixture preferences did not persist")
PY
sleep 10
xcrun simctl terminate "$udid" "$appID"
data=$(xcrun simctl get_app_container "$udid" "$appID" data)

xcrun simctl shutdown "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$new"
xcrun simctl launch --stderr="$PWD/artifacts/upgrade-$build.log" "$udid" "$appID" --verify-upgrade "from-$build"
data=$(xcrun simctl get_app_container "$udid" "$appID" data)
for i in {1..60}; do test -f "$data/Documents/upgrade-result" && break; sleep 1; done
if ! grep -qx OK "$data/Documents/upgrade-result"; then
    cat "$data/Documents/upgrade-result" || true
    xcrun simctl spawn "$udid" log show --last 90s --predicate 'process == "JMReader"' | tail -40 || true
    exit 1
fi
echo "128 upgrade from $build with favorites, history, bookmarks and settings OK"
xcrun simctl terminate "$udid" "$appID"
xcrun simctl shutdown "$udid"
xcrun simctl delete "$udid"
udid=$primary
echo "::endgroup::"
done
echo "::group::Canvas and backup tests"
xcrun simctl install "$udid" "$new"
xcrun simctl launch --stderr="$PWD/artifacts/smoke-stderr.log" "$udid" app.private.jmreaderplus --plus-smoke
appdata=$(xcrun simctl get_app_container "$udid" app.private.jmreaderplus data)
for attempt in {1..20}; do
    if [ -f "$appdata/Documents/smoke-result" ]; then break; fi
    sleep 1
done
cat "$appdata/Documents/smoke-progress" || true
if ! grep -q OK "$appdata/Documents/smoke-result"; then
    tail -30 artifacts/smoke-stderr.log || true
    xcrun simctl spawn "$udid" log show --last 45s --predicate 'process == "JMReader"' | tail -35 || true
    exit 1
fi

xcrun simctl terminate "$udid" app.private.jmreaderplus
echo "::endgroup::"
echo "::group::iPad UI tests"
# Add a UI test target to a temporary project copy only.
cp -R JMReader.xcodeproj Rotation.xcodeproj
plutil -convert xml1 Rotation.xcodeproj/project.pbxproj
python3 Tests/rotation.py
xcodebuild -project Rotation.xcodeproj -scheme JMReader -derivedDataPath "$tmp/rotation" -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test || { cat "$appdata/Documents/rotation" || true; exit 1; }
appdata=$(xcrun simctl get_app_container "$udid" app.private.jmreaderplus data)
cat "$appdata/Documents/rotation"
grep -q 'intermediate frame' "$appdata/Documents/history-motion"
echo "124 history animation intermediate frame OK"
xcrun simctl terminate "$udid" "$appID" || true
xcrun simctl spawn "$udid" notifyutil -p com.apple.springboard.simulateHomeButton || true
for appearance in light dark; do
    xcrun simctl ui "$udid" appearance "$appearance"
    sleep 2
    xcrun simctl io "$udid" screenshot "artifacts/home-$appearance.png"
done
echo "::endgroup::"
echo "::group::Release and package verification"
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
echo "::endgroup::"
