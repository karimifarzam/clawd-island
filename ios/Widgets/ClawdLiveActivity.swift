import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ClawdWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClawdLiveActivity()
    }
}

/// Clawd on iPhone, or Codex's or Antigravity's figure: in the Dynamic Island while the agent
/// works, and on the Lock Screen. In the island the figure keeps to the left, with nothing on the
/// right; the step, progress and clock are in the expanded island. Between turns the figure rests
/// there. With several sessions open on the Mac, the expanded island and the Lock Screen say so,
/// and a tap opens the app's list of them. With just the one, a tap goes to that session.
struct ClawdLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClawdActivityAttributes.self) { context in
            LockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.state.tapURL)
        } dynamicIsland: { context in
            let state = context.state
            let accent = Palette.accent(state.who)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    FigureSprite(state: state)
                        .frame(width: 48, height: 36)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(state: state)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.project)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Summary(state: state)
                        if let progress = state.progress {
                            PlanBar(progress: progress, done: state.stepsDone, total: state.stepsTotal, finished: state.kind == .done, tint: accent)
                        }
                        if let line = state.sessionsLine {
                            SessionsLink(line: line)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                FigureSprite(state: state)
                    .frame(width: 24, height: 18)
                    .padding(.leading, 2)
            } compactTrailing: {
                // Nothing, so the island grows to the left, where the figure is. iOS still keeps a
                // sliver of black on the right; that's its minimum, and margins don't change it.
                EmptyView()
            } minimal: {
                FigureSprite(state: state)
                    .frame(width: 20, height: 15)
            }
            .keylineTint(state.kind == .waiting ? Palette.amber : accent)
            .widgetURL(state.tapURL)
        }
    }
}

// MARK: - Pieces

/// Headline and second line, coloured by what the agent needs.
private struct Summary: View {
    let state: ClawdActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.headline)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
            if !state.detail.isEmpty {
                Text(state.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var color: Color {
        switch state.kind {
        case .waiting: return Palette.amber
        case .done: return Palette.green
        default: return .white
        }
    }
}

/// A running clock while the agent works; the total once it's done.
private struct Elapsed: View {
    let state: ClawdActivityAttributes.ContentState

    var body: some View {
        if state.kind == .done, state.finishedAfter > 0 {
            Text(state.durationText).monospacedDigit()
        } else if let start = state.startDate {
            Text(start, style: .timer)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 64, alignment: .trailing)
        }
    }
}

private struct PlanBar: View {
    let progress: Double
    let done: Int
    let total: Int
    let finished: Bool
    var tint = Palette.clawd

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(finished ? Palette.green : tint)
                        .frame(width: max(6, proxy.size.width * progress))
                }
            }
            .frame(height: 6)
            Text("\(done) of \(total) done")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize()
        }
    }
}

/// "3 sessions · 1 needs you ›": opens the app's list of everything open on the Mac.
private struct SessionsLink: View {
    let line: String

    var body: some View {
        Link(destination: ClawdActivityAttributes.ContentState.sessionsURL) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack")
                Text(line)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct LockScreenView: View {
    let state: ClawdActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                FigureSprite(state: state, asleep: isStale)
                    .frame(width: 56, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(state.project)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if isStale {
                            Text("No recent update")
                        } else {
                            Elapsed(state: state)
                        }
                    }
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                    Summary(state: state)
                }
                if state.kind == .waiting || state.kind == .done {
                    StatusGlyph(state: state, size: 24)
                }
            }
            if let progress = state.progress {
                PlanBar(progress: progress, done: state.stepsDone, total: state.stepsTotal, finished: state.kind == .done,
                        tint: Palette.accent(state.who))
            }
            if let line = state.sessionsLine {
                SessionsLink(line: line)
            }
        }
        .padding(16)
        .opacity(isStale ? 0.7 : 1)
    }
}
