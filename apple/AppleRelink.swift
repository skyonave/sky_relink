#if os(macOS)
import FlutterMacOS
#else
import Flutter
import NetworkExtension
#endif
import CryptoKit
import Security

final class AppleRelink {
    private let vpn: FlutterMethodChannel
    private let storage: FlutterMethodChannel
    #if os(iOS)
    private var manager: NETunnelProviderManager?
    private var providerID: String { Bundle.main.bundleIdentifier! + ".PacketTunnel" }
    #endif

    init(_ messenger: FlutterBinaryMessenger) {
        vpn = FlutterMethodChannel(name: "dev.skyonet.sky_relink/vpn", binaryMessenger: messenger)
        storage = FlutterMethodChannel(name: "dev.skyonet.sky_relink/profile_storage", binaryMessenger: messenger)
        #if os(macOS)
        vpn.setMethodCallHandler { call, reply in MacTunnel.shared.handle(call, result: reply) }
        #else
        vpn.setMethodCallHandler { [self] call, reply in handle(call, reply) }
        #endif
        storage.setMethodCallHandler { call, reply in
            do {
                switch call.method {
                case "directory":
                    var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    #if os(macOS)
                    let files = FileManager.default
                    let legacy = files.homeDirectoryForCurrentUser.appendingPathComponent(
                        "Library/Containers/dev.skyonet.skyRelink/Data/Library/Application Support")
                    if files.fileExists(atPath: legacy.appendingPathComponent("profiles.bin").path) ||
                       files.fileExists(atPath: legacy.appendingPathComponent("installation.bin").path) {
                        dir = legacy
                    } else {
                        dir.appendPathComponent("Sky Relink", isDirectory: true)
                        try files.createDirectory(at: dir, withIntermediateDirectories: true)
                    }
                    #endif
                    var flags = URLResourceValues()
                    flags.isExcludedFromBackup = true
                    try dir.setResourceValues(flags)
                    reply(dir.path)
                case "protect", "unprotect":
                    guard let bytes = call.arguments as? FlutterStandardTypedData else { throw StoreError.invalid }
                    let key = try profileKey()
                    let data: Data
                    if call.method == "protect" {
                        guard let combined = try AES.GCM.seal(bytes.data, using: key).combined else { throw StoreError.invalid }
                        data = combined
                    } else { data = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes.data), using: key) }
                    reply(FlutterStandardTypedData(bytes: data))
                default: reply(FlutterMethodNotImplemented)
                }
            } catch { reply(FlutterError(code: "storage_failure", message: nil, details: nil)) }
        }
    }

    #if os(iOS)
    private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
        if call.method == "prepare" { reply(true); return }
        if let manager { dispatch(call, manager, reply); return }
        NETunnelProviderManager.loadAllFromPreferences { [self] managers, error in
            DispatchQueue.main.async {
                guard error == nil else { reply(FlutterError(code:"vpn_preferences", message:nil, details:nil)); return }
                let existing = managers?.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.providerID }
                self.manager = existing
                self.dispatch(call, existing, reply)
            }
        }
    }

    private func dispatch(_ call: FlutterMethodCall, _ stored: NETunnelProviderManager?, _ reply: @escaping FlutterResult) {
        let args = call.arguments as? [String: String] ?? [:]
        let session = stored?.connection as? NETunnelProviderSession
        switch call.method {
        case "start":
            guard let id = args["id"], let config = args["config"], let host = args["host"] else {
                reply(FlutterError(code:"profile",message:nil,details:nil)); return
            }
            let manager = stored ?? NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = providerID
            proto.serverAddress = host
            proto.providerConfiguration = ["id": id]
            do {
                let (key, reference) = try shortcutKey()
                let payload = try JSONSerialization.data(withJSONObject: ["config":config, "naive":args["naive"] ?? ""])
                let sealed = try AES.GCM.seal(payload, using:key, authenticating:Data(id.utf8))
                guard let data = sealed.combined else { throw StoreError.invalid }
                proto.passwordReference = reference
                proto.providerConfiguration = ["id":id, "profile":data]
            } catch {
                reply(FlutterError(code:"storage_failure",message:nil,details:nil)); return
            }
            manager.protocolConfiguration = proto
            manager.localizedDescription = "Sky Relink"
            manager.isEnabled = true
            manager.saveToPreferences { error in
                guard error == nil else { reply(FlutterError(code:"vpn_permission", message:nil,details:nil)); return }
                manager.loadFromPreferences { error in
                    DispatchQueue.main.async {
                        guard error == nil, let conn = manager.connection as? NETunnelProviderSession else {
                            reply(FlutterError(code:"vpn_preferences",message:nil,details:nil)); return
                        }
                        do {
                            self.manager = manager
                            try conn.startTunnel(options:["config":config as NSString, "naive":(args["naive"] ?? "") as NSString])
                            reply(nil)
                        } catch { reply(FlutterError(code:"vpn_start",message:nil,details:nil)) }
                    }
                }
            }
        case "forget":
            let ids = (call.arguments as? [String:[String]])?["ids"] ?? []
            guard let stored, let proto = stored.protocolConfiguration as? NETunnelProviderProtocol,
                  let id = proto.providerConfiguration?["id"] as? String, ids.contains(id) else { reply(nil); return }
            // An active extension already owns its in-memory configuration.
            // Remove the saved credentials without interrupting its current session.
            proto.passwordReference = nil
            proto.providerConfiguration = ["id":id]
            stored.protocolConfiguration = proto
            stored.saveToPreferences { error in
                DispatchQueue.main.async {
                    self.manager = nil
                    if error != nil { reply(FlutterError(code:"vpn_preferences",message:nil,details:nil)) }
                    else { reply(nil) }
                }
            }
        case "stop": session?.stopTunnel(); reply(nil)
        case "status":
            let phase: String
            switch session?.status {
            case .connected: phase = "connected"
            case .connecting: phase = "starting"
            case .reasserting: phase = "recovering"
            case .disconnecting: phase = "stopping"
            default: phase = "idle"
            }
            var status: [String:Any] = ["phase":phase]
            status["id"] = (stored?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["id"]
            guard (phase == "connected" || phase == "recovering"), let session else { reply(status); return }
            message("status", session:session) { data in
                if let data, let fields = try? JSONSerialization.jsonObject(with:data) as? [String:Any] {
                    status.merge(fields) { _, new in new }
                }
                reply(status)
            }
        case "probe":
            guard let session, session.status == .connected else { reply(FlutterError(code:"offline",message:nil,details:nil)); return }
            message("probe", session:session) { _ in reply(nil) }
        default: reply(FlutterMethodNotImplemented)
        }
    }

    private func message(_ text: String, session: NETunnelProviderSession, completion: @escaping (Data?) -> Void) {
        var finished = false
        func finish(_ data: Data?) {
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                completion(data)
            }
        }
        do { try session.sendProviderMessage(Data(text.utf8)) { finish($0) } }
        catch { finish(nil) }
        DispatchQueue.main.asyncAfter(deadline:.now() + 2) { finish(nil) }
    }
    #endif
}

#if os(iOS)
private func shortcutKey() throws -> (SymmetricKey, Data) {
    guard let group = Bundle.main.object(forInfoDictionaryKey:"RelinkVPNKeychainGroup") as? String else { throw StoreError.invalid }
    let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword, kSecAttrAccessGroup as String:group,
        kSecAttrService as String:"Sky Relink VPN", kSecAttrAccount as String:"system-start"
    ]
    var lookup = query
    lookup[kSecReturnData as String] = true
    lookup[kSecReturnPersistentRef as String] = true
    var result: CFTypeRef?
    var status = SecItemCopyMatching(lookup as CFDictionary, &result)
    if status == errSecItemNotFound {
        var entry = query
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        entry[kSecValueData as String] = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        status = SecItemAdd(entry as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw StoreError.invalid }
        status = SecItemCopyMatching(lookup as CFDictionary, &result)
    }
    guard status == errSecSuccess, let fields = result as? [String:Any],
          let bytes = fields[kSecValueData as String] as? Data,
          let reference = fields[kSecValuePersistentRef as String] as? Data else { throw StoreError.invalid }
    return (SymmetricKey(data:bytes), reference)
}
#endif

private enum StoreError: Error { case invalid }

private func profileKey() throws -> SymmetricKey {
  let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "dev.skyonet.sky_relink", kSecAttrAccount as String: "profiles"]
  var lookup = query
  lookup[kSecReturnData as String] = true
  var item: CFTypeRef?
  let status = SecItemCopyMatching(lookup as CFDictionary, &item)
  if status == errSecSuccess, let data = item as? Data { return SymmetricKey(data: data) }
  guard status == errSecItemNotFound else { throw StoreError.invalid }
  let key = SymmetricKey(size: .bits256)
  var entry = query
  #if os(iOS)
  entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
  #endif
  entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
  guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw StoreError.invalid }
  return key
}
