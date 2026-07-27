import SpriteKit
import UIKit

enum BattleAnimationMode: String {
    case normal, reduced, off
}

struct FrameMetricsSnapshot: Equatable, Sendable {
    let averageFramesPerSecond: Double
    let percentile95FrameDuration: Double
    let hitchCount: Int
    let frameCount: Int
}

@MainActor
final class BattleScene: SKScene {
    @MainActor
    private final class StageLayer {
        let container: SKNode
        let backdrop: SKSpriteNode
        let bands: [SKSpriteNode]
        let decorations: [SKSpriteNode]
        let palette: (sky: SKColor, middle: SKColor, foreground: SKColor)

        init(
            texture: SKTexture,
            decorationTexture: SKTexture,
            palette: (SKColor, SKColor, SKColor)
        ) {
            let container = SKNode()
            self.container = container
            self.palette = palette
            backdrop = SKSpriteNode(texture: texture)
            backdrop.zPosition = -100
            container.addChild(backdrop)

            bands = [
                SKSpriteNode(color: palette.1.withAlphaComponent(0.28), size: .zero),
                SKSpriteNode(color: palette.2.withAlphaComponent(0.42), size: .zero),
            ]
            bands.forEach(container.addChild)

            decorations = (0..<10).map { index in
                let diameter = CGFloat((10 + (index % 3) * 7) * 2)
                let node = SKSpriteNode(
                    texture: decorationTexture,
                    color: palette.1.withAlphaComponent(0.7),
                    size: CGSize(width: diameter, height: diameter)
                )
                node.colorBlendFactor = 1
                container.addChild(node)
                return node
            }
        }
    }

    private static let palettes: [(SKColor, SKColor, SKColor)] = [
        (#colorLiteral(red: 0.34, green: 0.68, blue: 0.96, alpha: 1), #colorLiteral(red: 0.54, green: 0.82, blue: 0.42, alpha: 1), #colorLiteral(red: 0.19, green: 0.46, blue: 0.22, alpha: 1)),
        (#colorLiteral(red: 0.16, green: 0.39, blue: 0.52, alpha: 1), #colorLiteral(red: 0.18, green: 0.46, blue: 0.31, alpha: 1), #colorLiteral(red: 0.06, green: 0.22, blue: 0.15, alpha: 1)),
        (#colorLiteral(red: 0.31, green: 0.54, blue: 0.88, alpha: 1), #colorLiteral(red: 0.76, green: 0.83, blue: 0.92, alpha: 1), #colorLiteral(red: 0.25, green: 0.28, blue: 0.42, alpha: 1)),
        (#colorLiteral(red: 0.12, green: 0.09, blue: 0.30, alpha: 1), #colorLiteral(red: 0.38, green: 0.25, blue: 0.65, alpha: 1), #colorLiteral(red: 0.95, green: 0.55, blue: 0.25, alpha: 1)),
    ]
    private static let textures = (1...4).map { SKTexture(imageNamed: "Stage\($0)") }
    private static let circleTexture: SKTexture = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 62, height: 62))
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .linear
        return texture
    }()

    private let world = SKNode()
    private let enemy = SKShapeNode()
    private let layers: [StageLayer]
    private let impactNodes: [SKSpriteNode]
    private var stage = -1
    private var reportedFirstFrame = false
    private var previousFrameTime: TimeInterval?
    private var measurementStartTime: TimeInterval?
    private var frameDurations: [TimeInterval] = []
    private let measurementWarmupDuration: TimeInterval = 3

    var animationMode = BattleAnimationMode.normal {
        didSet {
            guard animationMode != oldValue else { return }
            configureAnimations()
        }
    }

    var reduceMotion: Bool {
        get { animationMode != .normal }
        set { animationMode = newValue ? .reduced : .normal }
    }

    static func preloadResources() async {
        await withCheckedContinuation { continuation in
            SKTexture.preload(textures + [circleTexture]) { continuation.resume() }
        }
    }

    override init(size: CGSize) {
        layers = zip(Self.textures, Self.palettes).map {
            StageLayer(texture: $0.0, decorationTexture: Self.circleTexture, palette: $0.1)
        }
        impactNodes = (0..<6).map { _ in
            let node = SKSpriteNode(
                texture: Self.circleTexture,
                color: .white,
                size: CGSize(width: 300, height: 300)
            )
            node.colorBlendFactor = 1
            node.isHidden = true
            return node
        }
        super.init(size: size)
        scaleMode = .resizeFill
        addChild(world)
        layers.forEach { layer in
            layer.container.isHidden = true
            layer.container.isPaused = true
            world.addChild(layer.container)
        }
        makeEnemy()
        world.addChild(enemy)
        impactNodes.forEach(world.addChild)
        layoutNodes()
        setStage(0, force: true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        guard !reportedFirstFrame else { return }
        reportedFirstFrame = true
        GameplaySignposts.event("FirstRenderedFrame")
    }

    override func update(_ currentTime: TimeInterval) {
        defer { previousFrameTime = currentTime }
        if measurementStartTime == nil {
            measurementStartTime = currentTime
        }
        guard let previousFrameTime else { return }
        let duration = currentTime - previousFrameTime
        guard duration > 0, duration < 1 else { return }
        guard currentTime - (measurementStartTime ?? currentTime) >= measurementWarmupDuration else {
            return
        }
        if frameDurations.count < 18_000 { frameDurations.append(duration) }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard oldSize != size else { return }
        layoutNodes()
    }

    @discardableResult
    func setStage(_ index: Int, force: Bool = false) -> Bool {
        guard force || index != stage else { return false }
        let signpost = GameplaySignposts.begin("StageSwitch")
        defer { GameplaySignposts.end("StageSwitch", signpost) }

        stage = min(max(index, 0), 3)
        for (index, layer) in layers.enumerated() {
            let selected = index == stage
            layer.container.isHidden = !selected
            layer.container.isPaused = !selected
        }
        backgroundColor = layers[stage].palette.sky
        enemy.fillColor = stage == 3 ? .white : .black
        enemy.isHidden = false
        enemy.alpha = 1
        enemy.setScale(1)
        layoutNodes()
        configureAnimations()
        return true
    }

    func impact(final: Bool = false) {
        let signpost = GameplaySignposts.begin("Impact")
        defer { GameplaySignposts.end("Impact", signpost) }
        if animationMode == .off {
            if final { enemy.isHidden = true }
            return
        }

        let flash = impactNodes.first(where: { !$0.hasActions() }) ?? impactNodes[0]
        flash.removeAllActions()
        flash.isHidden = false
        flash.color = final ? .orange : .white
        flash.alpha = 0.85
        flash.setScale(final ? 1 : 80 / 150)
        flash.position = enemy.position
        let duration = animationMode == .reduced ? 0.15 : 0.35
        flash.run(.sequence([
            .group([
                .scale(to: animationMode == .reduced ? 1.3 : 2.8, duration: duration),
                .fadeOut(withDuration: duration),
            ]),
            .hide(),
        ]))

        if animationMode == .normal {
            enemy.run(.sequence([
                .moveBy(x: 35, y: 0, duration: 0.05),
                .moveBy(x: -35, y: 0, duration: 0.08),
            ]))
        }
        if final {
            enemy.run(.sequence([
                .group([
                    .scale(to: 0.05, duration: duration),
                    .fadeOut(withDuration: duration),
                ]),
                .hide(),
            ]))
        }
    }

    func resetFrameMetrics() {
        previousFrameTime = nil
        measurementStartTime = nil
        frameDurations.removeAll(keepingCapacity: true)
    }

    var frameMetrics: FrameMetricsSnapshot {
        guard !frameDurations.isEmpty else {
            return .init(
                averageFramesPerSecond: 0,
                percentile95FrameDuration: 0,
                hitchCount: 0,
                frameCount: 0
            )
        }
        let total = frameDurations.reduce(0, +)
        let sorted = frameDurations.sorted()
        let percentileIndex = min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))
        return .init(
            averageFramesPerSecond: Double(frameDurations.count) / total,
            percentile95FrameDuration: sorted[percentileIndex],
            hitchCount: frameDurations.filter { $0 >= 0.1 }.count,
            frameCount: frameDurations.count
        )
    }

    var diagnosticNodeCount: Int {
        func count(_ node: SKNode) -> Int {
            1 + node.children.reduce(0) { $0 + count($1) }
        }
        return count(self)
    }

    var diagnosticStageIdentifiers: [ObjectIdentifier] {
        layers.map { ObjectIdentifier($0.container) }
    }

    private func layoutNodes() {
        for (stageIndex, layer) in layers.enumerated() {
            let textureSize = Self.textures[stageIndex].size()
            if textureSize.width > 0, textureSize.height > 0 {
                let fillScale = max(size.width / textureSize.width, size.height / textureSize.height)
                layer.backdrop.size = CGSize(
                    width: textureSize.width * fillScale,
                    height: textureSize.height * fillScale
                )
            }
            layer.backdrop.position = CGPoint(x: size.width / 2, y: size.height / 2)
            layer.bands[0].size = CGSize(width: max(2_400, size.width * 2), height: size.height * 0.24)
            layer.bands[0].position = CGPoint(x: size.width / 2, y: size.height * 0.20)
            layer.bands[1].size = CGSize(width: max(2_400, size.width * 2), height: size.height * 0.15)
            layer.bands[1].position = CGPoint(x: size.width / 2, y: size.height * 0.03)
            for (index, decoration) in layer.decorations.enumerated() {
                decoration.position = CGPoint(
                    x: size.width * CGFloat(index + 1) / 11,
                    y: size.height * (0.45 + CGFloat(index % 4) * 0.09)
                )
            }
        }
        enemy.position = CGPoint(x: size.width * 0.78, y: size.height * 0.46)
    }

    private func configureAnimations() {
        layers.forEach { layer in
            layer.backdrop.removeAllActions()
            layer.bands.forEach { $0.removeAllActions() }
            layer.decorations.forEach { $0.removeAllActions() }
        }
        enemy.removeAllActions()
        guard stage >= 0, animationMode == .normal else { return }

        let layer = layers[stage]
        layer.backdrop.run(.repeatForever(.sequence([
            .moveBy(x: -12, y: 4, duration: 8),
            .moveBy(x: 12, y: -4, duration: 8),
        ])))
        layer.bands[0].run(horizontalDrift(distance: 80, duration: 11))
        layer.bands[1].run(horizontalDrift(distance: 80, duration: 7))
        for (index, decoration) in layer.decorations.enumerated() {
            decoration.run(horizontalDrift(distance: 140, duration: 5 + Double(index % 3)))
        }
        enemy.run(.repeatForever(.sequence([
            .moveBy(x: 0, y: 12, duration: 0.7),
            .moveBy(x: 0, y: -12, duration: 0.7),
        ])))
    }

    private func horizontalDrift(distance: CGFloat, duration: TimeInterval) -> SKAction {
        .repeatForever(.sequence([
            .moveBy(x: -distance, y: 0, duration: duration),
            .moveBy(x: distance, y: 0, duration: 0),
        ]))
    }

    private func makeEnemy() {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -38, y: -30))
        path.addLine(to: CGPoint(x: -22, y: 35))
        path.addLine(to: CGPoint(x: 0, y: 55))
        path.addLine(to: CGPoint(x: 28, y: 30))
        path.addLine(to: CGPoint(x: 42, y: -30))
        path.closeSubpath()
        enemy.path = path
        enemy.fillColor = .black
        enemy.strokeColor = .white
        enemy.lineWidth = 4
    }
}
