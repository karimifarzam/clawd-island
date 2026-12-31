import AppKit

enum Paths {
    /// `CLAWD_ISLAND_HOME=/some/folder` runs a second copy for trying things out, with that folder
    /// in place of your home. It opens the Agents window and its page, but no island, and it never
    /// talks to your iPhone.
    static let trial = ProcessInfo.processInfo.environment["CLAWD_ISLAND_HOME"].flatMap { $0.isEmpty ? nil : $0 }
    static let home = trial ?? NSHomeDirectory()
    static let dir = home + "/.claude/clawd-island"
    static let socket = dir + "/island.sock"
    static let hook = dir + "/clawd-hook"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStore()
    private var displays: Displays?
    private var server: EventServer?
    private var phone: PhoneBridge?
    private var lookout: Lookout?
    private var page: PageServer?
    private var agents: AgentsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(atPath: Paths.dir, withIntermediateDirectories: true)

        // One island per Mac: if another copy already owns the socket, bow out.
        if EventServer.isLive(path: Paths.socket) {
            NSApp.terminate(nil)
            return
        }
        installHookBinary()

        let server = EventServer(path: Paths.socket)
        server.onEvent = { [weak store] box in
            DispatchQueue.main.async { store?.handle(box.object) }
        }
        do { try server.start() } catch { NSLog("Clawd Island: could not open socket: \(error)") }
        self.server = server

        let lookout = Lookout { [weak store] sightings in
            DispatchQueue.main.async { store?.learn(sightings) }
        }
        lookout.start()
        self.lookout = lookout

        let page = PageServer(store: store)
        page.start()
        self.page = page
        let agents = AgentsWindow(store: store, page: page)
        self.agents = agents
        store.showAgents = { [weak agents] in agents?.show() }
        store.showPage = { [weak page] in page?.open() }

        guard Paths.trial == nil else { return agents.show() }

        let phone = PhoneBridge(store: store)
        self.phone = phone
        store.phoneControl = { [weak phone] name, event in phone?.control(name, event) }

        let displays = Displays(store: store, phone: phone)
        displays.start()
        self.displays = displays

        // Opened by you, rather than by the login item: that's for the window. It also comes back
        // if it was open when the app was last restarted.
        let byLoginItem = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == "local.clawd.island"
        if !byLoginItem || agents.wasOpen { agents.show(activate: !byLoginItem) }
    }

    /// Opening Clawd Island while it is running (from Spotlight, Finder or the Dock) opens the Agents window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        agents?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        server?.stop()
    }

    /// Keeps a copy of the bundled hook forwarder at a stable, space-free path that
    /// Claude Code's settings can point at, whichever folder the app lives in.
    private func installHookBinary() {
        guard let bundled = Bundle.main.url(forAuxiliaryExecutable: "clawd-hook"),
              let fresh = try? Data(contentsOf: bundled) else { return }
        let dest = URL(fileURLWithPath: Paths.hook)
        if let existing = try? Data(contentsOf: dest), existing == fresh { return }
        do {
            try fresh.write(to: dest, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Paths.hook)
        } catch {
            NSLog("Clawd Island: could not install hook forwarder: \(error)")
        }
    }
}

signal(SIGPIPE, SIG_IGN)
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
