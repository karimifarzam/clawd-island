import CryptoKit
import Foundation

/// What the iPhone tells the Mac whenever its app gets to run: the code the Mac needs to start
/// an activity there (iOS replaces it now and then, usually after a restart of the phone), and
/// whether one of the Mac's is showing. It travels through your relay, sealed with a secret the
/// two share from pairing, so the relay can neither read one nor make one up.
///
/// Both apps are built from this one file (the iPhone project lists it), so what one seals the
/// other opens. Foundation and CryptoKit only.
struct PhoneReport: Codable, Equatable {
    /// The push-to-start token (hex).
    var token: String
    /// The app's ordinary push token (hex), which the Mac wakes it with. Nil until iOS has issued one.
    var wake: String?
    /// How many of the Mac's activities are on the phone.
    var shown: Int
    /// When this was made, in Unix seconds. The Mac takes only one newer than the last it took.
    var at: Double

    /// A fresh secret for a pairing: 32 random bytes, in base64.
    static func newSecret() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    private static func key(_ secret: String) -> SymmetricKey? {
        guard let data = Data(base64Encoded: secret), data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    /// This report as the relay carries it: AES-256-GCM, nonce and tag included, in base64.
    func sealed(with secret: String) -> String? {
        guard let key = Self.key(secret), let plain = try? JSONEncoder().encode(self),
              let box = try? AES.GCM.seal(plain, using: key) else { return nil }
        return box.combined?.base64EncodedString()
    }

    /// Nil for anything not sealed with `secret`.
    static func open(_ text: String, secret: String) -> PhoneReport? {
        guard let key = key(secret), let data = Data(base64Encoded: text),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return try? JSONDecoder().decode(PhoneReport.self, from: plain)
    }

    /// The last part of the relay address the phone posts to: `<relay>/p/<this>`. It is made from
    /// the relay's own secret address but doesn't give that away, and takes reports in only.
    /// Nothing can be listened to there. The Worker (relay/src/index.js) works out the same.
    static func inbox(topic: String) -> String {
        SHA256.hash(data: Data(("clawd-phone:" + topic).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
