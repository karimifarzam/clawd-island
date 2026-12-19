import CryptoKit
import Foundation

/// A paired iPhone, as read from the pairing code its app copies to the clipboard.
struct PhonePairing: Codable, Equatable {
    /// The phone's push-to-start token (hex): lets this Mac start a Live Activity on it.
    var token: String
    var bundle: String
    var team: String
    /// "development" for builds installed from Xcode, "production" for TestFlight or the App Store.
    var environment: String
    var device: String
    /// The broadcast channel the phone's activities listen on. Created once, on pairing.
    var channel: String?
    var enabled = true
    /// The pairing code's version. From 2, the iPhone app can show the figure resting between turns.
    var version: Int?
    /// Whether the figure stays on the phone between turns. Nil: yes, if the phone can show it.
    var rest: Bool?

    /// Apple's push service no longer takes `token`: iOS has given the phone another. The phone
    /// sends it through the relay if it can; otherwise only pairing again hands it over.
    var refused: Bool?
    /// Shared with the phone's app from pairing code version 3: seals what it reports back.
    var secret: String?
    /// The app's ordinary push token (hex): wakes it in the background, so it can report.
    var wake: String?
    /// When the last report taken from the phone was made (its clock, Unix seconds).
    var heard: Double?

    var canRest: Bool { (version ?? 1) >= 2 }

    static let prefix = "clawd-island:"

    /// Reads `clawd-island:<base64 JSON>`. Returns nil for anything else.
    static func decode(pairingCode: String) -> PhonePairing? {
        let text = pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(prefix),
              let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["token"] as? String, !token.isEmpty,
              token.allSatisfy(\.isHexDigit),
              let bundle = object["bundle"] as? String, !bundle.isEmpty,
              let team = object["team"] as? String, !team.isEmpty else { return nil }
        var pairing = PhonePairing(
            token: token, bundle: bundle, team: team,
            environment: object["environment"] as? String == "production" ? "production" : "development",
            device: object["device"] as? String ?? "iPhone",
            version: object["v"] as? Int)
        if let secret = object["secret"] as? String, Data(base64Encoded: secret)?.count == 32 { pairing.secret = secret }
        if let wake = object["wake"] as? String, !wake.isEmpty, wake.allSatisfy(\.isHexDigit) { pairing.wake = wake }
        return pairing
    }
}

enum APNsError: Error, CustomStringConvertible {
    case unreadableKey(String)
    case rejected(status: Int, reason: String)
    case noChannelReturned

    /// Apple's push service doesn't know the phone's token (any more). Trying again won't help.
    var isDeadToken: Bool {
        guard case .rejected(_, let reason) = self else { return false }
        return ["BadDeviceToken", "Unregistered", "ExpiredToken", "DeviceTokenNotForTopic"].contains(reason)
    }

    var description: String {
        switch self {
        case .unreadableKey(let why): return "The push key could not be read (\(why))."
        case .rejected(let status, let reason): return "Apple's push service said no: \(reason) (HTTP \(status))."
        case .noChannelReturned: return "Apple's push service did not return a channel."
        }
    }
}

/// Talks to Apple Push Notification service directly from this Mac — there is no server
/// in between. Requests are authorised with a short-lived token signed by the developer
/// account's push key (the AuthKey_XXXXXXXXXX.p8 file), which never leaves this machine.
actor APNsClient {
    private let pairing: PhonePairing
    private let keyID: String
    private let key: P256.Signing.PrivateKey
    private let session = URLSession(configuration: .ephemeral)
    private var token: (value: String, issued: Date)?

    init(pairing: PhonePairing, keyFile: URL) throws {
        self.pairing = pairing
        // Apple names the file after the key: AuthKey_<Key ID>.p8
        keyID = keyFile.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "AuthKey_", with: "")
        do {
            key = try P256.Signing.PrivateKey(pemRepresentation: String(contentsOf: keyFile, encoding: .utf8))
        } catch {
            throw APNsError.unreadableKey(error.localizedDescription)
        }
    }

    /// The first AuthKey_*.p8 in `directory`, if there is one.
    static func findKey(in directory: String) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.sorted().first { $0.hasPrefix("AuthKey_") && $0.hasSuffix(".p8") }
            .map { URL(fileURLWithPath: directory).appendingPathComponent($0) }
    }

    // MARK: Requests

    /// Starts a Live Activity on the paired phone (a "push-to-start").
    func start(body: Data) async throws {
        var request = URLRequest(url: URL(string: "https://\(host)/3/device/\(pairing.token)")!)
        request.setValue("\(pairing.bundle).push-type.liveactivity", forHTTPHeaderField: "apns-topic")
        request.setValue("10", forHTTPHeaderField: "apns-priority")
        try await send(request, body: body, expecting: 200)
    }

    /// Wakes the phone's app in the background for a moment (a silent push), so it can report
    /// its pairing code and whether the Mac's activity is showing. Apple keeps the latest one for
    /// an hour for a phone that is off, which is how a phone that has just restarted gets it.
    func wake(_ deviceToken: String) async throws {
        var request = URLRequest(url: URL(string: "https://\(host)/3/device/\(deviceToken)")!)
        request.setValue(pairing.bundle, forHTTPHeaderField: "apns-topic")
        request.setValue("5", forHTTPHeaderField: "apns-priority")  // required of a silent push
        request.setValue(String(Int(Date().timeIntervalSince1970) + 3600), forHTTPHeaderField: "apns-expiration")
        let body = try JSONSerialization.data(withJSONObject: ["aps": ["content-available": 1]])
        try await send(request, body: body, expecting: 200, type: "background")
    }

    /// Updates or ends every activity listening on the channel.
    func broadcast(body: Data, priority: Int) async throws {
        guard let channel = pairing.channel else { throw APNsError.noChannelReturned }
        var request = URLRequest(url: URL(string: "https://\(host)/4/broadcasts/apps/\(pairing.bundle)")!)
        request.setValue(channel, forHTTPHeaderField: "apns-channel-id")
        request.setValue("0", forHTTPHeaderField: "apns-expiration")  // required for a channel that stores nothing
        request.setValue(String(priority), forHTTPHeaderField: "apns-priority")
        try await send(request, body: body, expecting: 200)
    }

    /// Creates a broadcast channel and returns its id. "No message stored" (policy 0) suits
    /// frequent updates and means a new activity never receives an old session's last message.
    func createChannel() async throws -> String {
        let production = pairing.environment == "production"
        let base = production ? "https://api-manage-broadcast.push.apple.com:2196" : "https://api-manage-broadcast.sandbox.push.apple.com:2195"
        let request = URLRequest(url: URL(string: "\(base)/1/apps/\(pairing.bundle)/channels")!)
        let body = try JSONSerialization.data(withJSONObject: ["message-storage-policy": 0, "push-type": "LiveActivity"])
        let response = try await send(request, body: body, expecting: 201)
        guard let channel = response.value(forHTTPHeaderField: "apns-channel-id"), !channel.isEmpty else {
            throw APNsError.noChannelReturned
        }
        return channel
    }

    private var host: String {
        pairing.environment == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
    }

    @discardableResult
    private func send(_ request: URLRequest, body: Data, expecting status: Int, type: String = "liveactivity") async throws -> HTTPURLResponse {
        var request = request
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("bearer \(try providerToken())", forHTTPHeaderField: "authorization")
        request.setValue(type, forHTTPHeaderField: "apns-push-type")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APNsError.rejected(status: 0, reason: "no response") }
        guard http.statusCode == status else {
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reason"] as? String
            throw APNsError.rejected(status: http.statusCode, reason: reason ?? "unknown reason")
        }
        return http
    }

    // MARK: Provider token

    /// A JWT (ES256) naming the team and key. Apple accepts one for up to an hour and
    /// objects to a new one more often than every 20 minutes, so it is reused for 40.
    func providerToken(now: Date = Date()) throws -> String {
        if let token, now.timeIntervalSince(token.issued) < 40 * 60 { return token.value }
        let header = try Self.base64URL(JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID], options: [.sortedKeys]))
        let claims = try Self.base64URL(JSONSerialization.data(withJSONObject: ["iss": pairing.team, "iat": Int(now.timeIntervalSince1970)], options: [.sortedKeys]))
        let signature = try key.signature(for: Data("\(header).\(claims)".utf8))
        let value = "\(header).\(claims).\(Self.base64URL(signature.rawRepresentation))"
        token = (value, now)
        return value
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
