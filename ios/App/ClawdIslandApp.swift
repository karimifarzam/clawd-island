import SwiftUI
import UIKit

/// What iOS tells the app outside any screen: its push token, and the Mac's silent pushes.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // In a background launch no screen is made, and iOS issues the pairing code only to an
        // app that is listening for it.
        _ = Pairing.shared
        application.registerForRemoteNotifications()  // silent pushes need no permission
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Pairing.shared.tookWake(deviceToken)
    }

    /// The Mac asking, with a silent push, for this iPhone's pairing code and whether its
    /// activity is showing. iOS allows the app about half a minute.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        NSLog("Clawd Island: the Mac asked for this iPhone's pairing code")
        Task { @MainActor in
            await Pairing.shared.answerMac()
            completionHandler(.newData)
        }
    }
}

@main
struct ClawdIslandApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var pairing = Pairing.shared
    @StateObject private var feed = MacFeed()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pairing)
                .environmentObject(feed)
                .preferredColorScheme(.light)
                .onOpenURL(perform: passOn)
        }
    }

    /// A tap on Clawd's Live Activity can only open this app. With one session open it arrives
    /// here as clawdisland://open?to=<link>, and goes straight on to the session on claude.ai, which
    /// opens in the Claude app if that takes claude.ai links, otherwise in Safari. With more, it is
    /// clawdisland://sessions, which needs nothing done: the list is the app's first screen.
    private func passOn(_ url: URL) {
        guard url.scheme == ClawdActivityAttributes.ContentState.scheme, url.host == "open",
              let to = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "to" })?.value,
              let target = URL(string: to),
              ClawdActivityAttributes.ContentState.isSessionLink(target) else { return }
        UIApplication.shared.open(target)
    }
}

/// The whole app is one screen. Once the Mac has been heard from, it lists every session open
/// there; pairing and the preview fold away underneath. Before that, it's what this is, how to
/// pair it with the Mac, and a preview.
struct ContentView: View {
    @EnvironmentObject private var pairing: Pairing
    @EnvironmentObject private var feed: MacFeed
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsSetup = false

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if pairing.needsPairingAgain {
                        if pairing.sentNewCode { newCodeSent } else { pairAgain }
                    }
                    if let report = feed.report {
                        SessionsBoard(report: report, live: feed.live)
                        if !pairing.activitiesEnabled { activitiesOff }
                        DisclosureGroup(isExpanded: $showsSetup) {
                            VStack(alignment: .leading, spacing: 28) {
                                pairingSteps
                                preview
                            }
                            .padding(.top, 20)
                        } label: {
                            Text("Pairing and preview")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                        }
                        .tint(Palette.graphite)
                    } else {
                        header
                        island
                        if !pairing.activitiesEnabled { activitiesOff }
                        pairingSteps
                        preview
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 40)
                .id(Self.end)
            }
            .background(Palette.paper.ignoresSafeArea())
            .foregroundStyle(Palette.ink)
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                feed.refresh()
                Task { await pairing.tellMac() }
            }
            .task { await pairing.tellMac() }
            .task {
                // Updates arrive as they come, but look again now and then in case one slipped by.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    feed.refresh()
                }
            }
            #if DEBUG
            .task {
                // For screenshots: `xcrun simctl launch booted <bundle id> -playPreview`, or
                // `… -previewStill resting -previewAgent codex` for one still that stays put, with five
                // sample sessions for the list, or as many as `-previewSessions 1` says.
                let defaults = UserDefaults.standard
                if ProcessInfo.processInfo.arguments.contains("-playPreview") { pairing.runPreview() }
                if let phase = defaults.string(forKey: "previewStill") {
                    await pairing.showStill(phase, agent: defaults.string(forKey: "previewAgent") ?? "claude",
                                            sessions: defaults.object(forKey: "previewSessions") == nil ? 5 : defaults.integer(forKey: "previewSessions"))
                }
                // `-previewScrollToEnd YES` shows the bottom of the list.
                if defaults.bool(forKey: "previewScrollToEnd") {
                    try? await Task.sleep(for: .seconds(2))
                    scroller.scrollTo(Self.end, anchor: .bottom)
                }
            }
            #endif
        }
    }

    private static let end = "end"

    private var activitiesOff: some View {
        notice("Live Activities are off",
               "Turn them on in Settings → Clawd Island → Live Activities, or Clawd has nowhere to appear and your sessions can’t reach this app.")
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
            copyButton

            if pairing.pairingCode == nil {
                Text("Waiting for iOS to issue a code. This takes a few seconds on first launch and needs an internet connection.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.graphite)
            }

            step(2, "On your Mac, right-click Clawd and choose Pair iPhone from Clipboard.")
            if pairing.reply != nil {
                Text("Your Mac has a relay, so you only pair once: when iOS gives this iPhone a new code, as it does after a restart, the app sends it to the Mac itself.")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.graphite)
                    .fixedSize(horizontal: false, vertical: true)
            }
            step(3, "That’s it. Clawd rests in the island and comes to life whenever Claude has been working for a little while, or needs you. Codex and Antigravity bring figures of their own. Tap him to go to the session, or, with more than one open, to come here and see them all.")
        }
    }

    private var copyButton: some View {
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
    }

    /// iOS has given this iPhone a new code, which the Mac can't learn of by itself.
    private var pairAgain: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pair with your Mac again").font(.system(size: 16, weight: .semibold))
                Text("iOS has given this iPhone a new pairing code, as it does now and then, often after a restart. Your Mac still has the old one, so Clawd can’t get here. Copy the new code, then on your Mac right-click Clawd and choose Pair Again from Clipboard.")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.graphite)
                    .fixedSize(horizontal: false, vertical: true)
            }
            copyButton
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.amber.opacity(0.22)))
    }

    /// The same, with a relay: the app has sent the new code on, and the Mac does the rest.
    private var newCodeSent: some View {
        notice("New pairing code sent to your Mac",
               "iOS gave this iPhone a new pairing code, as it does now and then, often after a restart. It has gone to your Mac through your relay, and Clawd is back once the Mac has it: in a moment if it is awake and online. If he stays away, pair by hand under Pairing and preview.")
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
