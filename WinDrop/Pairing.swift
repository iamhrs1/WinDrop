import CryptoKit
import Foundation

/// What the code on the PC contains: a key only the two know, and the fingerprint of the PC's certificate.
struct Pairing: Codable, Equatable {
    let key: Data
    let fingerprint: Data

    init?(_ url: URL) {
        guard url.scheme == "windrop", url.host() == "pair",
              var text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value
        else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text), data.count == 48 else { return nil }
        self.init(key: data.prefix(16), fingerprint: data.suffix(32))
    }

    init(key: Data, fingerprint: Data) {
        // Copies, because a slice keeps counting from where it was cut out.
        self.key = Data(key)
        self.fingerprint = Data(fingerprint)
    }

    private func derive(_ purpose: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(purpose.utf8), using: SymmetricKey(data: key)))
    }

    /// What this PC calls itself on Bluetooth.
    var service: UUID {
        let b = [UInt8](derive("bluetooth"))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// Shown with every request over Wi-Fi.
    var token: String { derive("token").map { String(format: "%02X", $0) }.joined() }

    func seal(_ text: Data) -> Data? {
        try? AES.GCM.seal(text, using: SymmetricKey(data: derive("seal"))).combined
    }

    /// Nil if it wasn't made with the key.
    func open(_ box: Data) -> Data? {
        guard let sealed = try? AES.GCM.SealedBox(combined: box) else { return nil }
        return try? AES.GCM.open(sealed, using: SymmetricKey(data: derive("seal")))
    }

    // MARK: Kept on the iPhone

    private static let file = URL.applicationSupportDirectory.appending(path: "pairing.json")

    static func load() -> Pairing? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    /// Readable while the iPhone is locked, but not before it was unlocked once after a restart.
    func save() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func forget() { try? FileManager.default.removeItem(at: file) }

    /// The PC's tests print the same values, so both sides are known to calculate alike.
    static var calculatesLikeThePC: Bool {
        let test = Pairing(key: Data([UInt8](0..<16)), fingerprint: Data())
        let sealed: [UInt8] = [
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0xCA, 0xD8, 0x3A, 0xC2, 0x8A, 0x5A, 0x95, 0x52, 0xBE, 0x21, 0x84, 0x90,
            0xFC, 0x13, 0xDB, 0x6B, 0xF5, 0xB0, 0x2D, 0x94, 0x5F, 0x5F, 0x9F, 0x2F, 0x19, 0x25, 0x6A, 0x92,
        ]
        return test.service.uuidString == "3FFCFED9-A47D-71E6-7C3C-F69D5FC46EA8"
            && test.token == "29C12FD88160DD9D858F5ABE151BA1672194CF548541E130CB9A61458477E6A0"
            && test.open(Data(sealed)) == Data(#"{"o":"test"}"#.utf8)
            && test.seal(Data("x".utf8)).flatMap(test.open) == Data("x".utf8)
    }
}
