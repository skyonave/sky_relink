"""Build the two standalone Mac tools for the architectures selected by Xcode."""
import os
from pathlib import Path
import subprocess

core = Path(__file__).resolve().parents[1] / "apple" / "core"
output = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["CONTENTS_FOLDER_PATH"] / "Helpers"
derived = Path(os.environ["DERIVED_FILE_DIR"])
output.mkdir(parents=True, exist_ok=True)
derived.mkdir(parents=True, exist_ok=True)
minimum = os.environ["MACOSX_DEPLOYMENT_TARGET"]
tags = "relink_desktop,with_gvisor,with_naive_outbound,with_quic,with_utls,badlinkname"

for name, package in [("RelinkNetwork", "./cmd/network"), ("RelinkEngine", ".")]:
    slices = []
    for arch in os.environ["ARCHS"].split():
        flags = f"-arch {arch} -mmacosx-version-min={minimum}"
        env = dict(os.environ, GOOS="darwin", GOARCH={"arm64": "arm64", "x86_64": "amd64"}[arch],
                   CGO_ENABLED="1", CC="clang", CXX="clang++", CGO_CFLAGS=flags,
                   CGO_CXXFLAGS=flags, CGO_LDFLAGS=flags, CGO_LDFLAGS_ALLOW=r".*libcronet\.a")
        binary = derived / f"{name}-{arch}"
        subprocess.run(["go", "build", "-mod=readonly", "-trimpath", "-buildvcs=false",
                        "-tags", tags, "-ldflags=-s -w -checklinkname=0",
                        "-o", binary, package], cwd=core, env=env, check=True)
        slices.append(binary)
    target = output / name
    subprocess.run(["xcrun", "lipo", "-create", *slices, "-output", target], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", target], check=True)
