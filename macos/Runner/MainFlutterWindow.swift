import Cocoa
import FlutterMacOS

final class MainFlutterWindow: NSWindow, NSWindowDelegate, NSMenuDelegate {
  private var bridges = [AppleRelink]()
  private var mainChannel: FlutterMethodChannel!
  private var detailChannel: FlutterMethodChannel?
  private var details: NSWindow?
  private var snapshot: Any?
  private var english = false
  private let tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var lastIndicator: Indicator?

  override func awakeFromNib() {
    super.awakeFromNib()
    let project = FlutterDartProject()
    project.dartEntrypointArguments = Array(CommandLine.arguments.dropFirst())
    let controller = FlutterViewController(project: project)
    contentViewController = controller
    mainChannel = bridge(controller, advanced: false)
    RegisterGeneratedPlugins(registry: controller)
    delegate = self
    appearance = NSAppearance(named: .darkAqua)
    backgroundColor = NSColor(srgbRed: 23/255, green: 23/255, blue: 25/255, alpha: 1)
    contentMinSize = NSSize(width: 400, height: 310)
    setContentSize(NSSize(width: 460, height: 420))
    center()
    MacTunnel.shared.onStatusChange = { [weak self] in self?.updateIndicator() }
    updateIndicator()
    let menu = NSMenu()
    menu.delegate = self
    tray.menu = menu
    if CommandLine.arguments.contains("--startup-tray") {
      DispatchQueue.main.async { self.orderOut(nil) }
    }
  }

  private enum Indicator { case idle, pending, verified, warning }

  private var indicator: Indicator {
    let tunnel = MacTunnel.shared
    if tunnel.connected {
      switch tunnel.status["health"] as? String {
      case "ok": return .verified
      case nil: return .pending
      default: return .warning
      }
    }
    return tunnel.status["phase"] as? String == "idle" ? .idle : .pending
  }

  private var statusTitle: String {
    let tunnel = MacTunnel.shared
    switch tunnel.status["phase"] as? String {
    case "starting":
      if tunnel.checkingProfile { return english ? "Checking profile…" : "Проверка профиля…" }
      return english ? "Connecting…" : "Подключение…"
    case "stopping": return english ? "Disconnecting…" : "Отключение…"
    case "connected":
      switch indicator {
      case .verified: return english ? "VPN connected" : "VPN подключён"
      case .warning: return english ? "Tunnel active · Check failed" : "Туннель включён · Проверка не прошла"
      default: return english ? "Tunnel active · Checking…" : "Туннель включён · Проверка…"
      }
    default: return english ? "VPN disconnected" : "VPN отключён"
    }
  }

  // A template adapts to either menu bar appearance. A separate small
  // indicator distinguishes an active device from a verified connection.
  private func menuIcon(_ state: Indicator) -> NSImage {
    let image = NSImage(size: NSSize(width: state == .idle ? 18 : 25, height: 18),
                        flipped: false) { _ in
      NSColor.black.set()
      let mark = NSBezierPath()
      mark.lineWidth = 2.1
      mark.lineCapStyle = .round
      mark.lineJoinStyle = .round
      mark.move(to: NSPoint(x: 1.8, y: 2.5))
      mark.line(to: NSPoint(x: 9, y: 15.5))
      mark.line(to: NSPoint(x: 16.2, y: 2.5))
      mark.move(to: NSPoint(x: 5.9, y: 2.5))
      mark.line(to: NSPoint(x: 9, y: 8.2))
      mark.line(to: NSPoint(x: 12.1, y: 2.5))
      mark.stroke()
      let dot = NSBezierPath(ovalIn: NSRect(x: 19, y: 6.5, width: 5, height: 5))
      switch state {
      case .idle: break
      case .pending: dot.lineWidth = 1.2; dot.stroke()
      case .verified: dot.fill()
      case .warning:
        NSBezierPath(roundedRect: NSRect(x: 20.5, y: 7, width: 2, height: 7),
                     xRadius: 1, yRadius: 1).fill()
        NSBezierPath(ovalIn: NSRect(x: 20.5, y: 3.5, width: 2, height: 2)).fill()
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  private func updateIndicator() {
    if lastIndicator != indicator {
      lastIndicator = indicator
      tray.button?.image = menuIcon(indicator)
    }
    let title = ["Sky Relink", statusTitle, MacTunnel.shared.profileTitle].compactMap { $0 }.joined(separator: " · ")
    tray.button?.toolTip = title
    tray.button?.setAccessibilityLabel(title)
  }

  func dockMenu() -> NSMenu {
    let menu = NSMenu()
    populate(menu, dock: true)
    return menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) { populate(menu, dock: false) }

  private func populate(_ menu: NSMenu, dock: Bool) {
    menu.removeAllItems()
    func info(_ text: String) {
      menu.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
    }
    func add(_ label: String, _ action: Selector) {
      menu.addItem(withTitle: label, action: action, keyEquivalent: "").target = self
    }
    let tunnel = MacTunnel.shared
    info(statusTitle)
    if let name = tunnel.profileTitle {
      let line = name.components(separatedBy: .newlines).joined(separator: " ")
      info(line.count > 52 ? String(line.prefix(51)) + "…" : line)
    }
    if tunnel.connected {
      func bytes(_ key: String) -> String {
        ByteCountFormatter.string(fromByteCount: (tunnel.status[key] as? NSNumber)?.int64Value ?? 0,
                                  countStyle: .decimal)
      }
      let delay = (tunnel.status["delay"] as? Int).map { "   ·   \($0) ms" } ?? ""
      info("↓ \(bytes("rx"))     ↑ \(bytes("tx"))" + delay)
    }
    menu.addItem(.separator())
    if tunnel.connected || indicator == .idle {
      add(english ? (tunnel.connected ? "Disconnect" : "Connect") :
                    (tunnel.connected ? "Отключить" : "Подключить"), #selector(toggleTunnel))
    }
    add(english ? "Open Sky Relink" : "Открыть Sky Relink", #selector(showMain))
    add(english ? "Advanced" : "Дополнительно", #selector(showDetails))
    if !dock {
      menu.addItem(.separator())
      add(english ? "Quit Sky Relink" : "Выйти из Sky Relink", #selector(quitRelink))
    }
  }

  @objc func showMain() {
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }

  @objc private func toggleTunnel() {
    showMain()
    mainChannel.invokeMethod("toggle", arguments: nil)
  }

  @objc private func quitRelink() { NSApp.terminate(nil) }

  @objc private func showDetails() {
    if details == nil {
      let project = FlutterDartProject()
      project.dartEntrypointArguments = ["--advanced"]
      let controller = FlutterViewController(project: project)
      let window = NSWindow(contentViewController: controller)
      detailChannel = bridge(controller, advanced: true)
      window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.appearance = appearance
      window.backgroundColor = backgroundColor
      window.contentMinSize = NSSize(width: 710, height: 460)
      window.setContentSize(NSSize(width: 920, height: 600))
      window.center()
      details = window
    }
    details?.title = english ? "Sky Relink · Advanced" : "Sky Relink · Дополнительно"
    NSApp.activate(ignoringOtherApps: true)
    details?.makeKeyAndOrderFront(nil)
    detailChannel?.invokeMethod("advancedVisibility", arguments: true)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    sender.orderOut(nil)
    if sender === details { detailChannel?.invokeMethod("advancedVisibility", arguments: false) }
    return false
  }

  private func bridge(_ controller: FlutterViewController, advanced: Bool) -> FlutterMethodChannel {
    let messenger = controller.engine.binaryMessenger
    bridges.append(AppleRelink(messenger))
    let channel = FlutterMethodChannel(name: "dev.skyonet.sky_relink/window", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else { reply(nil); return }
      do {
        switch call.method {
        case "version": reply(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString"))
        case "advanced": self.showDetails(); reply(nil)
        case "advancedVisible": reply(self.details?.isVisible == true)
        case "setAdvancedState": self.snapshot = call.arguments; reply(nil)
        case "advancedState": reply(self.snapshot)
        case "refreshAdvancedLogs", "refreshAdvancedSessions":
          self.mainChannel.invokeMethod(call.method, arguments: nil, result: reply)
        case "setLanguage":
          self.english = call.arguments as? String == "en"
          self.updateIndicator()
          self.details?.title = self.english ? "Sky Relink · Advanced" : "Sky Relink · Дополнительно"
          let other = advanced ? self.mainChannel : self.detailChannel
          other?.invokeMethod("languageChanged", arguments: call.arguments)
          reply(nil)
        case "processes":
          reply(Set(NSWorkspace.shared.runningApplications.compactMap { $0.executableURL?.path }).sorted())
        case "startup": reply(try LoginItem.read())
        case "setStartup": try LoginItem.save(call.arguments); reply(nil)
        case "exit": reply(nil); NSApp.terminate(nil)
        default: reply(FlutterMethodNotImplemented)
        }
      } catch { reply(FlutterError(code: "window", message: nil, details: nil)) }
    }
    return channel
  }
}

// A per-user LaunchAgent carries the same explicit startup flags as Windows.
// Changes take effect at the next login. Saving never launches a second client.
private enum LoginItem {
  static let label = "dev.skyonet.skyRelink.login"
  static var file: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/\(label).plist")
  }

  static func read() throws -> [String: Bool] {
    guard FileManager.default.fileExists(atPath: file.path) else {
      return ["enabled": false, "tray": false, "connect": false, "currentBuild": true]
    }
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
    guard let values = plist as? [String: Any], values["Label"] as? String == label,
          let args = values["ProgramArguments"] as? [String], args.count >= 5,
          Array(args.prefix(2)) == ["/usr/bin/open", "-a"], args[3] == "--args", args[4] == "--startup"
    else { throw CocoaError(.fileReadCorruptFile) }
    return ["enabled": true, "tray": args.contains("--startup-tray"),
            "connect": args.contains("--startup-connect"), "currentBuild": args[2] == Bundle.main.bundlePath]
  }

  static func save(_ value: Any?) throws {
    guard let options = value as? [String: Bool], let enabled = options["enabled"] else {
      throw CocoaError(.fileWriteUnknown)
    }
    let existing = try read()
    if !enabled {
      if existing["enabled"] == true { try FileManager.default.removeItem(at: file) }
      return
    }
    var args = ["/usr/bin/open", "-a", Bundle.main.bundlePath, "--args", "--startup"]
    if options["tray"] == true { args.append("--startup-tray") }
    if options["connect"] == true { args.append("--startup-connect") }
    let plist: [String: Any] = ["Label": label, "ProgramArguments": args, "RunAtLoad": true,
                                "LimitLoadToSessionType": "Aqua"]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file, options: .atomic)
  }
}
