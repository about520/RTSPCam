import SwiftUI

@main
struct RTSPCamApp: App {
    @StateObject private var store = CameraStore()

    var body: some Scene {
        WindowGroup {
            CameraListView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
