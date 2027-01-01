import Foundation

/// A file or folder in the folder of WinDrop.
struct Stored: Identifiable {
    let name: String
    let size: Int64
    let date: Date
    /// How many files are inside, if it is a folder.
    let count: Int?

    var id: String { name }
    var isFolder: Bool { count != nil }
    var place: URL { Storage.folder.appending(path: name) }
}

/// The folder of WinDrop in the Files app, where everything stays that has arrived.
enum Storage {
    static let folder = URL.documentsDirectory
    /// Opens the folder, or one inside it, in the Files app.
    static func link(to name: String?) -> URL? {
        URL(string: "shareddocuments://" + (name.map { folder.appending(path: $0, directoryHint: .isDirectory) } ?? folder).path(percentEncoded: true))
    }

    /// Moves a file that has arrived to its place. Returns its name there, where it may have got a number.
    static func keep(_ file: URL, _ name: String) throws -> String {
        let free = unused(visible(name), in: folder)
        try FileManager.default.moveItem(at: file, to: folder.appending(path: free))
        return free
    }

    /// Makes an empty folder for one that is arriving. Returns its name, where it may have got a number.
    static func newFolder(_ name: String) throws -> String {
        let free = unused(visible(name), in: folder, isFolder: true)
        try FileManager.default.createDirectory(at: folder.appending(path: free), withIntermediateDirectories: true)
        return free
    }

    /// Moves a file to its place in a folder that is arriving. Without a file it makes an empty folder there.
    static func keep(_ file: URL?, at path: String, in name: String) throws {
        var place = folder.appending(path: name, directoryHint: .isDirectory)
        var steps = path.split(separator: "/").map(String.init)
        // Never out of the folder.
        guard !steps.contains(where: { $0 == "." || $0 == ".." }) else { throw CocoaError(.fileWriteInvalidFileName) }
        let last = file == nil ? nil : steps.popLast()
        for step in steps { place.append(path: short(step), directoryHint: .isDirectory) }
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        if let file, let last { try FileManager.default.moveItem(at: file, to: place.appending(path: unused(last, in: place))) }
    }

    /// Only a name, never a path, and not hidden.
    private static func visible(_ name: String) -> String {
        var safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while safe.hasPrefix(".") { safe.removeFirst() }
        return safe.isEmpty ? "File" : safe
    }

    private static func parts(_ name: String, isFolder: Bool) -> (stem: String, ending: String) {
        var (stem, ending) = isFolder ? (name, "") : ((name as NSString).deletingPathExtension, (name as NSString).pathExtension)
        // The iPhone allows 255 bytes, Windows 255 letters, and many letters have three bytes. Some are kept for a number.
        if name.utf8.count > 240 {
            if ending.utf8.count > 30 { (stem, ending) = (name, "") }
            while stem.utf8.count + ending.utf8.count > 238 { stem.removeLast() }
        }
        return (stem, ending)
    }

    private static func short(_ name: String) -> String { parts(name, isFolder: true).stem }

    /// The name, or one with a number if it is taken.
    private static func unused(_ name: String, in folder: URL, isFolder: Bool = false) -> String {
        let (stem, ending) = parts(name, isFolder: isFolder)
        var free = name.utf8.count <= 240 ? name : ending.isEmpty ? stem : "\(stem).\(ending)"
        var number = 2
        while FileManager.default.fileExists(atPath: folder.appending(path: free).path) {
            free = ending.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ending)"
            number += 1
        }
        return free
    }

    /// What is there now, the newest first. Files may also be moved or deleted in the Files app.
    static func all() -> [Stored] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .addedToDirectoryDateKey, .creationDateKey]
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return places.compactMap { place -> Stored? in
            guard let facts = try? place.resourceValues(forKeys: keys), facts.isRegularFile == true || facts.isDirectory == true else { return nil }
            let inside = facts.isDirectory == true ? sum(of: place) : nil
            return Stored(name: place.lastPathComponent, size: inside?.size ?? Int64(facts.fileSize ?? 0), date: facts.addedToDirectoryDate ?? facts.creationDate ?? .distantPast, count: inside?.count)
        }.sorted { $0.date > $1.date }
    }

    private static func sum(of folder: URL) -> (size: Int64, count: Int) {
        var (size, count) = (Int64(0), 0)
        let inside = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let one = inside?.nextObject() as? URL {
            guard let facts = try? one.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), facts.isRegularFile == true else { continue }
            size += Int64(facts.fileSize ?? 0)
            count += 1
        }
        return (size, count)
    }

    /// Removes what downloads left behind that iOS or the person ended.
    static func clearTemporary() {
        for place in (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: place) }
    }

    static func delete(_ name: String) throws {
        try FileManager.default.removeItem(at: folder.appending(path: name))
    }

    /// How many bytes have to be deleted before these fit, with some room left for iOS. Nil if they fit.
    static func lacking(for bytes: Int64) -> Int64? {
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return nil }
        let (needed, tooMany) = bytes.addingReportingOverflow(200_000_000)
        return tooMany ? bytes : needed < free ? nil : needed - free
    }
}
