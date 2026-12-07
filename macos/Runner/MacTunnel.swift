import FlutterMacOS
import Foundation

// All session state lives on the main queue. Closing the command pipe also
// tears down the tunnel if Runner quits unexpectedly.
final class MacTunnel {
  static let shared = MacTunnel()

  private var worker: Process?
  private var input: FileHandle?
  var onStatusChange: (() -> Void)?
  private(set) var profileTitle: String?
  private(set) var checkingProfile = false
  private(set) var status: [String: Any] = ["phase": "idle"] {
    didSet { onStatusChange?() }
  }
  var connected: Bool { status["phase"] as? String == "connected" }
  // Retain only status codes and timings. Raw engine output may contain
  // credentials, subscription URLs or browsing destinations.
  private var history: [[Any]] = []
  private func record(_ code: String, delay: Int? = nil) {
    if history.count >= 160 { history.removeFirst() }
    history.append([Int(Date().timeIntervalSince1970 * 1000), code, delay ?? -1])
  }

  private var sessionReplies: [FlutterResult] = []
  private var pendingStart: FlutterResult?
  private var quit: (() -> Void)?
  private let writes = DispatchQueue(label: "dev.skyonet.skyRelink.commands")

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "prepare": result(quit == nil)
    case "status": result(status)
    case "forget": result(nil)
    case "logs": result(history)
    case "stop":
      stop()
      result(nil)
    case "probe":
      guard status["phase"] as? String == "connected", let input else {
        result(failure("offline"))
        return
      }
      writes.async { try? input.write(contentsOf: Data("probe\n".utf8)) }
      result(nil)
    case "sessions":
      guard connected, let input else { result([]); return }
      sessionReplies.append(result)
      if sessionReplies.count == 1 {
        writes.async { try? input.write(contentsOf: Data("sessions\n".utf8)) }
      }
    case "start", "check":
      guard worker == nil, quit == nil else { result(failure("busy")); return }
      guard let args = call.arguments as? [String: String],
            let id = args["id"], let config = args["config"],
            var data = try? JSONEncoder().encode(["config": config, "naive": args["naive"] ?? ""]) else {
        result(failure("profile"))
        return
      }
      data.append(10)
      start(id, title: args["title"], payload: data, check: call.method == "check", result: result)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func failure(_ code: String) -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  private func start(_ id: String, title: String?, payload: Data, check: Bool, result: @escaping FlutterResult) {
    let process = Process()
    process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RelinkEngine")
    if check { process.arguments = ["--check"] }
    let commands = Pipe()
    let events = Pipe()
    process.standardInput = commands
    process.standardOutput = events
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { result(failure("engine_launch")); return }
    worker = process
    pendingStart = result
    profileTitle = title
    checkingProfile = check
    status = ["phase": "starting", "id": id]
    let writer = commands.fileHandleForWriting
    input = writer
    writes.async {
      do { try writer.write(contentsOf: payload) }
      catch { try? writer.close() }
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let reader = events.fileHandleForReading
      var buffer = Data()
      while true {
        let chunk = reader.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
          let line = buffer[..<end]
          if let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
            DispatchQueue.main.async { self.receive(event, id: id) }
          }
          buffer.removeSubrange(...end)
        }
      }
      process.waitUntilExit()
      DispatchQueue.main.async { self.finished() }
    }
  }

  private func receive(_ event: [String: Any], id: String) {
    guard status["phase"] as? String != "stopping" else { return }
    if let rows = event["sessions"] {
      finishSessions(rows)
      return
    }
    if event["phase"] as? String == "connected" && !connected { record("connected") }
    if let stamp = event["checkedAt"] as? Int, stamp != status["checkedAt"] as? Int,
       let health = event["health"] as? String {
      record(health, delay: event["delay"] as? Int)
    }
    status = event.merging(["id": id]) { _, id in id }
    if event["phase"] as? String == "connected" {
      let reply = pendingStart
      pendingStart = nil
      reply?(nil)
    }
  }

  private func finishSessions(_ rows: Any) {
    let replies = sessionReplies
    sessionReplies.removeAll()
    replies.forEach { $0(rows) }
  }

  private func finished() {
    finishSessions([])
    let delay = status["phase"] as? String == "checked" ? status["delay"] as? Int : nil
    let reply = pendingStart
    let error = status["error"] as? String ?? "engine_stopped"
    if let delay { record("ok", delay: delay) }
    else if status["phase"] as? String == "stopping" { record("stopped") }
    else { record(error) }
    pendingStart = nil
    input = nil
    worker = nil
    profileTitle = nil
    checkingProfile = false
    status = ["phase": "idle"]
    if let delay { reply?(delay) } else { reply?(failure(error)) }
    quit?()
  }

  private func stop() {
    guard let worker, let input else { return }
    self.input = nil
    status["phase"] = "stopping"
    writes.async { try? input.close() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
      if self.worker === worker && worker.isRunning { worker.terminate() }
    }
  }

  func terminate(_ completion: @escaping () -> Void) -> Bool {
    guard worker != nil else { return true }
    quit = completion
    stop()
    return false
  }
}
