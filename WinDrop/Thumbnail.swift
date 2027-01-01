import QuickLookThumbnailing
import SwiftUI

/// A small picture of the file if iOS can make one, otherwise a symbol. Made only for rows that are on the screen.
struct Thumbnail: View {
    let file: Stored
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?

    private static let made = NSCache<NSString, UIImage>()
    private static let side: CGFloat = 36
    private var key: String { "\(file.name)/\(file.size)/\(file.date.timeIntervalSince1970)" }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                Image(systemName: file.isFolder ? "folder" : "doc").foregroundStyle(.tint)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { if picture != nil { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) } }      // a white page on white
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
}
