#!/bin/bash
# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
set -euo pipefail
mkdir -p artifacts
exec > >(tee artifacts/build.log) 2>&1
git rev-parse HEAD > artifacts/commit.txt
[[ "$(cat artifacts/commit.txt)" == "$EXPECTED_SHA" ]]
python3 - <<'PY'
import json, os, pathlib, re
project = pathlib.Path("JMReader.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
meta = {k: os.environ[k] for k in ("EXPECTED_SHA", "REQUEST_ID", "VERSION", "BUILD_NUMBER")}
if not meta["REQUEST_ID"].strip():
    raise SystemExit("Missing request ID")
for key, field in (("MARKETING_VERSION","VERSION"), ("CURRENT_PROJECT_VERSION","BUILD_NUMBER")):
    values = re.findall(r"\b" + key + r'\s*=\s*"?([0-9.]+)"?;', project)
    if len(values) < 2 or set(values) != {meta[field]}:
        raise SystemExit("Mismatch " + key)
pathlib.Path("artifacts/request.json").write_text(json.dumps(meta))
PY
python3 Tests/source_archive.py "$EXPECTED_SHA"
xc=$(find /Applications -maxdepth 1 -name 'Xcode_26*.app' | sort -V | tail -1)
[[ -n "$xc" ]]
export DEVELOPER_DIR="$xc/Contents/Developer"
xcodebuild -version | tee artifacts/xcode.txt
tmp=$(mktemp -d)
xcodebuild -project JMReader.xcodeproj -scheme JMReader -derivedDataPath "$tmp/build" \
  -sdk iphoneos -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir Payload
cp -R "$tmp/build/Build/Products/Release-iphoneos/JMReader.app" Payload/
xcrun lipo -verify_arch arm64 Payload/JMReader.app/JMReader
xcrun assetutil --info Payload/JMReader.app/Assets.car > artifacts/assets.json
python3 Tests/check.py
ditto -c -k --keepParent Payload artifacts/JMReader-Plus-unsigned.ipa
cd artifacts
unzip -tq JMReader-Plus-unsigned.ipa
shasum -a 256 JMReader-Plus-unsigned.ipa JM-Plus-source.zip commit.txt xcode.txt > SHA256.txt
shasum -a 256 -c SHA256.txt
