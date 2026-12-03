import AppKit
import SwiftUI

/// Where the Dynamic Island's camera cutout sits, in screen points.
struct IslandMetrics: Equatable {
    var screenFrame: CGRect = .zero
    var centerX: CGFloat = 0
    var cutoutWidth: CGFloat = 0
    var topInset: CGFloat = 6
    var pillHeight: CGFloat = 34
    var hasIsland = false

    /// Reads the island's position from the display that has one. macOS reports the strip
    /// beside the camera as two "auxiliary" areas; the gap between them is the island at rest.
    ///
    /// The system's own Live Activity pill measures 40pt tall inside a 47.5pt band and ends
    /// flush with the band's bottom; Clawd's pill uses the same proportions so the two line up.
    /// `defaults write local.clawd.island topInset 8` (or `pillHeight`) nudges the fit.
    static func current() -> (screen: NSScreen, metrics: IslandMetrics)? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let defaults = UserDefaults.standard
        func override(_ key: String) -> CGFloat? {
            defaults.object(forKey: key) == nil ? nil : CGFloat(defaults.double(forKey: key))
        }

        var m = IslandMetrics()
        if let screen = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            let band = screen.safeAreaInsets.top
            var left = screen.frame.midX, right = screen.frame.midX
            if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX {
                left = l.maxX
                right = r.minX
            }
            m.screenFrame = screen.frame
            m.centerX = (left + right) / 2
            m.cutoutWidth = right - left
            m.pillHeight = override("pillHeight") ?? max(28, (band * 0.842 * 2).rounded() / 2)
            m.topInset = override("topInset") ?? max(0, band - m.pillHeight)
            m.hasIsland = true
            return (screen, m)
        }

        // No island on any connected display (lid closed): hang a small pill from the top edge.
        let screen = NSScreen.main ?? screens[0]
        m.screenFrame = screen.frame
        m.centerX = screen.frame.midX
        m.cutoutWidth = 0
        m.topInset = override("topInset") ?? 2
        m.pillHeight = override("pillHeight") ?? 30
        return (screen, m)
    }
}

final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        // Above the menu bar, but one level below the system's own island so its
        // Live Activities always draw on top of ours. (Set after isFloatingPanel, which resets it.)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true  // click-through until the pointer is on the pill itself
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect  // let it sit over the menu bar
    }
}

/// Lets the pill take clicks without first activating the app, and reports right-clicks.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var onRightClick: ((NSEvent) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }
}

@MainActor
final class IslandPanelController: NSObject {
    private let model: IslandModel
    private let phone: PhoneBridge
    private let panel = IslandPanel()
    private var monitors: [Any] = []
    private var hoverIn: DispatchWorkItem?
    private var hoverOut: DispatchWorkItem?
    private var timer: Timer?
    /// Window numbers already checked: is this one the system's island?
    private var islandWindows: [Int: Bool] = [:]

    init(model: IslandModel, phone: PhoneBridge) {
        self.model = model
        self.phone = phone
        super.init()

        let host = IslandHostingView(rootView: IslandRootView(model: model))
        host.sizingOptions = []
        host.onRightClick = { [weak self] event in self?.showMenu(for: event) }
        model.simulatePointer = { [weak self] point in self?.trackPointer(at: point) }
        panel.contentView = host
    }

    func show() {
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Mouse-moved events go to whichever app is active, so watch them globally.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.model.pointerEvents += 1
            self?.trackPointer()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.trackPointer()
            return event
        }) {
            monitors.append(local)
        }
        // Four times a second: see what the system's island is up to, and re-check the
        // pointer in case an event was missed while the pill changed size.
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func screensChanged() {
        reposition()
    }

    @objc private func tick() {
        watchSystemIsland()
        trackPointer()
    }

    private func reposition() {
        guard let (_, metrics) = IslandMetrics.current() else { return }
        model.metrics = metrics
        model.system = SystemIsland(left: metrics.cutoutWidth / 2, right: metrics.cutoutWidth / 2)
        measureSystemIsland()
        let canvas = IslandRootView.canvas
        panel.setFrame(
            NSRect(x: (metrics.centerX - canvas.width / 2).rounded(),
                   y: metrics.screenFrame.maxY - canvas.height,
                   width: canvas.width, height: canvas.height),
            display: true)
        panel.orderFrontRegardless()
    }

    /// The pill's rectangle on screen, stretched up to the top edge so a flick to the top lands on it.
    private var pillRect: CGRect {
        let m = model.metrics
        let size = model.pillSize
        return CGRect(x: m.centerX + model.pillOffsetX - size.width / 2,
                      y: m.screenFrame.maxY - m.topInset - size.height,
                      width: size.width,
                      height: size.height + m.topInset).insetBy(dx: -4, dy: -4)
    }

    private func trackPointer(at point: CGPoint = NSEvent.mouseLocation) {
        guard model.pillSize.width > 0 else { return }
        let inside = pillRect.contains(point)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        if inside {
            hoverOut?.cancel()
            hoverOut = nil
            guard !model.hovering, hoverIn == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.hoverIn = nil
                self?.model.hovering = true
            }
            hoverIn = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        } else {
            hoverIn?.cancel()
            hoverIn = nil
            guard model.hovering, hoverOut == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.hoverOut = nil
                self?.model.hovering = false
            }
            hoverOut = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    // MARK: Watching the system's island
    //
    // macOS draws its own Live Activities (Now Playing, timers…) in a pill that grows out
    // from the camera, in a window one level above ours. There is no API for "how wide is
    // the island right now", but the window server will say which window would take a
    // click at any point — and the system's island takes clicks exactly where its pill
    // is. Probing along the band therefore gives the pill's true edges, with no
    // permissions needed. Empty, Clawd moves in; occupied, he steps just outside it.

    private func isSystemIsland(at x: CGFloat) -> Bool {
        let m = model.metrics
        let point = NSPoint(x: m.centerX + x, y: m.screenFrame.maxY - (m.topInset + m.pillHeight / 2))
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0, number != panel.windowNumber else { return false }
        if let known = islandWindows[number] { return known }

        // The island lives in a tall, see-through window owned by MenuBarAgent
        // (its other window is the menu bar strip itself).
        var isIsland = false
        if let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]])?.first,
           let pid = info[kCGWindowOwnerPID as String] as? Int,
           NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier == "com.apple.MenuBarAgent",
           let bounds = info[kCGWindowBounds as String] as? [String: Any],
           let height = bounds["Height"] as? Double {
            isIsland = height > m.topInset + m.pillHeight + 100
        }
        if islandWindows.count > 64 { islandWindows.removeAll() }
        islandWindows[number] = isIsland
        return isIsland
    }

    /// Cheap check, run every tick: does the last measurement still hold? Two probes when
    /// the island is at rest; a full scan only when an edge has moved.
    private func watchSystemIsland() {
        let m = model.metrics
        guard m.hasIsland, Date() > model.systemHeldUntil else { return }
        let rest = m.cutoutWidth / 2
        let seen = model.system
        var moved = false
        for (side, reach) in [(CGFloat(-1), seen.left), (CGFloat(1), seen.right)] {
            if reach > rest + 0.5 {
                moved = moved || !isSystemIsland(at: side * (reach - 2)) || isSystemIsland(at: side * (reach + 2))
            } else {
                moved = moved || isSystemIsland(at: side * (rest + 5))
            }
        }
        // Something of the system's has appeared right where Clawd's bubble sits.
        if !moved, model.placement == .beside, isSystemIsland(at: model.pillOffsetX) { moved = true }
        if moved { measureSystemIsland() }
    }

    private func measureSystemIsland() {
        let m = model.metrics
        guard m.hasIsland else { return }
        let rest = m.cutoutWidth / 2

        func reach(_ side: CGFloat) -> CGFloat {
            // Walk outwards in 4pt steps; 40pt of clear band means the island has ended
            // (a detached second activity sits closer than that).
            var farthest: CGFloat?
            var misses = 0
            var x = rest + 4
            while x <= Self.scanLimit, misses < 10 {
                if isSystemIsland(at: side * x) {
                    farthest = x
                    misses = 0
                } else {
                    misses += 1
                }
                x += 4
            }
            guard var edge = farthest else { return rest }
            for _ in 0..<4 where isSystemIsland(at: side * (edge + 1)) { edge += 1 }
            return edge + 1
        }

        let measured = SystemIsland(left: reach(-1), right: reach(1))
        if measured != model.system { model.system = measured }
    }

    private static let scanLimit: CGFloat = 220

    // MARK: Right-click menu

    private func showMenu(for event: NSEvent) {
        guard let view = panel.contentView else { return }
        let menu = NSMenu()

        let pin = NSMenuItem(title: "Keep Open", action: #selector(togglePinned), keyEquivalent: "")
        pin.state = model.pinned ? .on : .off
        let announce = NSMenuItem(title: "Open for Updates", action: #selector(toggleAnnounce), keyEquivalent: "")
        announce.state = model.announce ? .on : .off
        let quit = NSMenuItem(title: "Quit Clawd Island", action: #selector(quit), keyEquivalent: "")

        // iPhone: mirror the island onto a paired phone as a Live Activity.
        var iphone: [NSMenuItem] = []
        if let device = phone.pairedDevice {
            let mirror = NSMenuItem(title: "Show on \(device)", action: #selector(togglePhone), keyEquivalent: "")
            mirror.state = phone.isEnabled ? .on : .off
            iphone.append(mirror)
            iphone.append(NSMenuItem(title: "Send Test to iPhone", action: #selector(testPhone), keyEquivalent: ""))
            iphone.append(NSMenuItem(title: "Pair Again from Clipboard", action: #selector(pairPhone), keyEquivalent: ""))
        } else {
            iphone.append(NSMenuItem(title: "Pair iPhone from Clipboard", action: #selector(pairPhone), keyEquivalent: ""))
        }

        for item in [pin, announce, .separator()] + iphone + [.separator(), quit] {
            item.target = self
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func togglePhone() {
        phone.isEnabled.toggle()
    }

    @objc private func testPhone() {
        phone.sendTest()
    }

    @objc private func pairPhone() {
        Task {
            let message = await phone.pairFromClipboard()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Clawd Island on iPhone"
            alert.informativeText = message
            alert.runModal()
        }
    }

    @objc private func togglePinned() {
        model.pinned.toggle()
    }

    @objc private func toggleAnnounce() {
        model.announce.toggle()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
