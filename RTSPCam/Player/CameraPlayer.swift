import Foundation
import Combine
import UIKit
import MobileVLCKit

/// 封装一路 VLC 播放器：负责连接、断线重连与截图。
final class CameraPlayer: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case playing
        case failed(String)
    }

    let camera: Camera
    let player = VLCMediaPlayer()

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var retryAttempt = 0
    @Published private(set) var startedAt: Date?

    @Published var isMuted: Bool = true {
        didSet { applyMute() }
    }

    private var wantsPlayback = false
    private var retryWork: DispatchWorkItem?
    private var timeoutWork: DispatchWorkItem?

    private let maxRetries = 5
    private let connectTimeout: TimeInterval = 12

    init(camera: Camera) {
        self.camera = camera
        super.init()
        player.delegate = self
    }

    deinit {
        retryWork?.cancel()
        timeoutWork?.cancel()
        player.delegate = nil
        player.stop()
    }

    // MARK: - 对外控制

    /// 开始/继续播放；如果已经在连接或播放中则不做任何事。
    func start() {
        wantsPlayback = true
        switch phase {
        case .connecting, .playing:
            return
        default:
            retryAttempt = 0
            connect()
        }
    }

    /// 用户手动重试（从失败状态恢复）。
    func reconnect() {
        wantsPlayback = true
        retryAttempt = 0
        connect()
    }

    func stop() {
        wantsPlayback = false
        cancelTimers()
        startedAt = nil
        phase = .idle
        player.stop()
    }

    /// 截取当前画面；失败返回 nil。
    func snapshot() -> UIImage? {
        let path = NSTemporaryDirectory() + "rtspcam-\(UUID().uuidString).png"
        player.saveVideoSnapshot(at: path, withWidth: 0, andHeight: 0)
        Thread.sleep(forTimeInterval: 0.35)
        defer { try? FileManager.default.removeItem(atPath: path) }
        return UIImage(contentsOfFile: path)
    }

    // MARK: - 内部实现

    private func connect() {
        cancelTimers()
        guard let url = camera.url else {
            phase = .failed("RTSP 地址无效")
            return
        }
        startedAt = nil
        phase = .connecting

        let media = VLCMedia(url: url)
        media.addOption(":network-caching=\(camera.caching)")
        media.addOption(":live-caching=\(camera.caching)")
        if camera.useTCP {
            media.addOption(":rtsp-tcp")
        }
        media.addOption(":clock-jitter=0")
        media.addOption(":clock-synchro=0")
        media.addOption(":no-video-title-show")

        player.media = media
        _ = player.play()
        armTimeout()
    }

    private func armTimeout() {
        timeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.wantsPlayback, self.phase == .connecting else { return }
            self.scheduleRetry("连接超时，请检查网络与地址")
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + connectTimeout, execute: work)
    }

    private func scheduleRetry(_ reason: String) {
        timeoutWork?.cancel()
        timeoutWork = nil
        guard wantsPlayback else {
            phase = .idle
            return
        }
        guard retryWork == nil else { return }

        retryAttempt += 1
        if retryAttempt > maxRetries {
            startedAt = nil
            phase = .failed(reason)
            return
        }
        startedAt = nil
        phase = .connecting

        let delay = min(1.0 + 1.5 * Double(retryAttempt - 1), 6.0)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retryWork = nil
            guard self.wantsPlayback else { return }
            self.connect()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelRetry() {
        retryWork?.cancel()
        retryWork = nil
    }

    private func cancelTimers() {
        cancelRetry()
        timeoutWork?.cancel()
        timeoutWork = nil
    }

    private func applyMute() {
        player.audio?.isMuted = isMuted
    }

    private func handle(_ state: VLCMediaPlayerState) {
        switch state {
        case .opening, .buffering, .paused:
            break
        case .playing:
            cancelRetry()
            timeoutWork?.cancel()
            timeoutWork = nil
            retryAttempt = 0
            if startedAt == nil { startedAt = Date() }
            phase = .playing
            applyMute()
        case .error:
            guard wantsPlayback else {
                startedAt = nil
                phase = .idle
                return
            }
            scheduleRetry("连接失败，请检查地址、端口与账号密码")
        case .ended, .stopped, .stopping:
            guard wantsPlayback else {
                startedAt = nil
                phase = .idle
                return
            }
            if phase == .playing {
                scheduleRetry("码流中断，正在重连")
            }
        default:
            break
        }
    }
}

extension CameraPlayer: VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        // VLCKit 的回调不一定在主线程，先取状态再切回主线程更新 UI。
        let current = player.state
        DispatchQueue.main.async { [weak self] in
            self?.handle(current)
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {}
}
