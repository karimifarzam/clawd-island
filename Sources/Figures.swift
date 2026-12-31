import AppKit
import ImageIO
import SQLite3
import SwiftUI

// MARK: - Whose figure

extension Palette {
    /// Each agent's colour, for its spinner, progress ring and step list.
    static func accentNS(_ agent: Agent) -> NSColor {
        switch agent {
        case .claude: return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)
        case .codex: return NSColor(white: 0.9, alpha: 1)
        case .antigravity: return NSColor(srgbRed: 0.278, green: 0.588, blue: 0.890, alpha: 1)
        }
    }

    static func accent(_ agent: Agent) -> Color { Color(nsColor: accentNS(agent)) }
}

/// The figure for a session's agent: Clawd for Claude Code, your own pet for Codex, and
/// Gemini's sparkle for Antigravity. Each acts out the same moods.
struct FigureView: View {
    let agent: Agent
    let mood: Mood
    /// Strikes the mood's pose without moving, for those who have asked macOS to reduce motion.
    var still = false

    var body: some View {
        switch agent {
        case .claude: ClawdView(mood: mood, still: still)
        case .codex: CodexPetView(mood: mood, still: still)
        case .antigravity: SparkleView(mood: mood, still: still)
        }
    }
}

extension GlyphView {
    /// A looping animation through `values`, holding each for its own number of seconds.
    static func frames(_ keyPath: String, _ values: [Any], holding seconds: [Double]) -> CAKeyframeAnimation {
        let total = max(0.001, seconds.reduce(0, +))
        var times: [NSNumber] = [0]
        var elapsed = 0.0
        for s in seconds {
            elapsed += s
            times.append(NSNumber(value: min(1, elapsed / total)))
        }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times  // one more than the values, as discrete keyframes want
        animation.calculationMode = .discrete
        animation.duration = total
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// A smooth back-and-forth between two values, played by the window server.
    static func swing(_ keyPath: String, from: CGFloat, to: CGFloat, over seconds: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = seconds
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// The hops every figure shares: a little bounce while waiting on you, a jump for joy.
    static func hop(for mood: Mood, height: CGFloat) -> CAKeyframeAnimation? {
        switch mood {
        case .waiting:
            let pattern: [CGFloat] = [1, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            return steps("transform.translation.y", pattern.map { $0 * height }, every: 0.125)
        case .happy:
            let pattern: [CGFloat] = [0, 1, 2, 2, 1, 0]
            return steps("transform.translation.y", pattern.map { $0 * height }, every: 0.125)
        default:
            return nil
        }
    }
}

// MARK: - Codex: your pet

/// A Codex pet, as the Codex app draws it.
///
/// The format is OpenAI's: a spritesheet of 192 × 208 cells, eight to a row and one row per
/// state, each frame held for its own few milliseconds. The first nine rows are the states;
/// newer sheets add rows of the pet looking around, which the island has no use for, and the
/// newest (17 rows) have fewer frames to a state, held for longer.
/// The sheet is scaled down once, when first needed, to about the size the island draws it
/// at, and every frame is trimmed to the part of its cell the pet actually fills.
final class CodexPet {
    enum Row: Int {
        case idle = 0, runningRight, runningLeft, waving, jumping, failed, waiting, running, review
    }

    /// How long each used frame of a row is held, in milliseconds, left to right.
    private static let timing: [Row: [Double]] = [
        .idle: [280, 110, 110, 140, 140, 320],
        .runningRight: [120, 120, 120, 120, 120, 120, 120, 220],
        .runningLeft: [120, 120, 120, 120, 120, 120, 120, 220],
        .waving: [140, 140, 140, 280],
        .jumping: [140, 140, 140, 140, 280],
        .failed: [140, 140, 140, 140, 140, 140, 140, 240],
        .waiting: [150, 150, 150, 150, 150, 260],
        .running: [120, 120, 120, 120, 120, 220],
        .review: [150, 150, 150, 150, 150, 280],
    ]
    /// The same for a sheet of 17 rows.
    private static let timing17: [Row: [Double]] = [
        .idle: [2010, 990, 1260, 2340],
        .runningRight: [120, 120, 120, 120],
        .runningLeft: [120, 120, 120, 120],
        .waving: [140, 140, 140, 280],
        .jumping: [175, 175, 175, 315],
        .failed: [280, 280, 280, 380],
        .waiting: [225, 225, 225, 335],
        .running: [180, 180, 180, 280],
        .review: [225, 225, 225, 355],
    ]

    /// The rows the island plays. Frames are trimmed to what these fill between them, so the
    /// pet keeps one size and one footing whatever it is doing.
    private static let played: [Row] = [.idle, .jumping, .waiting, .running, .review]

    /// Where a pet's spritesheet is kept.
    enum Source: Equatable {
        /// A file: a pet folder's sheet, or the island's own copy of a pet kept in your account.
        case file(URL, modified: Date)
        /// A stretch of the Codex app's own archive, for the pets that come with it.
        case archived(URL, offset: UInt64, length: Int)
    }

    let source: Source
    /// A trimmed frame's width over its height.
    let aspect: CGFloat
    private let sheet: CGImage
    private let timing: [Row: [Double]]
    private let cell: CGSize
    private let trim: CGRect
    private var cut: [Row: [CGImage]] = [:]

    private init(source: Source, sheet: CGImage, rows: Int) {
        self.source = source
        self.sheet = sheet
        timing = rows >= 17 ? Self.timing17 : Self.timing
        cell = CGSize(width: CGFloat(sheet.width / 8), height: CGFloat(sheet.height / rows))
        trim = Self.filled(of: sheet, cell: cell, rows: rows, timing: timing)
        aspect = trim.width / trim.height
    }

    /// A row's frames, and how long to hold each, in seconds.
    func frames(_ row: Row) -> (images: [CGImage], seconds: [Double]) {
        let timing = timing[row] ?? [150]
        if cut[row] == nil {
            cut[row] = timing.indices.compactMap { column in
                sheet.cropping(to: trim.offsetBy(dx: CGFloat(column) * cell.width, dy: CGFloat(row.rawValue) * cell.height))
            }
        }
        let images = cut[row] ?? []
        return (images, Array(timing.prefix(images.count)).map { $0 / 1000 })
    }

    /// A row's frames side by side as a PNG, for the page in the browser.
    func strip(_ row: Row) -> Data? {
        let images = frames(row).images
        guard let first = images.first,
              let context = CGContext(data: nil, width: first.width * images.count, height: first.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, image) in images.enumerated() {
            context.draw(image, in: CGRect(x: i * first.width, y: 0, width: first.width, height: first.height))
        }
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// The part of a cell that the pet's poses fill, across the rows the island plays.
    private static func filled(of sheet: CGImage, cell: CGSize, rows: Int, timing: [Row: [Double]]) -> CGRect {
        let whole = CGRect(origin: .zero, size: cell)
        let width = sheet.width, height = sheet.height
        let w = Int(cell.width), h = Int(cell.height)
        guard w > 0, h > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return whole }
        context.draw(sheet, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return whole }

        var minX = w, minY = h, maxX = -1, maxY = -1
        for row in played where row.rawValue < rows {
            for column in 0..<min(8, timing[row]?.count ?? 0) {
                for y in 0..<h {
                    // The bitmap's first line is the top of the sheet, as rows are counted.
                    let line = pixels + ((row.rawValue * h + y) * width + column * w) * 4
                    for x in 0..<w where line[x * 4 + 3] > 24 {
                        minX = min(minX, x)
                        maxX = max(maxX, x)
                        minY = min(minY, y)
                        maxY = max(maxY, y)
                    }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return whole }
        let found = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return found.insetBy(dx: -2, dy: -2).intersection(whole)
    }

    // MARK: Which pet

    /// Sent on the main thread when another pet has been loaded (or the first look for one is over).
    static let changed = Notification.Name("ClawdIslandCodexPetChanged")

    private static var loaded: CodexPet?
    private static var lookedAt = Date.distantPast
    private static var looking = false
    private static let queue = DispatchQueue(label: "clawd.island.pet", qos: .utility)
    /// True once the first look has finished, whether or not it found a pet.
    private(set) static var hasLooked = false

    /// The pet to draw, or nil if there is none to be had (or it is still being fetched).
    /// Looked for again at most every 30 seconds, so a change of pet in Codex turns up by itself.
    static var current: CodexPet? {
        look()
        return loaded
    }

    /// Finds and loads the pet off the main thread, and says so (`changed`) if it is a new one.
    static func look() {
        guard !looking, Date().timeIntervalSince(lookedAt) > 30 else { return }
        looking = true
        lookedAt = Date()
        let have = loaded?.source
        queue.async {
            let source = choose()
            let pet = source == have ? nil : source.flatMap(load)
            DispatchQueue.main.async {
                looking = false
                let first = !hasLooked
                hasLooked = true
                if source != have { loaded = pet }
                if source != have || first { NotificationCenter.default.post(name: changed, object: nil) }
            }
        }
    }

    private static var home: URL {
        let custom = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        return URL(fileURLWithPath: custom.isEmpty ? NSHomeDirectory() + "/.codex" : custom)
    }

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// The pet you picked with `defaults write local.clawd.island codexPet <id or folder>`;
    /// otherwise the one selected in Codex (Settings › Appearance › Pets); otherwise the pet
    /// Codex starts everyone off with, or the newest in ~/.codex/pets.
    private static func choose() -> Source? {
        if let picked = UserDefaults.standard.string(forKey: "codexPet"), !picked.isEmpty {
            if picked.hasPrefix("/") || picked.hasPrefix("~") {
                if let source = sheet(in: URL(fileURLWithPath: (picked as NSString).expandingTildeInPath)) { return source }
            } else if let source = named(picked) {
                return source
            }
        }
        if let selected = selectedID() {
            if let source = named(selected) { return source }
        } else if let newest = newestLocal() {
            return newest  // the Codex CLI on its own has pets but no setting for them
        }
        return builtIn("codex") ?? newestLocal()
    }

    /// The id of the pet selected in the Codex app, which keeps it in ~/.codex/config.toml:
    ///
    ///     [desktop]
    ///     selected-avatar-id = "pet_6ae5…"
    private static func selectedID() -> String? {
        guard let text = try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8) else { return nil }
        var inDesktop = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inDesktop = line == "[desktop]"
                continue
            }
            guard inDesktop, line.hasPrefix("selected-avatar-id"), let equals = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// The pet with this id, as Codex writes them: "custom:<folder>" for one in ~/.codex/pets,
    /// "pet_…" for one kept in your ChatGPT account, and a plain name ("codex", "dewey") for
    /// one that comes with the app.
    private static func named(_ id: String) -> Source? {
        if id.hasPrefix("custom:") { return local(String(id.dropFirst(7))) }
        if id.hasPrefix("pet_") { return cloud(id) }
        return local(id) ?? builtIn(id)
    }

    // MARK: Pets in ~/.codex/pets

    private static func local(_ name: String) -> Source? {
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        // Older versions of Codex called them avatars.
        for (folder, manifest) in [("pets", "pet.json"), ("avatars", "avatar.json")] {
            if let source = sheet(in: home.appendingPathComponent(folder).appendingPathComponent(name), manifest: manifest) { return source }
        }
        // A folder needn't be named after its pet.
        return localPets().first { manifest(in: $0)?["id"] as? String == name }.flatMap { sheet(in: $0) }
    }

    private static func localPets() -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent("pets"), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("pet.json").path) }
    }

    private static func newestLocal() -> Source? {
        localPets().max { (modified($0) ?? .distantPast) < (modified($1) ?? .distantPast) }.flatMap { sheet(in: $0) }
    }

    private static func manifest(in folder: URL, named name: String = "pet.json") -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The spritesheet in a pet's folder: the one its manifest names, or the usual one.
    private static func sheet(in folder: URL, manifest name: String = "pet.json") -> Source? {
        var names = ["spritesheet.webp", "spritesheet.png"]
        if let path = manifest(in: folder, named: name)?["spritesheetPath"] as? String,
           !path.isEmpty, !path.hasPrefix("/"), !path.contains("..") {
            names.insert(path, at: 0)
        }
        for name in names {
            let url = folder.appendingPathComponent(name)
            if let modified = modified(url) { return .file(url, modified: modified) }
        }
        return nil
    }

    // MARK: Pets kept in your ChatGPT account

    /// Lookups in Codex's cache that found nothing, and when, so they aren't repeated at once.
    private static var missed: [String: Date] = [:]

    /// A pet kept in your ChatGPT account ("pet_…"), as pets made in the Codex app now are.
    /// Codex downloads its sheet whenever it shows the pet, so the sheet is in Codex's cache
    /// on this Mac. The island keeps a copy of its own, since a cache forgets.
    private static func cloud(_ id: String) -> Source? {
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        let fm = FileManager.default
        let folder = URL(fileURLWithPath: Paths.dir + "/pets")
        let kept = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(id + "~") }

        if let address = artwork(of: id) {
            // Named after where it came from, so new artwork for the same pet is fetched afresh.
            let version = address.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
            let copy = folder.appendingPathComponent(id + "~" + String(String(version).suffix(80)))
            if let modified = modified(copy) { return .file(copy, modified: modified) }
            if missed[copy.lastPathComponent].map({ Date().timeIntervalSince($0) < 300 }) != true {
                if let image = cached(host: address.host, path: address.path) {
                    try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    if (try? image.write(to: copy, options: .atomic)) != nil, let modified = modified(copy) {
                        for old in kept { try? fm.removeItem(at: old) }
                        return .file(copy, modified: modified)
                    }
                } else {
                    missed[copy.lastPathComponent] = Date()
                }
            }
        }
        // Failing that, whatever copy of it the island already has.
        return kept.max { (modified($0) ?? .distantPast) < (modified($1) ?? .distantPast) }
            .flatMap { url in modified(url).map { .file(url, modified: $0) } }
    }

    /// Where Codex downloads a pet's sheet from, as the app's own state records it
    /// ("cloud-pet-artwork-cache": the pets it has shown, each with its id and address).
    private static func artwork(of id: String) -> (host: String, path: String)? {
        for value in state("cloud-pet-artwork-cache") {
            for pet in (value as? [String: Any])?["pets"] as? [[String: Any]] ?? [] where pet["id"] as? String == id {
                if let raw = pet["spritesheetUrl"] as? String, let url = URLComponents(string: raw),
                   let host = url.host, url.path.count > 1 {
                    return (host, url.path)
                }
            }
        }
        return nil
    }

    /// Every value the Codex app's state holds under `key` (it keeps one per account): from
    /// ~/.codex/.codex-global-state.sqlite, or the JSON file that older versions wrote.
    private static func state(_ key: String) -> [Any] {
        var values: [Any] = []
        var db: OpaquePointer?
        if sqlite3_open_v2(home.appendingPathComponent(".codex-global-state.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
            sqlite3_busy_timeout(db, 250)
            var statement: OpaquePointer?
            // `key` is one of this file's own constants, never anything read from elsewhere.
            if sqlite3_prepare_v2(db, "SELECT value FROM settings WHERE key = '\(key)'", -1, &statement, nil) == SQLITE_OK {
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let text = sqlite3_column_text(statement, 0) else { continue }
                    if let value = try? JSONSerialization.jsonObject(with: Data(String(cString: text).utf8), options: [.fragmentsAllowed]) {
                        values.append(value)
                    }
                }
            }
            sqlite3_finalize(statement)
        }
        sqlite3_close(db)
        if !values.isEmpty { return values }

        let file = home.appendingPathComponent(".codex-global-state.json")
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size < 8_000_000,
              let data = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        if let value = root[key] { values.append(value) }
        for case let account as [String: Any] in root.values {
            if let value = account[key] { values.append(value) }
        }
        return values
    }

    /// The newest image the Codex app has cached from this address. Its cache is Chromium's
    /// "simple" kind: one file per response, holding a 24-byte header, the key (which ends
    /// with the address), and then the response itself.
    private static func cached(host: String, path: String) -> Data? {
        let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/Codex/Default/Cache/Cache_Data")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .filter { $0.lastPathComponent.hasSuffix("_0") }
            .sorted { (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast) }
        let magic: [UInt8] = [0x30, 0x5C, 0x72, 0xA7, 0x1B, 0x6D, 0xFB, 0xFC]
        let wanted = Data((host + path).utf8)

        for file in files {
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let head = try? handle.read(upToCount: 4096), head.count > 24, head.prefix(8).elementsEqual(magic) else { continue }
            let keyLength = Int(head[12]) | Int(head[13]) << 8 | Int(head[14]) << 16 | Int(head[15]) << 24
            guard keyLength > 0, 24 + keyLength <= head.count,
                  let match = head[24..<(24 + keyLength)].range(of: wanted),
                  match.upperBound == 24 + keyLength || head[match.upperBound] == UInt8(ascii: "?") else { continue }
            guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 64 << 20,
                  let rest = try? handle.readToEnd() else { continue }
            let body = Data((head + rest).dropFirst(24 + keyLength))
            if let length = imageLength(body) { return body.prefix(length) }
        }
        return nil
    }

    /// How many bytes the PNG or WebP image at the start of `data` takes up; nil if it isn't one.
    static func imageLength(_ data: Data) -> Int? {
        let bytes = [UInt8](data)
        func big(_ at: Int) -> Int { Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) }
        func little(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        guard bytes.count > 16 else { return nil }

        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            // Chunks, each a length, a four-letter type, that much data and a checksum, up to "IEND".
            var at = 8
            while at + 12 <= bytes.count {
                let end = at + 12 + big(at)
                guard end <= bytes.count else { return nil }
                if bytes[(at + 4)..<(at + 8)].elementsEqual(Array("IEND".utf8)) { return end }
                at = end
            }
            return nil
        }
        if bytes.starts(with: Array("RIFF".utf8)), bytes[8..<12].elementsEqual(Array("WEBP".utf8)) {
            let length = 8 + little(4)
            return length <= bytes.count ? length : nil
        }
        return nil
    }

    // MARK: Pets that come with the Codex app

    private static var archive: (url: URL, modified: Date, sheets: [String: (offset: UInt64, length: Int)])?

    /// A pet that comes with the Codex app ("codex", "dewey", "hoots"…). Their sheets are
    /// inside the app, in webview.asar.
    private static func builtIn(_ name: String) -> Source? {
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        var apps = (LSCopyApplicationURLsForBundleIdentifier("com.openai.codex" as CFString, nil)?.takeRetainedValue() as? [URL]) ?? []
        apps += ["/Applications/Codex.app", NSHomeDirectory() + "/Applications/Codex.app"].map { URL(fileURLWithPath: $0) }
        for app in apps {
            let url = app.appendingPathComponent("Contents/Resources/webview.asar")
            guard let modified = modified(url) else { continue }
            if archive?.url != url || archive?.modified != modified {
                archive = (url, modified, sheets(in: url))
            }
            if let entry = archive?.sheets[name] { return .archived(url, offset: entry.offset, length: entry.length) }
        }
        return nil
    }

    /// The spritesheets in an Electron archive, by pet. An "asar" is a JSON index of names,
    /// sizes and offsets, followed by the files end to end.
    private static func sheets(in archive: URL) -> [String: (offset: UInt64, length: Int)] {
        guard let handle = try? FileHandle(forReadingFrom: archive) else { return [:] }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 16), prefix.count == 16 else { return [:] }
        func number(_ at: Int) -> Int { Int(prefix[at]) | Int(prefix[at + 1]) << 8 | Int(prefix[at + 2]) << 16 | Int(prefix[at + 3]) << 24 }
        let indexLength = number(12)
        guard indexLength > 0, indexLength < 64 << 20,
              let json = try? handle.read(upToCount: indexLength), json.count == indexLength,
              let index = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return [:] }
        let base = UInt64(8 + number(4))

        var found: [String: (offset: UInt64, length: Int)] = [:]
        func walk(_ node: [String: Any]) {
            for (name, child) in node["files"] as? [String: Any] ?? [:] {
                guard let child = child as? [String: Any] else { continue }
                if child["files"] != nil {
                    walk(child)
                    continue
                }
                // "codex-spritesheet-v6.922b99db4b.webp". Each pet has a small sheet as well; the full one is the bigger.
                guard let marker = name.range(of: "-spritesheet-v"), name.hasSuffix(".webp") || name.hasSuffix(".png"),
                      let length = child["size"] as? Int, let offset = (child["offset"] as? String).flatMap({ UInt64($0) }) else { continue }
                let pet = String(name[..<marker.lowerBound])
                if length > (found[pet]?.length ?? 0) { found[pet] = (base + offset, length) }
            }
        }
        walk(index)
        return found
    }

    // MARK: Loading

    private static func load(_ source: Source) -> CodexPet? {
        var image: CGImageSource?
        switch source {
        case .file(let url, _):
            image = CGImageSourceCreateWithURL(url as CFURL, nil)
        case .archived(let url, let offset, let length):
            if let handle = try? FileHandle(forReadingFrom: url) {
                try? handle.seek(toOffset: offset)
                if let data = try? handle.read(upToCount: length), data.count == length {
                    image = CGImageSourceCreateWithData(data as CFData, nil)
                }
                try? handle.close()
            }
        }
        guard let image,
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width >= 8,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            NSLog("Clawd Island: could not read the Codex pet at \(source)")
            return nil
        }
        // A cell is 208/192 as tall as it is wide: that makes nine rows, or eleven in newer sheets.
        let rows = max(9, Int((Double(height) / (Double(width) / 8 * 208 / 192)).rounded()))
        // Cells 120 × 130 pixels: whole numbers, and a pet a little bigger than the island draws it on a Retina display.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 130 * rows,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let sheet = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary), sheet.width >= 8, sheet.height >= rows else {
            NSLog("Clawd Island: could not read the Codex pet at \(source)")
            return nil
        }
        return CodexPet(source: source, sheet: sheet, rows: rows)
    }
}

struct CodexPetView: NSViewRepresentable {
    var mood: Mood
    var still = false

    func makeNSView(context: Context) -> PetSprite {
        let view = PetSprite()
        view.still = still
        view.mood = mood
        return view
    }

    func updateNSView(_ view: PetSprite, context: Context) {
        view.still = still
        view.mood = mood
    }
}

/// Your Codex pet, playing the row of its sheet that matches the mood: working while Codex
/// works, its waiting pose when Codex needs you, a jump when a turn is done, then the
/// review pose until you look. If no pet can be found on this Mac, a small terminal stands in.
final class PetSprite: GlyphView {
    var mood: Mood = .sleeping {
        didSet { if mood != oldValue { refresh() } }
    }

    private let figure = CALayer()
    private var watching: NSObjectProtocol?

    deinit {
        if let watching { NotificationCenter.default.removeObserver(watching) }
    }

    override func rebuild() {
        guard let root = layer else { return }
        if figure.superlayer == nil {
            figure.contentsGravity = .resizeAspect
            root.addSublayer(figure)
            // The pet is loaded in the background, and can be changed in Codex at any time.
            watching = NotificationCenter.default.addObserver(forName: CodexPet.changed, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            }
        }
        figure.removeAllAnimations()
        figure.opacity = mood == .sleeping ? 0.72 : 1
        figure.contentsScale = window?.backingScaleFactor ?? 2

        guard let pet = CodexPet.current else {
            // Nothing until the first look is over; then, with no pet to be had, the stand-in.
            figure.contents = nil
            if CodexPet.hasLooked { standIn() }
            return
        }

        // As tall as the space allows and a touch more, the pill having room above and below.
        var size = CGSize(width: bounds.height * 1.12 * pet.aspect, height: bounds.height * 1.12)
        if size.width > bounds.width { size = CGSize(width: bounds.width, height: bounds.width / pet.aspect) }
        figure.frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        if let hop = Self.hop(for: mood, height: bounds.height / 14) { figure.add(hop, forKey: "hop") }

        let row: CodexPet.Row
        switch mood {
        case .sleeping: row = .idle
        case .resting: row = .review
        case .thinking, .working: row = .running
        case .waiting: row = .waiting
        case .happy: row = .jumping
        }
        let (images, seconds) = pet.frames(row)
        figure.contents = images.first
        guard images.count > 1 else { return }
        // Asleep, it breathes at half speed.
        let held = mood == .sleeping ? seconds.map { $0 * 2 } : seconds
        figure.add(Self.frames("contents", images, holding: held), forKey: "frames")
    }

    /// No pet to show: a terminal glyph, pulsing while Codex works.
    private func standIn() {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Palette.accentNS(.codex), .black]))
        figure.contents = NSImage(systemSymbolName: "apple.terminal.fill", accessibilityDescription: "Codex")?
            .withSymbolConfiguration(config)
        let side = bounds.height * 0.8
        figure.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        if let hop = Self.hop(for: mood, height: bounds.height / 14) { figure.add(hop, forKey: "hop") }
        if mood == .thinking || mood == .working {
            figure.add(Self.steps("opacity", [1, 0.55], every: mood == .working ? 0.25 : 0.6), forKey: "opacity")
        }
    }
}

// MARK: - Antigravity: Gemini's sparkle

struct SparkleView: NSViewRepresentable {
    var mood: Mood
    var still = false

    func makeNSView(context: Context) -> SparkleGlyph {
        let view = SparkleGlyph()
        view.still = still
        view.mood = mood
        return view
    }

    func updateNSView(_ view: SparkleGlyph, context: Context) {
        view.still = still
        view.mood = mood
    }
}

/// Gemini's four-pointed sparkle in its blue-to-violet gradient. It turns while Antigravity
/// works (a quarter turn brings it back to where it started, so the loop never jumps),
/// hops when it needs you, and twinkles when it's done.
final class SparkleGlyph: GlyphView {
    var mood: Mood = .sleeping {
        didSet { if mood != oldValue { refresh() } }
    }

    private let holder = CALayer()     // hops
    private let spinner = CALayer()    // turns
    private let gradient = CAGradientLayer()  // breathes and twinkles
    private let shape = CAShapeLayer()

    override func rebuild() {
        guard let root = layer else { return }
        if holder.superlayer == nil {
            gradient.colors = [
                NSColor(srgbRed: 0.18, green: 0.47, blue: 0.96, alpha: 1).cgColor,
                NSColor(srgbRed: 0.45, green: 0.45, blue: 0.90, alpha: 1).cgColor,
                NSColor(srgbRed: 0.72, green: 0.45, blue: 0.82, alpha: 1).cgColor,
            ]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            shape.fillColor = NSColor.black.cgColor
            gradient.mask = shape
            spinner.addSublayer(gradient)
            holder.addSublayer(spinner)
            root.addSublayer(holder)
        }
        for part in [holder, spinner, gradient] { part.removeAllAnimations() }

        let side = (min(bounds.width, bounds.height) * 0.92).rounded()
        holder.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        spinner.frame = holder.bounds
        gradient.frame = spinner.bounds
        shape.frame = gradient.bounds
        shape.path = Self.sparkle(in: gradient.bounds)
        holder.opacity = mood == .sleeping ? 0.6 : 1

        func turn(every seconds: Double) {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = -CGFloat.pi / 2
            spin.duration = seconds
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            spinner.add(spin, forKey: "spin")
        }
        func twinkle() {
            let animation = CAKeyframeAnimation(keyPath: "transform.scale")
            animation.values = [1, 1, 0.78, 1]
            animation.keyTimes = [0, 0.9, 0.95, 1]
            animation.duration = 2.4
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            gradient.add(animation, forKey: "twinkle")
        }

        if let hop = Self.hop(for: mood, height: side / 12) { holder.add(hop, forKey: "hop") }

        switch mood {
        case .sleeping:
            gradient.add(Self.swing("transform.scale", from: 0.82, to: 0.9, over: 1.5), forKey: "breathe")
        case .resting:
            twinkle()
        case .thinking:
            turn(every: 1.6)
            gradient.add(Self.swing("transform.scale", from: 0.9, to: 1, over: 0.8), forKey: "breathe")
        case .working:
            turn(every: 0.6)
            gradient.add(Self.swing("transform.scale", from: 0.88, to: 1, over: 0.3), forKey: "breathe")
        case .waiting:
            twinkle()
        case .happy:
            turn(every: 0.75)
        }
    }

    /// Four points joined by curves that sweep in towards the centre.
    static func sparkle(in rect: CGRect) -> CGPath {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let pull = r * 0.2  // how far the curves stay out from the very centre
        let path = CGMutablePath()
        let tips = [CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x + r, y: c.y), CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y)]
        let bends = [CGPoint(x: c.x + pull, y: c.y + pull), CGPoint(x: c.x + pull, y: c.y - pull),
                     CGPoint(x: c.x - pull, y: c.y - pull), CGPoint(x: c.x - pull, y: c.y + pull)]
        path.move(to: tips[0])
        for i in 0..<4 { path.addQuadCurve(to: tips[(i + 1) % 4], control: bends[i]) }
        path.closeSubpath()
        return path
    }
}
