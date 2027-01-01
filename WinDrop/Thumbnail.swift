import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// A small picture of the file if iOS can make one, otherwise a symbol. Made only for rows that are on the screen.
struct Thumbnail: View {
    let file: Stored
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?

    private static let made = NSCache<NSString, UIImage>()
    private static let side: CGFloat = 40
    private static let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    private var key: String { "\(file.name)/\(file.size)/\(file.date.timeIntervalSince1970)" }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else if file.isFolder {
                Image(systemName: "folder.fill").font(.system(size: 30)).foregroundStyle(.tint)
            } else {
                Self.shape.fill(Color(.tertiarySystemFill)).overlay { Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Color.secondary) }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(Self.shape)
        .overlay { if picture != nil { Self.shape.strokeBorder(Color(.separator), lineWidth: 0.5) } }      // a white page on white
        .accessibilityHidden(true)      // the name says it
        .task(id: key) {
            guard !file.isFolder else { return }
            if let known = Self.made.object(forKey: key as NSString) { picture = known; return }
            picture = nil
            let request = QLThumbnailGenerator.Request(fileAt: file.place, size: CGSize(width: Self.side, height: Self.side), scale: scale, representationTypes: .thumbnail)
            guard let new = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage, !Task.isCancelled else { return }
            Self.made.setObject(new, forKey: key as NSString)
            picture = new
        }
    }

    private var symbol: String {
        guard let type = UTType(filenameExtension: (file.name as NSString).pathExtension) else { return "doc" }
        return type.conforms(to: .audio) ? "music.note" : type.conforms(to: .movie) ? "play" : type.conforms(to: .image) ? "photo" : type.conforms(to: .archive) ? "doc.zipper" : type.conforms(to: .text) ? "doc.text" : "doc"
    }
}
