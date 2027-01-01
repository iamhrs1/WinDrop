import SwiftUI
import UIKit

/// How to connect a PC, before there is one.
struct Welcome: View {
    @ObservedObject private var model = Model.shared

    var body: some View {
        GeometryReader { all in
            ScrollView {
                VStack(spacing: 48) {
                    VStack(spacing: 24) {
                        logo.accessibilityHidden(true)
                        Text("Connect Your PC").font(.largeTitle.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    }
                    if model.connecting {
                        VStack(spacing: 16) {
                            ProgressView().controlSize(.large)
                            VStack(spacing: 4) {
                                Text(model.activity).font(.headline)
                                if let detail = model.detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                            }
                            .multilineTextAlignment(.center)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            if let trouble = model.trouble { step("exclamationmark.triangle", .orange, "That Didn't Work", trouble) }
                            step("laptopcomputer", .accentColor, "Open WinDrop on your PC", "Choose Connect iPhone.")
                            step("qrcode.viewfinder", .accentColor, "Scan the code", "Use the Camera app.")
                            step("checkmark.circle", .accentColor, "Allow what iOS asks for", "It is only used to reach your PC.")
                        }
                    }
                }
                .frame(maxWidth: 400)
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: all.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink(value: Page.settings) { Label("Settings", systemImage: "gearshape") } }
        }
    }

    @ViewBuilder private var logo: some View {
        if let icon = UIImage(named: "AppIcon") {
            Image(uiImage: icon).resizable().frame(width: 80, height: 80).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 56)).foregroundStyle(.tint)
        }
    }

    private func step(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.title).foregroundStyle(color).frame(width: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
