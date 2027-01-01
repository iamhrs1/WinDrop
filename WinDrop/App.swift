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
    @State private var editing = EditMode.inactive
    @State private var chosen: Set<String> = []
    /// What is to be deleted, while the app asks about it.
    @State private var doomed: Set<String> = []
    @State private var asking = false

    var body: some View {
        NavigationStack {
            Group {
                if model.paired || model.connecting { list } else { welcome }
            }
            .navigationTitle("WinDrop")
        }
        .quickLookPreview($preview)
        .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.delete(doomed)
                chosen = []
                editing = .inactive
            }
        } message: {
            Text("This can't be undone.")
        }
    }

    private var question: String {
        doomed.count == 1 ? "Delete \u{201C}\(doomed.first ?? "")\u{201D} from this iPhone?" : "Delete \(doomed.count) files from this iPhone?"
    }

    private func ask(_ names: Set<String>) {
        (doomed, asking) = (names, !names.isEmpty)
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Connect your PC", systemImage: "qrcode.viewfinder")
        } description: {
            Text(model.trouble ?? "Open WinDrop on your PC and choose Connect iPhone. Then scan the code with the Camera app.")
        }
    }

    private var list: some View {
        List(selection: $chosen) {
            Group {
                share
                if !model.missing.isEmpty {
                    Section("Needs your attention") {
                        ForEach(model.missing, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
                Section {
                    Button { model.openFolder() } label: { Label("Open folder in Files", systemImage: "folder") }
                }
            }
            .selectionDisabled()
            if !model.files.isEmpty {
                Section {
                    ForEach(model.files) { file in
                        row(file)
                            // Without the destructive role, because that would remove the row before the question is answered.
                            .swipeActions { Button("Delete") { ask([file.name]) }.tint(.red) }
                            .contextMenu {
                                ShareLink(item: file.place)
                                Button("Delete", systemImage: "trash", role: .destructive) { ask([file.name]) }
                            }
                    }
                } header: {
                    Text("Received")
                } footer: {
                    Text("\(model.files.count) \(model.files.count == 1 ? "file" : "files"), \(size(model.files.reduce(0) { $0 + $1.size }))")
                }
            }
        }
        .environment(\.editMode, $editing)
        .refreshable { model.refresh() }
        .toolbar {
            if !model.files.isEmpty || editing.isEditing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editing.isEditing ? "Done" : "Select") {
                        chosen = []
                        withAnimation { editing = editing.isEditing ? .inactive : .active }
                    }
                }
            }
            if editing.isEditing {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Select All") { chosen = Set(model.files.map(\.name)) }
                    Spacer()
                    Button(chosen.isEmpty ? "Delete" : "Delete (\(chosen.count))", role: .destructive) { ask(chosen) }
                        .tint(.red)
                        .disabled(chosen.isEmpty)
                }
            }
        }
    }

    /// The offer, or what is going on.
    private var share: some View {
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
    }

    /// Opens the file, except while several are being chosen.
    @ViewBuilder private func row(_ file: Stored) -> some View {
        let label = LabeledContent {
            Text(size(file.size))
        } label: {
            Label(file.name, systemImage: "doc").foregroundStyle(Color.primary).lineLimit(1)
        }
        if editing.isEditing {
            label
        } else {
            Button {
                // It may have been moved in the Files app meanwhile.
                if FileManager.default.fileExists(atPath: file.place.path) { preview = file.place } else { model.refresh() }
            } label: { label }
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
