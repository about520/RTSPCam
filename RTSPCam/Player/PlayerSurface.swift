import SwiftUI
import UIKit
import MobileVLCKit

/// 把 VLC 的视频输出绑定到一个 UIKit 视图上。
struct PlayerSurface: UIViewRepresentable {
    let cameraPlayer: CameraPlayer

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.isOpaque = true
        cameraPlayer.player.drawable = view
        DispatchQueue.main.async {
            cameraPlayer.start()
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if (cameraPlayer.player.drawable as? UIView) !== uiView {
            cameraPlayer.player.drawable = uiView
        }
    }
}
