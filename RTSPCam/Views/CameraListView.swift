import SwiftUI

/// 主页：已保存的摄像头列表。
struct CameraListView: View {
    @EnvironmentObject private var store: CameraStore
    @State private var showAdd = false
    @State private var showGrid = false
    @State private var showDiscovery = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.cameras) { camera in
                    NavigationLink(value: camera.id) {
                        row(for: camera)
                    }
                }
                .onDelete { offsets in
                    store.remove(at: offsets)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("我的摄像头")
            .navigationDestination(for: UUID.self) { id in
                LiveView(cameraID: id)
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button {
                        showDiscovery = true
                    } label: {
                        Label("发现设备", systemImage: "dot.radiowaves.left.and.right")
                    }
                    Button {
                        showGrid = true
                    } label: {
                        Label("多画面", systemImage: "square.grid.2x2")
                    }
                    .disabled(store.cameras.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAdd = true
                    } label: {
                        Label("添加", systemImage: "plus")
                    }
                }
            }
            .overlay {
                if store.cameras.isEmpty {
                    emptyState
                }
            }
            .sheet(isPresented: $showAdd) {
                CameraFormView(mode: .add)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showDiscovery) {
                DiscoveryView()
                    .environmentObject(store)
            }
            .fullScreenCover(isPresented: $showGrid) {
                MultiGridView()
                    .environmentObject(store)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "video.badge.plus")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("还没有摄像头")
                .font(.headline)
            Text("点击「发现设备」自动搜索局域网里的摄像头\n也可以点右上角「+」手动填写 RTSP 地址")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showAdd = true
            } label: {
                Label("添加摄像头", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Button {
                showDiscovery = true
            } label: {
                Label("发现局域网设备", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(.bordered)
        }
        .padding(24)
    }

    private func row(for camera: Camera) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(0.15))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "video.fill")
                        .foregroundStyle(Color.accentColor)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(camera.displayName)
                    .font(.body.weight(.medium))
                Text("\(camera.host):\(camera.port)\(camera.normalizedPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
    }
}
