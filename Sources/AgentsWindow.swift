import AppKit
import Combine
import SwiftUI

// MARK: - The window

/// The window where every agent lives. While it is open, Clawd Island is an ordinary app: it has a
/// Dock icon, with the number of agents that need you, and a menu bar. Closed, it goes back to
/// being just the island.
@MainActor
final class AgentsWindow: NSObject, NSWindowDelegate, NSMenuItemValidation {
    private let store: SessionStore
    private let page: PageServer
    private var window: NSWindow?
    private var badge: AnyCancellable?

    init(store: SessionStore, page: PageServer) {
        self.store = store
        self.page = page
    }

    var wasOpen: Bool { UserDefaults.standard.bool(forKey: "agentsOpen") }

    func show(activate: Bool = true) {
        let window = self.window ?? make()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        if NSApp.mainMenu == nil { NSApp.mainMenu = menu() }
        UserDefaults.standard.set(true, forKey: "agentsOpen")
        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            window.orderFront(nil)
        }
        badge = store.objectWillChange
            .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
            .prepend(())
            .sink { [weak self] _ in
                guard let self else { return }
                let waiting = Board(self.store).entries(in: .needsYou).count
                NSApp.dockTile.badgeLabel = waiting > 0 ? "\(waiting)" : nil
            }
    }

    private func make() -> NSWindow {
        let hosting = NSHostingController(rootView: AgentsView(store: store) { [weak page] in page?.open() })
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = "Agents"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        // One surface from top to bottom, with no band across it.
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Tone.surface)
        window.titleVisibility = .hidden  // the headline says it
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.delegate = self
        // Big to begin with. After that, however you left it.
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        window.setContentSize(NSSize(width: (screen.width * 0.8).rounded(), height: (screen.height * 0.85).rounded()))
        window.center()
        let place = lastPlace
        window.setFrameAutosaveName("Agents")
        if let place { window.setFrame(place, display: false) }
        return window
    }

    /// Where you left the window, if that display is still there. AppKit remembers it too, but
    /// brings the window back in the middle of whichever display is in use.
    private var lastPlace: NSRect? {
        let saved = (UserDefaults.standard.string(forKey: "NSWindow Frame Agents") ?? "").split(separator: " ").compactMap { Double($0) }
        guard saved.count >= 4 else { return nil }
        let place = NSRect(x: saved[0], y: saved[1], width: saved[2], height: saved[3])
        return NSScreen.screens.contains { $0.frame.contains(NSPoint(x: place.midX, y: place.midY)) } ? place : nil
    }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "agentsOpen")
        badge = nil
        // Let go of, rather than kept for next time: the island is meant to weigh next to nothing.
        window = nil
        NSApp.dockTile.badgeLabel = nil
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Menu bar

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            bar.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }
        // ⌘Q is a reflex for being done with a window. The island was there before it and stays.
        _ = submenu("Clawd Island", [
            item("About Clawd Island", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide Clawd Island", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Close Agents and Keep the Island", #selector(close), "q", target: self),
            item("Quit Clawd Island", #selector(NSApplication.terminate(_:)), "q", [.command, .option]),
        ])
        _ = submenu("Agents", [
            item("Clear Finished", #selector(clear), "k", target: self),
            item("Arrange Automatically", #selector(arrange), target: self),
            item("Open in Browser", #selector(browse), "b", target: self),
        ])
        NSApp.windowsMenu = submenu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
        ])
        return bar
    }

    @objc private func close() { window?.performClose(nil) }
    @objc private func clear() { store.markAllSeen() }
    @objc private func arrange() { store.order = [] }
    @objc private func browse() { page.open() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(arrange) || !store.order.isEmpty
    }
}

// MARK: - Colours

/// The window is as neutral as macOS itself. Colour belongs to the figures, and to the two things
/// worth noticing from across the room: amber for "needs you", green for "finished".
private enum Tone {
    static func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    static let surface = adaptive(rgb(0xFFFFFF), rgb(0x1C1C1E))
    static let card = adaptive(rgb(0xF4F4F6), rgb(0x28282B))
    static let ground = adaptive(rgb(0xDCDCE1), rgb(0x434348))
    static let hover = adaptive(rgb(0x000000, 0.04), rgb(0xFFFFFF, 0.05))
    static let press = adaptive(rgb(0x000000, 0.09), rgb(0xFFFFFF, 0.11))
    static let key = adaptive(rgb(0xE5E5EA), rgb(0x3A3A3F))
    static let call = adaptive(rgb(0xFFF1CF), rgb(0x3D3118))
    static let callGround = adaptive(rgb(0xEBD8A6), rgb(0x5E4D28))
    static let callInk = adaptive(rgb(0x7A4F00), rgb(0xFFCB66))
    static let done = adaptive(rgb(0x2E9E5B), rgb(0x55C985))

    /// The ground an agent has covered, in its own colour.
    static func trail(_ agent: Agent) -> Color {
        switch agent {
        case .claude: return Palette.clawd
        case .codex: return adaptive(rgb(0x5B5B61), rgb(0xD0D0D5))
        case .antigravity: return Palette.accent(.antigravity)
        }
    }
}

// MARK: - Room and scale

/// Everything in the window is measured in this unit. It stays close to one point: a bigger window
/// has room for more agents and more about each of them, rather than for bigger letters.
private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

private extension EnvironmentValues {
    var unit: CGFloat {
        get { self[UnitKey.self] }
        set { self[UnitKey.self] = newValue }
    }
}

/// How the board is divided up, so that everyone is in sight and no room goes to waste. The page in
/// the browser does the same sums (`fit` in web/page.js).
private struct Room {
    let size: CGSize
    let unit: CGFloat
    /// How many stand in each row: those at work or waiting for you, the finished, and the quiet.
    let active: [Int], finished: [Int], quiet: [Int]
    /// The most steps of a plan there is height for.
    let steps: Int

    init(_ size: CGSize, _ board: Board) {
        func count(_ groups: Board.Group...) -> Int { board.entries.filter { groups.contains($0.group) }.count }
        let busy = count(.needsYou, .working), done = count(.finished), asleep = count(.quiet)
        self.size = size

        let share = size.width * size.height / (1 + CGFloat(busy) + CGFloat(done) * 0.5 + CGFloat(asleep) * 0.2)
        let u = size.width < 660 ? 1 : (min(1.2, max(0.95, (share / 430_000).squareRoot())) * 20).rounded() / 20
        let gap = 12 * u
        let width = size.width - (size.width < 660 ? 8 : 32 * u)
        func most(_ least: CGFloat) -> Int { min(6, max(1, Int((width + gap) / (least * u + gap)))) }
        unit = u
        finished = Self.rows(done, most(280))
        quiet = Self.rows(asleep, most(220))

        // What the others leave goes to those at work. Of all the ways to line them up, the best is
        // the one that needs no scrolling and comes closest to square.
        let left = size.height - (76 + (done > 0 ? 44 + CGFloat(finished.count) * 225 : 0) + (asleep > 0 ? 44 + CGFloat(quiet.count) * 76 : 0)) * u
        let least = 330 * u
        var best = (score: CGFloat.infinity, rows: [Int](), wide: width, tall: least)
        for across in 1...min(max(busy, 1), most(300)) {
            let rows = Self.rows(busy, across)
            guard let first = rows.first else { break }
            let wide = (width - gap * CGFloat(first - 1)) / CGFloat(first)
            let tall = max(least, (left + gap) / CGFloat(rows.count) - gap)
            let over = max(0, (tall + gap) * CGFloat(rows.count) - gap - left) / size.height
            let score = abs(log(wide / tall)) + over * 4
            if score < best.score { best = (score, rows, wide, tall) }
        }
        active = best.rows
        steps = max(4, Int((best.tall / u - 240) / (best.wide < 420 * u ? 36 : 26)))
    }

    var margin: CGFloat { size.width < 660 ? 4 : 16 * unit }
    var gutter: CGFloat { 12 * unit }

    /// In as few rows as will hold them, as even as they can be: seven, at most four across, are four and three.
    private static func rows(_ count: Int, _ most: Int) -> [Int] {
        let rows = (count + most - 1) / most
        return (0..<rows).map { count / rows + ($0 < count % rows ? 1 : 0) }
    }

    /// An agent with the whole width to itself puts its plan beside its name rather than under it.
    func isWide(_ i: Int, in rows: [Int]) -> Bool {
        var seen = 0
        for row in rows {
            seen += row
            if i < seen { return row == 1 && size.width - margin * 2 >= 760 * unit }
        }
        return false
    }
}

/// Everything on the board, headings and all, in one layout, so that an agent moving from one
/// group to another glides there. Every row fills the width, and the rows of agents at work share
/// out whatever height the rest leaves.
private struct Floor: Layout {
    enum Kind { case full, active, finished, quiet }
    struct Key: LayoutValueKey { static let defaultValue = Kind.full }
    struct Name: LayoutValueKey { static let defaultValue: String? = nil }

    let room: Room
    let height: CGFloat
    /// The card you're dragging goes where you hold it, while its place in the row stands empty.
    let held: Held?
    let places: Places

    private struct Row {
        let items: Range<Int>
        let width: CGFloat
        var height: CGFloat
        let grows: Bool
        let gap: CGFloat
    }

    private func rows(_ subviews: Subviews, _ width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var i = 0
        while i < subviews.count {
            let kind = subviews[i][Key.self]
            let counts = kind == .active ? room.active : kind == .finished ? room.finished : kind == .quiet ? room.quiet : [1]
            for count in counts where i < subviews.count {
                let items = i..<min(i + count, subviews.count)
                let each = (width - room.gutter * CGFloat(count - 1)) / CGFloat(count)
                let tall = items.map { subviews[$0].sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
                rows.append(Row(items: items, width: each, height: tall, grows: kind == .active, gap: kind == .full ? 0 : room.gutter))
                i = items.upperBound
            }
        }
        let spare = height - rows.reduce(0) { $0 + $1.height + $1.gap }
        if spare > 0 { for i in rows.indices where rows[i].grows { rows[i].height += spare / CGFloat(room.active.count) } }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? room.size.width
        return CGSize(width: width, height: max(height, rows(subviews, width).reduce(0) { $0 + $1.height + $1.gap }))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y: CGFloat = 0
        var frames: [String: CGRect] = [:]
        for row in rows(subviews, bounds.width) {
            for (column, item) in row.items.enumerated() {
                let frame = CGRect(x: CGFloat(column) * (row.width + room.gutter), y: y, width: row.width, height: row.height)
                var corner = frame.origin
                if let name = subviews[item][Name.self] {
                    frames[name] = frame
                    if let held, held.id == name { corner = held.corner(frame.size) }
                }
                subviews[item].place(at: CGPoint(x: bounds.minX + corner.x, y: bounds.minY + corner.y), proposal: ProposedViewSize(frame.size))
            }
            y += row.height + row.gap
        }
        places.frames = frames
    }
}

/// Where the cards last stood. The layout notes it for the next drag, and it changes nothing on
/// screen, so it isn't state. SwiftUI may lay out on another thread, hence the lock.
private final class Places: @unchecked Sendable {
    private let lock = NSLock()
    private var last: [String: CGRect] = [:]
    var frames: [String: CGRect] {
        get { lock.withLock { last } }
        set { lock.withLock { last = newValue } }
    }
}

/// The card you're dragging.
private struct Held {
    let id: String
    let group: Board.Group
    /// Where on the card you hold it, as a share of its size: it takes on the size of each place it comes to.
    let grip: UnitPoint
    var pointer: CGPoint
    /// Its place in its group for now.
    var index: Int
    /// All the places in its part of the board, and which of them are its group's. They are kept as
    /// they were when it was picked up, so that the others making way can't shift the ground under
    /// the pointer.
    var places: [CGRect]
    var own: Range<Int>

    func corner(_ size: CGSize) -> CGPoint {
        CGPoint(x: pointer.x - grip.x * size.width, y: pointer.y - grip.y * size.height)
    }

    /// Gives it the place under the pointer, or else the nearest. Taken past the end of its group, it
    /// is the last there; taken to those that come before, the first.
    mutating func settle() {
        let far = places.map { hypot(max($0.minX - pointer.x, 0, pointer.x - $0.maxX), max($0.minY - pointer.y, 0, pointer.y - $0.maxY)) }
        guard let nearest = far.min().flatMap(far.firstIndex(of:)), !own.isEmpty else { return }
        index = min(max(nearest, own.lowerBound), own.upperBound - 1) - own.lowerBound
    }
}

/// Takes whatever height it is given and shows as many of its lines as that holds, whole ones only.
/// By itself it asks for no more than the first few.
private struct AsManyAsFit: Layout {
    let least: Int
    let spacing: CGFloat

    private func heights(_ subviews: Subviews, _ width: CGFloat?) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let first = heights(subviews, proposal.width).prefix(least)
        let needed = first.reduce(0, +) + spacing * CGFloat(max(0, first.count - 1))
        return CGSize(width: proposal.width ?? 0, height: max(needed, proposal.height ?? needed))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (view, height) in zip(subviews, heights(subviews, bounds.width)) {
            // The first that doesn't fit, and all after it, go below the edge, where they are clipped.
            if y + height > bounds.maxY + 0.5 { y = max(y, bounds.maxY + spacing) }
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + spacing
        }
    }
}

// MARK: - What can be pressed

/// Room for a finger: what can be pressed is at least 44 points tall, however small it looks.
private func reach(_ height: CGFloat) -> CGFloat { max(0, (44 - height) / 2) }

/// Lines a button up by how it looks. The room for a finger around it reaches over its neighbours.
/// It goes outside the button, which only answers within its own bounds.
private struct Slim: ViewModifier {
    var height: CGFloat = 32
    @Environment(\.unit) private var u
    func body(content: Content) -> some View { content.padding(.vertical, -reach(height * u)) }
}

/// A finger can't hover, so buttons look like buttons all the time, and answer when pressed.
private struct PressStyle: ButtonStyle {
    var fill: Color = Tone.key
    var ink: Color = .primary
    var weight: Font.Weight = .medium
    @Environment(\.unit) private var u

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13 * u, weight: weight))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 13 * u)
            .frame(minWidth: 44, minHeight: 32 * u)
            .background(fill, in: Capsule())
            .overlay(Capsule().fill(.primary.opacity(configuration.isPressed ? 0.14 : 0)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .padding(.vertical, reach(32 * u))
            .contentShape(Rectangle())
    }
}

/// For something as large as an agent's whole card: a wash of colour over it.
private struct WashStyle: ButtonStyle {
    var fill: Color = Tone.card
    var hovering = false
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(shape.fill(configuration.isPressed ? Tone.press : hovering ? Tone.hover : .clear))
            .background(shape.fill(fill))
            .contentShape(shape)
    }
}

// MARK: - The view

struct AgentsView: View {
    @ObservedObject var store: SessionStore
    let browse: () -> Void

    @State private var size = CGSize(width: 1180, height: 800)
    /// Plans are open to begin with, except those of agents that have finished. These are the ones
    /// you've turned the other way, and those you've asked to see in full.
    @State private var turned: Set<String> = []
    @State private var unabridged: Set<String> = []
    @State private var explaining = false
    @State private var held: Held?
    /// The last card you picked up lies on top of the others, also while it glides into its place.
    @State private var top: String?
    @State private var places = Places()
    @State private var scrolling: Timer?
    /// Back to false by itself when a drag ends, however it ends.
    @GestureState private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Row: Identifiable {
        case heading(Board.Group)
        case tile(Board.Entry, wide: Bool)
        case bed(Board.Entry)

        var id: String {
            switch self {
            case .heading(let group): return "heading " + group.rawValue
            case .tile(let entry, _), .bed(let entry): return entry.id
            }
        }
    }

    private func rows(_ board: Board, _ room: Room) -> [Row] {
        func tiles(_ entries: [Board.Entry], _ rows: [Int]) -> [Row] {
            entries.enumerated().map { .tile($1, wide: room.isWide($0, in: rows)) }
        }
        let finished = board.entries(in: .finished), quiet = board.entries(in: .quiet)
        // Those at work stand with whoever needs you, who comes first and in colour. The headline
        // says as much, so they need no heading.
        return tiles(board.entries(in: .needsYou) + board.entries(in: .working), room.active)
            + (finished.isEmpty ? [] : [.heading(.finished)] + tiles(finished, room.finished))
            + (quiet.isEmpty ? [] : [.heading(.quiet)] + quiet.map(Row.bed))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let held = held.flatMap { grasp($0) }
            let board = board(at: timeline.date, with: held)
            let room = Room(size, board)
            let u = room.unit
            let rows = rows(board, room)
            ScrollView {
                Floor(room: room, height: size.height - 4 * u, held: held, places: places) {
                    header(board, u)
                    if board.entries.isEmpty { empty(u) }
                    ForEach(rows) { row in
                        switch row {
                        case .heading(let group): heading(group, u)
                        case .tile(let entry, let wide):
                            card(entry, held, 16 * u, tile(entry, wide: wide, limit: room.steps, now: timeline.date))
                                .layoutValue(key: Floor.Key.self, value: entry.group == .finished ? .finished : .active)
                        case .bed(let entry):
                            card(entry, held, 14 * u, Sleeper(entry: entry, still: reduceMotion) { open(entry.id) })
                                .layoutValue(key: Floor.Key.self, value: .quiet)
                        }
                    }
                }
                .coordinateSpace(.named("floor"))
                .padding(.horizontal, room.margin)
                .padding(.bottom, 4 * u)
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88), value: rows.map(\.id))
            }
            .environment(\.unit, u)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: dragging) { if !dragging { drop() } }
        .background(Tone.surface)
        .frame(minWidth: 460, minHeight: 380)
    }

    // MARK: Your own order

    private func board(at now: Date = Date(), with held: Held?) -> Board {
        var board = Board(store, now: now)
        if let held { board.move(held.id, to: held.index) }
        return board
    }

    /// Nil once the agent has left the group it was picked up in: then it goes where it belongs.
    private func grasp(_ held: Held) -> Held? {
        Board(store).entries(in: held.group).contains { $0.id == held.id } ? held : nil
    }

    /// What makes a card one you can move: by dragging it, or with ⌥← and ⌥→.
    private func card(_ entry: Board.Entry, _ held: Held?, _ radius: CGFloat, _ content: some View) -> some View {
        let lifted = held?.id == entry.id
        return content
            .background {
                if lifted { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Tone.card).shadow(color: .black.opacity(0.3), radius: 16, y: 6) }
            }
            .scaleEffect(lifted ? 1.02 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: lifted)
            // Ahead of the buttons on it, which still get every press that doesn't move.
            .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("floor"))
                .updating($dragging) { _, dragging, _ in dragging = true }
                .onChanged { drag(entry, from: $0.startLocation, to: $0.location) })
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard press.modifiers.contains(.option) else { return .ignored }
                shift(entry, by: press.key == .leftArrow ? -1 : 1)
                return .handled
            }
            .accessibilityAction(named: "Move Earlier") { shift(entry, by: -1) }
            .accessibilityAction(named: "Move Later") { shift(entry, by: 1) }
            .zIndex(top == entry.id ? 1 : 0)
            .layoutValue(key: Floor.Name.self, value: entry.id)
    }

    private func drag(_ entry: Board.Entry, from start: CGPoint, to pointer: CGPoint) {
        // Those at work and those that need you stand in one grid.
        let board = Board(store), first = entry.group == .working ? board.entries(in: .needsYou).count : 0
        let peers = board.entries(in: entry.group), own = first..<(first + peers.count)
        let grid = entry.group == .needsYou || entry.group == .working ? board.entries(in: .needsYou) + board.entries(in: .working) : peers
        let frames = places.frames
        if held?.id != entry.id {
            guard let frame = frames[entry.id], let index = peers.firstIndex(where: { $0.id == entry.id }) else { return }
            let grip = UnitPoint(x: (start.x - frame.minX) / frame.width, y: (start.y - frame.minY) / frame.height)
            held = Held(id: entry.id, group: entry.group, grip: grip, pointer: pointer, index: index, places: grid.compactMap { frames[$0.id] }, own: own)
            top = entry.id
            NSCursor.closedHand.push()
            scrollAlong()
        }
        guard var now = held, now.group == entry.group else { return }
        if now.places.count != grid.count { now.places = grid.compactMap { frames[$0.id] } }
        now.own = own
        now.pointer = pointer
        now.settle()
        held = now
    }

    private func drop() {
        scrolling?.invalidate()
        scrolling = nil
        guard let last = held else { return }
        NSCursor.pop()
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
            held = nil
            // Put back where it was, it leaves everything as it was.
            let ids = board(with: grasp(last)).entries(in: last.group).map(\.id)
            if ids != Board(store).entries(in: last.group).map(\.id) { store.arrange(ids) }
        }
    }

    private func shift(_ entry: Board.Entry, by step: Int) {
        var ids = Board(store).entries(in: entry.group).map(\.id)
        guard let from = ids.firstIndex(of: entry.id), ids.indices.contains(from + step) else { return }
        ids.swapAt(from, from + step)
        store.arrange(ids)
    }

    /// Held near the top or the bottom edge, a card takes the board along with it.
    private func scrollAlong() {
        guard let event = NSApp.currentEvent, let content = event.window?.contentView,
              let view = content.hitTest(event.locationInWindow)?.enclosingScrollView, let document = view.documentView else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard var now = held else { return }
                let seen = view.contentView.bounds, edge: CGFloat = 48
                let above = view.contentInsets.top, last = document.frame.height - seen.height
                let over = min(0, now.pointer.y - (seen.minY + above + edge)) + max(0, now.pointer.y - (seen.maxY - edge))
                let y = min(max(-above, seen.minY + over / 4), max(-above, last))
                guard over != 0, y != seen.minY else { return }
                view.contentView.scroll(to: NSPoint(x: seen.minX, y: y))
                view.reflectScrolledClipView(view.contentView)
                now.pointer.y += y - seen.minY
                now.settle()
                held = now
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrolling = timer
    }

    private func open(_ id: String) {
        guard let session = store.sessions[id] ?? store.found[id] else { return }
        store.open(session)
    }

    private func flip(_ id: String, in set: Binding<Set<String>>) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9)) {
            if set.wrappedValue.remove(id) == nil { set.wrappedValue.insert(id) }
        }
    }

    private func header(_ board: Board, _ u: CGFloat) -> some View {
        let headline = Text(board.headline)
            .font(.system(size: 26 * u, weight: .bold))
            .tracking(-0.3 * u)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
        let subline = Text(board.subline)
            .font(.system(size: 15 * u))
            .foregroundStyle(.secondary)
        return HStack(spacing: 4 * u) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14 * u) { headline; subline }.lineLimit(1)
                VStack(alignment: .leading, spacing: 2 * u) {
                    headline.fixedSize(horizontal: false, vertical: true)
                    if !board.subline.isEmpty { subline }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 16 * u)
            Group {
                Button { explaining.toggle() } label: { Label("What Shows Up Here", systemImage: "info") }
                    .help("What shows up here")
                    .popover(isPresented: $explaining, arrowEdge: .bottom) { CoverageList(coverage: store.coverage) }
                Button(action: browse) { Label("Open in Browser", systemImage: "safari") }
                    .help("Open this as a page in your browser")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(RoundStyle())
            .modifier(Slim(height: 34))
        }
        .padding(.leading, 14 * u)
        .padding(.top, 4 * u)
        .padding(.bottom, 14 * u)
    }

    private func heading(_ group: Board.Group, _ u: CGFloat) -> some View {
        HStack {
            Text(group.title)
                .font(.system(size: 13 * u, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if group == .finished {
                Button("Clear") { store.markAllSeen() }
                    .buttonStyle(PressStyle())
                    .fixedSize()
                    .modifier(Slim())
                    .help("Take everything finished off this list")
            }
        }
        .frame(minHeight: 32 * u)
        .padding(.leading, 14 * u)
        .padding(.bottom, 6 * u)
    }

    private func tile(_ entry: Board.Entry, wide: Bool, limit: Int, now: Date) -> some View {
        Tile(entry: entry, clock: entry.clock(at: now), wide: wide, limit: limit,
             isOpen: turned.contains(entry.id) == (entry.group == .finished),
             isWhole: unabridged.contains(entry.id),
             open: { open(entry.id) },
             toggle: { flip(entry.id, in: $turned) },
             expand: { flip(entry.id, in: $unabridged) })
    }

    private func empty(_ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 20 * u) {
            FigureView(agent: store.lastUsed, mood: .sleeping, still: reduceMotion).frame(width: 128 * u, height: 96 * u)
            Text("Start something in Claude Code, Codex or Antigravity and it shows up here by itself.")
                .font(.system(size: 15 * u))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8 * u) {
                ForEach([Agent.claude, .codex, .antigravity], id: \.self) { agent in
                    Button("Open \(agent.home)") { store.openHome(of: agent) }.buttonStyle(PressStyle()).fixedSize().modifier(Slim())
                }
            }
        }
        .padding(.horizontal, 14 * u)
        .padding(.top, 12 * u)
    }
}

/// The two round buttons at the top.
private struct RoundStyle: ButtonStyle {
    @Environment(\.unit) private var u

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14 * u, weight: .medium))
            .frame(width: 34 * u, height: 34 * u)
            .background(Tone.key, in: Circle())
            .overlay(Circle().fill(.primary.opacity(configuration.isPressed ? 0.14 : 0)))
            .frame(width: max(44, 34 * u))
            .padding(.vertical, reach(34 * u))
            .contentShape(Rectangle())
    }
}

// MARK: - One agent

/// An agent at work, waiting or finished: the ground it has covered, what it is, its plan, and as
/// much of what it did lately as there is height left for. Tap anywhere on it to go to the session;
/// the count beside its name folds the plan away.
private struct Tile: View {
    let entry: Board.Entry
    let clock: String
    let wide: Bool
    /// The most steps shown before you ask for all of them.
    let limit: Int
    let isOpen: Bool
    let isWhole: Bool
    let open: () -> Void
    let toggle: () -> Void
    let expand: () -> Void

    @State private var hovering = false
    @Environment(\.unit) private var u

    private var calling: Bool { entry.group == .needsYou }
    private var radius: CGFloat { 16 * u }

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * u) {
            Track(entry: entry, figure: CGSize(width: 64 * u, height: 48 * u))
                .allowsHitTesting(false)
            if wide {
                HStack(alignment: .top, spacing: 40 * u) {
                    VStack(alignment: .leading, spacing: 12 * u) {
                        words
                        lately
                        footer
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .top, spacing: 12 * u) {
                        plan.frame(maxWidth: .infinity, alignment: .leading)
                        count
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                HStack(alignment: .top, spacing: 12 * u) {
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    count
                }
                plan
                lately
                footer
            }
        }
        .padding(14 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The whole of it is one big button, with the smaller ones on top.
        .background {
            Button(action: open) { Color.clear }
                .buttonStyle(WashStyle(fill: calling ? Tone.call : Tone.card, hovering: hovering, radius: radius))
                .accessibilityHidden(true)
        }
        .onHover { hovering = $0 }
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: radius, style: .continuous))
        .focusable(interactions: .activate)
        .onKeyPress(.return) { open(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.agent.name), \(entry.name)\(calling ? ", needs you" : "")")
        .accessibilityAction(named: "Open in \(entry.destination)", open)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3 * u) {
            Text(entry.name)
                .font(.system(size: 18 * u, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !entry.line.isEmpty {
                Text(entry.line)
                    .font(.system(size: 14 * u, weight: calling ? .medium : .regular))
                    .foregroundStyle(calling ? AnyShapeStyle(Tone.callInk) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if !entry.detail.isEmpty {
                Text(entry.detail)
                    .font(.system(size: 15 * u))
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4 * u)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var count: some View {
        if !entry.steps.isEmpty {
            Button(action: toggle) {
                HStack(spacing: 6 * u) {
                    Text(entry.count).monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9 * u, weight: .semibold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
            }
            .buttonStyle(PressStyle(fill: calling ? Tone.callGround : Tone.key))
            .fixedSize()
            .modifier(Slim())
            .help(isOpen ? "Hide the steps" : "Show the steps")
            .accessibilityLabel("Step \(entry.standing + 1) of \(entry.steps.count), \(entry.caption)")
            .accessibilityHint(isOpen ? "Hides the steps" : "Shows the steps")
        }
    }

    // MARK: The plan

    @ViewBuilder
    private var plan: some View {
        if !entry.steps.isEmpty, isOpen {
            let all = entry.steps.count <= limit + 1 || isWhole
            let from = all ? 0 : min(max(0, entry.standing - 2), entry.steps.count - limit)
            let shown = all ? 0..<entry.steps.count : from..<(from + limit)
            VStack(alignment: .leading, spacing: 8 * u) {
                ForEach(shown, id: \.self) { i in
                    line(entry.steps[i].title, mark(i))
                        .accessibilityValue(entry.steps[i].status == .completed ? "Done" : entry.steps[i].status == .inProgress ? "In progress" : "To do")
                }
                .allowsHitTesting(false)
                if entry.steps.count > limit + 1 {
                    Button(isWhole ? "Show fewer" : "Show all \(entry.steps.count) steps", action: expand)
                        .buttonStyle(PressStyle(fill: calling ? Tone.callGround : Tone.key))
                        .fixedSize()
                        .modifier(Slim())
                }
            }
            .transition(.opacity)
        } else if !entry.caption.isEmpty, !entry.steps.isEmpty {
            Text(entry.caption)
                .font(.system(size: 14 * u))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .allowsHitTesting(false)
        }
    }

    /// What it did before what it's doing now. It fills the height that is left, and keeps the
    /// footer at the bottom.
    @ViewBuilder
    private var lately: some View {
        if entry.recent.isEmpty {
            Spacer(minLength: 0)
        } else {
            AsManyAsFit(least: entry.steps.isEmpty && !calling ? 3 : 0, spacing: 7 * u) {
                ForEach(Array(entry.recent.enumerated()), id: \.offset) { i, action in
                    if i == 0 {
                        // The heading and the first line go together, or not at all.
                        VStack(alignment: .leading, spacing: 7 * u) {
                            Text("Lately").font(.system(size: 13 * u, weight: .semibold)).foregroundStyle(.secondary)
                            line(action, .past)
                        }
                        .padding(.top, 6 * u)
                    } else {
                        line(action, .past)
                    }
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lately: \(entry.recent.prefix(3).joined(separator: ", "))")
        }
    }

    private enum Mark { case done, current, ahead, past }

    private func mark(_ i: Int) -> Mark {
        if entry.steps[i].status == .completed { return .done }
        return i == entry.standing && entry.group != .finished ? .current : .ahead
    }

    private func line(_ text: String, _ mark: Mark) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9 * u) {
            Group {
                switch mark {
                case .done: Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Tone.done)
                case .current: Image(systemName: "circle.fill").imageScale(.small).foregroundStyle(calling ? Tone.callInk : Tone.trail(entry.agent))
                case .ahead: Image(systemName: "circle").imageScale(.small).foregroundStyle(.tertiary)
                case .past: Image(systemName: "circle.fill").imageScale(.small).scaleEffect(0.45).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 15 * u)
            Text(text)
                .fontWeight(mark == .current ? .semibold : .regular)
                .foregroundStyle(mark == .done || mark == .past ? .secondary : .primary)
                .lineLimit(mark == .past ? 1 : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: (mark == .past ? 13 : 14) * u))
        .accessibilityElement(children: .combine)
    }

    // MARK: Where it is, and the way there

    private var footer: some View {
        HStack(spacing: 12 * u) {
            if calling { openButton }
            Label(entry.place, systemImage: entry.isCloud ? "cloud" : "laptopcomputer")
                .labelStyle(PlaceLabel())
                .help(entry.isCloud ? "Running in the cloud" : "Running on this Mac")
                .layoutPriority(1)
                .accessibilityLabel(entry.isCloud ? "\(entry.place), in the cloud" : "\(entry.place), on this Mac")
            if !clock.isEmpty { Text(clock).monospacedDigit().fixedSize() }
            // Side by side with others there may be no room for this. Better none of it than half.
            if entry.steps.isEmpty, !entry.caption.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Text(entry.caption).monospacedDigit()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 0)
            if !calling { openButton }
        }
        .font(.system(size: 13 * u))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var openButton: some View {
        Button("Open in \(entry.destination)", action: open)
            .buttonStyle(calling ? PressStyle(fill: Tone.callInk, ink: Tone.call, weight: .semibold) : PressStyle())
            .fixedSize()
            .modifier(Slim())
    }
}

/// The symbol close to its text, as part of the same word.
private struct PlaceLabel: LabelStyle {
    @Environment(\.unit) private var u

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6 * u) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// The plan as ground to cover, one stretch for each step, with the figure standing on the step it
/// has come to. Without a plan there is no telling how far is left, so there's no ground, only the figure.
private struct Track: View {
    let entry: Board.Entry
    let figure: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.unit) private var u

    var body: some View {
        let count = entry.steps.count
        let thick = 5 * u
        GeometryReader { proxy in
            let gap: CGFloat = count > 24 ? 1 : 3 * u
            let stretch = count > 0 ? max(0, (proxy.size.width - gap * CGFloat(count - 1)) / CGFloat(count)) : 0
            let middle = (CGFloat(entry.standing) + 0.5) * stretch + CGFloat(entry.standing) * gap
            let x = count > 0 ? min(max(middle, figure.width / 2), max(figure.width, proxy.size.width) - figure.width / 2) : figure.width / 2

            FigureView(agent: entry.agent, mood: entry.mood, still: reduceMotion)
                .frame(width: figure.width, height: figure.height)
                .position(x: x, y: figure.height / 2)
                .animation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.8), value: entry.standing)

            HStack(spacing: gap) {
                ForEach(Array(entry.steps.enumerated()), id: \.offset) { _, step in
                    RoundedRectangle(cornerRadius: thick / 2).fill(ground)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: thick / 2).fill(trail)
                                .frame(width: stretch * (step.status == .completed ? 1 : step.status == .inProgress ? 0.5 : 0))
                        }
                }
            }
            .frame(height: thick)
            .offset(y: figure.height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: entry.completed)
        }
        // As tall without ground as with it, so names side by side stand on one line.
        .frame(height: figure.height + thick)
        .accessibilityHidden(true)
    }

    private var ground: Color { entry.group == .needsYou ? Tone.callGround : Tone.ground }
    private var trail: Color { entry.group == .finished ? Tone.done : Tone.trail(entry.agent) }
}

// MARK: - The quiet ones

/// An agent with nothing to do, asleep beside its name.
private struct Sleeper: View {
    let entry: Board.Entry
    let still: Bool
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.unit) private var u

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12 * u) {
                FigureView(agent: entry.agent, mood: .sleeping, still: still).frame(width: 48 * u, height: 36 * u)
                VStack(alignment: .leading, spacing: 2 * u) {
                    Text(entry.name)
                        .font(.system(size: 14 * u, weight: .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Label(entry.place, systemImage: entry.isCloud ? "cloud" : "laptopcomputer")
                        .labelStyle(PlaceLabel())
                        .font(.system(size: 12 * u))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14 * u)
            .padding(.vertical, 10 * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(WashStyle(hovering: hovering, radius: 14 * u))
        .onHover { hovering = $0 }
        .help("Open in \(entry.destination)")
        .accessibilityLabel("\(entry.agent.name), \(entry.name), \(entry.isCloud ? "in the cloud" : "on this Mac"), quiet")
    }
}

// MARK: - What shows up here

private struct CoverageList: View {
    let coverage: [Coverage]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What shows up here").font(.system(size: 20, weight: .semibold))
            ForEach(coverage) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: item.state == .on ? "checkmark.circle.fill" : item.state == .off ? "circle.dashed" : "minus.circle")
                        .foregroundStyle(item.state == .on ? AnyShapeStyle(Tone.done) : AnyShapeStyle(.secondary))
                        .accessibilityLabel(item.state == .on ? "Shown" : item.state == .off ? "Not set up" : "Can’t be shown")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(item.agent.name), \(item.place == "This Mac" ? "on this Mac" : item.place == "Cloud" ? "in the cloud" : "remote")")
                            .font(.system(size: 16, weight: .medium))
                        Text(item.note)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 16))
            }
        }
        .padding(24)
        .frame(width: 440, alignment: .leading)
    }
}
