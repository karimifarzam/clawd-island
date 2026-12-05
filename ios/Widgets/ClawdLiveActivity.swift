import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ClawdWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClawdLiveActivity()
    }
}

/// Clawd on iPhone: in the Dynamic Island while Claude works, and on the Lock Screen.
struct ClawdLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClawdActivityAttributes.self) { context in
            LockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.state.tapURL)
        } dynamicIsland: { context in
            let state = context.state
            let pose = ClawdPose.pose(for: state.kind, beat: state.beat)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ClawdSprite(pose: pose)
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
                            PlanBar(progress: progress, done: state.stepsDone, total: state.stepsTotal, finished: state.kind == .done)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                ClawdSprite(pose: pose)
                    .frame(width: 24, height: 18)
                    .padding(.leading, 2)
            } compactTrailing: {
                StatusGlyph(state: state, size: 17)
                    .padding(.trailing, 2)
            } minimal: {
                ClawdSprite(pose: pose)
                    .frame(width: 20, height: 15)
            }
            .keylineTint(state.kind == .waiting ? Palette.amber : Palette.clawd)
            .widgetURL(state.tapURL)
        }
    }
}

// MARK: - Pieces

/// Headline and second line, coloured by what Claude needs.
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

/// A running clock while Claude works; the total once it's done.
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

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(finished ? Palette.green : Palette.clawd)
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

private struct LockScreenView: View {
    let state: ClawdActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ClawdSprite(pose: isStale ? .asleep : ClawdPose.pose(for: state.kind, beat: state.beat))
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
                PlanBar(progress: progress, done: state.stepsDone, total: state.stepsTotal, finished: state.kind == .done)
            }
        }
        .padding(16)
        .opacity(isStale ? 0.7 : 1)
    }
}
