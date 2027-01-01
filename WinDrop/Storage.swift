import Foundation

/// A file in the folder of WinDrop.
struct Stored: Identifiable {
    let name: String
    let size: Int64
    let date: Date

    var id: String { name }
    var place: URL { Storage.folder.appending(path: name) }
}

/// The folder of WinDrop in the Files app, where everything stays that has arrived.
enum Storage {
    static let folder = URL.documentsDirectory
    /// Opens the folder in the Files app.
    static var link: URL? { URL(string: "shareddocuments://" + folder.path(percentEncoded: true)) }

    /// Moves a file that has arrived to its place. Returns its name there, where it may have got a number.
    static func keep(_ file: URL, _ name: String) throws -> String {
        // Only a name, never a path, and not hidden.
        var safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while safe.hasPrefix(".") { safe.removeFirst() }
        if safe.isEmpty { safe = "File" }
        var (stem, ending) = ((safe as NSString).deletingPathExtension, (safe as NSString).pathExtension)
        // The iPhone allows 255 bytes, Windows 255 letters, and many letters have three bytes. Some are kept for a number.
        if safe.utf8.count > 240 {
            if ending.utf8.count > 30 { (stem, ending) = (safe, "") }
            while stem.utf8.count + ending.utf8.count > 238 { stem.removeLast() }
            safe = ending.isEmpty ? stem : "\(stem).\(ending)"
        }
        var free = safe
        var number = 2
        while FileManager.default.fileExists(atPath: folder.appending(path: free).path) {
            free = ending.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ending)"
            number += 1
        }
        try FileManager.default.moveItem(at: file, to: folder.appending(path: free))
        return free
    }

    /// What is there now, the newest first. Files may also be moved or deleted in the Files app.
    static func all() -> [Stored] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .addedToDirectoryDateKey, .creationDateKey]
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return places.compactMap { place -> Stored? in
            guard let facts = try? place.resourceValues(forKeys: keys), facts.isRegularFile == true else { return nil }
            return Stored(name: place.lastPathComponent, size: Int64(facts.fileSize ?? 0), date: facts.addedToDirectoryDate ?? facts.creationDate ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }

    /// Removes what downloads left behind that iOS or the person ended.
    static func clearTemporary() {
        for place in (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: place) }
    }

    static func delete(_ name: String) throws {
        try FileManager.default.removeItem(at: folder.appending(path: name))
    }

    /// Whether the file fits, with some room left for iOS.
    static func hasRoom(for bytes: Int64) -> Bool {
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return true }
        return free > bytes + 200_000_000
    }
}
