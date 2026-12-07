# Sky Relink

[Русский](README.md)

A VPN client for Windows, macOS and Android. Import a subscription from [Sky UI](https://github.com/skyonave/sky_ui) and select a profile. Sky Relink picks the engine for that connection.

<img src="screenshots/connection.png" width="330" alt="Sky Relink connection window"> <img src="screenshots/profiles.png" width="330" alt="Sample Sky Relink subscription profiles">

## Downloads

Each platform has its own version. Open **Assets** on the [releases page](https://github.com/skyonave/sky_relink/releases) to download the installer. Where available, use the matching `.sha256` file to verify the download.

| OS | Build | Installation |
| --- | --- | --- |
| Windows x64 | [0.4.1](https://github.com/skyonave/sky_relink/releases/tag/v0.4.1) | Run either the `.msi` or the `.exe`. Both open the same setup wizard. The installers are unsigned and require administrator access. |
| macOS 12 or later, Apple Silicon and Intel | [0.5.0 · preview](https://github.com/skyonave/sky_relink/releases) | Open the `.dmg`, drag Sky Relink to Applications and launch it from there. |
| Android 7 or later, ARM, ARM64 and x86-64 | [0.4.0 · preview](https://github.com/skyonave/sky_relink/releases/tag/v0.4.0) | Install the universal `.apk` and allow the VPN connection when prompted. |
| iOS | In development | No installable build is available yet. |

The Mac app has an ad hoc signature and has not been notarized by Apple. When you connect, macOS asks for administrator access. Sky Relink uses `osascript` to start its bundled `RelinkNetwork` helper, which creates the tunnel and sets routes and DNS for the duration of the connection. Control the VPN from the app, menu bar or Dock. This build does not appear in the system VPN list. Press ⌘Q to quit.

## Connect

1. On desktop, open **Profiles → Import**. On Android, tap **Add profile** or **+**.
2. Paste your Sky UI subscription link. For AmneziaWG, you can also paste the configuration text. On macOS and Android, you can scan a QR code.
3. Select a profile and connect. On Windows, Relink offers to install the required engine on first use.

Refresh subscriptions under **Profiles**. For subscriptions imported before Relink 0.3.2, enter the original link on the first refresh.

## Protocol support

| Protocol | Connection options | Supported OS |
| --- | --- | --- |
| VLESS | TCP, WebSocket, gRPC, XHTTP. TLS, REALITY and Vision in compatible Sky UI profiles | Windows, macOS, Android |
| NaiveProxy | HTTP/2 and HTTP/3 | Windows, macOS, Android |
| AmneziaWG | 3.1 | Windows, macOS, Android |
| Hysteria 2 | Default, Salamander, Gecko | Windows, macOS, Android |
| Shadowsocks | Ciphers offered by Sky UI | Windows, macOS, Android |
| TUIC | v5 | Windows, macOS, Android |
| Mieru | TCP and UDP | Windows, macOS, Android |
| TrustTunnel | TCP and QUIC | Windows, macOS, Android |

On macOS, configuration tests cover all eight protocols. Live traffic testing across all variants is still incomplete.

Subscriptions require Sky UI 1.1.0 or later. For sing-box and Xray profiles with a custom TLS certificate, use Sky UI 1.1.1 or later and import the subscription again after upgrading the panel. Starting with Sky UI 2.1.0, create a separate user for each AmneziaWG device.

## Controls and updates

- **Windows and macOS.** Tunnel mode routes traffic through the selected profile. In Rules mode, choose a default route and add exceptions for apps, domains and IP networks. Open Advanced for TCP/UDP sessions, logs, startup options and language settings. On Mac, the session list shows connections handled by the Relink engine.
- **Desktop updates.** Open Advanced → Settings → Updates. Windows downloads and verifies the MSI, then restarts the client. On Mac, download the new DMG, quit Relink and replace the app in Applications. Download preview builds from the releases page.
- **Android.** Choose which apps use the VPN. After the first connection, add the Sky Relink tile to Quick Settings to disconnect or reconnect.

See the [third-party notices](THIRD_PARTY.md) for engine versions, licenses and source links.
