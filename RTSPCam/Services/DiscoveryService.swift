import Foundation
import Network
import Darwin

/// WS-Discovery 探测到的一台 ONVIF 设备。
struct ONVIFProbe {
    let ip: String
    let xaddrs: [String]
    let name: String
}

/// 局域网发现到的设备（可能只有 RTSP 端口，也可能同时支持 ONVIF）。
struct DiscoveredDevice: Identifiable, Hashable {
    var ip: String
    var rtspPorts: [Int] = []
    var onvifXAddrs: [String] = []
    var name: String = ""

    var id: String { ip }
    var isONVIF: Bool { !onvifXAddrs.isEmpty }
    var displayName: String { name.isEmpty ? ip : name }
    var primaryRTSPPort: Int? { rtspPorts.first }

    var sortKey: String {
        ip.split(separator: ".").map { String(format: "%03d", Int($0) ?? 0) }.joined(separator: ".")
    }

    /// ONVIF 设备服务地址；没有发现 XAddrs 时退回默认的 `/onvif/device_service`。
    var onvifEndpoints: [String] {
        let http = onvifXAddrs.filter { $0.lowercased().hasPrefix("http") }
        if !http.isEmpty { return http }
        return ["http://\(ip)/onvif/device_service"]
    }
}

/// 局域网摄像头自动发现：
/// 1. ONVIF WS-Discovery 组播探测（需要组播权限，失败时静默跳过）；
/// 2. 对手机所在 /24 网段的常见 RTSP 端口做并发 TCP 探测（不依赖组播，兜底）。
final class DiscoveryService: ObservableObject {
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var summary: String = "准备扫描…"
    @Published private(set) var scannedCount: Int = 0
    @Published private(set) var totalCount: Int = 0

    private var scanToken = UUID()
    private let tokenLock = NSLock()
    private var didStart = false

    private let scanQueue = DispatchQueue(label: "rtspcam.discovery", qos: .userInitiated)
    private static let rtspPorts = [554, 8554, 10554]

    // MARK: - 对外控制

    func scanIfNeeded() {
        guard !didStart else { return }
        didStart = true
        scan()
    }

    func cancel() {
        setToken(UUID())
        DispatchQueue.main.async { [weak self] in
            self?.isScanning = false
            self?.summary = "扫描已停止"
        }
    }

    func scan() {
        let token = UUID()
        setToken(token)
        didStart = true

        devices = []
        isScanning = true
        progress = 0
        scannedCount = 0
        summary = "正在探测 ONVIF 设备并扫描网段…"

        let hosts = Self.localSubnetHosts()
        totalCount = hosts.count * Self.rtspPorts.count

        scanQueue.async { [weak self] in
            guard let self else { return }
            let group = DispatchGroup()

            // 1) ONVIF WS-Discovery
            group.enter()
            Self.probeONVIF(timeout: 3.5) { probes in
                DispatchQueue.main.async {
                    if self.isCurrent(token) {
                        for probe in probes {
                            self.merge(probe: probe)
                        }
                    }
                    group.leave()
                }
            }

            // 2) RTSP 端口扫描
            let opQueue = OperationQueue()
            opQueue.name = "rtspcam.portscan"
            opQueue.maxConcurrentOperationCount = 48
            opQueue.qualityOfService = .userInitiated

            for host in hosts {
                for port in Self.rtspPorts {
                    opQueue.addOperation { [weak self] in
                        guard let self, self.isCurrent(token) else { return }
                        let open = Self.probePort(host: host, port: port)
                        DispatchQueue.main.async {
                            guard self.isCurrent(token) else { return }
                            self.scannedCount += 1
                            if open {
                                self.addOpenPort(host: host, port: port)
                            }
                            if self.totalCount > 0 {
                                self.progress = min(1.0, Double(self.scannedCount) / Double(self.totalCount))
                            }
                        }
                    }
                }
            }

            opQueue.waitUntilAllOperationsAreFinished()
            group.wait()

            DispatchQueue.main.async {
                guard self.isCurrent(token) else { return }
                self.isScanning = false
                self.progress = 1
                if self.devices.isEmpty {
                    self.summary = "未发现设备。请确认手机与摄像头在同一 Wi‑Fi，或手动添加。"
                } else {
                    self.summary = "扫描完成，共发现 \(self.devices.count) 台设备"
                }
            }
        }
    }

    // MARK: - 结果合并（主线程）

    private func addOpenPort(host: String, port: Int) {
        if let index = devices.firstIndex(where: { $0.ip == host }) {
            if !devices[index].rtspPorts.contains(port) {
                devices[index].rtspPorts.append(port)
                devices[index].rtspPorts.sort()
            }
        } else {
            devices.append(DiscoveredDevice(ip: host, rtspPorts: [port]))
        }
        sortDevices()
    }

    private func merge(probe: ONVIFProbe) {
        if let index = devices.firstIndex(where: { $0.ip == probe.ip }) {
            devices[index].onvifXAddrs = probe.xaddrs
            if !probe.name.isEmpty {
                devices[index].name = probe.name
            }
        } else {
            devices.append(DiscoveredDevice(ip: probe.ip, onvifXAddrs: probe.xaddrs, name: probe.name))
        }
        sortDevices()
    }

    private func sortDevices() {
        devices.sort { $0.sortKey < $1.sortKey }
    }

    // MARK: - Token

    private func setToken(_ token: UUID) {
        tokenLock.lock()
        scanToken = token
        tokenLock.unlock()
    }

    private func currentToken() -> UUID {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        return scanToken
    }

    private func isCurrent(_ token: UUID) -> Bool {
        currentToken() == token
    }

    // MARK: - 本机网段

    private static func localSubnetHosts() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var preferred: [String] = []
        var others: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            pointer = current.pointee.ifa_next
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard !name.hasPrefix("utun"), !name.hasPrefix("awdl"), !name.hasPrefix("llw"), !name.hasPrefix("bridge") else { continue }
            let ip = ipv4String(from: addr)
            guard ip.split(separator: ".").count == 4 else { continue }
            if name == "en0" {
                preferred.append(ip)
            } else {
                others.append(ip)
            }
        }

        var result: [String] = []
        var seenPrefixes = Set<String>()
        for ip in preferred + others {
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4 else { continue }
            let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
            guard !seenPrefixes.contains(prefix) else { continue }
            seenPrefixes.insert(prefix)
            for last in 1...254 where last != parts[3] {
                result.append("\(prefix).\(last)")
            }
            if seenPrefixes.count >= 2 { break }
        }
        return result
    }

    private static func ipv4String(from address: UnsafePointer<sockaddr>) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(address,
                                 socklen_t(address.pointee.sa_len),
                                 &host,
                                 socklen_t(host.count),
                                 nil,
                                 0,
                                 NI_NUMERICHOST)
        guard result == 0 else { return "" }
        return String(cString: host)
    }

    // MARK: - TCP 端口探测

    private static func probePort(host: String, port: Int, timeout: TimeInterval = 0.9) -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let semaphore = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "rtspcam.probe.\(host).\(port)") 
        var isOpen = false

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                isOpen = true
                semaphore.signal()
            case .failed, .waiting, .cancelled:
                semaphore.signal()
            default:
                break
            }
        }
        connection.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + timeout)
        connection.cancel()
        return isOpen
    }

    // MARK: - ONVIF WS-Discovery

    private static func probeONVIF(timeout: TimeInterval, completion: @escaping ([ONVIFProbe]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let probes = runWSDiscovery(timeout: timeout)
            completion(probes)
        }
    }

    private static func runWSDiscovery(timeout: TimeInterval) -> [ONVIFProbe] {
        var results: [ONVIFProbe] = []
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return [] }
        defer { close(sock) }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        local.sin_addr.s_addr = INADDR_ANY
        let bindResult = withUnsafePointer(to: &local) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return [] }

        var ttl: Int32 = 2
        setsockopt(sock, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))

        let messageID = "uuid:" + UUID().uuidString.lowercased()
        let probe = """
        <?xml version="1.0" encoding="UTF-8"?>
        <e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl">
          <e:Header>
            <w:MessageID>\(messageID)</w:MessageID>
            <w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>
            <w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action>
          </e:Header>
          <e:Body>
            <d:Probe>
              <d:Types>dn:NetworkVideoTransmitter</d:Types>
            </d:Probe>
          </e:Body>
        </e:Envelope>
        """
        let payload = Array(probe.utf8)

        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = in_port_t(3702).bigEndian
        dest.sin_addr.s_addr = inet_addr("239.255.255.250")
        let addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        func sendProbe() -> Int {
            withUnsafePointer(to: &dest) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(sock, payload, payload.count, 0, sa, addrLen)
                }
            }
        }

        // 没有组播 entitlement 或不在 Wi-Fi 下时 sendto 会失败，此时直接放弃，由端口扫描兜底。
        guard sendProbe() > 0 else { return [] }
        _ = sendProbe()

        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 16384)

        while Date() < deadline {
            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            if remainingMs <= 0 { break }
            var pfd = pollfd(fd: sock, events: Int16(POLLIN), revents: 0)
            let rc = poll(&pfd, 1, remainingMs)
            if rc <= 0 { break }

            var source = sockaddr_in()
            var sourceLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &source) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(sock, &buffer, buffer.count, 0, sa, &sourceLen)
                }
            }
            guard received > 0, let text = String(bytes: buffer[0..<received], encoding: .utf8) else { continue }

            let sourceIP = String(cString: inet_ntoa(source.sin_addr))
            if let parsed = parseProbeMatch(text, sourceIP: sourceIP) {
                results.append(parsed)
            }
        }
        return results
    }

    private static func parseProbeMatch(_ text: String, sourceIP: String) -> ONVIFProbe? {
        guard text.contains("XAddrs") else { return nil }

        let xaddrsText = RegexUtil.firstGroup(in: text, pattern: "<(?:[A-Za-z0-9]+:)?XAddrs[^>]*>([^<]*)</") ?? ""
        let xaddrs = xaddrsText
            .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" })
            .map { RegexUtil.xmlUnescape(String($0)) }
            .filter { $0.lowercased().hasPrefix("http") }

        let scopesText = RegexUtil.firstGroup(in: text, pattern: "<(?:[A-Za-z0-9]+:)?Scopes[^>]*>([^<]*)</") ?? ""
        let scopes = scopesText.split(separator: " ").map(String.init)

        var name = ""
        for keyword in ["onvif://www.onvif.org/name/", "onvif://www.onvif.org/hardware/"] {
            if let scope = scopes.first(where: { $0.contains(keyword) }),
               let range = scope.range(of: keyword) {
                let raw = String(scope[range.upperBound...])
                name = raw.removingPercentEncoding ?? raw
                name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { break }
            }
        }

        return ONVIFProbe(ip: sourceIP, xaddrs: xaddrs, name: name)
    }
}
