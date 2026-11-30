"""Build the Android app variants of the Relink engines with Go and the NDK."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / 'build/android-cores'
SOURCES = {
    'mihomo': ('https://github.com/MetaCubeX/mihomo.git', 'v1.19.34'),
    'sing-box': ('https://github.com/SagerNet/sing-box.git', 'v1.14.4'),
}
ABIS = {
    'x86_64': ('amd64', 'x86_64-linux-android24'),
    'arm64-v8a': ('arm64', 'aarch64-linux-android24'),
    'armeabi-v7a': ('arm', 'armv7a-linux-androideabi24'),
}

def build(engine, archs):
    url, tag = SOURCES[engine]
    commit = {'mihomo':'0455d0d28c4526937380505153e65a843d8612e8','sing-box':'c005f35300ce76427dc285481ec5695f5b179cd2'}[engine]
    src = CACHE / engine
    if not src.exists():
        subprocess.run(['git','clone','--depth','1','--branch',tag,url,str(src)],check=True)
    head = subprocess.check_output(['git','rev-parse','HEAD'],cwd=src)
    expected = subprocess.check_output(['git','rev-parse',tag+'^{commit}'],cwd=src)
    if head != expected or head.decode().strip()!=commit:
        raise ValueError('Unexpected source revision: '+engine)
    gosdk = os.environ.get('GO_BINARY') or shutil.which('go') or str(CACHE / 'go/bin/go.exe')
    sdk = Path(os.environ.get('ANDROID_HOME',Path(os.environ.get('LOCALAPPDATA',''))/'Android/Sdk'))
    ndk = Path(os.environ.get('ANDROID_NDK_HOME',sdk/'ndk/28.2.13676358'))
    llvm = next((ndk/'toolchains/llvm/prebuilt').glob('*/bin'))
    compiler = llvm / ('clang.exe' if os.name == 'nt' else 'clang')
    for abi in archs:
        arch, triple = ABIS[abi]
        out = ROOT / 'android/app/src/main/jniLibs' / abi
        out.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ,GOOS='android',GOARCH=arch,CGO_ENABLED='1',
                   CC=f'"{compiler}" --target={triple}',GOTOOLCHAIN='local')
        if engine == 'sing-box':
            env['CGO_LDFLAGS_ALLOW'] = r'(-l:libcronet\.a|-Wl,-wrap,[a-z_]+)'
        if arch == 'arm':
            env['GOARM']='7'
        tags = 'cmfa,with_gvisor' if engine=='mihomo' else 'with_naive_outbound,with_quic,with_utls,badlinkname'
        binary = out / ('libmihomo.so' if engine=='mihomo' else 'libsingbox.so')
        subprocess.run([gosdk,'build','-p','4','-trimpath','-tags',tags,'-ldflags','-s -w -checklinkname=0',
                        '-o',str(binary), '.' if engine=='mihomo' else './cmd/sing-box'],env=env,cwd=src,check=True)
        if engine == 'mihomo':
            subprocess.run([str(compiler),'--target='+triple,'-O2','-pie','-fPIE','-Wl,-z,max-page-size=16384',
                            '-o',str(out/'libtunexec.so'),str(ROOT/'android/app/src/main/native/tunexec.c')],check=True)
        print(f'{abi}: {engine} ready',flush=True)

if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('engine',choices=SOURCES)
    parser.add_argument('abi',nargs='*')
    options = parser.parse_args()
    build(options.engine, options.abi or list(ABIS))
