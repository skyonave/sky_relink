# Sky Relink

[Русский](README.md)

A VPN client for Windows x64. Import a subscription from [Sky UI](https://github.com/skyonave/sky_ui) and select a connection. Relink selects the engine for your profile.

<img src="screenshots/connection.png" width="330" alt="Sky Relink connection window"> <img src="screenshots/profiles.png" width="330" alt="Sample Sky Relink subscription profiles">

## Install

1. Download and run `SkyRelink-Setup-0.1.0-build23-x64.exe` from the [releases page](https://github.com/skyonave/sky_relink/releases).
2. Open Profiles, select Import and paste your Sky UI subscription link. For AmneziaWG, you can also paste a configuration file's contents.
3. Choose a profile and connect. Relink offers to install the required engine on first use.

Windows requests administrator permission. The first release installer is unsigned.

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

Subscriptions require Sky UI 1.1.0 or later. Use Sky UI 1.1.1 for sing-box and Xray profiles with a custom TLS certificate, then import the subscription again. Each Relink device receives a separate AmneziaWG peer from the same subscription.

Use Tunnel mode to route traffic through the selected connection. In Rules mode, choose a default route and add exceptions for applications, domains and IP networks. Advanced settings include TCP/UDP sessions, logs and Windows startup options.

See [third-party notices](THIRD_PARTY.md) for engine versions, licenses and source links.
