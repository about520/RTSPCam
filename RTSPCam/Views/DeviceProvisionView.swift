import SwiftUI

/// 把一台发现到的设备配置成摄像头：填写账号 → 可选 ONVIF 自动取流地址 → 保存。
struct DeviceProvisionView: View {
    let device: DiscoveredDevice
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var preset: CameraPreset = .hikvisionMain
    @State private var useTCP = true
    @State private var isQuerying = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var resolvedPath: String?
    @State private var resolvedPort: Int?

    var body: some View {
        Form {
            deviceSection
            accountSection
            if device.isONVIF {
                onvifSection
            }
            templateSection
            if let message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(messageIsError ? Color.red : Color.green)
                }
            }
            addSection
        }
        .navigationTitle("添加设备")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 分区

    private var deviceSection: some View {
        Section("设备") {
            LabeledContent("IP 地址", value: device.ip)
            LabeledContent("名称", value: device.displayName)
            if !device.rtspPorts.isEmpty {
                LabeledContent("RTSP 端口", value: device.rtspPorts.map(String.init).joined(separator: " / "))
            }
            LabeledContent("ONVIF", value: device.isONVIF ? "支持" : "未探测到")
        }
    }

    private var accountSection: some View {
        Section {
            TextField("用户名，例如 admin", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码", text: $password)
        } header: {
            Text("摄像头账号")
        } footer: {
            Text("大多数摄像头首次使用前需要在网页后台开启 ONVIF 并创建账号。")
        }
    }

    private var onvifSection: some View {
        Section {
            Button {
                fetchViaONVIF()
            } label: {
                HStack(spacing: 8) {
                    if isQuerying {
                        ProgressView()
                    }
                    Text(isQuerying ? "正在向设备查询…" : "ONVIF 自动获取 RTSP 地址")
                }
            }
            .disabled(isQuerying || username.isEmpty)
        } footer: {
            Text("用上面的账号通过 ONVIF 读取主码流地址，成功后自动填入路径与端口，无需手动选择通道模板。")
        }
    }

    private var templateSection: some View {
        Section("通道模板") {
            Picker("模板", selection: $preset) {
                ForEach(CameraPreset.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Toggle("强制 TCP 传输", isOn: $useTCP)
        }
    }

    private var addSection: some View {
        Section {
            Button("添加摄像头") { addCamera() }
                .disabled(resolvedPath == nil && preset == .custom)
        } footer: {
            Text(resolvedPath == nil
                 ? "未通过 ONVIF 获取地址时，将按所选通道模板拼接 RTSP 路径。"
                 : "将使用 ONVIF 返回的地址路径添加。")
        }
    }

    // MARK: - 逻辑

    private func fetchViaONVIF() {
        isQuerying = true
        message = nil
        let user = username
        let pass = password
        let target = device
        Task {
            do {
                let url = try await ONVIFClient.fetchStreamURI(device: target, username: user, password: pass)
                let parsed = Self.pathAndQuery(from: url)
                await MainActor.run {
                    isQuerying = false
                    resolvedPath = parsed.path
                    resolvedPort = parsed.port
                    messageIsError = false
                    message = "已获取 RTSP 地址，路径：\(parsed.path)"
                }
            } catch {
                await MainActor.run {
                    isQuerying = false
                    messageIsError = true
                    message = "ONVIF 获取失败：\(error.localizedDescription)。可改用下面的通道模板手动添加。"
                }
            }
        }
    }

    private func addCamera() {
        let path = resolvedPath ?? preset.path ?? "/"
        let port = resolvedPort ?? device.primaryRTSPPort ?? 554
        let camera = Camera(name: device.displayName,
                            host: device.ip,
                            port: port,
                            path: path,
                            username: username,
                            password: password,
                            useTCP: useTCP,
                            caching: 500,
                            onvifEndpoint: device.onvifXAddrs.first)
        store.add(camera)
        dismiss()
    }

    private static func pathAndQuery(from url: URL) -> (path: String, port: Int?) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return ("/", nil)
        }
        var path = components.path
        if path.isEmpty { path = "/" }
        if let query = components.query, !query.isEmpty {
            path += "?" + query
        }
        return (path, components.port)
    }
}
