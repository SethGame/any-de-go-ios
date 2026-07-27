import SpriteKit
import SwiftUI

struct BattleSceneView: UIViewRepresentable {
    let scene: BattleScene

    func makeUIView(context: Context) -> SKView {
        let view = SKView(frame: .zero)
        // A 2x SpriteKit surface retains more detail than the 1x source scenery
        // while avoiding a 3x, multi-million-pixel redraw on every frame.
        view.contentScaleFactor = min(UIScreen.main.scale, 2)
        view.preferredFramesPerSecond = 60
        view.isAsynchronous = true
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        view.allowsTransparency = false
        view.presentScene(scene)
        return view
    }

    func updateUIView(_ view: SKView, context: Context) {
        guard view.scene !== scene else { return }
        view.presentScene(scene)
    }
}
