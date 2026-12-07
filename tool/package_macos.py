"""Build and verify an ad-hoc signed Universal 2 DMG."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build-number", type=int, help="Override the macOS bundle build number")
parser.add_argument("--release", action="store_true", help="Use the GitHub asset name and versioned output directory")
args = parser.parse_args()
if args.build_number is not None and args.build_number < 1:
    parser.error("build number must be positive")

root = Path(__file__).resolve().parents[1]
releases = root / "build" / "releases"
releases.mkdir(parents=True, exist_ok=True)
build = ["flutter", "build", "macos", "--release"]
if args.build_number is not None:
    build.append(f"--build-number={args.build_number}")
subprocess.run(build, cwd=root, check=True)
app = root / "build/macos/Build/Products/Release/Sky Relink.app"
contents = app / "Contents"
info = plistlib.loads((contents / "Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
for binary in [
    contents / "MacOS" / info["CFBundleExecutable"],
    contents / "Helpers/RelinkNetwork",
    contents / "Helpers/RelinkEngine",
    contents / "Frameworks/App.framework/App",
    contents / "Frameworks/FlutterMacOS.framework/FlutterMacOS",
]:
    subprocess.run(["lipo", binary, "-verify_arch", "arm64", "x86_64"], check=True)
subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)

suffix = "" if args.build_number is None else f"-{args.build_number}"
if args.release:
    releases = releases / f"v{version}"
    releases.mkdir(exist_ok=True)
    name = f"SkyRelink-{version}-macos-universal.dmg"
else:
    name = f"SkyRelink-{version}-macos-universal-test{suffix}.dmg"
with tempfile.TemporaryDirectory(dir=releases) as directory:
    staging = Path(directory) / "volume"
    staging.mkdir()
    subprocess.run(["ditto", app, staging / app.name], check=True)
    notices = staging / app.name / "Contents/Resources/Licenses"
    notices.mkdir(exist_ok=True)
    for source in [root / "THIRD_PARTY.md", root / "assets/fonts/LICENSE-IBM-VGA.txt",
                   root / "assets/fonts/ATTRIBUTION.txt",
                   *sorted((root / "android/app/src/main/assets/licenses").glob("*.txt"))]:
        shutil.copyfile(source, notices / source.name)
    subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements",
                    root / "macos/Runner/Release.entitlements", staging / app.name], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", staging / app.name], check=True)
    (staging / "Applications").symlink_to("/Applications", target_is_directory=True)
    image = Path(directory) / name
    subprocess.run(["hdiutil", "create", "-volname", "Sky Relink", "-fs", "HFS+",
                    "-format", "UDZO", "-srcfolder", staging, image], check=True)
    subprocess.run(["hdiutil", "verify", image], check=True)
    digest = hashlib.sha256()
    with image.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    checksum = image.with_suffix(".dmg.sha256")
    checksum.write_text(f"{digest.hexdigest()}  {name}\n", encoding="ascii")
    image.replace(releases / name)
    checksum.replace(releases / checksum.name)
print(releases / name)
