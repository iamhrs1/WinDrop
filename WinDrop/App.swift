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
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var preview: URL?
    @State private var editing = EditMode.inactive
    @State private var chosen: Set<String> = []
    /// What is to be deleted, while the app asks about it.
    @State private var doomed: Set<String> = []
    @State private var asking = false
    @State private var showsAbout = UserDefaults.standard.bool(forKey: "about")      // for the check

    var body: some View {
        NavigationStack {
            Group {
                if model.paired || model.connecting { list } else { welcome }
            }
            .navigationTitle("WinDrop")
            .toolbar {
                if !editing.isEditing {
                    ToolbarItem(placement: .topBarLeading) { Button("About WinDrop", systemImage: "info.circle") { showsAbout = true } }
                }
            }
        }
        .quickLookPreview($preview)
        .sheet(isPresented: $showsAbout) { About() }
        .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.delete(doomed)
                chosen = []
                editing = .inactive
            }
        } message: {
            Text(model.files.contains { $0.isFolder && doomed.contains($0.name) } ? "Everything in the folder is deleted too. This can't be undone." : "This can't be undone.")
        }
    }

    private var question: String {
        if doomed.count == 1 { return "Delete \u{201C}\(doomed.first ?? "")\u{201D} from this iPhone?" }
        let kind = words(model.files.filter { doomed.contains($0.name) })
        return "Delete \(doomed.count) \(kind) from this iPhone?"
    }

    private func words(_ files: [Stored]) -> String {
        let some = files.contains(where: \.isFolder) ? "item" : "file"
        return files.count == 1 ? some : some + "s"
    }

    private var total: String {
        let bytes = model.files.reduce(Int64(0)) { $0 + $1.size }
        return "\(model.files.count) \(words(model.files)), \(size(bytes))"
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
                if Install.endsSoon, let end = Install.end {
                    Section { Label("Install WinDrop again soon. iOS opens it only until \(end.formatted(date: .abbreviated, time: .shortened)).", systemImage: "exclamationmark.triangle") }
                }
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
            if model.looked, model.files.isEmpty, model.question == nil, !model.receiving {
                ContentUnavailableView("No files yet", systemImage: "tray", description: Text("What your PC sends appears here and in the Files app."))
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
            }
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
                    Text(total)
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
                    if let full = model.full { Label(full, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                .accessibilityElement(children: .combine)
                Button("Accept") { model.accept() }.bold()
                Button("Decline", role: .destructive) { model.decline() }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.activity).font(.headline)
                    if let detail = model.detail { Text(detail).foregroundStyle(.secondary) }
                    if let fraction = model.fraction { ProgressView(value: min(max(fraction, 0), 1)).accessibilityLabel("Progress") }
                }
                if model.receiving { Button("Stop", role: .destructive) { model.stop() } }
            }
        }
    }

    /// Opens the file, or the folder in the Files app, except while several are being chosen.
    @ViewBuilder private func row(_ file: Stored) -> some View {
        // With very large text the size goes below the name.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        let label = HStack(spacing: 12) {
            Thumbnail(file: file)
            layout {
                Text(file.name).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(size(file.size)).foregroundStyle(Color.secondary).fixedSize()
                    if model.new.contains(file.name) { Circle().fill(.tint).frame(width: 8, height: 8).accessibilityElement().accessibilityLabel("New") }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(file.isFolder ? "Folder" : "")
        if editing.isEditing {
            label
        } else {
            Button {
                // It may have been moved in the Files app meanwhile.
                guard FileManager.default.fileExists(atPath: file.place.path) else { return model.refresh() }
                model.seen(file.name)
                if file.isFolder { model.openFolder(file.name) } else { preview = file.place }
            } label: { label }
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
