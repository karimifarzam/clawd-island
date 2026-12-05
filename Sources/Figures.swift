import AppKit
import ImageIO
import SwiftUI

// MARK: - Whose figure

extension Palette {
    /// Each agent's colour, for its spinner, progress ring and step list.
    static func accentNS(_ agent: Agent) -> NSColor {
        switch agent {
        case .claude: return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)
        case .codex: return NSColor(white: 0.9, alpha: 1)
        case .antigravity: return NSColor(srgbRed: 0.278, green: 0.588, blue: 0.890, alpha: 1)
        }
    }

    static func accent(_ agent: Agent) -> Color { Color(nsColor: accentNS(agent)) }
}

/// The figure for a session's agent: Clawd for Claude Code, your own pet for Codex, and
/// Gemini's sparkle for Antigravity. Each acts out the same moods.
struct FigureView: View {
    let agent: Agent
    let mood: Mood

    var body: some View {
        switch agent {
        case .claude: ClawdView(mood: mood)
        case .codex: CodexPetView(mood: mood)
        case .antigravity: SparkleView(mood: mood)
        }
    }
}

extension GlyphView {
    /// A looping animation through `values`, holding each for its own number of seconds.
    static func frames(_ keyPath: String, _ values: [Any], holding seconds: [Double]) -> CAKeyframeAnimation {
        let total = max(0.001, seconds.reduce(0, +))
        var times: [NSNumber] = [0]
        var elapsed = 0.0
        for s in seconds {
            elapsed += s
            times.append(NSNumber(value: min(1, elapsed / total)))
        }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times  // one more than the values, as discrete keyframes want
        animation.calculationMode = .discrete
        animation.duration = total
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// A smooth back-and-forth between two values, played by the window server.
    static func swing(_ keyPath: String, from: CGFloat, to: CGFloat, over seconds: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = seconds
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// The hops every figure shares: a little bounce while waiting on you, a jump for joy.
    static func hop(for mood: Mood, height: CGFloat) -> CAKeyframeAnimation? {
        switch mood {
        case .waiting:
            let pattern: [CGFloat] = [1, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            return steps("transform.translation.y", pattern.map { $0 * height }, every: 0.125)
        case .happy:
            let pattern: [CGFloat] = [0, 1, 2, 2, 1, 0]
            return steps("transform.translation.y", pattern.map { $0 * height }, every: 0.125)
        default:
            return nil
        }
    }
}

// MARK: - Codex: your pet

/// A Codex pet, as the Codex app draws it: a spritesheet in `~/.codex/pets/<id>/`.
///
/// The format is OpenAI's (their hatch-pet skill): an 8 × 9 grid of 192 × 208 cells, one row
/// per state, each frame held for its own few milliseconds. The sheet is scaled down once,
/// when first needed, to about the size the island draws it at.
final class CodexPet {
    enum Row: Int {
        case idle = 0, runningRight, runningLeft, waving, jumping, failed, waiting, running, review
    }

    /// How long each used frame of a row is held, in milliseconds, left to right.
    private static let timing: [Row: [Double]] = [
        .idle: [280, 110, 110, 140, 140, 320],
        .runningRight: [120, 120, 120, 120, 120, 120, 120, 220],
        .runningLeft: [120, 120, 120, 120, 120, 120, 120, 220],
        .waving: [140, 140, 140, 280],
        .jumping: [140, 140, 140, 140, 280],
        .failed: [140, 140, 140, 140, 140, 140, 140, 240],
        .waiting: [150, 150, 150, 150, 150, 260],
        .running: [120, 120, 120, 120, 120, 220],
        .review: [150, 150, 150, 150, 150, 280],
    ]

    let folder: URL
    private let sheet: CGImage
    private let cell: CGSize
    private var cut: [Row: [CGImage]] = [:]

    private init(folder: URL, sheet: CGImage) {
        self.folder = folder
        self.sheet = sheet
        cell = CGSize(width: CGFloat(sheet.width) / 8, height: CGFloat(sheet.height) / 9)
    }

    /// A row's frames, and how long to hold each, in seconds.
    func frames(_ row: Row) -> (images: [CGImage], seconds: [Double]) {
        let timing = Self.timing[row] ?? [150]
        if cut[row] == nil {
            cut[row] = timing.indices.compactMap { column in
                sheet.cropping(to: CGRect(x: (CGFloat(column) * cell.width).rounded(),
                                          y: (CGFloat(row.rawValue) * cell.height).rounded(),
                                          width: cell.width.rounded(.down), height: cell.height.rounded(.down)))
            }
        }
        let images = cut[row] ?? []
        return (images, Array(timing.prefix(images.count)).map { $0 / 1000 })
    }

    // MARK: Which pet

    private static var loaded: CodexPet?
    private static var lookedAt = Date.distantPast

    /// The pet to draw, or nil if there is none on this Mac. Looked for again at most every 30
    /// seconds, so a newly hatched pet turns up by itself.
    static var current: CodexPet? {
        if Date().timeIntervalSince(lookedAt) > 30 {
            lookedAt = Date()
            let folder = choose()
            if folder?.standardizedFileURL != loaded?.folder.standardizedFileURL {
                loaded = folder.flatMap(load)
            }
        }
        return loaded
    }

    private static var home: URL {
        let custom = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        return URL(fileURLWithPath: custom.isEmpty ? NSHomeDirectory() + "/.codex" : custom)
    }

    /// The pet you picked with `defaults write local.clawd.island codexPet <id or folder>`;
    /// otherwise one that Codex's own settings name; otherwise the newest in ~/.codex/pets.
    private static func choose() -> URL? {
        let fm = FileManager.default
        let root = home.appendingPathComponent("pets")
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let pets = folders.filter { fm.fileExists(atPath: $0.appendingPathComponent("pet.json").path) }

        if let picked = UserDefaults.standard.string(forKey: "codexPet"), !picked.isEmpty {
            if picked.hasPrefix("/") || picked.hasPrefix("~") {
                return URL(fileURLWithPath: (picked as NSString).expandingTildeInPath)
            }
            if let pet = pets.first(where: { $0.lastPathComponent == picked }) { return pet }
        }

        // Codex doesn't document where it keeps its choice. If a pet's id appears in one of its
        // settings files next to the word "pet", that is very likely the one on show.
        for name in ["config.toml", ".codex-global-state.json"] {
            let file = home.appendingPathComponent(name)
            guard let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size < 4_000_000,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for pet in pets {
                let id = pet.lastPathComponent
                var search = text.startIndex..<text.endIndex
                while let found = text.range(of: "\"\(id)\"", range: search) {
                    let from = text.index(found.lowerBound, offsetBy: -80, limitedBy: text.startIndex) ?? text.startIndex
                    let before = text[from..<found.lowerBound]
                    if before.lowercased().contains("pet") { return pet }
                    search = found.upperBound..<text.endIndex
                }
            }
        }

        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return pets.max { modified($0) < modified($1) }
    }

    private static func load(_ folder: URL) -> CodexPet? {
        var sheetName = "spritesheet.webp"
        if let data = try? Data(contentsOf: folder.appendingPathComponent("pet.json")),
           let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let path = manifest["spritesheetPath"] as? String, !path.isEmpty, !path.contains("..") {
            sheetName = path
        }
        var url = folder.appendingPathComponent(sheetName)
        if !FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("spritesheet.png") }

        // Cells about 64 pixels tall: twice the size the island draws them, for Retina.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64 * 9,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              sheet.width >= 8, sheet.height >= 9 else {
            NSLog("Clawd Island: could not read the Codex pet at \(url.path)")
            return nil
        }
        return CodexPet(folder: folder, sheet: sheet)
    }
}

struct CodexPetView: NSViewRepresentable {
    var mood: Mood

    func makeNSView(context: Context) -> PetSprite {
        let view = PetSprite()
        view.mood = mood
        return view
    }

    func updateNSView(_ view: PetSprite, context: Context) {
        view.mood = mood
    }
}

/// Your Codex pet, playing the row of its sheet that matches the mood: working while Codex
/// works, its waiting pose when Codex needs you, a jump when a turn is done, then the
/// review pose until you look. Without a pet on this Mac, a small terminal stands in.
final class PetSprite: GlyphView {
    var mood: Mood = .sleeping {
        didSet { if mood != oldValue { refresh() } }
    }

    private let figure = CALayer()

    override func rebuild() {
        guard let root = layer else { return }
        if figure.superlayer == nil {
            figure.contentsGravity = .resizeAspect
            root.addSublayer(figure)
        }
        figure.removeAllAnimations()
        figure.opacity = mood == .sleeping ? 0.72 : 1

        // A pet's cell has room around the pet, so it is drawn a little taller than Clawd.
        let height = bounds.height * 1.15
        let width = min(bounds.width, height * 192 / 208)
        figure.frame = CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
        figure.contentsScale = window?.backingScaleFactor ?? 2

        if let hop = Self.hop(for: mood, height: bounds.height / 14) { figure.add(hop, forKey: "hop") }

        guard let pet = CodexPet.current else {
            standIn()
            return
        }
        let row: CodexPet.Row
        switch mood {
        case .sleeping: row = .idle
        case .resting: row = .review
        case .thinking, .working: row = .running
        case .waiting: row = .waiting
        case .happy: row = .jumping
        }
        let (images, seconds) = pet.frames(row)
        figure.contents = images.first
        guard images.count > 1 else { return }
        // Asleep, it breathes at half speed.
        let held = mood == .sleeping ? seconds.map { $0 * 2 } : seconds
        figure.add(Self.frames("contents", images, holding: held), forKey: "frames")
    }

    /// No pet to show: a terminal glyph, pulsing while Codex works.
    private func standIn() {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black, Palette.accentNS(.codex)]))
        figure.contents = NSImage(systemSymbolName: "apple.terminal.fill", accessibilityDescription: "Codex")?
            .withSymbolConfiguration(config)
        let inset = figure.bounds.height * 0.18
        figure.frame = figure.frame.insetBy(dx: inset, dy: inset)
        if mood == .thinking || mood == .working {
            figure.add(Self.steps("opacity", [1, 0.55], every: mood == .working ? 0.25 : 0.6), forKey: "opacity")
        }
    }
}

// MARK: - Antigravity: Gemini's sparkle

struct SparkleView: NSViewRepresentable {
    var mood: Mood

    func makeNSView(context: Context) -> SparkleGlyph {
        let view = SparkleGlyph()
        view.mood = mood
        return view
    }

    func updateNSView(_ view: SparkleGlyph, context: Context) {
        view.mood = mood
    }
}

/// Gemini's four-pointed sparkle in its blue-to-violet gradient. It turns while Antigravity
/// works (a quarter turn brings it back to where it started, so the loop never jumps),
/// hops when it needs you, and twinkles when it's done.
final class SparkleGlyph: GlyphView {
    var mood: Mood = .sleeping {
        didSet { if mood != oldValue { refresh() } }
    }

    private let holder = CALayer()     // hops
    private let spinner = CALayer()    // turns
    private let gradient = CAGradientLayer()  // breathes and twinkles
    private let shape = CAShapeLayer()

    override func rebuild() {
        guard let root = layer else { return }
        if holder.superlayer == nil {
            gradient.colors = [
                NSColor(srgbRed: 0.18, green: 0.47, blue: 0.96, alpha: 1).cgColor,
                NSColor(srgbRed: 0.45, green: 0.45, blue: 0.90, alpha: 1).cgColor,
                NSColor(srgbRed: 0.72, green: 0.45, blue: 0.82, alpha: 1).cgColor,
            ]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            shape.fillColor = NSColor.black.cgColor
            gradient.mask = shape
            spinner.addSublayer(gradient)
            holder.addSublayer(spinner)
            root.addSublayer(holder)
        }
        for part in [holder, spinner, gradient] { part.removeAllAnimations() }

        let side = (min(bounds.width, bounds.height) * 0.92).rounded()
        holder.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        spinner.frame = holder.bounds
        gradient.frame = spinner.bounds
        shape.frame = gradient.bounds
        shape.path = Self.sparkle(in: gradient.bounds)
        holder.opacity = mood == .sleeping ? 0.6 : 1

        func turn(every seconds: Double) {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = -CGFloat.pi / 2
            spin.duration = seconds
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            spinner.add(spin, forKey: "spin")
        }
        func twinkle() {
            let animation = CAKeyframeAnimation(keyPath: "transform.scale")
            animation.values = [1, 1, 0.78, 1]
            animation.keyTimes = [0, 0.9, 0.95, 1]
            animation.duration = 2.4
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            gradient.add(animation, forKey: "twinkle")
        }

        if let hop = Self.hop(for: mood, height: side / 12) { holder.add(hop, forKey: "hop") }

        switch mood {
        case .sleeping:
            gradient.add(Self.swing("transform.scale", from: 0.82, to: 0.9, over: 1.5), forKey: "breathe")
        case .resting:
            twinkle()
        case .thinking:
            turn(every: 1.6)
            gradient.add(Self.swing("transform.scale", from: 0.9, to: 1, over: 0.8), forKey: "breathe")
        case .working:
            turn(every: 0.6)
            gradient.add(Self.swing("transform.scale", from: 0.88, to: 1, over: 0.3), forKey: "breathe")
        case .waiting:
            twinkle()
        case .happy:
            turn(every: 0.75)
        }
    }

    /// Four points joined by curves that sweep in towards the centre.
    static func sparkle(in rect: CGRect) -> CGPath {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let pull = r * 0.2  // how far the curves stay out from the very centre
        let path = CGMutablePath()
        let tips = [CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x + r, y: c.y), CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y)]
        let bends = [CGPoint(x: c.x + pull, y: c.y + pull), CGPoint(x: c.x + pull, y: c.y - pull),
                     CGPoint(x: c.x - pull, y: c.y - pull), CGPoint(x: c.x - pull, y: c.y + pull)]
        path.move(to: tips[0])
        for i in 0..<4 { path.addQuadCurve(to: tips[(i + 1) % 4], control: bends[i]) }
        path.closeSubpath()
        return path
    }
}
