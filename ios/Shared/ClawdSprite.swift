import SwiftUI

enum Palette {
    static let clawd = Color(red: 0.851, green: 0.467, blue: 0.341)
    static let green = Color(red: 0.36, green: 0.84, blue: 0.55)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.30)
    static let codex = Color(white: 0.9)
    static let antigravity = Color(red: 0.278, green: 0.588, blue: 0.890)
    static let paper = Color(red: 0.992, green: 0.992, blue: 0.988)
    static let ink = Color(red: 0.118, green: 0.114, blue: 0.106)
    static let graphite = Color(red: 0.439, green: 0.424, blue: 0.4)
}

/// One still of the 16×12 pixel Clawd — the same nine rectangles the Mac app animates.
/// A Live Activity can't run a looping animation, so on iPhone he changes pose each
/// time an update arrives instead.
struct ClawdPose: Equatable {
    enum Eyes { case open, shut, smiling }

    var lift = 0
    var squash = 0
    var eyes = Eyes.open
    var look = 0
    var legsA = 2
    var legsB = 2
    var armLeft = 0
    var armRight = 0
    var dim = false

    static let standing = ClawdPose()
    static let asleep = ClawdPose(squash: 1, eyes: .shut, dim: true)

    static func pose(for phase: ClawdActivityAttributes.ContentState.Phase, beat: Int) -> ClawdPose {
        let even = beat % 2 == 0
        switch phase {
        case .thinking:
            return ClawdPose(look: even ? -1 : 1)
        case .working:
            return even ? ClawdPose(legsA: 1, armLeft: 1) : ClawdPose(legsB: 1, armRight: 1)
        case .waiting:
            return ClawdPose(lift: 1, armRight: even ? 3 : 2)
        case .done:
            return ClawdPose(lift: 2, eyes: .smiling, armLeft: 2, armRight: 2)
        case .resting:
            return .asleep
        }
    }
}

struct ClawdSprite: View {
    var pose: ClawdPose = .standing

    var body: some View {
        ZStack {
            Figure(pose: pose).fill(Palette.clawd.opacity(pose.dim ? 0.72 : 1))
            EyeHoles(pose: pose).fill(Color.black)
        }
        .aspectRatio(16.0 / 12.0, contentMode: .fit)
        .accessibilityLabel("Claude")
    }

    /// Maps a rectangle in sprite pixels (y down from the top of a 16×12 grid) into `rect`.
    private static func cell(_ x: Int, _ y: Int, _ w: Int, _ h: Int, lift: Int, in rect: CGRect) -> CGRect {
        let px = min(rect.width / 16, rect.height / 12)
        let ox = rect.midX - px * 8
        let oy = rect.midY - px * 6
        return CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y - lift) * px, width: CGFloat(w) * px, height: CGFloat(h) * px)
    }

    private struct Figure: Shape {
        let pose: ClawdPose

        func path(in rect: CGRect) -> Path {
            var path = Path()
            let top = 2 + pose.squash
            func add(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
                path.addRect(ClawdSprite.cell(x, y, w, h, lift: pose.lift, in: rect))
            }
            add(2, top, 12, 10 - top)                       // torso
            add(0, 6 - pose.armLeft, 2, 2)                  // left arm
            add(14, 6 - pose.armRight, 2, 2)                // right arm
            add(3, 10, 1, pose.legsA)                       // legs
            add(5, 10, 1, pose.legsB)
            add(10, 10, 1, pose.legsA)
            add(12, 10, 1, pose.legsB)
            return path
        }
    }

    private struct EyeHoles: Shape {
        let pose: ClawdPose

        func path(in rect: CGRect) -> Path {
            var path = Path()
            let top = 4 + pose.squash
            for x in [4 + pose.look, 11 + pose.look] {
                let eye: CGRect
                switch pose.eyes {
                case .open: eye = ClawdSprite.cell(x, top, 1, 2, lift: pose.lift, in: rect)
                case .shut: eye = ClawdSprite.cell(x, top + 1, 1, 1, lift: pose.lift, in: rect)
                case .smiling: eye = ClawdSprite.cell(x, top, 1, 1, lift: pose.lift, in: rect)
                }
                path.addRect(eye)
            }
            return path
        }
    }
}

// MARK: - The other agents' figures

extension Palette {
    /// Each agent's colour, for its spinner and progress ring, as on the Mac.
    static func accent(_ agent: ClawdActivityAttributes.ContentState.Agent) -> Color {
        switch agent {
        case .claude: return clawd
        case .codex: return codex
        case .antigravity: return antigravity
        }
    }
}

/// The figure for a session's agent: Clawd for Claude Code, a little terminal for Codex, and
/// Gemini's sparkle for Antigravity. On the Mac, Codex shows your own pet; its picture can't
/// travel in a push, so the phone draws a terminal instead.
struct FigureSprite: View {
    let state: ClawdActivityAttributes.ContentState
    /// Dimmed and still: the Mac hasn't been heard from for a while.
    var asleep = false

    var body: some View {
        // Between turns the figure rests, as it does in the Mac's island.
        let sleeping = asleep || state.kind == .resting
        switch state.who {
        case .claude:
            ClawdSprite(pose: sleeping ? .asleep : ClawdPose.pose(for: state.kind, beat: state.beat))
        case .codex:
            CodexSprite(phase: state.kind, beat: state.beat, asleep: sleeping)
        case .antigravity:
            SparkleSprite(phase: state.kind, beat: state.beat, asleep: sleeping)
        }
    }
}

/// Codex, as a terminal window in Clawd's pixels (the same 16×12 grid): a ">" prompt and a
/// cursor that blinks while it thinks, types while it works, and turns into a check when done.
struct CodexSprite: View {
    var phase: ClawdActivityAttributes.ContentState.Phase = .thinking
    var beat = 0
    var asleep = false

    var body: some View {
        ZStack {
            Pixels(cells: Self.window, lift: lift).fill(Palette.codex.opacity(asleep ? 0.6 : 1))
            Pixels(cells: marks, lift: lift).fill(Color.black)
        }
        .aspectRatio(16.0 / 12.0, contentMode: .fit)
        .accessibilityLabel("Codex")
    }

    /// Hops up when it needs you, higher when it's done, as Clawd does.
    private var lift: Int {
        if asleep { return 0 }
        switch phase {
        case .waiting: return 1
        case .done: return 2
        default: return 0
        }
    }

    /// The window: a block with its corners taken off. Each cell is x, y, width, height.
    private static let window = [[2, 2, 12, 9], [1, 3, 14, 7]]
    private static let prompt = [[4, 4, 1, 1], [5, 5, 1, 1], [6, 6, 1, 1], [5, 7, 1, 1], [4, 8, 1, 1]]
    private static let check = [[3, 6, 1, 1], [4, 7, 1, 1], [5, 8, 1, 1], [6, 7, 1, 1], [7, 6, 1, 1], [8, 5, 1, 1], [9, 4, 1, 1]]

    private var marks: [[Int]] {
        if asleep { return Self.prompt }
        let even = beat % 2 == 0
        switch phase {
        case .thinking: return Self.prompt + (even ? [[8, 8, 3, 1]] : [])
        case .working: return Self.prompt + [[8, 8, even ? 2 : 5, 1]]
        case .waiting: return Self.prompt + [[8, 8, 3, 1]]
        case .done: return Self.check
        case .resting: return Self.prompt
        }
    }

    /// Rectangles on the 16×12 grid, y down from the top, drawn `lift` pixels higher.
    private struct Pixels: Shape {
        let cells: [[Int]]
        let lift: Int

        func path(in rect: CGRect) -> Path {
            let px = min(rect.width / 16, rect.height / 12)
            let origin = CGPoint(x: rect.midX - px * 8, y: rect.midY - px * 6)
            var path = Path()
            for cell in cells where cell.count == 4 {
                path.addRect(CGRect(x: origin.x + CGFloat(cell[0]) * px, y: origin.y + CGFloat(cell[1] - lift) * px,
                                    width: CGFloat(cell[2]) * px, height: CGFloat(cell[3]) * px))
            }
            return path
        }
    }
}

/// Gemini's four-pointed sparkle, in its blue-to-violet gradient, for Antigravity. It can't
/// spin on the phone, so it turns an eighth with every update while Antigravity works.
struct SparkleSprite: View {
    var phase: ClawdActivityAttributes.ContentState.Phase = .thinking
    var beat = 0
    var asleep = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            Sparkle()
                .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.47, blue: 0.96),
                                              Color(red: 0.45, green: 0.45, blue: 0.90),
                                              Color(red: 0.72, green: 0.45, blue: 0.82)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: side, height: side)
                .rotationEffect(.degrees(turn))
                .scaleEffect(size)
                .offset(y: -side * rise)
                .opacity(asleep ? 0.6 : 1)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(16.0 / 12.0, contentMode: .fit)
        .accessibilityLabel("Antigravity")
    }

    private var even: Bool { beat % 2 == 0 }

    private var turn: Double {
        guard !asleep else { return 0 }
        return phase == .working && !even ? 45 : 0
    }

    private var size: CGFloat {
        if asleep { return 0.8 }
        switch phase {
        case .thinking: return even ? 0.82 : 0.94
        case .working: return 0.94
        case .waiting: return even ? 0.94 : 0.84
        case .done: return 1
        case .resting: return 0.8
        }
    }

    /// How far it has hopped, as a share of its size.
    private var rise: CGFloat {
        if asleep { return 0 }
        switch phase {
        case .waiting: return 0.08
        case .done: return 0.12
        default: return 0
        }
    }

    /// Four points joined by curves that sweep in towards the centre.
    private struct Sparkle: Shape {
        func path(in rect: CGRect) -> Path {
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r = min(rect.width, rect.height) / 2
            let pull = r * 0.2
            let tips = [CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x + r, y: c.y), CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x - r, y: c.y)]
            let bends = [CGPoint(x: c.x + pull, y: c.y - pull), CGPoint(x: c.x + pull, y: c.y + pull),
                         CGPoint(x: c.x - pull, y: c.y + pull), CGPoint(x: c.x - pull, y: c.y - pull)]
            var path = Path()
            path.move(to: tips[0])
            for i in 0..<4 { path.addQuadCurve(to: tips[(i + 1) % 4], control: bends[i]) }
            path.closeSubpath()
            return path
        }
    }
}

/// The status glyph that sits opposite the figure: a step ring, the turn's running clock, "!" or a
/// check. Nothing at all while the figure rests between turns.
struct StatusGlyph: View {
    let state: ClawdActivityAttributes.ContentState
    var size: CGFloat = 18
    var showsCount = true

    var body: some View {
        switch state.kind {
        case .waiting:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Palette.amber)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Palette.green)
        case .thinking, .working:
            if let progress = state.progress {
                let line = size * 0.19
                HStack(spacing: size * 0.13) {
                    // Drawn inside the frame: a stroke centred on the outline would spill half its
                    // width over the frame's edge, and the island cuts off whatever does.
                    ZStack {
                        Circle().inset(by: line / 2).stroke(Color.white.opacity(0.2), lineWidth: line)
                        Circle().inset(by: line / 2)
                            .trim(from: 0, to: max(0.03, progress))
                            .stroke(Palette.accent(state.who), style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: size * 0.82 + line, height: size * 0.82 + line)
                    if showsCount {
                        Text(state.stepLabel)
                            .font(.system(size: size * 0.62, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            } else if let start = state.startDate {
                RunningClock(start: start, size: size * 0.82, tint: Palette.accent(state.who))
            } else {
                HStack(spacing: size * 0.16) {
                    ForEach(0..<3, id: \.self) { i in
                        Rectangle()
                            .fill(Palette.accent(state.who).opacity(i == state.beat % 3 ? 1 : 0.3))
                            .frame(width: size * 0.22, height: size * 0.22)
                    }
                }
            }
        case .resting:
            EmptyView()
        }
    }
}

/// How long the turn has been running, ticking every second. A Live Activity can't loop an
/// animation, but it does keep a timer going between updates, so this is what shows the agent
/// is at work while nothing new arrives. On the Mac, a spinner does that.
struct RunningClock: View {
    let start: Date
    var size: CGFloat = 14
    var tint = Palette.clawd

    var body: some View {
        // A timer is laid out as wide as it could ever get, which would stretch the island. A
        // stand-in of the width it needs sets the frame instead, with an hour's digits once the
        // turn is getting on for one.
        Text(Date().timeIntervalSince(start) < 50 * 60 ? "00:00" : "0:00:00")
            .hidden()
            .overlay(alignment: .trailing) {
                // A Mac clock a little ahead of the phone's would otherwise count down first.
                Text(min(start, Date()), style: .timer)
                    .multilineTextAlignment(.trailing)
            }
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint)
    }
}
