import SwiftUI

/// 单路摄像头的详情预览页。
struct LiveView: View {
    let cameraID: UUID
    @EnvironmentObject private var store: CameraStore
    @State private var showEditor = false

    private var camera: Camera? {
        store.camera(withID: cameraID)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let camera {
                content(for: camera)
            } else {
                Text("摄像头已被删除")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(camera?.displayName ?? "预览")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if camera != nil {
                    Button("编辑") { showEditor = true }
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            if let camera {
                CameraFormView(mode: .edit(camera))
                    .environmentObject(store)
            }
        }
    }

    @ViewBuilder
    private func content(for camera: Camera) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                CameraLiveView(camera: camera)
                    .id(camera)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)

                PTZPanel(camera: camera)
                    .id(camera)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 14) {
                    infoRow(title: "名称", value: camera.displayName)
                    infoRow(title: "RTSP 地址", value: camera.maskedURLString, monospaced: true)
                    infoRow(title: "传输方式", value: camera.useTCP ? "TCP（推荐）" : "UDP")
                    infoRow(title: "缓存", value: "\(camera.caching) ms")
                    infoRow(title: "断线重连", value: "自动，最多 5 次")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func infoRow(title: String, value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.footnote, design: .monospaced) : .footnote)
                .foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
