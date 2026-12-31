import AppKit
import SwiftUI

enum Palette {
    static let clawd = Color(red: 0.851, green: 0.467, blue: 0.341)
    static let green = Color(red: 0.36, green: 0.84, blue: 0.55)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.30)

    static let clawdCG = NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1).cgColor
    static let amberNS = NSColor(srgbRed: 1.0, green: 0.76, blue: 0.30, alpha: 1)
}

enum Mood: Equatable {
    case sleeping, resting, thinking, working, waiting, happy
}

// MARK: - Layer-backed glyphs

/// Base for the island's always-moving glyphs. Each is a handful of Core Animation layers
/// whose motion is described once, as repeating keyframes, and then played by the window
/// server — so an island that animates all day costs this process no CPU. (Driving the
/// same frames from SwiftUI re-rendered the whole island on every tick.)
class GlyphView: NSView {
    /// Menu-bar islands are smaller than the one around the camera; glyphs draw at this scale.
    var scale: CGFloat = 1 {
        didSet { if scale != oldValue { refresh() } }
    }

    /// Holds the pose without animating it.
    var still = false {
        didSet { if still != oldValue { refresh() } }
    }

    private var builtSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Clicks belong to the pill underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.size != builtSize {
            builtSize = bounds.size
            refresh()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { refresh() }
    }

    final func refresh() {
        guard layer != nil, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rebuild()
        if still { layer?.sublayers?.forEach(Self.settle) }
        CATransaction.commit()
    }

    private static func settle(_ layer: CALayer) {
        layer.removeAllAnimations()
        layer.sublayers?.forEach(settle)
    }

    /// Lay out the layers for the current bounds and (re)attach their animations.
    func rebuild() {}

    /// A looping animation that holds each value for `step` seconds — whole-pixel moves, no tweening.
    static func steps(_ keyPath: String, _ values: [CGFloat], every step: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.calculationMode = .discrete
        animation.duration = step * Double(values.count)
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }
}

// MARK: - Clawd

/// The little pixel Claude: a 16×12 sprite built from nine rectangles.
struct ClawdView: NSViewRepresentable {
    var mood: Mood
    var still = false

    func makeNSView(context: Context) -> ClawdSprite {
        let view = ClawdSprite()
        view.still = still
        view.mood = mood
        return view
    }

    func updateNSView(_ view: ClawdSprite, context: Context) {
        view.still = still
        view.mood = mood
    }
}

final class ClawdSprite: GlyphView {
    var mood: Mood = .sleeping {
        didSet { if mood != oldValue { refresh() } }
    }

    private let sprite = CALayer()
    private let torso = CALayer()
    private let armLeft = CALayer()
    private let armRight = CALayer()
    private let legs = (0..<4).map { _ in CALayer() }
    private let eyes = (0..<2).map { _ in CALayer() }

    override func rebuild() {
        guard let root = layer else { return }
        let parts = [torso, armLeft, armRight] + legs + eyes
        if sprite.superlayer == nil {
            root.addSublayer(sprite)
            for part in parts {
                part.backgroundColor = Palette.clawdCG
                sprite.addSublayer(part)
            }
            // Eyes are holes through to the island's black.
            for eye in eyes { eye.backgroundColor = NSColor.black.cgColor }
        }
        sprite.removeAllAnimations()
        parts.forEach { $0.removeAllAnimations() }

        // Sprite space: 16 columns × 12 rows, y pointing up, `px` points per pixel.
        let px = min(bounds.width / 16, bounds.height / 12)
        sprite.frame = CGRect(x: (bounds.width - px * 16) / 2, y: (bounds.height - px * 12) / 2, width: px * 16, height: px * 12)
        sprite.opacity = mood == .sleeping ? 0.72 : 1

        torso.anchorPoint = CGPoint(x: 0.5, y: 0)       // squashes down from the top
        torso.bounds = CGRect(x: 0, y: 0, width: 12 * px, height: 8 * px)
        torso.position = CGPoint(x: 8 * px, y: 2 * px)

        let armY = 5 * px
        armLeft.bounds = CGRect(x: 0, y: 0, width: 2 * px, height: 2 * px)
        armRight.bounds = armLeft.bounds
        armLeft.position = CGPoint(x: 1 * px, y: armY)
        armRight.position = CGPoint(x: 15 * px, y: armY)

        for (leg, column) in zip(legs, [3, 5, 10, 12]) {
            leg.anchorPoint = CGPoint(x: 0.5, y: 1)     // lifts by shortening from the foot
            leg.bounds = CGRect(x: 0, y: 0, width: px, height: 2 * px)
            leg.position = CGPoint(x: (CGFloat(column) + 0.5) * px, y: 2 * px)
        }

        let eyeY = 6 * px
        let eyeX: [CGFloat] = [4.5 * px, 11.5 * px]
        for (eye, x) in zip(eyes, eyeX) {
            eye.anchorPoint = CGPoint(x: 0.5, y: 0)     // shuts down to its lower pixel
            eye.bounds = CGRect(x: 0, y: 0, width: px, height: 2 * px)
            eye.position = CGPoint(x: x, y: eyeY)
        }

        func animate(_ layer: CALayer, _ keyPath: String, _ pixels: [CGFloat], plus base: CGFloat = 0, every step: Double) {
            layer.add(Self.steps(keyPath, pixels.map { base + $0 * px }, every: step), forKey: keyPath)
        }
        func breathe(_ pattern: [CGFloat], every step: Double) {
            animate(torso, "bounds.size.height", pattern.map { 8 - $0 }, every: step)
            for eye in eyes { animate(eye, "position.y", pattern.map { -$0 }, plus: eyeY, every: step) }
        }
        func blink() {
            for eye in eyes {
                let animation = Self.steps("bounds.size.height", [2 * px, px], every: 2.125)
                animation.keyTimes = [0, 0.96, 1]
                eye.add(animation, forKey: "blink")
            }
        }

        switch mood {
        case .sleeping:
            for eye in eyes { eye.bounds.size.height = px }
            breathe([0, 1], every: 1.5)

        case .resting:
            blink()

        case .thinking:
            // Glance around: centre, left, centre, right.
            for (eye, x) in zip(eyes, eyeX) {
                animate(eye, "position.x", [0, 0, -1, -1, -1, 0, 0, 1, 1, 1], plus: x, every: 0.5)
            }
            breathe([0, 1], every: 1)
            blink()

        case .working:
            // March on the spot, arms pumping.
            for i in [0, 2] { animate(legs[i], "bounds.size.height", [1, 2, 2, 2], every: 0.25) }
            for i in [1, 3] { animate(legs[i], "bounds.size.height", [2, 2, 1, 2], every: 0.25) }
            animate(armLeft, "position.y", [1, 0, 0, 0], plus: armY, every: 0.25)
            animate(armRight, "position.y", [0, 0, 1, 0], plus: armY, every: 0.25)
            breathe([0, 1, 0, 1], every: 0.25)
            blink()

        case .waiting:
            // Wave, with a little hop every second and a half.
            animate(armRight, "position.y", [3, 2], plus: armY, every: 0.25)
            animate(sprite, "transform.translation.y", [1, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0], every: 0.125)
            blink()

        case .happy:
            // Jump for joy, arms up, eyes smiling.
            animate(sprite, "transform.translation.y", [0, 1, 2, 2, 1, 0], every: 0.125)
            armLeft.position.y = armY + 2 * px
            armRight.position.y = armY + 2 * px
            for eye in eyes {
                eye.bounds.size.height = px
                eye.position.y = eyeY + px
            }
        }
    }
}

// MARK: - Status glyphs

/// Three square dots taking turns — a spinner in Clawd's own pixel language, in the colour
/// of whichever agent is at work.
struct PixelDots: NSViewRepresentable {
    var scale: CGFloat = 1
    var agent: Agent = .claude
    func makeNSView(context: Context) -> PixelDotsGlyph { PixelDotsGlyph() }
    func updateNSView(_ view: PixelDotsGlyph, context: Context) {
        view.scale = scale
        view.agent = agent
    }
}

final class PixelDotsGlyph: GlyphView {
    var agent: Agent = .claude {
        didSet { if agent != oldValue { refresh() } }
    }

    private let dots = (0..<3).map { _ in CALayer() }

    override func rebuild() {
        guard let root = layer else { return }
        for (i, dot) in dots.enumerated() {
            if dot.superlayer == nil { root.addSublayer(dot) }
            dot.backgroundColor = Palette.accentNS(agent).cgColor
            dot.removeAllAnimations()
            let side = (4 * scale).rounded()
            dot.frame = CGRect(x: CGFloat(i) * (side + (3 * scale).rounded()), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
            var pattern = [CGFloat](repeating: 0.3, count: 4)
            pattern[i] = 1
            dot.add(Self.steps("opacity", pattern, every: 0.25), forKey: "opacity")
        }
    }
}

/// A blinking amber "!" for when Claude is waiting on you.
struct AttentionBadge: NSViewRepresentable {
    var scale: CGFloat = 1
    func makeNSView(context: Context) -> AttentionGlyph { AttentionGlyph() }
    func updateNSView(_ view: AttentionGlyph, context: Context) { view.scale = scale }
}

final class AttentionGlyph: GlyphView {
    private let symbol = CALayer()

    override func rebuild() {
        guard let root = layer else { return }
        let side: CGFloat = 20 * scale
        if symbol.superlayer == nil {
            let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black, Palette.amberNS]))
            symbol.contents = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Needs you")?
                .withSymbolConfiguration(config)
            symbol.contentsGravity = .resizeAspect
            root.addSublayer(symbol)
        }
        symbol.contentsScale = window?.backingScaleFactor ?? 2
        symbol.removeAllAnimations()
        symbol.frame = CGRect(x: 0, y: (bounds.height - side) / 2, width: side, height: side)
        symbol.add(Self.steps("opacity", [1, 0.45], every: 0.5), forKey: "opacity")
    }
}

/// Zs drifting up while Clawd naps.
struct SleepZs: NSViewRepresentable {
    var scale: CGFloat = 1
    func makeNSView(context: Context) -> SleepGlyph { SleepGlyph() }
    func updateNSView(_ view: SleepGlyph, context: Context) { view.scale = scale }
}

final class SleepGlyph: GlyphView {
    private let letters = (0..<3).map { _ in CATextLayer() }

    override func rebuild() {
        guard let root = layer else { return }
        var x: CGFloat = 0
        for (i, letter) in letters.enumerated() {
            let size = CGFloat(8 + i * 2) * scale
            let base = NSFont.systemFont(ofSize: size, weight: .bold)
            letter.font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
            letter.fontSize = size
            if letter.superlayer == nil {
                letter.string = "z"
                letter.foregroundColor = NSColor(white: 1, alpha: 0.5).cgColor
                letter.alignmentMode = .left
                root.addSublayer(letter)
            }
            letter.contentsScale = window?.backingScaleFactor ?? 2
            letter.removeAllAnimations()
            letter.frame = CGRect(x: x, y: (bounds.height - 16 * scale) / 2 + CGFloat(i) * 2 * scale, width: size, height: size + 4)
            x += size * 0.62 + 1
            // Appear one after another, then all vanish and start over.
            var pattern = [CGFloat](repeating: 0, count: 4)
            for beat in (i + 1)..<4 { pattern[beat] = 1 }
            letter.opacity = 0
            letter.add(Self.steps("opacity", pattern, every: 0.7), forKey: "opacity")
        }
    }
}

/// A session's name, scrolling through if it is too long to fit — shown for a moment when
/// the island turns from one running session to another.
struct MarqueeText: NSViewRepresentable {
    var text: String
    var size: CGFloat = 12.5

    func makeNSView(context: Context) -> MarqueeGlyph { MarqueeGlyph() }

    func updateNSView(_ view: MarqueeGlyph, context: Context) {
        view.fontSize = size
        view.text = text
    }
}

final class MarqueeGlyph: GlyphView {
    var text = "" {
        didSet { if text != oldValue { refresh() } }
    }
    var fontSize: CGFloat = 12.5

    private let label = CATextLayer()

    override func rebuild() {
        guard let root = layer else { return }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        if label.superlayer == nil {
            label.foregroundColor = NSColor(white: 1, alpha: 0.92).cgColor
            label.alignmentMode = .left
            root.addSublayer(label)
            root.masksToBounds = true
        }
        label.removeAllAnimations()
        label.font = font
        label.fontSize = fontSize
        label.string = text
        label.contentsScale = window?.backingScaleFactor ?? 2

        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
        let height = ceil(font.ascender - font.descender) + 2
        let overflow = width - bounds.width
        label.anchorPoint = .zero
        label.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Short names sit in the middle; long ones start at the left and scroll through once.
        label.position = CGPoint(x: overflow > 0 ? 0 : (bounds.width - width) / 2, y: ((bounds.height - height) / 2).rounded())
        guard overflow > 0 else { return }

        let scroll = CAKeyframeAnimation(keyPath: "position.x")
        scroll.values = [0, 0, -overflow, -overflow]
        scroll.keyTimes = [0, 0.22, 0.86, 1]
        scroll.duration = max(2.4, Double(overflow) / 55 + 1.4)
        scroll.fillMode = .forwards
        scroll.isRemovedOnCompletion = false
        label.add(scroll, forKey: "scroll")
    }
}
