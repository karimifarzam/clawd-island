import ActivityKit
import SwiftUI

/// What the Mac last said about its sessions.
///
/// Nothing reaches the app from the Mac directly. The Mac pushes to the Live Activity it keeps
/// on this iPhone, listing every session open there in each push, and the app reads the
/// activity's latest content. The last word is kept, so the list is there at launch, marked
/// with how old it is.
@MainActor
final class MacFeed: ObservableObject {
    struct Report: Codable, Equatable {
        var machine: String
        var state: ClawdActivityAttributes.ContentState
        /// When the Mac sent it (or, from an older Mac, when this app first saw it).
        var heard: Date
    }

    @Published private(set) var report: Report?
    /// The Mac's activity is on this iPhone and up to date. False once it has ended, or gone stale
    /// because updates stopped coming (the Mac asleep or offline).
    @Published private(set) var live = false

    private var watched: Set<String> = []
    /// Where the last report is kept. Its being there at all says the Mac has reached this iPhone.
    static let saved = "macReport"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.saved),
           let report = try? JSONDecoder().decode(Report.self, from: data) {
            self.report = report
        }
        // The Mac starts a fresh activity for each long turn: pick each one up as it arrives.
        Task { [weak self] in
            for await activity in Activity<ClawdActivityAttributes>.activityUpdates {
                self?.watch(activity)
            }
        }
        refresh()
    }

    /// Reads the activities afresh: at launch, back in the foreground, and with every update.
    func refresh() {
        let all = Activity<ClawdActivityAttributes>.activities.filter(Self.isFromMac)
        for activity in all where !watched.contains(activity.id) { watch(activity) }
        let current = all.filter { $0.activityState == .active || $0.activityState == .stale }
        guard let latest = current.max(by: { ($0.content.state.sentAt ?? 0) < ($1.content.state.sentAt ?? 0) }) else {
            live = false
            return
        }
        let state = latest.content.state
        let heard = state.sentAt.map { Date(timeIntervalSince1970: $0) }
            ?? report.flatMap { $0.state == state ? $0.heard : nil } ?? Date()
        let fresh = Report(machine: latest.attributes.machine, state: state, heard: heard)
        live = latest.activityState == .active
        guard fresh != report else { return }
        report = fresh
        if let data = try? JSONEncoder().encode(fresh) { UserDefaults.standard.set(data, forKey: Self.saved) }
    }

    private func watch(_ activity: Activity<ClawdActivityAttributes>) {
        guard Self.isFromMac(activity), watched.insert(activity.id).inserted else { return }
        Task { [weak self] in
            for await _ in activity.contentUpdates { self?.refresh() }
        }
        Task { [weak self] in
            for await _ in activity.activityStateUpdates { self?.refresh() }
        }
        refresh()
    }

    /// The app's own preview plays in the island too, but it isn't news from the Mac.
    private static func isFromMac(_ activity: Activity<ClawdActivityAttributes>) -> Bool {
        activity.attributes.machine != Pairing.previewName
    }
}

// MARK: - The list

/// Every session open on the Mac, as it last said: who is at work on what, how far through
/// their plan, who needs you, and who has finished.
struct SessionsBoard: View {
    let report: MacFeed.Report
    let live: Bool

    private var state: ClawdActivityAttributes.ContentState { report.state }

    /// The sessions, most pressing first. From an older Mac, which sends no list, just the session
    /// the island shows.
    private var sessions: [SessionSummary] {
        if let list = state.sessions { return list.sorted(by: SessionSummary.pressingFirst) }
        guard state.kind != .resting else { return [] }
        return [SessionSummary(id: "island", agent: state.who.rawValue, phase: state.phase, name: state.project,
                               headline: state.headline, detail: state.detail, stepsDone: state.stepsDone,
                               stepsTotal: state.stepsTotal, startedAt: state.startedAt,
                               finishedAfter: state.finishedAfter, link: state.link)]
    }

    var body: some View {
        let sessions = self.sessions
        let firstOpen = sessions.first { !$0.stepTitles.isEmpty && !$0.isIdle }?.id
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Sessions")
                    .font(.system(size: 40, weight: .semibold))
                    .tracking(-0.8)
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    Text(heardLine)
                        .font(.system(size: 16))
                        .foregroundStyle(live ? Palette.graphite : Palette.amberInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if sessions.count > 1 { Tally(sessions: sessions) }
            if sessions.isEmpty {
                quiet
            } else {
                ForEach(sessions) { session in
                    SessionCard(session: session, live: live, heard: report.heard, expanded: session.id == firstOpen)
                }
            }
            if let more = state.moreSessions, more > 0 {
                Text("And \(more) more open on \(report.machine).")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.graphite)
            }
            Link(destination: URL(string: "https://claude.ai/code")!) {
                Text("Open Claude Code")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .overlay(Capsule().stroke(Palette.ink.opacity(0.25), lineWidth: 1.5))
            }
            .padding(.top, 4)
        }
    }

    private var heardLine: String {
        let ago = Self.ago(report.heard)
        return live ? "On \(report.machine) · updated \(ago)"
            : "Last heard from \(report.machine) \(ago). It sends news again when a session next gets to work."
    }

    static func ago(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 10 ? "just now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }

    private var quiet: some View {
        HStack(spacing: 14) {
            FigureTile(session: SessionSummary(id: "rest", agent: state.who.rawValue, phase: "idle", name: "", headline: "", detail: ""),
                       moving: false)
            VStack(alignment: .leading, spacing: 3) {
                Text("Nothing open right now")
                    .font(.system(size: 17, weight: .semibold))
                Text("Sessions on \(report.machine) appear here as they start.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.graphite)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Card())
    }
}

/// How many sessions are in each state, at a glance.
private struct Tally: View {
    let sessions: [SessionSummary]

    var body: some View {
        let waiting = sessions.filter(\.needsYou).count
        let busy = sessions.filter(\.isBusy).count
        let done = sessions.filter(\.isDone).count
        let idle = sessions.filter(\.isIdle).count
        Flow(spacing: 8) {
            if waiting > 0 { chip("\(waiting) need\(waiting == 1 ? "s" : "") you", Palette.amber) }
            if busy > 0 { chip("\(busy) working", Palette.clawd) }
            if done > 0 { chip("\(done) done", Palette.green) }
            if idle > 0 { chip("\(idle) idle", Palette.graphite.opacity(0.45)) }
        }
    }

    private func chip(_ text: String, _ dot: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(text).font(.system(size: 14, weight: .medium))
        }
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(Capsule().fill(Palette.ink.opacity(0.05)))
        .fixedSize()
    }
}

/// Its children in rows, each at its own size, starting a new row when one is full.
private struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(of: subviews, across: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(of: subviews, across: bounds.width) {
            var x = bounds.minX
            for i in row.members {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(of subviews: Subviews, across width: CGFloat) -> [(members: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(members: [Int], width: CGFloat, height: CGFloat)] = []
        var members: [Int] = [], x: CGFloat = 0, height: CGFloat = 0
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !members.isEmpty && x + spacing + size.width > width {
                rows.append((members, x, height))
                members = []
                x = 0
                height = 0
            }
            x += (members.isEmpty ? 0 : spacing) + size.width
            height = max(height, size.height)
            members.append(i)
        }
        if !members.isEmpty { rows.append((members, x, height)) }
        return rows
    }
}

// MARK: - One session

struct SessionCard: View {
    let session: SessionSummary
    /// The list is up to date: clocks run. Otherwise they stop where the Mac last left them.
    let live: Bool
    let heard: Date
    @State private var expanded: Bool

    init(session: SessionSummary, live: Bool, heard: Date, expanded: Bool = false) {
        self.session = session
        self.live = live
        self.heard = heard
        _expanded = State(initialValue: expanded)
    }

    @Environment(\.openURL) private var openURL

    /// A tap on the card opens and closes its list of tasks. A session in Claude's cloud has a
    /// button of its own underneath, to go to it on claude.ai (in the Claude app, if that takes
    /// claude.ai links).
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                summary
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardPress())
            .accessibilityHint(expanded ? "Hides its tasks" : "Shows its tasks")

            if expanded {
                TaskList(session: session)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }

            if let url = session.sessionURL {
                Rectangle().fill(Palette.ink.opacity(0.08)).frame(height: 1)
                Button { openURL(url) } label: {
                    HStack {
                        Text("Open in Claude")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 15, weight: .medium))
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardPress())
                .accessibilityHint("Opens this session on claude.ai")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Card(highlight: session.needsYou ? Palette.amber : nil))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                FigureTile(session: session, moving: live)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(session.name.isEmpty ? session.who.name : session.name)
                            .font(.system(size: 17, weight: .semibold))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        PhaseTag(session: session)
                    }
                    HStack(spacing: 8) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(meta(now: context.date))
                                .font(.system(size: 14))
                                .monospacedDigit()
                                .foregroundStyle(Palette.graphite)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.graphite)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                }
            }

            if session.isBusy || session.needsYou {
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.headline)
                        .font(.system(size: 16, weight: session.needsYou ? .semibold : .medium))
                        .foregroundStyle(session.needsYou ? Palette.amberInk : Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if !session.detail.isEmpty {
                        Text(session.detail)
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.graphite)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } else if session.isDone, !session.detail.isEmpty {
                Text(session.detail)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.greenInk)
                    .multilineTextAlignment(.leading)
            }

            if let progress = session.progress, !session.isIdle || expanded {
                planBar(progress)
            }
        }
    }

    /// Folder, agent, and the time that matters for where it is: how long it has been at work,
    /// waited for you, or been quiet, or when it finished.
    private func meta(now: Date) -> String {
        var parts: [String] = []
        if let folder = session.folder, !folder.isEmpty { parts.append(folder) }
        parts.append(session.who.name)
        let until = live ? now : heard
        if session.isBusy, let start = session.startDate {
            parts.append(Self.duration(until.timeIntervalSince(start)))
        } else if session.needsYou, let since = session.sinceDate {
            parts.append("waiting \(Self.duration(until.timeIntervalSince(since)))")
        } else if session.isDone, let end = session.finishDate {
            parts.append("\(Self.duration(now.timeIntervalSince(end))) ago")
        } else if session.isIdle, let since = session.sinceDate {
            parts.append("quiet \(Self.duration(until.timeIntervalSince(since)))")
        }
        return parts.joined(separator: " · ")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        if s < 86400 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        return "\(s / 86400)d"
    }

    private func planBar(_ progress: Double) -> some View {
        let finished = session.stepsDone >= session.stepsTotal && !session.isBusy
        return HStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.ink.opacity(0.08))
                    Capsule().fill(finished ? Palette.green : Palette.onPaper(session.who))
                        .frame(width: max(6, proxy.size.width * progress))
                }
            }
            .frame(height: 6)
            Text("\(session.stepsDone) of \(session.stepsTotal) done")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.graphite)
                .fixedSize()
        }
    }
}

/// Every task in the session's plan, and where it has got to. If the Mac had no room to send them
/// all, those around the one in flight, with how many come before and after.
private struct TaskList: View {
    let session: SessionSummary

    var body: some View {
        let steps = session.steps
        let after = session.stepsTotal - session.firstStep - steps.count
        VStack(alignment: .leading, spacing: 8) {
            if steps.isEmpty {
                note(session.stepsTotal > 0
                    ? "Your Mac had no room for these tasks in its last update. They come back when fewer sessions are open."
                    : "\(session.who.name) hasn’t made a task list in this session.")
            } else {
                if session.firstStep > 0 {
                    note("\(session.firstStep) earlier task\(session.firstStep == 1 ? "" : "s") not shown")
                }
                ForEach(steps.indices, id: \.self) { i in
                    let step = steps[i]
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: Self.symbol(step.mark))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Self.tint(step.mark, session.who))
                            .frame(width: 18)
                        Text(step.title)
                            .font(.system(size: 15, weight: step.mark == "i" ? .semibold : .regular))
                            .foregroundStyle(step.mark == "c" ? Palette.graphite : Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(step.title), \(Self.spoken(step.mark))")
                }
                if after > 0 {
                    note("\(after) later task\(after == 1 ? "" : "s") not shown")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(0.035)))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.graphite)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func spoken(_ mark: Character) -> String {
        switch mark {
        case "c": return "done"
        case "i": return "in progress"
        default: return "to do"
        }
    }

    private static func symbol(_ mark: Character) -> String {
        switch mark {
        case "c": return "checkmark.circle.fill"
        case "i": return "circle.lefthalf.filled"
        default: return "circle"
        }
    }

    private static func tint(_ mark: Character, _ agent: SessionSummary.Agent) -> Color {
        switch mark {
        case "c": return Palette.greenInk
        case "i": return Palette.onPaper(agent)
        default: return Palette.graphite.opacity(0.5)
        }
    }
}

/// "Needs you", "Working", "Done": where the session is, in a word.
private struct PhaseTag: View {
    let session: SessionSummary

    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(fill))
            .fixedSize()
    }

    private var label: String {
        switch session.phase {
        case "waiting": return "Needs you"
        case "thinking": return "Thinking"
        case "working": return "Working"
        case "done": return "Done"
        default: return "Idle"
        }
    }

    private var ink: Color {
        if session.needsYou { return Palette.amberInk }
        if session.isDone { return Palette.greenInk }
        if session.isBusy { return Palette.onPaper(session.who) }
        return Palette.graphite
    }

    private var fill: Color {
        if session.needsYou { return Palette.amber.opacity(0.25) }
        if session.isDone { return Palette.green.opacity(0.2) }
        if session.isBusy { return Palette.onPaper(session.who).opacity(0.12) }
        return Palette.ink.opacity(0.06)
    }
}

/// The session's figure on a scrap of the island's black: it walks, thinks and hops as it does
/// there, and sleeps while the session is quiet.
struct FigureTile: View {
    let session: SessionSummary
    let moving: Bool

    var body: some View {
        Group {
            if moving && (session.isBusy || session.needsYou) {
                TimelineView(.periodic(from: .now, by: 0.6)) { context in
                    FigureSprite(state: session.figureState(beat: Int(context.date.timeIntervalSinceReferenceDate / 0.6)))
                }
            } else {
                FigureSprite(state: session.figureState(beat: 0), asleep: !moving && !session.isDone)
            }
        }
        .frame(width: 38, height: 29)
        .frame(width: 56, height: 56)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black))
        .accessibilityHidden(true)
    }
}

/// A card's buttons dim a little under the finger.
private struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

private struct Card: View {
    var highlight: Color? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(highlight ?? Palette.ink.opacity(0.08), lineWidth: highlight == nil ? 1 : 2)
            )
            .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
    }
}

extension Palette {
    /// Amber and green dark enough to read as text on white.
    static let amberInk = Color(red: 0.64, green: 0.40, blue: 0.0)
    static let greenInk = Color(red: 0.12, green: 0.52, blue: 0.29)

    /// Each agent's colour, made to show on the app's white (Codex's is nearly white in the island).
    static func onPaper(_ agent: ClawdActivityAttributes.ContentState.Agent) -> Color {
        switch agent {
        case .claude: return clawd
        case .codex: return ink
        case .antigravity: return antigravity
        }
    }
}
