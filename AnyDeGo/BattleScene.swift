import SpriteKit

enum BattleAnimationMode: String {
    case normal, reduced, off
}

@MainActor
final class BattleScene: SKScene {
    private let world = SKNode()
    private let enemy = SKShapeNode()
    private var stage = -1
    var animationMode = BattleAnimationMode.normal {
        didSet {
            guard animationMode != oldValue else { return }
            setStage(stage, force: true)
        }
    }

    var reduceMotion: Bool {
        get { animationMode != .normal }
        set { animationMode = newValue ? .reduced : .normal }
    }

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        addChild(world)
        setStage(0)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard oldSize != size else { return }
        setStage(stage, force: true)
    }

    @discardableResult
    func setStage(_ index: Int, force: Bool = false) -> Bool {
        guard force || index != stage else { return false }
        stage = min(max(index, 0), 3)
        world.removeAllChildren()
        let palettes: [(SKColor, SKColor, SKColor)] = [
            (#colorLiteral(red: 0.34, green: 0.68, blue: 0.96, alpha: 1), #colorLiteral(red: 0.54, green: 0.82, blue: 0.42, alpha: 1), #colorLiteral(red: 0.19, green: 0.46, blue: 0.22, alpha: 1)),
            (#colorLiteral(red: 0.16, green: 0.39, blue: 0.52, alpha: 1), #colorLiteral(red: 0.18, green: 0.46, blue: 0.31, alpha: 1), #colorLiteral(red: 0.06, green: 0.22, blue: 0.15, alpha: 1)),
            (#colorLiteral(red: 0.31, green: 0.54, blue: 0.88, alpha: 1), #colorLiteral(red: 0.76, green: 0.83, blue: 0.92, alpha: 1), #colorLiteral(red: 0.25, green: 0.28, blue: 0.42, alpha: 1)),
            (#colorLiteral(red: 0.12, green: 0.09, blue: 0.30, alpha: 1), #colorLiteral(red: 0.38, green: 0.25, blue: 0.65, alpha: 1), #colorLiteral(red: 0.95, green: 0.55, blue: 0.25, alpha: 1)),
        ]
        let palette = palettes[stage]; backgroundColor = palette.0
        addBackdrop()
        addBand(color: palette.1.withAlphaComponent(0.28), y: 0.20, height: 0.24, speed: 11)
        addBand(color: palette.2.withAlphaComponent(0.42), y: 0.03, height: 0.15, speed: 7)
        addDecorations(color: palette.1)
        makeEnemy(color: stage == 3 ? .white : .black)
        return true
    }

    private func addBackdrop() {
        let texture = SKTexture(imageNamed: "Stage\(stage + 1)")
        let textureSize = texture.size()
        guard textureSize.width > 0, textureSize.height > 0 else { return }
        let fillScale = max(size.width / textureSize.width, size.height / textureSize.height)
        let backdrop = SKSpriteNode(texture: texture, size: CGSize(width: textureSize.width * fillScale, height: textureSize.height * fillScale))
        backdrop.position = CGPoint(x: size.width / 2, y: size.height / 2)
        backdrop.zPosition = -100
        world.addChild(backdrop)
        if animationMode == .normal {
            backdrop.run(.repeatForever(.sequence([
                .moveBy(x: -12, y: 4, duration: 8),
                .moveBy(x: 12, y: -4, duration: 8),
            ])))
        }
    }

    func impact(final: Bool = false) {
        if animationMode == .off {
            if final { enemy.isHidden = true }
            return
        }
        let flash = SKShapeNode(circleOfRadius: final ? 150 : 80)
        flash.fillColor = final ? .orange : .white; flash.strokeColor = .clear; flash.alpha = 0.85
        flash.position = enemy.position; world.addChild(flash)
        let duration = animationMode == .reduced ? 0.15 : 0.35
        flash.run(.sequence([.group([.scale(to: animationMode == .reduced ? 1.3 : 2.8, duration: duration), .fadeOut(withDuration: duration)]), .removeFromParent()]))
        if animationMode == .normal {
            enemy.run(.sequence([.moveBy(x: 35, y: 0, duration: 0.05), .moveBy(x: -35, y: 0, duration: 0.08)]))
        }
        if final {
            enemy.run(.group([.scale(to: 0.05, duration: duration), .fadeOut(withDuration: duration)]))
        }
    }

    private func addBand(color: SKColor, y: CGFloat, height: CGFloat, speed: TimeInterval) {
        let band = SKShapeNode(rectOf: CGSize(width: 2_400, height: size.height * height))
        band.fillColor = color; band.strokeColor = .clear; band.position = CGPoint(x: size.width / 2, y: size.height * y)
        world.addChild(band)
        guard animationMode == .normal else { return }
        band.run(.repeatForever(.sequence([.moveBy(x: -80, y: 0, duration: speed), .moveBy(x: 80, y: 0, duration: 0)])))
    }

    private func addDecorations(color: SKColor) {
        for index in 0..<10 {
            let node = SKShapeNode(circleOfRadius: CGFloat(10 + (index % 3) * 7))
            node.fillColor = color.withAlphaComponent(0.7); node.strokeColor = .clear
            node.position = CGPoint(x: CGFloat(index) * 100 + 30, y: size.height * (0.45 + CGFloat(index % 4) * 0.09))
            world.addChild(node)
            if animationMode == .normal { node.run(.repeatForever(.sequence([.moveBy(x: -140, y: 0, duration: 5 + Double(index % 3)), .moveBy(x: 140, y: 0, duration: 0)]))) }
        }
    }

    private func makeEnemy(color: SKColor) {
        enemy.removeAllActions()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -38, y: -30)); path.addLine(to: CGPoint(x: -22, y: 35)); path.addLine(to: CGPoint(x: 0, y: 55))
        path.addLine(to: CGPoint(x: 28, y: 30)); path.addLine(to: CGPoint(x: 42, y: -30)); path.closeSubpath()
        enemy.path = path; enemy.fillColor = color; enemy.strokeColor = .white; enemy.lineWidth = 4; enemy.isHidden = false; enemy.alpha = 1; enemy.setScale(1)
        enemy.position = CGPoint(x: size.width * 0.78, y: size.height * 0.46); world.addChild(enemy)
        if animationMode == .normal { enemy.run(.repeatForever(.sequence([.moveBy(x: 0, y: 12, duration: 0.7), .moveBy(x: 0, y: -12, duration: 0.7)]))) }
    }
}
