# Sky Relink

[Русский](README.md)

A VPN client for Windows x64. Import a subscription from [Sky UI](https://github.com/skyonave/sky_ui) and select a connection. Relink selects the engine for your profile.

<img src="screenshots/connection.png" width="330" alt="Sky Relink connection window"> <img src="screenshots/profiles.png" width="330" alt="Sample Sky Relink subscription profiles">

## Install

1. Download the `.msi` or `.exe` installer for Windows x64 from the [releases page](https://github.com/skyonave/sky_relink/releases). Both open the same setup wizard, where you can choose the installation folder and shortcuts.
2. Open Profiles, select Import and paste your Sky UI subscription link. For AmneziaWG, you can also paste a configuration file's contents.
3. Choose a profile and connect. Relink offers to install the required engine on first use.

Windows requests administrator permission. The installers are unsigned.

To switch between English and Russian, open Advanced → Settings → Language.

To check for and install a new version, open Advanced → Settings → Updates. Relink downloads and verifies the MSI from GitHub, then reopens after installation.

## Support

| Protocol | Connection options |
| --- | --- |
| VLESS | TCP, WebSocket, gRPC and XHTTP. TLS, REALITY and Vision where supported by the Sky UI profile |
| NaiveProxy | HTTP/2 and HTTP/3 |
| AmneziaWG | 3.1 |
| Hysteria 2 | Default, Salamander and Gecko |
| Shadowsocks | Ciphers offered by Sky UI |
| TUIC | v5 |
| Mieru | TCP and UDP |
| TrustTunnel | TCP and QUIC |

Subscriptions require Sky UI 1.1.0 or later. Use Sky UI 1.1.1 for sing-box and Xray profiles with a custom TLS certificate, then import the subscription again. With Sky UI 2.1.0, create a separate user for each AmneziaWG device. You can refresh subscriptions under Profiles. For a subscription imported before Relink 0.3.2, enter its original URL on the first refresh.

Use Tunnel mode to route traffic through the selected connection. In Rules mode, choose a default route and add exceptions for applications, domains and IP networks. Advanced settings include TCP/UDP sessions, logs and Windows startup options.

See [third-party notices](THIRD_PARTY.md) for engine versions, licenses and source links.
