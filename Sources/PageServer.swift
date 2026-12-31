import AppKit
import Combine
import Network

/// Serves the page that shows every agent in the browser, at http://localhost:25293 (C-L-A-W-D on
/// a phone's keys). It answers this Mac only, and nothing it holds goes anywhere else.
///
/// The page itself is an empty shell anyone on this Mac could fetch. What the agents are doing goes
/// only to a page that has the key, which the app hands over when it opens the browser: in the
/// address after the "#", which browsers keep to themselves. The page remembers it, so a bookmark
/// works from then on.
///
/// `defaults write local.clawd.island page -bool false` turns it off, and `pagePort` moves it.
@MainActor
final class PageServer {
    private let store: SessionStore
    private let port: UInt16
    private let key: String
    private var listener: NWListener?
    private var readers: [ObjectIdentifier: NWConnection] = [:]
    private var last = Data()
    private var updates: AnyCancellable?
    private var petChanges: NSObjectProtocol?

    /// Why the page can't be opened, or nil if it can.
    private(set) var problem: String?

    init(store: SessionStore) {
        self.store = store
        let chosen = UserDefaults.standard.integer(forKey: "pagePort")
        port = UInt16(exactly: chosen).flatMap { $0 > 0 ? $0 : nil } ?? 25293
        key = Self.loadKey()
    }

    func start() {
        guard UserDefaults.standard.object(forKey: "page") as? Bool ?? true else {
            problem = "The page is switched off. To switch it on, run “defaults delete local.clawd.island page” and restart Clawd Island."
            return
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            problem = "The page couldn’t be started on port \(port)."
            return
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready: self.problem = nil
                case .failed(let error):
                    NSLog("Clawd Island: the page couldn't be served on port \(self.port): \(error)")
                    self.problem = "Something else on this Mac is using port \(self.port). To move the page, run “defaults write local.clawd.island pagePort 25294” and restart Clawd Island."
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener

        updates = store.objectWillChange
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.publish() }
        petChanges = NotificationCenter.default.addObserver(forName: CodexPet.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
        beat()
    }

    /// Opens the page in your browser, with the key.
    func open() {
        if let problem {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "The agents page isn’t available"
            alert.informativeText = problem
            alert.runModal()
            return
        }
        NSWorkspace.shared.open(URL(string: "http://localhost:\(port)/#\(key)")!)
    }

    // MARK: The key

    private static func loadKey() -> String {
        let file = Paths.dir + "/page.key"
        if let data = FileManager.default.contents(atPath: file) {
            let key = String(decoding: data, as: UTF8.self)
            if key.count == 64, key.allSatisfy(\.isHexDigit) { return key }
        }
        var random = SystemRandomNumberGenerator()
        let key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &random)) }.joined()
        FileManager.default.createFile(atPath: file, contents: Data(key.utf8), attributes: [.posixPermissions: 0o600])
        return key
    }

    // MARK: Requests

    private struct Request {
        var method = "", path = "", headers: [String: String] = [:], body = Data()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(connection, Data())
        // A browser sometimes opens a connection ahead of time and never uses it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak connection] in
            guard let connection, self?.readers[ObjectIdentifier(connection)] == nil else { return }
            connection.cancel()
        }
    }

    private func receive(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 << 10) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let all = sofar + (data ?? Data())
                if let request = Self.parse(all) {
                    self.answer(request, connection)
                } else if done || error != nil || all.count > 32 << 10 {
                    connection.cancel()
                } else {
                    self.receive(connection, all)
                }
            }
        }
    }

    /// The request, once all of it has arrived.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return nil }
        var request = Request(method: String(first[0]), path: String(first[1].prefix { $0 != "?" }))
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            request.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        request.body = Data(data[end.upperBound...])
        guard request.body.count >= Int(request.headers["content-length"] ?? "0") ?? 0 else { return nil }
        return request
    }

    private static let files = [
        "/": ("index.html", "text/html; charset=utf-8"),
        "/page.css": ("page.css", "text/css; charset=utf-8"),
        "/page.js": ("page.js", "text/javascript; charset=utf-8"),
    ]

    private func answer(_ request: Request, _ connection: NWConnection) {
        // Only by these names: another site's address pointed at this Mac doesn't get in.
        guard ["localhost:\(port)", "127.0.0.1:\(port)"].contains(request.headers["host"] ?? "") else {
            return send(connection, "403 Forbidden")
        }
        if request.method == "GET", let (name, type) = Self.files[request.path] {
            guard let folder = Bundle.main.resourceURL, let data = try? Data(contentsOf: folder.appendingPathComponent("web/" + name)) else {
                return send(connection, "404 Not Found")
            }
            return send(connection, "200 OK", data, type)
        }
        if request.method == "GET", request.path.hasPrefix("/pet/") {
            guard let row = Self.petRows[String(request.path.dropFirst(5))], let strip = CodexPet.current?.strip(row) else {
                return send(connection, "404 Not Found")
            }
            return send(connection, "200 OK", strip, "image/png")
        }

        guard request.headers["authorization"] == "Bearer " + key else { return send(connection, "401 Unauthorized") }
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        let id = body?["id"] as? String
        switch (request.method, request.path) {
        case ("GET", "/feed"):
            follow(connection)
        case ("POST", "/open"):
            guard let session = id.flatMap({ store.sessions[$0] ?? store.found[$0] }) else { return send(connection, "404 Not Found") }
            store.open(session)
            send(connection, "204 No Content")
        case ("POST", "/clear"):
            if let id { store.markSeen(id) } else { store.markAllSeen() }
            send(connection, "204 No Content")
        case ("POST", "/arrange"):
            guard let ids = body?["ids"] as? [String] else { return send(connection, "400 Bad Request") }
            store.arrange(ids)
            send(connection, "204 No Content")
        case ("POST", "/home"):
            guard let agent = id.flatMap(Agent.init(rawValue:)) else { return send(connection, "404 Not Found") }
            store.openHome(of: agent)
            send(connection, "204 No Content")
        default:
            send(connection, "404 Not Found")
        }
    }

    private static let common = """
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        Referrer-Policy: no-referrer\r
        Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r

        """

    private func send(_ connection: NWConnection, _ status: String, _ body: Data = Data(), _ type: String = "text/plain") {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\(Self.common)\r\n"
        connection.send(content: Data(head.utf8) + body, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: The feed

    /// Keeps the connection open, and sends the whole board as one line of JSON whenever it changes.
    private func follow(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        readers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.readers[id] = nil
                default: break
                }
            }
        }
        // Nothing more is expected from the page. Hearing the end of it is how its closing shows.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { _, _, _, _ in connection.cancel() }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\(Self.common)\r\n"
        last = snapshot()
        connection.send(content: Data(head.utf8) + last, completion: .contentProcessed { _ in })
    }

    private func publish() {
        guard !readers.isEmpty else { return }
        let now = snapshot()
        guard now != last else { return }
        last = now
        for reader in readers.values { reader.send(content: now, completion: .contentProcessed { _ in }) }
    }

    /// An empty line now and then, so the page can tell a quiet spell from an app that has gone.
    /// It also catches what changes only with time, such as the end of a celebration.
    private func beat() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.publish()
            for reader in self.readers.values { reader.send(content: Data("\n".utf8), completion: .contentProcessed { _ in }) }
            self.beat()
        }
    }

    private static let petRows: [String: CodexPet.Row] = [
        "sleeping": .idle, "resting": .review, "thinking": .running, "working": .running, "waiting": .waiting, "happy": .jumping,
    ]

    private func snapshot() -> Data {
        let board = Board(store)
        var json: [String: Any] = [
            "headline": board.headline, "subline": board.subline,
            "groups": Board.Group.allCases.map { ["id": $0.rawValue, "title": $0.title] },
            "entries": board.entries.map(\.json),
            "coverage": store.coverage.map { ["agent": $0.agent.rawValue, "name": $0.agent.name, "place": $0.place, "state": $0.state.rawValue, "note": $0.note] },
        ]
        if let pet = CodexPet.current {
            json["pet"] = ["aspect": Double(pet.aspect), "version": "\(pet.source)".hashValue,
                           "holds": Self.petRows.mapValues { pet.frames($0).seconds }] as [String: Any]
        }
        // Keys in order, so that the same board is the same bytes.
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return Data("\n".utf8) }
        return data + Data("\n".utf8)
    }
}
