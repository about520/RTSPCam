import Foundation
import Combine

/// 一个云台预置位。
struct PTZPreset: Identifiable, Hashable {
    let token: String
    let name: String
    var id: String { token }
}

/// 一路摄像头的 ONVIF 云台控制器：
/// 解析 Media / PTZ 服务地址 → 取 Profile → 提供连续移动、停止、变焦、预置位操作。
/// 所有云台命令串行执行，保证「按下移动、松手停止」的顺序不会因网络乱序而反过来。
final class PTZController: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case ready
        case failed(String)
    }

    let camera: Camera

    @Published private(set) var state: State = .idle
    @Published private(set) var presets: [PTZPreset] = []
    @Published private(set) var lastError: String?
    @Published var speed: Double = 0.6

    private var ptzEndpoint: String?
    private var profileToken: String?
    private var didPrepare = false
    private var commandChain: Task<Void, Never>?

    init(camera: Camera) {
        self.camera = camera
    }

    // MARK: - 连接设备

    func prepareIfNeeded() {
        guard !didPrepare else { return }
        didPrepare = true
        prepare()
    }

    func retry() {
        didPrepare = true
        prepare()
    }

    private func prepare() {
        guard state != .connecting else { return }
        state = .connecting
        lastError = nil
        presets = []

        let camera = self.camera
        let username = camera.username
        let password = camera.password

        guard !camera.host.isEmpty else {
            state = .failed("缺少摄像头地址")
            return
        }
        guard !username.isEmpty else {
            state = .failed("请先在「编辑」里填写 ONVIF 账号密码")
            return
        }

        Task { [weak self] in
            guard let self else { return }
            let deviceEndpoint = ONVIFClient.normalizedDeviceEndpoint(camera.onvifEndpoint, host: camera.host)
            let services = await ONVIFClient.resolveServices(deviceEndpoint: deviceEndpoint, username: username, password: password)

            let mediaCandidates = ONVIFClient.uniqueURLs(services.media
                + ONVIFClient.derivedMediaCandidates(from: deviceEndpoint, host: camera.host)
                + [deviceEndpoint])

            var token: String?
            var mediaError: Error = ONVIFError.noProfile
            for media in mediaCandidates {
                do {
                    token = try await ONVIFClient.firstProfileToken(mediaEndpoint: media, username: username, password: password)
                    if token != nil { break }
                } catch {
                    mediaError = error
                }
            }
            guard let profileToken = token else {
                await MainActor.run {
                    self.state = .failed("读取媒体配置失败：\(mediaError.localizedDescription)")
                }
                return
            }

            let ptzCandidates = ONVIFClient.uniqueURLs(services.ptz
                + ONVIFClient.derivedPTZCandidates(from: deviceEndpoint, host: camera.host))

            var workingEndpoint: String?
            var loadedPresets: [PTZPreset] = []
            var ptzError: Error = ONVIFError.ptzNotSupported
            for endpoint in ptzCandidates {
                do {
                    let list = try await ONVIFClient.getPresets(ptzEndpoint: endpoint, profileToken: profileToken, username: username, password: password)
                    workingEndpoint = endpoint
                    loadedPresets = list
                    break
                } catch {
                    ptzError = error
                }
            }
            guard let endpoint = workingEndpoint else {
                await MainActor.run {
                    self.state = .failed("云台不可用：\(ptzError.localizedDescription)")
                }
                return
            }

            await MainActor.run {
                self.profileToken = profileToken
                self.ptzEndpoint = endpoint
                self.presets = loadedPresets
                self.lastError = nil
                self.state = .ready
            }
        }
    }

    // MARK: - 云台命令

    /// pan：-1…1（正数向右）；tilt：-1…1（正数向上）；zoom：-1…1（正数放大）。
    /// 调用后摄像头会持续移动，直到 `stopMove()`。
    func startMove(pan: Double, tilt: Double, zoom: Double = 0) {
        guard state == .ready, let endpoint = ptzEndpoint, let token = profileToken else { return }
        let speed = max(0.1, min(1.0, self.speed))
        let panValue = pan * speed
        let tiltValue = tilt * speed
        let zoomValue = zoom * speed
        let username = camera.username
        let password = camera.password

        enqueue { [weak self] in
            do {
                try await ONVIFClient.continuousMove(ptzEndpoint: endpoint,
                                                     profileToken: token,
                                                     pan: panValue,
                                                     tilt: tiltValue,
                                                     zoom: zoomValue,
                                                     username: username,
                                                     password: password)
            } catch {
                await MainActor.run {
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    func stopMove() {
        guard let endpoint = ptzEndpoint, let token = profileToken else { return }
        let username = camera.username
        let password = camera.password
        enqueue {
            try? await ONVIFClient.stopPTZ(ptzEndpoint: endpoint, profileToken: token, username: username, password: password)
        }
    }

    func gotoPreset(_ preset: PTZPreset) {
        guard state == .ready, let endpoint = ptzEndpoint, let token = profileToken else { return }
        let username = camera.username
        let password = camera.password
        let presetToken = preset.token
        enqueue { [weak self] in
            do {
                try await ONVIFClient.gotoPreset(ptzEndpoint: endpoint, profileToken: token, presetToken: presetToken, username: username, password: password)
            } catch {
                await MainActor.run {
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - 串行命令队列

    private func enqueue(_ operation: @escaping () async -> Void) {
        let previous = commandChain
        commandChain = Task {
            await previous?.value
            await operation()
        }
    }
}
