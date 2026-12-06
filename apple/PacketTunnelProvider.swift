import Foundation
import Security
import CryptoKit
import NetworkExtension
import Network

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label:"dev.skyonet.skyRelink.core")
    private let checks = DispatchQueue(label:"dev.skyonet.skyRelink.probe")
    private var health: [String: Any] = [:]
    private var generation = 0
    private var checking = false
    private var running = false
    private var monitor: NWPathMonitor?
    private var lastPath: String?
    private var pathVersion = 0
    private var needsRecovery = false
    private var retryDelay = 1
    private var reconnect: (() -> Int32)?
    private var timer: DispatchSourceTimer?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let supplied = options?["config"] as? String
        var profile = ["naive": options?["naive"] as? String ?? ""]
        profile["config"] = supplied
        #if os(iOS)
        if supplied == nil {
            guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
                  let id = proto.providerConfiguration?["id"] as? String,
                  let data = proto.providerConfiguration?["profile"] as? Data,
                  let reference = proto.passwordReference else {
                completionHandler(NSError(domain:"SkyRelink",code:1)); return
            }
            let query: [String:Any] = [kSecValuePersistentRef as String:reference, kSecReturnData as String:true]
            var result: CFTypeRef?
            do {
                guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                      let bytes = result as? Data else { throw NSError(domain:"SkyRelink",code:1) }
                let clear = try AES.GCM.open(AES.GCM.SealedBox(combined:data), using:SymmetricKey(data:bytes), authenticating:Data(id.utf8))
                guard let saved = try JSONSerialization.jsonObject(with:clear) as? [String:String] else { throw NSError(domain:"SkyRelink",code:1) }
                profile = saved
            } catch { completionHandler(error); return }
        }
        #endif
        guard let config = profile["config"] else {
            completionHandler(NSError(domain:"SkyRelink",code:1)); return
        }
        let naive = profile["naive"] ?? ""
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress:"198.18.0.2")
        let ipv4 = NEIPv4Settings(addresses:["198.18.0.1"],subnetMasks:["255.255.255.252"])
        ipv4.includedRoutes = [.default()]
        settings.ipv4Settings = ipv4
        let ipv6 = NEIPv6Settings(addresses:["fdfe:dcba:9876::1"],networkPrefixLengths:[126])
        ipv6.includedRoutes = [.default()]
        settings.ipv6Settings = ipv6
        let dns = NEDNSSettings(servers:["198.18.0.2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        settings.mtu = 1400
        setTunnelNetworkSettings(settings) { error in
            guard error == nil else { completionHandler(error); return }
            self.queue.async {
                let dir = FileManager.default.temporaryDirectory.path
                let host = self.protocolConfiguration.serverAddress ?? ""
                let code = supplied == nil ? RelinkStartSaved(config, naive, dir, host) : RelinkStart(config, naive, dir)
                guard code == 0 else { completionHandler(NSError(domain:"SkyRelink",code:Int(code))); return }
                self.reconnect = { RelinkRestart(config, naive, dir, host) }
                self.generation += 1
                self.running = true
                self.health = [:]
                let timer = DispatchSource.makeTimerSource(queue:self.queue)
                timer.schedule(deadline:.now(), repeating:60)
                timer.setEventHandler { [weak self] in self?.probe() }
                self.timer = timer
                timer.resume()
                let monitor = NWPathMonitor()
                self.monitor = monitor
                monitor.pathUpdateHandler = { [weak self] path in self?.changed(path) }
                monitor.start(queue:self.queue)
                completionHandler(nil)
            }
        }
    }

    private func changed(_ path: Network.NWPath) {
        guard running else { return }
        let network = path.status == .satisfied
            ? path.availableInterfaces.filter { path.usesInterfaceType($0.type) }.map { String($0.index) }.sorted().joined(separator:",")
            : "offline"
        let previous = lastPath
        lastPath = network
        guard previous != network, previous != nil || network == "offline" else { return }
        pathVersion += 1
        needsRecovery = true
        retryDelay = 1
        if network == "offline" {
            reasserting = true
            health = ["health":"offline","checkedAt":Int64(Date().timeIntervalSince1970*1000)]
        } else { probe() }
    }

    private func probe() {
        guard running && !checking && lastPath != "offline" else { return }
        checking = true
        let version = generation
        let path = pathVersion
        checks.async {
            let delay = RelinkDelay()
            self.queue.async {
                guard version == self.generation else { return }
                self.checking = false
                if path != self.pathVersion { self.probe(); return }
                self.health = ["health": delay >= 0 ? "ok" : "unreachable",
                               "checkedAt": Int64(Date().timeIntervalSince1970 * 1000)]
                if delay >= 0 {
                    self.health["delay"] = Int(delay)
                    self.reasserting = false
                    self.needsRecovery = false
                    self.retryDelay = 1
                } else if self.needsRecovery, let reconnect = self.reconnect {
                    self.reasserting = true
                    self.checking = true
                    self.checks.async {
                        let code = reconnect()
                        self.queue.async {
                            guard version == self.generation else { return }
                            self.checking = false
                            if code == 6 { self.health["health"] = "dns" }
                            let delay = self.retryDelay
                            self.retryDelay = min(30,delay*2)
                            self.queue.asyncAfter(deadline:.now() + .seconds(delay)) {
                                if version == self.generation && self.needsRecovery { self.probe() }
                            }
                        }
                    }
                }
            }
        }
    }
    override func handleAppMessage(_ data: Data, completionHandler: ((Data?) -> Void)?) {
        queue.async {
            if String(data:data, encoding:.utf8) == "probe" { self.probe() }
            var fields = self.health
            fields["rx"] = RelinkBytes(0)
            fields["tx"] = RelinkBytes(1)
            completionHandler?(try? JSONSerialization.data(withJSONObject:fields))
        }
    }
    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async {
            self.monitor?.cancel()
            self.monitor = nil
            self.reconnect = nil
            self.lastPath = nil
            self.needsRecovery = false
            self.timer?.cancel()
            self.timer = nil
            self.running = false
            self.checking = false
            self.generation += 1
            self.checks.async {
                RelinkStop()
                completionHandler()
            }
        }
    }
}
