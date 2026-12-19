import SwiftUI
import UIKit

/// 一路摄像头的实时画面（自带播放器）。单画面与多画面网格共用这个视图。
struct CameraLiveView: View {
    let camera: Camera
    var showsControls: Bool = true

    @StateObject private var player: CameraPlayer
    @State private var toast: String?
    @Environment(\.scenePhase) private var scenePhase

    init(camera: Camera, showsControls: Bool = true) {
        self.camera = camera
        self.showsControls = showsControls
        _player = StateObject(wrappedValue: CameraPlayer(camera: camera))
    }

    var body: some View {
        ZStack {
            Color.black

            PlayerSurface(cameraPlayer: player)

            if player.phase != .playing {
                statusView
            }

            if showsControls {
                controls
            }

            if let toast {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
        }
        .clipped()
        .onAppear { player.start() }
        .onDisappear { player.stop() }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                player.start()
            }
        }
    }

    // MARK: - 状态覆盖层

    @ViewBuilder
    private var statusView: some View {
        switch player.phase {
        case .connecting:
            VStack(spacing: 8) {
                ProgressView()
                    .tint(.white)
                Text(player.retryAttempt > 0 ? "连接中断，正在重连（第 \(player.retryAttempt) 次）" : "正在连接…")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Button("重试") {
                    player.reconnect()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(16)
        case .idle:
            Image(systemName: "video.slash")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.6))
        case .playing:
            EmptyView()
        }
    }

    // MARK: - 控制按钮

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                player.isMuted.toggle()
            } label: {
                Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .accessibilityLabel(player.isMuted ? "取消静音" : "静音")

            Button {
                takeSnapshot()
            } label: {
                Image(systemName: "camera.fill")
            }
            .accessibilityLabel("截图")
            .disabled(player.phase != .playing)

            Button {
                player.reconnect()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("重新连接")
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private func takeSnapshot() {
        guard let image = player.snapshot() else {
            showToast("截图失败，请稍后重试")
            return
        }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        showToast("截图已保存到相册")
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { toast = nil }
        }
    }
}
