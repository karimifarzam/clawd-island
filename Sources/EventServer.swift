import Foundation

/// A parsed hook event crossing from the socket queue to the main actor.
struct EventBox: @unchecked Sendable {
    let object: [String: Any]
}

/// Listens on a Unix socket for Claude Code hook events (one JSON document per connection).
final class EventServer: @unchecked Sendable {
    let path: String
    var onEvent: (@Sendable (EventBox) -> Void)?

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let acceptQueue = DispatchQueue(label: "clawd.island.accept")
    // Serial, so events are delivered in the order Claude Code emitted them.
    private let readQueue = DispatchQueue(label: "clawd.island.read")

    init(path: String) {
        self.path = path
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
        }
        return addr
    }

    private static func withSockaddr<T>(_ addr: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                body(sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// True when another process is already accepting connections on `path`.
    static func isLive(path: String) -> Bool {
        guard var addr = address(path) else { return false }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        return withSockaddr(&addr) { connect(s, $0, $1) } == 0
    }

    func start() throws {
        guard var addr = Self.address(path) else { throw POSIXError(.ENAMETOOLONG) }
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard Self.withSockaddr(&addr, { bind(fd, $0, $1) }) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        chmod(path, 0o600)
        guard listen(fd, 128) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptPending() }
        src.resume()
        source = src
    }

    func stop() {
        source?.cancel()
        source = nil
        if fd >= 0 {
            close(fd)
            fd = -1
            unlink(path)
        }
    }

    private func acceptPending() {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            serve(client)
        }
    }

    /// `defaults write local.clawd.island eventLog ~/clawd-events.log` (then restart the app)
    /// records every event as it arrives, "#env" line and all, so what an agent really sends
    /// can be compared with what the island makes of it. Off unless set; the file is yours alone.
    private let eventLog = UserDefaults.standard.string(forKey: "eventLog").flatMap {
        $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath
    }

    private func record(_ data: Data) {
        guard let eventLog else { return }
        var entry = Data("#at \(String(format: "%.3f", Date().timeIntervalSince1970))\n".utf8)
        entry.append(data.prefix(256 << 10))
        if entry.last != 0x0A { entry.append(0x0A) }
        if let handle = FileHandle(forWritingAtPath: eventLog) {
            handle.seekToEndOfFile()
            handle.write(entry)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: eventLog, contents: entry, attributes: [.posixPermissions: 0o600])
        }
    }

    private func serve(_ client: Int32) {
        let deliver = onEvent
        readQueue.async { [self] in
            defer { close(client) }
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while data.count < 32 << 20 {
                let n = buffer.withUnsafeMutableBytes { read(client, $0.baseAddress, $0.count) }
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            record(data)
            // The forwarder may put one line in front of the event: "#env {…}", saying where
            // the session runs (which the event itself doesn't).
            var environment: Any?
            if data.starts(with: Data("#env ".utf8)), let newline = data.firstIndex(of: 0x0A) {
                environment = try? JSONSerialization.jsonObject(with: data[data.index(data.startIndex, offsetBy: 5)..<newline])
                data = data[data.index(after: newline)...]
            }
            guard !data.isEmpty,
                  var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            object["tool_response"] = nil  // can be huge, and the island never shows it
            object["result"] = nil         // the same, from Antigravity
            if let environment { object["_env"] = environment }
            deliver?(EventBox(object: object))
        }
    }
}
