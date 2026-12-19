import SwiftUI

/// 云台控制面板：方向键 + 变焦 + 速度 + 预置位。
struct PTZPanel: View {
    @StateObject private var controller: PTZController

    init(camera: Camera) {
        _controller = StateObject(wrappedValue: PTZController(camera: camera))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            switch controller.state {
            case .idle, .connecting:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在连接云台…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)

            case .failed(let message):
                VStack(spacing: 10) {
                    Image(systemName: "video.slash")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("重试") { controller.retry() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)

            case .ready:
                controls
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .onAppear { controller.prepareIfNeeded() }
        .onDisappear { controller.stopMove() }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.footnote.weight(.semibold))
            Text("云台控制")
                .font(.subheadline.weight(.semibold))
            Spacer()
            if controller.state == .ready {
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                Text("ONVIF 已连接")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 控制区

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 24) {
                dpad

                VStack(spacing: 10) {
                    HoldButton(systemImage: "plus.magnifyingglass",
                               title: "放大",
                               onPress: { controller.startMove(pan: 0, tilt: 0, zoom: 1) },
                               onRelease: { controller.stopMove() })
                    HoldButton(systemImage: "minus.magnifyingglass",
                               title: "缩小",
                               onPress: { controller.startMove(pan: 0, tilt: 0, zoom: -1) },
                               onRelease: { controller.stopMove() })

                    VStack(alignment: .leading, spacing: 4) {
                        Text("速度 \(Int((controller.speed * 100).rounded()))%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(value: $controller.speed, in: 0.1...1.0)
                            .frame(width: 124)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            if let error = controller.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !controller.presets.isEmpty {
                presetsRow
            }
        }
    }

    private var dpad: some View {
        VStack(spacing: 6) {
            HoldButton(systemImage: "chevron.up",
                       compact: true,
                       onPress: { controller.startMove(pan: 0, tilt: 1) },
                       onRelease: { controller.stopMove() })

            HStack(spacing: 6) {
                HoldButton(systemImage: "chevron.left",
                           compact: true,
                           onPress: { controller.startMove(pan: -1, tilt: 0) },
                           onRelease: { controller.stopMove() })

                Button {
                    controller.stopMove()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.red.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("停止云台")

                HoldButton(systemImage: "chevron.right",
                           compact: true,
                           onPress: { controller.startMove(pan: 1, tilt: 0) },
                           onRelease: { controller.stopMove() })
            }

            HoldButton(systemImage: "chevron.down",
                       compact: true,
                       onPress: { controller.startMove(pan: 0, tilt: -1) },
                       onRelease: { controller.stopMove() })
        }
    }

    private var presetsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("预置位")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(controller.presets) { preset in
                        Button {
                            controller.gotoPreset(preset)
                        } label: {
                            Text(preset.name.isEmpty ? preset.token : preset.name)
                                .font(.footnote)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 按住触发 onPress（开始移动），松手触发 onRelease（停止）。
struct HoldButton: View {
    let systemImage: String
    var title: String? = nil
    var compact: Bool = false
    let onPress: () -> Void
    let onRelease: () -> Void

    @State private var isPressing = false

    init(systemImage: String,
         title: String? = nil,
         compact: Bool = false,
         onPress: @escaping () -> Void,
         onRelease: @escaping () -> Void) {
        self.systemImage = systemImage
        self.title = title
        self.compact = compact
        self.onPress = onPress
        self.onRelease = onRelease
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: compact ? 16 : 12, weight: .bold))
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium))
            }
        }
        .foregroundStyle(.white)
        .frame(width: compact ? 44 : 112, height: 44)
        .background(
            isPressing ? Color.accentColor.opacity(0.85) : Color.white.opacity(0.12),
            in: RoundedRectangle(cornerRadius: compact ? 12 : 10)
        )
        .contentShape(RoundedRectangle(cornerRadius: compact ? 12 : 10))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressing {
                        isPressing = true
                        onPress()
                    }
                }
                .onEnded { _ in
                    if isPressing {
                        isPressing = false
                        onRelease()
                    }
                }
        )
    }
}
