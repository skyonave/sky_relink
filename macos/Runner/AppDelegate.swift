import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    sender.windows.compactMap { $0 as? MainFlutterWindow }.first?.showMain()
    return true
  }

  override func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    sender.windows.compactMap { $0 as? MainFlutterWindow }.first?.dockMenu()
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let finished = MacTunnel.shared.terminate {
      sender.reply(toApplicationShouldTerminate: true)
    }
    return finished ? .terminateNow : .terminateLater
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
