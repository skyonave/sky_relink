# Third-party components

The Windows x64 installer includes the components below. Each component keeps its upstream license.

| Component | Version and source | License |
| --- | --- | --- |
| mihomo | [v1.19.33](https://github.com/MetaCubeX/mihomo/tree/v1.19.33) | GPL-3.0 |
| sing-box | [v1.14.4](https://github.com/SagerNet/sing-box/tree/v1.14.4) | GPL-3.0-or-later |
| Cronet (`libcronet.dll`) | [Build source](https://github.com/SagerNet/cronet-go/tree/049f2909701ca088c9569f6b303bba5376a2b2ff) with pinned NaiveProxy sources. The binary is from the [sing-box v1.14.4 release](https://github.com/SagerNet/sing-box/releases/tag/v1.14.4). | See the licenses in the Cronet and NaiveProxy sources |
| AmneziaWG for Windows | [v3.1.20260814](https://github.com/amnezia-vpn/amneziawg-windows/tree/v3.1.20260814) with [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go/tree/v3.1.20260814) | MIT |
| Wintun | [0.14.1](https://git.zx2c4.com/wintun/tag/?h=0.14.1) | [Upstream prebuilt binaries license](https://www.wintun.net/) |
| PxPlus IBM VGA8 by VileR | [The Ultimate Oldschool PC Font Pack](https://int10h.org/oldschool-pc-fonts/) | [CC BY-SA 4.0](assets/fonts/LICENSE-IBM-VGA.txt) |

The installer ships the upstream mihomo and sing-box executables unchanged. See [package_proxy.ps1](tool/package_proxy.ps1) for their pinned checksums. The AmneziaWG DLL includes the [Relink bridge](windows/engine/relink_awg_bridge.go) and [Wintun recovery patch](windows/engine/relink_wintun_recovery.patch).

## Android

Android packages [mihomo v1.19.34](https://github.com/MetaCubeX/mihomo/tree/v1.19.34) with its Android app integration and [sing-box v1.14.4](https://github.com/SagerNet/sing-box/tree/v1.14.4) with its pinned Cronet/NaiveProxy library. See the licenses in the APK assets and the source revisions in [the Android engine build script](tool/build_android_cores.py).

## iOS and macOS

The iOS PacketTunnel extension and the macOS RelinkEngine helper use mihomo v1.19.34, sing-box v1.14.4 and the Cronet archive for the selected Apple SDK and CPU. The macOS RelinkNetwork helper uses [sing-tun v0.4.29](https://github.com/MetaCubeX/sing-tun/tree/v0.4.29) for the tunnel interface, routes and temporary DNS registration. The module versions and checksums are in [go.mod](apple/core/go.mod) and [go.sum](apple/core/go.sum). Upstream licenses are the same as for the Android cores. The app and extension share no profile files. On iOS the system VPN configuration also holds an encrypted copy protected by a device-only Keychain key. On macOS the host passes the configuration in memory.
