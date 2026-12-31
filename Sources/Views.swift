import SwiftUI

/// Fills the (transparent, click-through) panel; the pill hangs from the top centre of it.
struct IslandRootView: View {
    @ObservedObject var model: IslandModel

    static let canvas = CGSize(width: 940, height: 460)

    var body: some View {
        VStack(spacing: 0) {
            PillView(model: model)
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { size in
                    model.pillSize = size
                }
                .padding(.top, model.metrics.topInset)
            Spacer(minLength: 0)
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .top)
    }
}

struct PillView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let metrics = model.metrics
        let mode = model.mode
        let compact = mode == .compact
        let inMenuBar = metrics.style == .menuBar
        let session = model.primary
        // Opened around the camera, the panel starts a little higher so the system island's outline sits inside it.
        let lift = inMenuBar ? 0 : min(4, metrics.topInset)
        let layout: BandRow.Layout = compact
            ? (inMenuBar || model.placement == .beside ? .beside : .inside)
            : (inMenuBar ? .openTrailing : .open)
        // A bubble beside the system's island keeps the system's height; over the camera the pill hangs lower.
        let bandHeight = metrics.pillHeight + (layout == .beside ? 0 : metrics.overhang)

        VStack(spacing: 0) {
            BandRow(session: session, agent: model.figure ?? .claude, mood: model.mood, layout: layout, gap: model.reservedWidth,
                    scale: metrics.scale, showsCount: !inMenuBar, showsStatus: model.showsStatus,
                    banner: compact ? model.banner : nil, bannerWidth: model.bannerWidth)
                .frame(height: bandHeight)
                .padding(.top, compact ? 0 : lift)
                .opacity(model.blinking ? 0.1 : 1)
                .animation(.easeInOut(duration: 0.16), value: model.blinking)
            if !compact {
                ExpandedContent(store: model.store, primary: session, full: mode == .full, resting: model.figure ?? .claude)
                    .transition(.opacity)
            }
        }
        .frame(width: model.pillWidth)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: compact ? bandHeight / 2 : (inMenuBar ? 20 : 28), style: .continuous))
        .shadow(color: .black.opacity(compact ? 0 : 0.35), radius: compact ? 0 : 16, y: compact ? 0 : 8)
        .contentShape(Rectangle())
        .onTapGesture {
            // A click goes to the session itself; with nothing going on, to Claude Code (or the
            // app of whichever agent is resting there).
            model.store.openShowing()
        }
        .offset(x: model.pillOffsetX, y: compact ? 0 : -lift)
        // Set to keep out of sight while no session is open, the island hides then.
        .opacity(model.isPresent ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: model.isPresent)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.showsStatus)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.system)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.banner)
    }
}

/// The strip level with the camera (or, on other displays, the menu bar): the agent's figure
/// (Clawd, a Codex pet, Gemini's sparkle) on one side, a status glyph on the other.
struct BandRow: View {
    enum Layout: Equatable {
        /// Inside the island: the two sit either side of the camera, as its wings.
        case inside
        /// One small bubble: beside the island while the system is using it, or in a menu bar.
        case beside
        /// Opened into the panel: they part around whatever the system is showing.
        case open
        /// Opened from a menu bar: they stay at the right-hand end, where the bubble was.
        case openTrailing
    }

    let session: Session?
    let agent: Agent
    let mood: Mood
    let layout: Layout
    /// Width kept clear in the middle for the system's island (unused beside it).
    let gap: CGFloat
    var scale: CGFloat = 1
    var showsCount = true
    /// Whether the status glyph shows. At rest the figure is on its own: compact, it has no
    /// right-hand side at all; opened, the glyph's place is kept but left empty.
    var showsStatus = true
    /// A session name to scroll through between Clawd and the status glyph.
    var banner: String?
    var bannerWidth: CGFloat = 150

    static func glyphWidth(scale: CGFloat, counts: Bool) -> CGFloat { (counts ? 40 : 20) * scale }
    static func bubbleWidth(scale: CGFloat, counts: Bool, status: Bool = true) -> CGFloat {
        guard status else { return ((12 + 32 + 12) * scale).rounded() }
        return ((12 + 32 + 8 + 8) * scale).rounded() + glyphWidth(scale: scale, counts: counts)
    }
    /// The figure's wing, on the left of the camera.
    static let wing: CGFloat = 12 + 32 + 8
    /// The two wings either side of the camera, without the gap between them.
    static let wings: CGFloat = wing * 2

    var body: some View {
        let open = layout == .open || layout == .openTrailing
        let name = Text(session?.name ?? "Clawd Island")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
            .lineLimit(1)
        let sprite = FigureView(agent: agent, mood: mood).frame(width: 32 * scale, height: 24 * scale)
        let glyph = TrailingIndicator(session: session, scale: scale, showsCount: showsCount, visible: showsStatus)
        // The figure alone in a bubble sits in the middle of it.
        let alone = layout == .beside && !showsStatus

        if layout == .openTrailing {
            HStack(spacing: 0) {
                name
                Spacer(minLength: 8)
                ElapsedLabel(session: session)
                sprite.padding(.leading, 12)
                glyph.padding(.leading, 8 * scale)
            }
            .padding(.leading, 20)
            .padding(.trailing, 8 * scale)
        } else {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    if open {
                        name.transition(.opacity)
                        Spacer(minLength: 6)
                    }
                    sprite
                }
                .padding(.leading, open ? 20 : 12 * scale)
                .padding(.trailing, (alone ? 12 : 8) * scale)
                .frame(maxWidth: open ? .infinity : nil, alignment: .trailing)

                Color.clear.frame(width: layout == .beside ? 0 : gap)

                if let banner, !open {
                    MarqueeText(text: banner, size: scale < 1 ? 11 : 12.5)
                        .frame(width: bannerWidth, height: 18)
                        .padding(layout == .inside ? .leading : .trailing, 8)
                        .transition(.opacity)
                }

                if open || showsStatus {
                    HStack(spacing: 0) {
                        glyph
                        if open {
                            Spacer(minLength: 6)
                            ElapsedLabel(session: session).transition(.opacity)
                        }
                    }
                    .padding(.leading, layout == .beside ? 0 : 8)
                    .padding(.trailing, open ? 20 : (layout == .inside ? 4 : 8 * scale))
                    .frame(maxWidth: open ? .infinity : nil, alignment: .leading)
                    .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - Compact indicators

struct TrailingIndicator: View {
    let session: Session?
    var scale: CGFloat = 1
    var showsCount = true
    /// Hidden, it keeps its place but draws nothing.
    var visible = true

    var body: some View {
        Group {
            if !visible {
                Color.clear
            } else if let s = session {
                switch s.phase {
                case .waiting:
                    AttentionBadge(scale: scale)
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17 * scale, weight: .semibold))
                        .foregroundStyle(Palette.green)
                case .thinking, .working:
                    if let progress = s.progress {
                        ProgressRing(progress: progress, label: showsCount ? "\(s.stepNumber)/\(s.total)" : nil,
                                     scale: scale, tint: Palette.accent(s.agent))
                    } else {
                        PixelDots(scale: scale, agent: s.agent)
                    }
                case .idle:
                    SleepZs(scale: scale)
                }
            } else {
                SleepZs(scale: scale)
            }
        }
        .frame(width: BandRow.glyphWidth(scale: scale, counts: showsCount), height: 24 * scale, alignment: .leading)
    }
}

struct ProgressRing: View {
    let progress: Double
    let label: String?
    var scale: CGFloat = 1
    var tint: Color = Palette.clawd

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 3 * scale)
                Circle()
                    .trim(from: 0, to: max(0.03, progress))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.5), value: progress)
            }
            .frame(width: 15 * scale, height: 15 * scale)
            if let label {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }
}

struct ElapsedLabel: View {
    let session: Session?

    var body: some View {
        Group {
            if let s = session, let start = s.turnStart {
                if let end = s.turnEnd {
                    Text(Session.format(end.timeIntervalSince(start)))
                } else if s.isActive {
                    Text(start, style: .timer)
                }
            }
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.55))
        .lineLimit(1)
    }
}

// MARK: - Expanded content

struct ExpandedContent: View {
    @ObservedObject var store: SessionStore
    let primary: Session?
    let full: Bool
    /// Whose figure rests in the island while nothing is going on.
    var resting: Agent = .claude

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = primary {
                // With the step list showing, the headline says what is happening this second.
                let listed = full && s.isBusy && !s.steps.isEmpty
                VStack(alignment: .leading, spacing: 3) {
                    Text(listed ? s.activityLine : s.headline)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(headlineColor(s))
                        .lineLimit(full ? 2 : 1)
                    Text(listed ? s.toolLine : s.subline)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let progress = s.progress {
                    PlanProgressBar(progress: s.phase == .done && s.completed == s.total ? 1 : progress,
                                    label: "\(s.completed) of \(s.total) done",
                                    tint: s.phase == .done ? Palette.green : Palette.accent(s.agent))
                    if full { StepList(steps: s.steps, accent: Palette.accent(s.agent)) }
                }
                let sessions = store.ordered
                if full && sessions.count > 1 {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                    SessionList(store: store, sessions: Array(sessions.prefix(5)), showing: s.id,
                                showsAgent: Set(sessions.map(\.agent)).count > 1)
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("All quiet")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Click to open \(resting.home). Progress shows up here when Claude Code, Codex or Antigravity gets to work.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            if full {
                Button("Show all agents") { store.showAgents?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headlineColor(_ s: Session) -> Color {
        switch s.phase {
        case .waiting: return Palette.amber
        case .done: return Palette.green
        default: return .white
        }
    }
}

struct PlanProgressBar: View {
    let progress: Double
    let label: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(tint)
                        .frame(width: max(6, proxy.size.width * progress))
                        .animation(.easeInOut(duration: 0.5), value: progress)
                }
            }
            .frame(height: 6)
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize()
        }
    }
}

struct StepList: View {
    let steps: [PlanStep]
    var accent: Color = Palette.clawd
    private let limit = 7

    var body: some View {
        let window = visible
        VStack(alignment: .leading, spacing: 7) {
            if window.lowerBound > 0 {
                more("\(window.lowerBound) earlier step\(window.lowerBound == 1 ? "" : "s") done")
            }
            ForEach(steps[window]) { step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    icon(step.status)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 14)
                    Text(step.title)
                        .font(.system(size: 12.5, weight: step.status == .inProgress ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(step.status == .inProgress ? 1 : (step.status == .completed ? 0.45 : 0.7)))
                        .lineLimit(1)
                }
            }
            if window.upperBound < steps.count {
                let rest = steps.count - window.upperBound
                more("\(rest) more to go")
            }
        }
    }

    /// Up to `limit` rows, kept around the step in flight.
    private var visible: Range<Int> {
        guard steps.count > limit else { return 0..<steps.count }
        let current = steps.firstIndex { $0.status == .inProgress } ?? steps.firstIndex { $0.status == .pending } ?? 0
        let start = min(max(0, current - 2), steps.count - limit)
        return start..<(start + limit)
    }

    private func more(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.4))
            .padding(.leading, 22)
    }

    @ViewBuilder
    private func icon(_ status: StepStatus) -> some View {
        switch status {
        case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green.opacity(0.8))
        case .inProgress: Image(systemName: "circle.inset.filled").foregroundStyle(accent)
        case .pending: Image(systemName: "circle").foregroundStyle(.white.opacity(0.3))
        }
    }
}

/// Every live session, when there is more than one. Clicking a row follows only that session;
/// clicking it again goes back to showing them all in turn.
struct SessionList: View {
    @ObservedObject var store: SessionStore
    let sessions: [Session]
    let showing: String
    /// With more than one kind of agent running, each row says whose session it is.
    var showsAgent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.followed == nil ? "Showing each session in turn. Click one to follow only it." : "Following one session. Click it again to show them all.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.bottom, 2)
            ForEach(sessions) { session in
                SessionRow(session: session, isShowing: session.id == showing, isFollowed: store.followed == session.id,
                           showsAgent: showsAgent)
                    .contentShape(Rectangle())
                    .onTapGesture { store.follow(session.id) }
            }
        }
    }
}

struct SessionRow: View {
    let session: Session
    let isShowing: Bool
    let isFollowed: Bool
    var showsAgent = false

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(session.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(isShowing ? 1 : 0.75))
                .lineLimit(1)
                .layoutPriority(1)
            if showsAgent {
                Text(session.agent.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.accent(session.agent))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Palette.accent(session.agent).opacity(0.18)))
                    .fixedSize()
            }
            Text(session.headline)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
            Spacer(minLength: 4)
            if session.total > 0 {
                Text("\(session.completed)/\(session.total)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
            }
            Image(systemName: isFollowed ? "pin.fill" : "pin")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isFollowed ? Palette.accent(session.agent) : .white.opacity(0.3))
                .accessibilityLabel(isFollowed ? "Following only this session" : "Follow only this session")
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch session.phase {
        case .waiting: return Palette.amber
        case .done: return Palette.green
        default: return Palette.accent(session.agent)
        }
    }
}
