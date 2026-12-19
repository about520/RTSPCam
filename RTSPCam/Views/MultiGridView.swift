import SwiftUI

/// 四画面网格预览（最多 4 路）。
struct MultiGridView: View {
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: [UUID] = []
    @State private var showPicker = false
    @State private var didLoadInitial = false

    private let maxCount = 4
    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var activeIDs: [UUID] {
        selectedIDs.filter { store.camera(withID: $0) != nil }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if store.cameras.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .navigationTitle("多画面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showPicker = true
                    } label: {
                        Label("选择摄像头", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                CameraPickerView(selectedIDs: $selectedIDs, maxCount: maxCount)
                    .environmentObject(store)
            }
            .onAppear {
                guard !didLoadInitial else { return }
                didLoadInitial = true
                if selectedIDs.isEmpty {
                    selectedIDs = Array(store.cameras.prefix(maxCount).map(\.id))
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.5))
            Text("请先在主页添加摄像头")
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(0..<maxCount, id: \.self) { index in
                    if index < activeIDs.count, let camera = store.camera(withID: activeIDs[index]) {
                        cell(for: camera)
                    } else {
                        placeholderCell
                    }
                }
            }
            .padding(8)
        }
    }

    private func cell(for camera: Camera) -> some View {
        CameraLiveView(camera: camera, showsControls: false)
            .id(camera)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                Text(camera.displayName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .padding(6)
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        remove(camera.id)
                    }
            }
    }

    private var placeholderCell: some View {
        Button {
            showPicker = true
        } label: {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.06))
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.title3)
                        Text("选择摄像头")
                            .font(.caption)
                    }
                    .foregroundStyle(.white.opacity(0.6))
                }
        }
        .buttonStyle(.plain)
    }

    private func remove(_ id: UUID) {
        selectedIDs.removeAll { $0 == id }
    }
}

/// 多画面选择器：按点击顺序编号，对应网格位置。
struct CameraPickerView: View {
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedIDs: [UUID]
    let maxCount: Int

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.cameras) { camera in
                        Button {
                            toggle(camera.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "video.fill")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(camera.displayName)
                                        .foregroundStyle(.primary)
                                    Text("\(camera.host):\(camera.port)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let index = selectedIDs.firstIndex(of: camera.id) {
                                    Text("\(index + 1)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(Color.accentColor, in: Circle())
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("最多同时预览 \(maxCount) 路，序号即画面位置。")
                }
            }
            .navigationTitle("选择摄像头")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if let index = selectedIDs.firstIndex(of: id) {
            selectedIDs.remove(at: index)
        } else if selectedIDs.count < maxCount {
            selectedIDs.append(id)
        }
    }
}
