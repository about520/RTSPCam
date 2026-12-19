import Foundation

/// 一路 RTSP 摄像头的配置。
struct Camera: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    /// 通道路径，可带查询参数，例如 `/cam/realmonitor?channel=1&subtype=0`
    var path: String
    var username: String
    var password: String
    var useTCP: Bool
    /// 网络缓存（毫秒），越大越流畅但延迟更高
    var caching: Int
    /// ONVIF 设备服务地址，例如 `http://192.168.1.64/onvif/device_service`；留空时自动按 IP 拼接
    var onvifEndpoint: String?

    init(id: UUID = UUID(),
         name: String = "",
         host: String = "",
         port: Int = 554,
         path: String = "/",
         username: String = "",
         password: String = "",
         useTCP: Bool = true,
         caching: Int = 500,
         onvifEndpoint: String? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.path = path
        self.username = username
        self.password = password
        self.useTCP = useTCP
        self.caching = caching
        self.onvifEndpoint = onvifEndpoint
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedHost.isEmpty ? "未命名摄像头" : trimmedHost
    }

    var normalizedPath: String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "/" }
        return trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
    }

    /// 组装成 VLC 可播放的完整 RTSP 地址。
    var urlString: String {
        var result = "rtsp://"
        if !username.isEmpty {
            result += Self.encodeUserInfo(username)
            if !password.isEmpty {
                result += ":" + Self.encodeUserInfo(password)
            }
            result += "@"
        }
        result += host.trimmingCharacters(in: .whitespacesAndNewlines)
        if port > 0 {
            result += ":\(port)"
        }
        result += Self.encodePath(normalizedPath)
        return result
    }

    var url: URL? { URL(string: urlString) }

    /// 界面展示用地址，密码会被遮住。
    var maskedURLString: String {
        guard !password.isEmpty else { return urlString }
        return urlString.replacingOccurrences(of: Self.encodeUserInfo(password), with: "••••••")
    }

    // MARK: - 地址解析

    /// 解析用户粘贴的 `rtsp://user:pass@host:port/path?query` 地址。
    static func parse(_ raw: String) -> Camera? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("rtsp://") else { return nil }
        var rest = String(trimmed.dropFirst("rtsp://".count))

        var username = ""
        var password = ""
        if let atIndex = rest.lastIndex(of: "@") {
            let userInfo = String(rest[..<atIndex])
            rest = String(rest[rest.index(after: atIndex)...])
            if let colon = userInfo.firstIndex(of: ":") {
                username = String(userInfo[..<colon])
                password = String(userInfo[userInfo.index(after: colon)...])
            } else {
                username = userInfo
            }
            username = username.removingPercentEncoding ?? username
            password = password.removingPercentEncoding ?? password
        }

        let hostPart: String
        let pathPart: String
        if let slash = rest.firstIndex(of: "/") {
            hostPart = String(rest[..<slash])
            pathPart = String(rest[slash...])
        } else {
            hostPart = rest
            pathPart = "/"
        }

        var host = hostPart
        var port = 554
        if let colon = hostPart.lastIndex(of: ":") {
            let portText = String(hostPart[hostPart.index(after: colon)...])
            if let value = Int(portText), (1...65535).contains(value) {
                port = value
                host = String(hostPart[..<colon])
            }
        }

        host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return nil }

        return Camera(name: host, host: host, port: port, path: pathPart, username: username, password: password)
    }

    // MARK: - 编码

    private static func encodeUserInfo(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func encodePath(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "/-._~?&=%@:+,;!")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// 常见品牌摄像头的 RTSP 通道模板。
enum CameraPreset: String, CaseIterable, Identifiable {
    case custom
    case hikvisionMain
    case hikvisionSub
    case hikvisionLegacy
    case dahuaMain
    case dahuaSub
    case onvifGeneric

    var id: String { rawValue }

    var title: String {
        switch self {
        case .custom: return "自定义"
        case .hikvisionMain: return "海康威视 · 主码流"
        case .hikvisionSub: return "海康威视 · 子码流"
        case .hikvisionLegacy: return "海康威视 · 旧固件"
        case .dahuaMain: return "大华 · 主码流"
        case .dahuaSub: return "大华 · 子码流"
        case .onvifGeneric: return "通用 ONVIF"
        }
    }

    var path: String? {
        switch self {
        case .custom: return nil
        case .hikvisionMain: return "/Streaming/Channels/101"
        case .hikvisionSub: return "/Streaming/Channels/102"
        case .hikvisionLegacy: return "/h264/ch1/main/av_stream"
        case .dahuaMain: return "/cam/realmonitor?channel=1&subtype=0"
        case .dahuaSub: return "/cam/realmonitor?channel=1&subtype=1"
        case .onvifGeneric: return "/onvif1"
        }
    }
}
