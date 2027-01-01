import Foundation

/// A file that has arrived. `name` is its name in the Files app, where it may have got a number.
/// `inPhotos` is only true for pictures from version 2.0, which put them into Photos.
struct Received: Codable, Identifiable {
    var id = UUID()
    let name: String
    let inPhotos: Bool

    var place: URL { Storage.files.appending(path: name) }
}

/// Everything stays in the folder of WinDrop in the Files app.
enum Storage {
    static let files = URL.documentsDirectory
    /// Moves the file to its place.
    static func keep(_ file: URL, _ name: String) throws -> Received {
        // Only a name, never a path, and not hidden.
        var safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while safe.hasPrefix(".") { safe.removeFirst() }
        if safe.isEmpty { safe = "File" }
        let (stem, ending) = ((safe as NSString).deletingPathExtension, (safe as NSString).pathExtension)
        var free = safe
        var number = 2
        while FileManager.default.fileExists(atPath: files.appending(path: free).path) {
            free = ending.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ending)"
            number += 1
        }
        try FileManager.default.moveItem(at: file, to: files.appending(path: free))
        return Received(name: free, inPhotos: false)
    }

    /// Whether the file fits, with some room left for iOS.
    static func hasRoom(for bytes: Int64) -> Bool {
        guard let free = try? files.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return true }
        return free > bytes + 200_000_000
    }
}
