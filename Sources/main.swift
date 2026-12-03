import AppKit

enum Paths {
    static let dir = NSHomeDirectory() + "/.claude/clawd-island"
    static let socket = dir + "/island.sock"
    static let hook = dir + "/clawd-hook"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = IslandModel()
    private var controller: IslandPanelController?
    private var server: EventServer?
    private var phone: PhoneBridge?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(atPath: Paths.dir, withIntermediateDirectories: true)

        // One island per Mac: if another copy already owns the socket, bow out.
        if EventServer.isLive(path: Paths.socket) {
            NSApp.terminate(nil)
            return
        }
        installHookBinary()

        let server = EventServer(path: Paths.socket)
        server.onEvent = { [weak model] box in
            DispatchQueue.main.async { model?.handle(box.object) }
        }
        do { try server.start() } catch { NSLog("Clawd Island: could not open socket: \(error)") }
        self.server = server

        let phone = PhoneBridge(model: model)
        self.phone = phone
        model.phoneControl = { [weak phone] name, event in phone?.control(name, event) }

        let controller = IslandPanelController(model: model, phone: phone)
        controller.show()
        self.controller = controller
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
