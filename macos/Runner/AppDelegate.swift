import Cocoa
import FlutterMacOS
import NetworkExtension

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if AppleRelink.terminating { return .terminateLater }
    AppleRelink.terminating = true
    let providerID = Bundle.main.bundleIdentifier! + ".PacketTunnel"
    NETunnelProviderManager.loadAllFromPreferences { managers, error in
      DispatchQueue.main.async {
        if let error { self.cancelQuit(sender, error: error); return }
        let connections = (managers ?? []).filter {
          ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerID
        }.map { $0.connection }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        func waitForDisconnect() {
          let active = connections.filter { $0.status != .disconnected && $0.status != .invalid }
          if active.isEmpty { sender.reply(toApplicationShouldTerminate: true); return }
          if ProcessInfo.processInfo.systemUptime >= deadline {
            self.cancelQuit(sender, error: NSError(domain:NSURLErrorDomain, code:NSURLErrorTimedOut))
            return
          }
          for connection in active where connection.status != .disconnecting { connection.stopVPNTunnel() }
          DispatchQueue.main.asyncAfter(deadline:.now() + 0.2) { waitForDisconnect() }
        }
        waitForDisconnect()
      }
    }
    return .terminateLater
  }

  private func cancelQuit(_ sender: NSApplication, error: Error) {
    AppleRelink.terminating = false
    sender.reply(toApplicationShouldTerminate: false)
    NSAlert(error:error).runModal()
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
