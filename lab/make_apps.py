"""Compiles the lab's programs and makes one app copy per kind: make_apps.py <output folder>. Starts nothing."""
import pathlib, plistlib, shutil, subprocess, sys
from kinds import HELPERS, KIND, KINDS, own_app

here = pathlib.Path(__file__).resolve().parent


def make(out):
    out.mkdir(parents=True, exist_ok=True)
    jobs = [subprocess.Popen(["swiftc", "-swift-version", "5", "-O", "-suppress-warnings", str(here / f"{name}.swift"), "-o", str(out / name)])
            for name in ("LabApp", "LabTool")]
    if any(j.wait() for j in jobs):
        sys.exit("The lab's programs did not compile.")
    apps = {name: ({}, color) for name, color in HELPERS.items()} | {name: (k, KIND) for name, k in KINDS.items() if own_app(name)}
    for name, (k, color) in apps.items():
        app = out / f"Lab-{name}.app"
        shutil.rmtree(app, ignore_errors=True)
        (app / "Contents/MacOS").mkdir(parents=True)
        shutil.copy(out / "LabApp", app / "Contents/MacOS/LabApp")
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": f"lab.switch.{name}", "CFBundleName": f"Lab-{name}", "CFBundleExecutable": "LabApp",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "15.0", "NSHighResolutionCapable": True, "NSAppSleepDisabled": True,
            "LabKind": name, "LabColor": ",".join(map(str, color)), "LabDelay": k.get("delay", 0),
            "LabSizeDelay": k.get("size_delay", 0), "LabMinWidth": k.get("min_width", 0), "LabDraw": k.get("draw", 0),
            "LabWindows": k.get("windows", 1)}))
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)


if __name__ == "__main__":
    make(pathlib.Path(sys.argv[1]))
