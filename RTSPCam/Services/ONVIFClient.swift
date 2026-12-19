import Foundation
import CryptoKit
import Security

enum ONVIFError: LocalizedError {
    case invalidEndpoint
    case badResponse(Int)
    case soapFault(String)
    case noProfile
    case noStreamUri
    case ptzNotSupported

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "设备地址无效"
        case .badResponse(let code):
            return "设备返回 HTTP \(code)"
        case .soapFault(let reason):
            return "设备拒绝请求：\(reason)"
        case .noProfile:
            return "设备未返回可用的媒体配置（Profile）"
        case .noStreamUri:
            return "设备未返回 RTSP 地址"
        case .ptzNotSupported:
            return "设备未提供可用的云台服务"
        }
    }
}

/// 极简 ONVIF 客户端：
/// - 解析设备的 Media / PTZ 服务地址（GetServices → GetCapabilities → 常见路径兜底）
/// - 取流：GetProfiles → GetStreamUri
/// - 云台：ContinuousMove / Stop / GetPresets / GotoPreset
enum ONVIFClient {
    struct ServiceEndpoints {
        var media: [String] = []
        var ptz: [String] = []
    }

    // MARK: - 取流

    /// 给「发现设备」页使用：只要 IP 就能尝试解析 RTSP 地址。
    static func fetchStreamURI(device: DiscoveredDevice, username: String, password: String) async throws -> URL {
        try await fetchStreamURI(deviceEndpoint: device.onvifXAddrs.first,
                                 host: device.ip,
                                 username: username,
                                 password: password)
    }

    static func fetchStreamURI(deviceEndpoint: String?, host: String, username: String, password: String) async throws -> URL {
        let deviceURL = normalizedDeviceEndpoint(deviceEndpoint, host: host)
        let services = await resolveServices(deviceEndpoint: deviceURL, username: username, password: password)

        let mediaCandidates = uniqueURLs(services.media
            + derivedMediaCandidates(from: deviceURL, host: host)
            + [deviceURL])

        var lastError: Error = ONVIFError.noStreamUri
        for media in mediaCandidates {
            do {
                let token = try await firstProfileToken(mediaEndpoint: media, username: username, password: password)
                let uri = try await streamURI(mediaEndpoint: media, profileToken: token, username: username, password: password)
                if let url = URL(string: uri) {
                    return url
                }
                lastError = ONVIFError.noStreamUri
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - 服务地址解析

    static func normalizedDeviceEndpoint(_ endpoint: String?, host: String) -> String {
        let trimmed = (endpoint ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.lowercased().hasPrefix("http") {
            return trimmed
        }
        return "http://\(host)/onvif/device_service"
    }

    /// 先试 GetServices，再试 GetCapabilities(Category=All)；都失败时返回空，由调用方用常见路径兜底。
    static func resolveServices(deviceEndpoint: String, username: String, password: String) async -> ServiceEndpoints {
        var result = ServiceEndpoints()

        if let xml = try? await soapCall(endpoint: deviceEndpoint,
                                         body: "<tds:GetServices><tds:IncludeCapability>false</tds:IncludeCapability></tds:GetServices>",
                                         username: username,
                                         password: password) {
            let blocks = RegexUtil.allGroups(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?Service>([\\s\\S]*?)</(?:[A-Za-z0-9]+:)?Service>")
            for groups in blocks {
                guard let block = groups.first else { continue }
                guard let ns = RegexUtil.firstGroup(in: block, pattern: "<(?:[A-Za-z0-9]+:)?Namespace>\\s*([^<]+?)\\s*</"),
                      let xaddr = RegexUtil.firstGroup(in: block, pattern: "<(?:[A-Za-z0-9]+:)?XAddr>\\s*([^<]+?)\\s*</") else { continue }
                let lower = ns.lowercased()
                if lower.contains("/ptz/") || lower.hasSuffix("/ptz") {
                    result.ptz.append(xaddr)
                } else if lower.contains("/media/") {
                    result.media.append(xaddr)
                }
            }
        }

        if result.media.isEmpty || result.ptz.isEmpty {
            if let xml = try? await soapCall(endpoint: deviceEndpoint,
                                             body: "<tds:GetCapabilities><tt:Category>All</tt:Category></tds:GetCapabilities>",
                                             username: username,
                                             password: password) {
                if let media = RegexUtil.firstGroup(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?Media>\\s*<(?:[A-Za-z0-9]+:)?XAddr>\\s*([^<]+?)\\s*</") {
                    result.media.append(media)
                }
                if let ptz = RegexUtil.firstGroup(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?PTZ>\\s*<(?:[A-Za-z0-9]+:)?XAddr>\\s*([^<]+?)\\s*</") {
                    result.ptz.append(ptz)
                }
            }
        }
        return result
    }

    static func derivedMediaCandidates(from deviceEndpoint: String, host: String) -> [String] {
        var list: [String] = []
        for base in baseURLs(from: deviceEndpoint, host: host) {
            list.append(base + "/onvif/media_service")
            list.append(base + "/onvif/Media")
        }
        return list
    }

    static func derivedPTZCandidates(from deviceEndpoint: String, host: String) -> [String] {
        var list: [String] = []
        for base in baseURLs(from: deviceEndpoint, host: host) {
            list.append(base + "/onvif/PTZ")
            list.append(base + "/onvif/ptz_service")
        }
        return list
    }

    private static func baseURLs(from deviceEndpoint: String, host: String) -> [String] {
        var result: [String] = []
        if let components = URLComponents(string: deviceEndpoint), let endpointHost = components.host {
            let portPart = components.port.map { ":\($0)" } ?? ""
            result.append("\(components.scheme ?? "http")://\(endpointHost)\(portPart)")
        }
        let fallback = "http://\(host)"
        if !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }

    static func uniqueURLs(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in urls {
            let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { continue }
            if seen.insert(url.lowercased()).inserted {
                result.append(url)
            }
        }
        return result
    }

    // MARK: - 媒体配置

    static func firstProfileToken(mediaEndpoint: String, username: String, password: String) async throws -> String {
        let xml = try await soapCall(endpoint: mediaEndpoint,
                                     body: "<trt:GetProfiles/>",
                                     username: username,
                                     password: password)
        if let token = RegexUtil.firstGroup(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?Profiles\\b[^>]*\\btoken=\"([^\"]+)\"") {
            return token
        }
        if let fault = extractFault(from: xml) {
            throw ONVIFError.soapFault(fault)
        }
        throw ONVIFError.noProfile
    }

    static func streamURI(mediaEndpoint: String, profileToken: String, username: String, password: String) async throws -> String {
        let body = """
        <trt:GetStreamUri>
          <trt:StreamSetup>
            <tt:Stream>RTP-Unicast</tt:Stream>
            <tt:Transport>
              <tt:Protocol>RTSP</tt:Protocol>
            </tt:Transport>
          </trt:StreamSetup>
          <trt:ProfileToken>\(RegexUtil.xmlEscape(profileToken))</trt:ProfileToken>
        </trt:GetStreamUri>
        """
        let xml = try await soapCall(endpoint: mediaEndpoint, body: body, username: username, password: password)
        if let uri = RegexUtil.firstGroup(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?Uri>([^<]+)</") {
            return RegexUtil.xmlUnescape(uri.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let fault = extractFault(from: xml) {
            throw ONVIFError.soapFault(fault)
        }
        throw ONVIFError.noStreamUri
    }

    // MARK: - 云台 PTZ

    /// pan：正数向右（0…1）；tilt：正数向上（0…1）；zoom：正数放大（0…1）。
    static func continuousMove(ptzEndpoint: String,
                               profileToken: String,
                               pan: Double,
                               tilt: Double,
                               zoom: Double,
                               username: String,
                               password: String) async throws {
        let body = """
        <ptz:ContinuousMove xmlns:ptz="http://www.onvif.org/ver20/ptz/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema">
          <ptz:ProfileToken>\(RegexUtil.xmlEscape(profileToken))</ptz:ProfileToken>
          <ptz:Velocity>
            <tt:PanTilt x="\(format(pan))" y="\(format(tilt))"/>
            <tt:Zoom x="\(format(zoom))"/>
          </ptz:Velocity>
        </ptz:ContinuousMove>
        """
        let xml = try await soapCall(endpoint: ptzEndpoint, body: body, username: username, password: password)
        try checkFault(in: xml, fallback: "云台移动失败")
    }

    static func stopPTZ(ptzEndpoint: String, profileToken: String, username: String, password: String) async throws {
        let body = """
        <ptz:Stop xmlns:ptz="http://www.onvif.org/ver20/ptz/wsdl">
          <ptz:ProfileToken>\(RegexUtil.xmlEscape(profileToken))</ptz:ProfileToken>
          <ptz:PanTilt>true</ptz:PanTilt>
          <ptz:Zoom>true</ptz:Zoom>
        </ptz:Stop>
        """
        let xml = try await soapCall(endpoint: ptzEndpoint, body: body, username: username, password: password)
        try checkFault(in: xml, fallback: "云台停止失败")
    }

    static func getPresets(ptzEndpoint: String, profileToken: String, username: String, password: String) async throws -> [PTZPreset] {
        let body = """
        <ptz:GetPresets xmlns:ptz="http://www.onvif.org/ver20/ptz/wsdl">
          <ptz:ProfileToken>\(RegexUtil.xmlEscape(profileToken))</ptz:ProfileToken>
        </ptz:GetPresets>
        """
        let xml = try await soapCall(endpoint: ptzEndpoint, body: body, username: username, password: password)
        try checkFault(in: xml, fallback: "云台不可用")

        let blocks = RegexUtil.allGroups(in: xml, pattern: "<(?:[A-Za-z0-9]+:)?Preset\\b([^>]*)>([\\s\\S]*?)</(?:[A-Za-z0-9]+:)?Preset>")
        return blocks.compactMap { groups in
            guard groups.count >= 2 else { return nil }
            let attrs = groups[0]
            let inner = groups[1]
            guard let token = RegexUtil.firstGroup(in: attrs, pattern: "\\btoken=\"([^\"]+)\"") else { return nil }
            let name = RegexUtil.firstGroup(in: inner, pattern: "<(?:[A-Za-z0-9]+:)?Name>([^<]*)</") ?? token
            let cleaned = RegexUtil.xmlUnescape(name.trimmingCharacters(in: .whitespacesAndNewlines))
            return PTZPreset(token: token, name: cleaned.isEmpty ? token : cleaned)
        }
    }

    static func gotoPreset(ptzEndpoint: String, profileToken: String, presetToken: String, username: String, password: String) async throws {
        let body = """
        <ptz:GotoPreset xmlns:ptz="http://www.onvif.org/ver20/ptz/wsdl">
          <ptz:ProfileToken>\(RegexUtil.xmlEscape(profileToken))</ptz:ProfileToken>
          <ptz:PresetToken>\(RegexUtil.xmlEscape(presetToken))</ptz:PresetToken>
        </ptz:GotoPreset>
        """
        let xml = try await soapCall(endpoint: ptzEndpoint, body: body, username: username, password: password)
        try checkFault(in: xml, fallback: "调用预置位失败")
    }

    // MARK: - SOAP 基础设施

    private static func soapCall(endpoint: String, body: String, username: String, password: String) async throws -> String {
        guard let url = URL(string: endpoint) else { throw ONVIFError.invalidEndpoint }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("application/soap+xml; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let envelope = """
        <?xml version="1.0" encoding="UTF-8"?>
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:trt="http://www.onvif.org/ver10/media/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema" xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:ptz="http://www.onvif.org/ver20/ptz/wsdl">
          <s:Header>\(securityHeader(username: username, password: password))</s:Header>
          <s:Body>\(body)</s:Body>
        </s:Envelope>
        """
        request.httpBody = envelope.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let text = String(data: data, encoding: .utf8) ?? ""

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let fault = extractFault(from: text) {
                throw ONVIFError.soapFault(fault)
            }
            throw ONVIFError.badResponse(http.statusCode)
        }
        return text
    }

    /// WS-Security UsernameToken，密码使用 SHA1 摘要（ONVIF 标准做法）。
    private static func securityHeader(username: String, password: String) -> String {
        var nonceBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, nonceBytes.count, &nonceBytes)
        let nonceData = Data(nonceBytes)
        let created = ISO8601DateFormatter().string(from: Date())

        var digestInput = nonceData
        digestInput.append(created.data(using: .utf8) ?? Data())
        digestInput.append(password.data(using: .utf8) ?? Data())
        let digest = Data(Insecure.SHA1.hash(data: digestInput))

        return """
        <Security s:mustUnderstand="1" xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd">
          <UsernameToken>
            <Username>\(RegexUtil.xmlEscape(username))</Username>
            <Password Type="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest">\(digest.base64EncodedString())</Password>
            <Nonce EncodingType="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary">\(nonceData.base64EncodedString())</Nonce>
            <Created xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd">\(created)</Created>
          </UsernameToken>
        </Security>
        """
    }

    private static func checkFault(in xml: String, fallback: String) throws {
        guard xml.contains("Fault") else { return }
        if let reason = extractFault(from: xml) {
            throw ONVIFError.soapFault(reason)
        }
        throw ONVIFError.soapFault(fallback)
    }

    private static func extractFault(from text: String) -> String? {
        if text.contains("<") == false { return nil }
        guard text.contains("Fault") || text.contains("fault") else { return nil }
        if let reason = RegexUtil.firstGroup(in: text, pattern: "<(?:[A-Za-z0-9]+:)?Text[^>]*>([^<]+)</") {
            return reason.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let fault = RegexUtil.firstGroup(in: text, pattern: "<(?:[A-Za-z0-9]+:)?faultstring[^>]*>([^<]+)</") {
            return fault.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}
