import SwiftUI

/// Asks whether to take what the PC shares. Only as high as it has to be.
struct OfferPanel: View {
    let offer: Offer
    @ObservedObject private var model = Model.shared
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Image(systemName: symbol).font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
                Text(offer.title).font(.title2.bold()).lineLimit(3).truncationMode(.middle).padding(.top, 16)
                Text("\(offer.size) from your PC").font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
                if let full = model.full { Text(full).font(.subheadline).foregroundStyle(.red).padding(.top, 16) }
                // Below each other if the text is large.
                ViewThatFits {
                    HStack(spacing: 12) { decline; accept }
                    VStack(spacing: 12) { accept; decline }
                }
                .controlSize(.large)
                .buttonBorderShape(.capsule)
                .padding(.top, 32)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 40, leading: 24, bottom: 16, trailing: 24))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }

    private var decline: some View {
        Button(role: .cancel) { model.decline() } label: { wide("Decline") }.buttonStyle(.bordered).tint(.primary)
    }

    private var accept: some View {
        Button { model.accept() } label: { wide("Accept") }.buttonStyle(.borderedProminent).disabled(model.full != nil)
    }

    private func wide(_ text: String) -> some View { Text(text).fontWeight(.semibold).lineLimit(1).fixedSize().frame(maxWidth: .infinity) }

    private var symbol: String {
        let several = (offer.c ?? 1) != 1
        return switch offer.k {
        case "photo": several ? "photo.on.rectangle.angled" : "photo"
        case "video": "video"
        case "folder": "folder"
        default: several ? "doc.on.doc" : "doc"
        }
    }
}
