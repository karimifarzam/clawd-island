import SwiftUI

/// Fills the (transparent, click-through) panel; the pill hangs from the top centre of it.
struct IslandRootView: View {
    @ObservedObject var model: IslandModel

    static let canvas = CGSize(width: 760, height: 460)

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
        let session = model.primary
        // Opened, the panel starts a little higher so the system island's outline sits inside it.
        let lift = min(4, metrics.topInset)
        let layout: BandRow.Layout = !compact ? .open : (model.placement == .beside ? .beside : .inside)
        let gap = model.reservedWidth
        let width: CGFloat = switch layout {
        case .beside: BandRow.bubbleWidth
        case .inside: BandRow.wings + gap
        case .open: max(Self.panelWidth, gap + 240)
        }

        VStack(spacing: 0) {
            BandRow(session: session, mood: model.mood, layout: layout, gap: gap)
                .frame(height: metrics.pillHeight)
                .padding(.top, compact ? 0 : lift)
            if !compact {
                ExpandedContent(primary: session, others: model.others, full: mode == .full)
                    .transition(.opacity)
            }
        }
        .frame(width: width)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: compact ? metrics.pillHeight / 2 : 28, style: .continuous))
        .shadow(color: .black.opacity(compact ? 0 : 0.35), radius: compact ? 0 : 16, y: compact ? 0 : 8)
        .contentShape(Rectangle())
        .onTapGesture { model.pinned.toggle() }
        .offset(x: model.pillOffsetX, y: compact ? 0 : -lift)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.system)
    }

    static let panelWidth: CGFloat = 440
}

/// The strip level with the camera: Clawd on one side, a status glyph on the other.
struct BandRow: View {
    enum Layout: Equatable {
        /// Inside the island: the two sit either side of the camera, as its wings.
        case inside
        /// The system is using the island: the two share a bubble just beside it.
        case beside
        /// Opened into the panel: they part around whatever the system is showing.
        case open
    }

    let session: Session?
    let mood: Mood
    let layout: Layout
    /// Width kept clear in the middle for the system's island (unused beside it).
    let gap: CGFloat

    static let bubbleWidth: CGFloat = 12 + 32 + 8 + 40 + 8
    static let wings: CGFloat = (12 + 32 + 8) * 2

    var body: some View {
        let open = layout == .open
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                if open {
                    Text(session?.project ?? "Clawd")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .transition(.opacity)
                    Spacer(minLength: 6)
                }
                ClawdView(mood: mood)
                    .frame(width: 32, height: 24)
            }
            .padding(.leading, open ? 20 : 12)
            .padding(.trailing, 8)
            .frame(maxWidth: open ? .infinity : nil, alignment: .trailing)

            Color.clear.frame(width: layout == .beside ? 0 : gap)

            HStack(spacing: 0) {
                TrailingIndicator(session: session)
                if open {
                    Spacer(minLength: 6)
                    ElapsedLabel(session: session)
                        .transition(.opacity)
                }
            }
            .padding(.leading, layout == .beside ? 0 : 8)
            .padding(.trailing, open ? 20 : (layout == .inside ? 4 : 8))
            .frame(maxWidth: open ? .infinity : nil, alignment: .leading)
        }
    }
}

// MARK: - Compact indicators

struct TrailingIndicator: View {
    let session: Session?

    var body: some View {
        Group {
            if let s = session {
                switch s.phase {
                case .waiting:
                    AttentionBadge()
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.green)
                case .thinking, .working:
                    if let progress = s.progress {
                        ProgressRing(progress: progress, label: "\(s.stepNumber)/\(s.total)")
                    } else {
                        PixelDots()
                    }
                case .idle:
                    SleepZs()
                }
            } else {
                SleepZs()
            }
        }
        .frame(width: 40, height: 24, alignment: .leading)
    }
}

struct ProgressRing: View {
    let progress: Double
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.03, progress))
                    .stroke(Palette.clawd, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.5), value: progress)
            }
            .frame(width: 15, height: 15)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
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
    let primary: Session?
    let others: [Session]
    let full: Bool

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
                                    tint: s.phase == .done ? Palette.green : Palette.clawd)
                    if full { StepList(steps: s.steps) }
                }
                if full && !others.isEmpty {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(others) { SessionRow(session: $0) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Clawd is napping")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Progress shows up here when Claude gets to work.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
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
        case .inProgress: Image(systemName: "circle.inset.filled").foregroundStyle(Palette.clawd)
        case .pending: Image(systemName: "circle").foregroundStyle(.white.opacity(0.3))
        }
    }
}

/// One line for each other live session.
struct SessionRow: View {
    let session: Session

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(session.project)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .layoutPriority(1)
            Text(session.headline)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            Spacer(minLength: 4)
            if session.total > 0 {
                Text("\(session.completed)/\(session.total)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private var color: Color {
        switch session.phase {
        case .waiting: return Palette.amber
        case .done: return Palette.green
        default: return Palette.clawd
        }
    }
}
