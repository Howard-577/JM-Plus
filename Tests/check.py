import plistlib
from pathlib import Path
app=Path("Payload/JMReader.app")
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleShortVersionString"]=="0.11.2" and info["CFBundleVersion"]=="128"
assert sorted(info["UIDeviceFamily"]) == [1,2]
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
print("128 native icon asset types",sorted(set(e.get("AssetType","") for e in entries)))
print("128 release brand, legacy icon fallback and Debug exclusions OK")
