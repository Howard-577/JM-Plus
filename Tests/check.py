# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import plistlib
from pathlib import Path
app=Path("Payload/JMPlus.app")
for source in (
    "LICENSE",
    "LICENSE-EXCEPTION.md",
    "COPYRIGHT.md",
    "ThirdPartyNotices/UnRAR-LICENSE.txt",
    "ThirdPartyNotices/JmViewer-LICENSE",
    "ThirdPartyNotices/JmViewer-NOTICE",
    "JMPlus/Unrar/acknow.txt",
):
    original = Path(source)
    bundled = app / original.name
    if not bundled.is_file() or bundled.read_bytes() != original.read_bytes():
        raise SystemExit(f"Missing or mismatched license resource: {source}")

info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleShortVersionString"]=="1.0.0" and info["CFBundleVersion"]=="130"
assert sorted(info["UIDeviceFamily"]) == [1,2]
assert info["CFBundleExecutable"]=="JMPlus" and info["CFBundleDisplayName"]=="JM+"
assert info["CFBundleIdentifier"]=="app.private.jmreaderplus"
assert info["NSFaceIDUsageDescription"]
assert set(info.get("UISupportedInterfaceOrientations~ipad",info["UISupportedInterfaceOrientations"])) == {"UIInterfaceOrientation"+s for s in ("Portrait","PortraitUpsideDown","LandscapeLeft","LandscapeRight")}
binary=(app/info["CFBundleExecutable"]).read_bytes()
for forbidden in (b"peimingliang8.workers.dev",b"denia-dev/jmcomic-app",b"/jm/cfg"):
    assert forbidden not in binary
print("Universal package metadata OK")

import json
assert info["CFBundleDisplayName"]=="JM+"
assert info["MinimumOSVersion"]=="16.0"
assert info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"]=="AppIcon"
assert list(app.glob("AppIcon*.png"))
assert not (app/"icon-1024.png").exists()
assert all(x not in binary for x in [b"--gesture-test",b"--editor-test",b"--sweep-test",b"--verify-upgrade",b"--plus-smoke"])
entries=json.loads(Path("artifacts/assets.json").read_text())
assert any("AppIcon" in str(e) for e in entries)
print("130 native icon asset types",sorted(set(e.get("AssetType","") for e in entries)))
print("130 release metadata, legacy icon fallback and Debug exclusions OK")
