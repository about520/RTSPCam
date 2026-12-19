import SwiftUI

/// 添加 / 编辑摄像头表单。
struct CameraFormView: View {
    enum Mode {
        case add
        case edit(Camera)
    }

    let mode: Mode
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss

    @State private var camera: Camera
    @State private var preset: CameraPreset = .custom
    @State private var pastedURL: String = ""
    @State private var alertMessage: String?

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .add:
            _camera = State(initialValue: Camera())
        case .edit(let camera):
            _camera = State(initialValue: camera)
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { newValue in if !newValue { alertMessage = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                quickFillSection
                basicSection
                presetSection
                connectionSection
                authSection
                ptzSection
                performanceSection
                previewSection
            }
            .navigationTitle(isEditing ? "编辑摄像头" : "添加摄像头")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(camera.host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .alert("提示", isPresented: alertBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    // MARK: - 各分区

    private var quickFillSection: some View {
        Section {
            TextField("粘贴 rtsp://… 地址", text: $pastedURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("解析并填入") { applyPastedURL() }
                .disabled(pastedURL.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("快速填充")
        } footer: {
            Text("支持粘贴形如 rtsp://用户名:密码@192.168.1.64:554/Streaming/Channels/101 的完整地址")
        }
    }

    private var basicSection: some View {
        Section("基本信息") {
            TextField("备注名称", text: $camera.name)
        }
    }

    private var presetSection: some View {
        Section("通道模板") {
            Picker("模板", selection: $preset) {
                ForEach(CameraPreset.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .onChange(of: preset) { newValue in
                if let path = newValue.path {
                    camera.path = path
                }
            }
        }
    }

    private var connectionSection: some View {
        Section("连接参数") {
            TextField("IP 或域名", text: $camera.host)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Text("端口")
                TextField("554", value: $camera.port, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            TextField("路径，例如 /Streaming/Channels/101", text: $camera.path)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("强制 TCP 传输", isOn: $camera.useTCP)
        }
    }

    private var authSection: some View {
        Section {
            TextField("用户名（可留空）", text: $camera.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码（可留空）", text: $camera.password)
        } header: {
            Text("认证")
        } footer: {
            Text("账号密码会随 RTSP 地址发送给摄像头，并明文保存在本机 App 沙盒中。")
        }
    }

    private var ptzSection: some View {
        Section {
            TextField("例如 http://192.168.1.64/onvif/device_service", text: onvifEndpointBinding)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("云台（ONVIF）")
        } footer: {
            Text("留空时默认使用 http://IP/onvif/device_service。云台控制使用上面的用户名和密码，需要摄像头已开启 ONVIF。")
        }
    }

    private var onvifEndpointBinding: Binding<String> {
        Binding(
            get: { camera.onvifEndpoint ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                camera.onvifEndpoint = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private var performanceSection: some View {
        Section("流畅度") {
            Stepper(value: $camera.caching, in: 100...3000, step: 100) {
                Text("网络缓存 \(camera.caching) ms")
            }
        }
    }

    private var previewSection: some View {
        Section("最终地址") {
            Text(camera.maskedURLString)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    // MARK: - 操作

    private func applyPastedURL() {
        guard let parsed = Camera.parse(pastedURL) else {
            alertMessage = "无法识别该地址，请确认以 rtsp:// 开头且格式正确"
            return
        }
        let oldName = camera.name
        let oldID = camera.id
        var merged = parsed
        merged.id = oldID
        if !oldName.trimmingCharacters(in: .whitespaces).isEmpty {
            merged.name = oldName
        }
        merged.useTCP = camera.useTCP
        merged.caching = camera.caching
        camera = merged
        preset = .custom
        pastedURL = ""
    }

    private func save() {
        var value = camera
        value.host = value.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.host.isEmpty else {
            alertMessage = "请填写摄像头 IP 或域名"
            return
        }
        value.path = value.normalizedPath
        if value.port <= 0 || value.port > 65535 {
            value.port = 554
        }
        if value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            value.name = value.host
        }
        switch mode {
        case .add:
            store.add(value)
        case .edit:
            store.update(value)
        }
        dismiss()
    }
}
