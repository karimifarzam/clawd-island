import SwiftUI
import UIKit

@main
struct ClawdIslandApp: App {
    @StateObject private var pairing = Pairing()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pairing)
                .preferredColorScheme(.light)
                .onOpenURL(perform: passOn)
        }
    }

    /// A tap on Clawd's Live Activity can only open this app, so it arrives here as
    /// clawdisland://open?to=<link> and goes straight on to the session on claude.ai, which opens
    /// in the Claude app if that takes claude.ai links, otherwise in Safari.
    private func passOn(_ url: URL) {
        guard url.scheme == ClawdActivityAttributes.ContentState.scheme, url.host == "open",
              let to = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "to" })?.value,
              let target = URL(string: to),
              ClawdActivityAttributes.ContentState.isSessionLink(target) else { return }
        UIApplication.shared.open(target)
    }
}

/// The whole app is one screen: what this is, how to pair it with the Mac, and a preview.
/// Day to day it never needs opening — the Mac starts Clawd in the island by itself.
struct ContentView: View {
    @EnvironmentObject private var pairing: Pairing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                island
                if !pairing.activitiesEnabled {
                    notice("Live Activities are off",
                           "Turn them on in Settings → Clawd Island → Live Activities, or Clawd has nowhere to appear.")
                }
                pairingSteps
                preview
            }
            .padding(.horizontal, 24)
            .padding(.top, 32)
            .padding(.bottom, 40)
        }
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        #if DEBUG
        .task {
            // For screenshots: `xcrun simctl launch booted <bundle id> -playPreview`, or
            // `… -previewStill resting -previewAgent codex` for one still that stays put.
            let defaults = UserDefaults.standard
            if ProcessInfo.processInfo.arguments.contains("-playPreview") { pairing.runPreview() }
            if let phase = defaults.string(forKey: "previewStill") {
                await pairing.showStill(phase, agent: defaults.string(forKey: "previewAgent") ?? "claude")
            }
        }
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Clawd Island")
                .font(.system(size: 40, weight: .semibold))
                .tracking(-0.8)
            Text("Live progress from Claude Code, Codex and Antigravity on your Mac, in this iPhone’s Dynamic Island.")
                .font(.system(size: 18))
                .foregroundStyle(Palette.graphite)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A still of what the island shows, drawn with the same views the Live Activity uses.
    private var island: some View {
        HStack(spacing: 0) {
            ClawdSprite(pose: .standing)
                .frame(width: 48, height: 36)
            Spacer(minLength: 24)
            StatusGlyph(state: .preview, size: 26)
        }
        .padding(.horizontal, 26)
        .frame(height: 64)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(Color.black))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The Dynamic Island with Clawd and a progress ring")
    }

    private var pairingSteps: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pair with your Mac")
                .font(.system(size: 22, weight: .semibold))

            step(1, "Copy this iPhone’s pairing code.")
            Button {
                pairing.copyPairingCode()
            } label: {
                Text(pairing.copied ? "Copied" : "Copy pairing code")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(pairing.pairingCode == nil ? Palette.graphite.opacity(0.35) : Color.black))
                    .foregroundStyle(.white)
            }
            .disabled(pairing.pairingCode == nil)

            if pairing.pairingCode == nil {
                Text("Waiting for iOS to issue a code. This takes a few seconds on first launch and needs an internet connection.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.graphite)
            }

            step(2, "On your Mac, right-click Clawd and choose Pair iPhone from Clipboard.")
            step(3, "That’s it. Clawd rests in the island and comes to life whenever Claude has been working for a little while, or needs you. Codex and Antigravity bring figures of their own. Tap him while he rests to open Claude Code.")
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("See it first")
                .font(.system(size: 22, weight: .semibold))
            Text("Plays a 25-second pretend session, ending with the figure at rest. Start it, then swipe up to the Home Screen to watch the island. Each play shows the next agent’s figure: \(pairing.previewAgent.name) is up next.")
                .font(.system(size: 16))
                .foregroundStyle(Palette.graphite)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                pairing.runPreview()
            } label: {
                Text(pairing.previewing ? "Playing…" : "Play preview")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .overlay(Capsule().stroke(Palette.ink.opacity(0.25), lineWidth: 1.5))
            }
            .disabled(pairing.previewing || !pairing.activitiesEnabled)
            if let problem = pairing.previewProblem {
                Text("The preview couldn’t start: \(problem)")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.graphite)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Palette.ink.opacity(0.07)))
            Text(text)
                .font(.system(size: 17))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func notice(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(body).font(.system(size: 15)).foregroundStyle(Palette.graphite)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.amber.opacity(0.22)))
    }
}
