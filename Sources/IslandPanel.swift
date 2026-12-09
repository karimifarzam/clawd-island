import AppKit
import SwiftUI

/// Where Clawd sits on one display, in screen points.
struct IslandMetrics: Equatable {
    enum Style: Equatable {
        /// Around the camera of a display that has a Dynamic Island.
        case island
        /// In the menu bar of a display that has none — where macOS puts its own Live Activities.
        case menuBar
    }

    var style: Style = .island
    var screenFrame: CGRect = .zero
    /// The camera's centre, or the centre of Clawd's slot in a menu bar.
    var centerX: CGFloat = 0
    var cutoutWidth: CGFloat = 0
    var topInset: CGFloat = 6
    var pillHeight: CGFloat = 34
    /// How far the pill hangs below the band while it is the one around the camera, so the
    /// lower edge of the camera's housing stays covered.
    var overhang: CGFloat = 0
    /// Menu-bar pills are smaller than the island; everything in them is drawn at this scale.
    var scale: CGFloat = 1
    var hasIsland = false

    /// For a display with a Dynamic Island. macOS reports the strip beside the camera as two
    /// "auxiliary" areas; the gap between them is the island at rest.
    ///
    /// The system's own Live Activity pill measures 40pt tall inside a 47.5pt band and ends
    /// flush with the band's bottom; Clawd's pill uses the same proportions so the two line up.
    /// The camera's housing reaches a little below the band, though, so around the camera
    /// Clawd's pill hangs 2pt lower than that.
    /// `defaults write local.clawd.island topInset 8` (or `pillHeight`, or `overhang`) nudges the fit.
    static func island(on screen: NSScreen) -> IslandMetrics {
        let defaults = UserDefaults.standard
        func override(_ key: String) -> CGFloat? {
            defaults.object(forKey: key) == nil ? nil : CGFloat(defaults.double(forKey: key))
        }
        let band = screen.safeAreaInsets.top
        var left = screen.frame.midX, right = screen.frame.midX
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX {
            left = l.maxX
            right = r.minX
        }
        var m = IslandMetrics()
        m.screenFrame = screen.frame
        m.centerX = (left + right) / 2
        m.cutoutWidth = right - left
        m.pillHeight = override("pillHeight") ?? max(28, (band * 0.842 * 2).rounded() / 2)
        m.topInset = override("topInset") ?? max(0, band - m.pillHeight)
        m.overhang = max(0, override("overhang") ?? (band * 0.042 * 2).rounded() / 2)
        m.hasIsland = true
        return m
    }

    /// For a display without an island: a small pill in its menu bar, centred `slotFromRight`
    /// points in from the right edge. Nil while that display's menu bar is hidden.
    static func menuBar(on screen: NSScreen, slotFromRight: CGFloat) -> IslandMetrics? {
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        guard bar >= 20 else { return nil }
        var m = IslandMetrics()
        m.style = .menuBar
        m.screenFrame = screen.frame
        m.centerX = (screen.frame.maxX - slotFromRight).rounded()
        m.pillHeight = min(24, bar - 4)
        m.topInset = ((bar - m.pillHeight) / 2).rounded()
        m.scale = 0.75
        return m
    }
}

final class IslandPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        self.level = level  // set after isFloatingPanel, which resets it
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

// MARK: - One display's island

@MainActor
final class IslandPanelController: NSObject {
    let model: IslandModel
    private let store: SessionStore
    private let phone: PhoneBridge
    private let panel: IslandPanel
    private var hoverIn: DispatchWorkItem?
    private var hoverOut: DispatchWorkItem?
    /// Window numbers already checked: is this one the system's island?
    private var islandWindows: [Int: Bool] = [:]

    init(store: SessionStore, phone: PhoneBridge, tag: String, style: IslandMetrics.Style) {
        self.store = store
        self.phone = phone
        model = IslandModel(store: store, tag: tag)
        // Around the camera: above the menu bar but one level below the system's own island,
        // so its Live Activities always draw on top of ours. In a menu bar: above the bar's items.
        panel = IslandPanel(level: style == .island ? .statusBar : NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        super.init()

        let host = IslandHostingView(rootView: IslandRootView(model: model))
        host.sizingOptions = []
        host.onRightClick = { [weak self] event in self?.showMenu(for: event) }
        model.simulatePointer = { [weak self] point in self?.trackPointer(at: point) }
        panel.contentView = host
    }

    /// Moves the island to where `metrics` says, or hides it when there is nowhere to show it.
    func apply(_ metrics: IslandMetrics?) {
        guard let metrics else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        if metrics != model.metrics {
            model.metrics = metrics
            model.system = SystemIsland(left: metrics.cutoutWidth / 2, right: metrics.cutoutWidth / 2)
            let canvas = IslandRootView.canvas
            panel.setFrame(
                NSRect(x: (metrics.centerX - canvas.width / 2).rounded(),
                       y: metrics.screenFrame.maxY - canvas.height,
                       width: canvas.width, height: canvas.height),
                display: true)
            measureSystemIsland()
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func tick() {
        watchSystemIsland()
        trackPointer()
    }

    func close() {
        hoverIn?.cancel()
        hoverOut?.cancel()
        panel.orderOut(nil)
        panel.close()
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

    func trackPointer(at point: CGPoint = NSEvent.mouseLocation) {
        guard model.pillSize.width > 0, panel.isVisible else { return }
        // Out of sight, the island lets every click through to whatever is underneath.
        let inside = model.isPresent && pillRect.contains(point)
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
        guard m.hasIsland, panel.isVisible, Date() > model.systemHeldUntil else { return }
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
        func item(_ title: String, _ action: Selector, on: Bool = false, object: Any? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.representedObject = object
            return item
        }

        menu.addItem(item("Keep Open", #selector(togglePinned), on: model.pinned))
        menu.addItem(item("Open for Updates", #selector(toggleAnnounce), on: store.announce))

        // Which sessions to show, once there is a choice.
        let sessions = store.ordered
        if sessions.count > 1 || store.followed != nil {
            menu.addItem(.separator())
            menu.addItem(item("Show Every Session in Turn", #selector(follow(_:)), on: store.followed == nil))
            for session in sessions.prefix(8) {
                menu.addItem(item("Only “\(session.name)”", #selector(follow(_:)), on: store.followed == session.id, object: session.id))
            }
        }

        // Quick actions for the session on show.
        if let session = store.primary {
            menu.addItem(.separator())
            let name = session.name
            let label = name.count > 40 ? String(name.prefix(39)) + "…" : name
            menu.addItem(item("Copy \"\(label)\"", #selector(copyName(_:)), object: name))
            if !session.cwd.isEmpty {
                menu.addItem(item("Show in Finder", #selector(revealInFinder(_:)), object: session.cwd))
            }
        }

        // iPhone: mirror the island onto a paired phone as a Live Activity.
        menu.addItem(.separator())
        if let device = phone.pairedDevice {
            menu.addItem(item("Show on \(device)", #selector(togglePhone), on: phone.isEnabled))
            if phone.canRest {
                menu.addItem(item("Keep Clawd on \(device) Between Turns", #selector(togglePhoneRest), on: phone.keepsResting))
            }
            menu.addItem(item("Send Test to iPhone", #selector(testPhone)))
            menu.addItem(item("Pair Again from Clipboard", #selector(pairPhone)))
        } else {
            menu.addItem(item("Pair iPhone from Clipboard", #selector(pairPhone)))
        }

        menu.addItem(.separator())
        menu.addItem(item("Quit Clawd Island", #selector(quit)))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func togglePinned() {
        model.pinned.toggle()
    }

    @objc private func toggleAnnounce() {
        store.announce.toggle()
    }

    @objc private func follow(_ sender: NSMenuItem) {
        store.followed = sender.representedObject as? String
    }

    @objc private func copyName(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(name, forType: .string)
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    @objc private func togglePhone() {
        phone.isEnabled.toggle()
    }

    @objc private func togglePhoneRest() {
        phone.keepsResting.toggle()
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

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - Every display

/// Gives each display its own island: around the camera where there is a Dynamic Island, and
/// in the menu bar everywhere else — which is where macOS shows its own Live Activities on a
/// display without one.
///
/// For the menu bar, Clawd owns a real (empty) menu bar item. macOS keeps it clear of the
/// other icons and of its own activity pill, on every display, and reports where it put it;
/// the island for each island-less display is then drawn over that slot. The item itself
/// stays blank, so the MacBook's own menu bar gains nothing but a little space.
@MainActor
final class Displays: NSObject {
    private let store: SessionStore
    private let phone: PhoneBridge
    private var controllers: [CGDirectDisplayID: IslandPanelController] = [:]
    private var slot: NSStatusItem?
    /// How far in from a display's right edge the slot's centre sits. The same on every display.
    private var slotFromRight: CGFloat?
    private var monitors: [Any] = []
    private var timer: Timer?

    init(store: SessionStore, phone: PhoneBridge) {
        self.store = store
        self.phone = phone
        super.init()
        store.displayControl = { [weak self] name, event in
            self?.controllers.values.forEach { $0.model.control(name, event) }
        }
    }

    func start() {
        rebuild()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Mouse-moved events go to whichever app is active, so watch them globally.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.controllers.values.forEach {
                $0.model.pointerEvents += 1
                $0.trackPointer()
            }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.controllers.values.forEach { $0.trackPointer() }
            return event
        }) {
            monitors.append(local)
        }
        // Four times a second: see what the system's island is up to, follow the menu bar
        // slot if it has moved, and re-check the pointer in case an event was missed.
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func screensChanged() {
        rebuild()
    }

    @objc private func tick() {
        layout()
        controllers.values.forEach { $0.tick() }
    }

    private static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func hasIsland(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0
    }

    /// One controller per connected display; ones for displays that have gone are closed.
    private func rebuild() {
        let screens = NSScreen.screens
        let present = Set(screens.compactMap(Self.id(of:)))
        for (id, controller) in controllers where !present.contains(id) {
            controller.close()
            controllers[id] = nil
        }
        var bars = 0
        for screen in screens.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            guard let id = Self.id(of: screen) else { continue }
            let island = Self.hasIsland(screen)
            let tag = island ? "island" : "bar\(bars)"
            if !island { bars += 1 }
            if controllers[id]?.model.tag != tag {
                controllers[id]?.close()
                controllers[id] = IslandPanelController(store: store, phone: phone, tag: tag, style: island ? .island : .menuBar)
            }
        }
        layout()
    }

    private func layout() {
        let screens = NSScreen.screens
        updateSlot(needed: screens.contains { !Self.hasIsland($0) }, visible: store.figure != nil)
        for screen in screens {
            guard let id = Self.id(of: screen), let controller = controllers[id] else { continue }
            if Self.hasIsland(screen) {
                controller.apply(.island(on: screen))
            } else {
                controller.apply(slotFromRight.flatMap { IslandMetrics.menuBar(on: screen, slotFromRight: $0) })
            }
        }
    }

    /// Adds or removes the blank menu bar item, and reads where macOS has put it. If the island
    /// is set to keep out of sight while no session is open, the item is hidden then too, so the
    /// menu bar doesn't keep an empty gap.
    private func updateSlot(needed: Bool, visible: Bool) {
        if needed, slot == nil {
            let item = NSStatusBar.system.statusItem(withLength: BandRow.bubbleWidth(scale: 0.75, counts: false))
            item.autosaveName = "ClawdIslandSlot"
            item.button?.title = ""
            item.button?.target = self
            item.button?.action = #selector(slotClicked)
            item.button?.setAccessibilityLabel("Clawd Island")
            slot = item
        } else if !needed, let item = slot {
            NSStatusBar.system.removeStatusItem(item)
            slot = nil
            slotFromRight = nil
        }
        if let item = slot, item.isVisible != visible { item.isVisible = visible }
        if visible, let window = slot?.button?.window, let screen = window.screen, window.frame.width > 1 {
            slotFromRight = screen.frame.maxX - window.frame.midX
        }
    }

    /// A click that reached the menu bar item itself rather than the pill drawn over it.
    @objc private func slotClicked() {
        store.openShowing()
    }
}
