import Foundation
import Combine

/// 摄像头列表的本地存储，JSON 保存在 App 沙盒的 Application Support 目录。
final class CameraStore: ObservableObject {
    @Published var cameras: [Camera] = [] {
        didSet { persist() }
    }

    private let fileURL: URL
    private var isLoading = false

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let fm = FileManager.default
            let base = (try? fm.url(for: .applicationSupportDirectory,
                                   in: .userDomainMask,
                                   appropriateFor: nil,
                                   create: true))
                ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.fileURL = base.appendingPathComponent("cameras.json")
        }
        load()
    }

    // MARK: - 增删改查

    func add(_ camera: Camera) {
        cameras.append(camera)
    }

    func update(_ camera: Camera) {
        guard let index = cameras.firstIndex(where: { $0.id == camera.id }) else { return }
        cameras[index] = camera
    }

    func remove(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where cameras.indices.contains(index) {
            cameras.remove(at: index)
        }
    }

    func remove(id: UUID) {
        cameras.removeAll { $0.id == id }
    }

    func camera(withID id: UUID) -> Camera? {
        cameras.first { $0.id == id }
    }

    // MARK: - 持久化

    private func load() {
        isLoading = true
        defer { isLoading = false }
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([Camera].self, from: data) else { return }
        cameras = list
    }

    private func persist() {
        guard !isLoading else { return }
        guard let data = try? JSONEncoder().encode(cameras) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
