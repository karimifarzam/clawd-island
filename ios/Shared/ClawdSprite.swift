import SwiftUI

enum Palette {
    static let clawd = Color(red: 0.851, green: 0.467, blue: 0.341)
    static let green = Color(red: 0.36, green: 0.84, blue: 0.55)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.30)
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

/// The status glyph that sits opposite Clawd: a step ring, a spinner of dots, "!" or a check.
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
                HStack(spacing: size * 0.22) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: size * 0.19)
                        Circle()
                            .trim(from: 0, to: max(0.03, progress))
                            .stroke(Palette.clawd, style: StrokeStyle(lineWidth: size * 0.19, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: size * 0.82, height: size * 0.82)
                    if showsCount {
                        Text(state.stepLabel)
                            .font(.system(size: size * 0.62, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            } else {
                HStack(spacing: size * 0.16) {
                    ForEach(0..<3, id: \.self) { i in
                        Rectangle()
                            .fill(Palette.clawd.opacity(i == state.beat % 3 ? 1 : 0.3))
                            .frame(width: size * 0.22, height: size * 0.22)
                    }
                }
            }
        }
    }
}
