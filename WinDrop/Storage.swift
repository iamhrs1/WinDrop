import Foundation
import Photos

/// A file that has arrived. `name` is its name in the Files app, where it may have got a number.
struct Received: Codable, Identifiable {
    var id = UUID()
    let name: String
    let inPhotos: Bool

    var place: URL { Storage.files.appending(path: name) }
}

/// Photos and videos go to Photos, everything else to the Files app.
enum Storage {
    static let files = URL.documentsDirectory
    private static let photos: Set = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "dng"]
    private static let videos: Set = ["mov", "mp4", "m4v"]

    /// Moves the file to its place. What Photos doesn't take goes to the Files app instead. `done` runs on the main queue.
    static func keep(_ file: URL, _ name: String, done: @escaping (Result<Received, Error>) -> Void) {
        let ending = (name as NSString).pathExtension.lowercased()
        guard photos.contains(ending) || videos.contains(ending), PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized else {
            return done(Result { try toFiles(file, name) })
        }
        // Photos recognises a picture by the ending of its name and refuses it without one.
        let picture = file.appendingPathExtension(ending)
        do {
            try? FileManager.default.removeItem(at: picture)
            try FileManager.default.moveItem(at: file, to: picture)
        } catch { return done(.failure(error)) }
        PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = name
            PHAssetCreationRequest.forAsset().addResource(with: photos.contains(ending) ? .photo : .video, fileURL: picture, options: options)
        } completionHandler: { ok, error in
            DispatchQueue.main.async {
                // Photos gets a copy: if it were allowed to move the file, it would also remove one that it refuses.
                if ok { try? FileManager.default.removeItem(at: picture); return done(.success(Received(name: name, inPhotos: true))) }
                Log.shared.add("Photos didn't take it: \(error?.localizedDescription ?? "no reason")")
                done(Result { try toFiles(picture, name) })
            }
        }
    }

    private static func toFiles(_ file: URL, _ name: String) throws -> Received {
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
