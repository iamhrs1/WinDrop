import QuickLook
import SwiftUI
import UIKit

@main
struct WinDropApp: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            MainView()
                .onOpenURL { Model.shared.pair($0) }
                .onChange(of: phase) { if phase == .active { Model.shared.opened() } }
        }
    }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Model.shared.start()
        return true
    }
}

struct MainView: View {
    @ObservedObject private var model = Model.shared
    @State private var preview: URL?

    var body: some View {
        NavigationStack {
            Group {
                if model.paired || model.connecting { list } else { welcome }
            }
            .navigationTitle("WinDrop")
        }
        .quickLookPreview($preview)
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Connect your PC", systemImage: "qrcode.viewfinder")
        } description: {
            Text(model.trouble ?? "Open WinDrop on your PC and choose Connect iPhone. Then scan the code with the Camera app.")
        }
    }

    private var list: some View {
        List {
            Section {
                if let offer = model.question {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your PC wants to share \(offer.what)").font(.headline)
                        Text(offer.size).foregroundStyle(.secondary)
                    }
                    Button("Accept") { model.accept() }.bold()
                    Button("Decline", role: .destructive) { model.decline() }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.activity).font(.headline)
                        if let detail = model.detail { Text(detail).foregroundStyle(.secondary) }
                        if let fraction = model.fraction { ProgressView(value: min(max(fraction, 0), 1)) }
                    }
                    if model.receiving { Button("Stop", role: .destructive) { model.stop() } }
                }
            }
            if !model.missing.isEmpty {
                Section("Needs your attention") {
                    ForEach(model.missing, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            if !model.history.isEmpty {
                Section {
                    ForEach(model.history) { item in
                        Button { open(item) } label: {
                            LabeledContent {
                                Text(item.inPhotos ? "Photos" : "Files")
                            } label: {
                                Label(item.name, systemImage: item.inPhotos ? "photo" : "doc").foregroundStyle(Color.primary).lineLimit(1)
                            }
                        }
                    }
                } header: {
                    Text("Received")
                } footer: {
                    Text("Files are in the Files app, under On My iPhone, WinDrop.")
                }
            }
        }
    }

    private func open(_ item: Received) {
        if item.inPhotos {
            if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) }
        } else if FileManager.default.fileExists(atPath: item.place.path) {
            preview = item.place
        } else {
            model.forget(item)      // moved or deleted in the Files app
        }
    }
}
