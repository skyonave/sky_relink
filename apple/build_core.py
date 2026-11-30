"""Build the core for the SDK and architectures selected by the PacketTunnel target."""
import os
from pathlib import Path
import shlex
import subprocess

root = Path(__file__).resolve().parent / "core"
out = Path(os.environ["DERIVED_FILE_DIR"])
out.mkdir(parents=True, exist_ok=True)
sdk = os.environ["PLATFORM_NAME"]
apple_os = "darwin" if sdk == "macosx" else "ios"
sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
clang = subprocess.check_output(["xcrun", "--sdk", sdk, "--find", "clang"], text=True).strip()
archives = []
for arch in os.environ["ARCHS"].split():
    goarch = {"arm64": "arm64", "x86_64": "amd64"}[arch]
    simulator = sdk == "iphonesimulator"
    target = (arch + "-apple-macos" + os.environ.get("MACOSX_DEPLOYMENT_TARGET", "12.0")
              if apple_os == "darwin" else arch + "-apple-ios" + os.environ.get("IPHONEOS_DEPLOYMENT_TARGET", "15.0")
              + ("-simulator" if simulator else ""))
    flags = shlex.join(["-target", target, "-isysroot", sdk_path])
    env = dict(os.environ, CGO_ENABLED="1", GOOS=apple_os, GOARCH=goarch,
               CC=clang, CXX=clang+"++", CGO_CFLAGS=flags, CGO_CXXFLAGS=flags,
               CGO_LDFLAGS=flags, CGO_LDFLAGS_ALLOW=r".*libcronet\.a")
    tags = "with_gvisor,with_naive_outbound,with_quic,with_utls,badlinkname" + (",iossimulator" if simulator else "")
    core = out / ("core-" + arch + ".a")
    subprocess.run(["go", "build", "-mod=readonly", "-trimpath", "-buildmode=c-archive",
                    "-ldflags=-s -w -checklinkname=0", "-tags", tags, "-o", str(core), "."], cwd=root, env=env, check=True)
    module = "github.com/sagernet/cronet-go/lib/" + apple_os + "_" + goarch + ("_simulator" if simulator else "")
    cronet = Path(subprocess.check_output(["go","list","-m","-f","{{.Dir}}",module], cwd=root, env=env, text=True).strip()) / "libcronet.a"
    combined = out / ("RelinkCore-" + arch + ".a")
    subprocess.run(["xcrun","libtool","-static","-o",str(combined),str(core),str(cronet)],check=True)
    archives.append(str(combined))
subprocess.run(["xcrun","lipo","-create",*archives,"-output",str(out/"libRelinkCore.a")],check=True)
