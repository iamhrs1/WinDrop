import Foundation

/// Which version this is, and until when iOS opens it.
enum Install {
    /// The same number as the PC program that belongs to it.
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"

    /// The end of the signature, after which iOS no longer opens the app. Nil if it doesn't say, as from the App Store.
    static let end: Date? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }.flatMap(end(in:))

    static var endsSoon: Bool { (end?.timeIntervalSinceNow ?? .infinity) < 2 * 86400 }

    /// The file is signed, with a readable property list inside.
    static func end(in profile: Data) -> Date? {
        guard let from = profile.range(of: Data("<?xml".utf8)), let to = profile.range(of: Data("</plist>".utf8), in: from.lowerBound..<profile.endIndex) else { return nil }
        let list = try? PropertyListSerialization.propertyList(from: Data(profile[from.lowerBound..<to.upperBound]), format: nil) as? [String: Any]
        return list?["ExpirationDate"] as? Date
    }

    /// For the check in the simulator, where nothing is signed.
    static var readsTheEnd: Bool {
        let list = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ExpirationDate</key><date>2027-01-08T10:00:00Z</date></dict></plist>"#
        return end(in: Data([0x30, 0x82, 0xFF, 0x00]) + Data(list.utf8) + Data([0x00, 0xA0])) == Date(timeIntervalSince1970: 1_799_402_400) && end(in: Data([0x30])) == nil
    }
}
