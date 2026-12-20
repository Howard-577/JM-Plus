import plistlib
from pathlib import Path
app=Path("Payload/JMReader.app")
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleShortVersionString"]=="0.10.0" and info["CFBundleVersion"]=="122"
assert sorted(info["UIDeviceFamily"]) == [1,2]
assert info["CFBundleIdentifier"]=="app.private.jmreaderplus"
assert info["NSFaceIDUsageDescription"]
assert set(info.get("UISupportedInterfaceOrientations~ipad",info["UISupportedInterfaceOrientations"])) == {"UIInterfaceOrientation"+s for s in ("Portrait","PortraitUpsideDown","LandscapeLeft","LandscapeRight")}
binary=(app/info["CFBundleExecutable"]).read_bytes()
for forbidden in (b"peimingliang8.workers.dev",b"denia-dev/jmcomic-app",b"/jm/cfg"):
    assert forbidden not in binary
print("Universal package metadata OK")
