import QuickLook
import SwiftUI
import UIKit

enum Page: Hashable { case settings, help }

/// What has arrived. Everything else shows up only when it is needed.
struct MainView: View {
    @ObservedObject private var model = Model.shared
    @Environment(\.openURL) private var openURL
    @State private var path: [Page] = []
    @State private var preview: URL?
    /// The offer whose panel is open.
    @State private var offered: Offer?
    @State private var editing = EditMode.inactive
    @State private var chosen: Set<String> = []
    /// What is to be deleted, while the app asks about it.
    @State private var doomed: Set<String> = []
    @State private var asking = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.paired { list } else { Welcome() }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .settings: Settings()
                case .help: Help()
                }
            }
        }
        .quickLookPreview($preview)
        .sheet(item: $offered) { OfferPanel(offer: $0) }
        .onChange(of: model.question, initial: true) { present() }
        .sensoryFeedback(.success, trigger: model.finished)
        #if targetEnvironment(simulator)
        .task { await pose() }
        #endif
    }

    /// Only one thing can lie over the screen, and the question is the most important.
    private func present() {
        guard let question = model.question else { offered = nil; return }
        guard preview != nil || asking else { offered = question; return }
        (preview, asking) = (nil, false)
        Task {
            try? await Task.sleep(for: .seconds(0.7))       // until the other one is gone
            offered = model.question
        }
    }

    private var list: some View {
        List(selection: $chosen) {
            if !editing.isEditing { news.selectionDisabled() }
            if !model.files.isEmpty {
                Section {
                    ForEach(model.files) { row($0) }
                } footer: {
                    Text(total)
                }
            }
        }
        .environment(\.editMode, $editing)
        .overlay {
            if model.looked, model.files.isEmpty, !model.receiving, !model.connecting {
                ContentUnavailableView("No Files Yet", systemImage: "arrow.down.to.line", description: Text("On your PC, right-click a file and choose Send to iPhone."))
            }
        }
        .refreshable { model.refresh() }
        .navigationTitle(!editing.isEditing ? "WinDrop" : chosen.isEmpty ? "Select Items" : "\(chosen.count) Selected")
        .toolbar {
            if editing.isEditing {
                ToolbarItem(placement: .topBarLeading) {
                    let all = Set(model.files.map(\.name))
                    Button(chosen == all ? "Deselect All" : "Select All") { chosen = chosen == all ? [] : all }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { select(false) } }
                ToolbarItem(placement: .bottomBar) {
                    Button(role: .destructive) { ask(chosen) } label: {
                        // A Label would show only its symbol here.
                        HStack(spacing: 6) {
                            Image(systemName: "trash").accessibilityHidden(true)
                            Text(chosen.isEmpty ? "Delete" : "Delete \(chosen.count) \(kind(of: chosen))")
                        }
                        .padding(.horizontal, 6)
                    }
                    .tint(.red)
                    .disabled(chosen.isEmpty)
                    .modifier(asks(if: editing.isEditing))
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Select", systemImage: "checkmark.circle") { select(true) }.disabled(model.files.isEmpty)
                        Button("Open in Files", systemImage: "folder") { model.openFolder() }
                        Button("Settings", systemImage: "gearshape") { path = [.settings] }
                    } label: {
                        Label("More", systemImage: Self.more)
                    }
                }
            }
        }
    }

    /// From iOS 26 the button itself is round.
    private static var more: String { if #available(iOS 26, *) { "ellipsis" } else { "ellipsis.circle" } }

    private func select(_ begins: Bool) {
        chosen = []
        withAnimation { editing = begins ? .active : .inactive }
    }

    // MARK: Above the files

    @ViewBuilder private var news: some View {
        if model.connecting {
            Section {
                HStack(spacing: 12) {
                    ProgressView().frame(width: 40)
                    Lines(title: model.activity, detail: model.detail)
                }
            }
        }
        if model.receiving { Section { progress } }
        // The panel was put away without an answer.
        if let question = model.question, offered == nil {
            Section {
                card("arrow.down.circle", .accentColor, question.title, "\(question.size) from your PC") { Button("Review") { present() } }
            }
        }
        if let notice = model.notice {
            Section {
                card("exclamationmark.triangle", .orange, notice, nil) {
                    Button { withAnimation { model.notice = nil } } label: { Cross() }.accessibilityLabel("Dismiss")
                }
            }
        }
        ForEach(model.missing) { lack in
            Section {
                card("exclamationmark.triangle", .orange, lack.title, lack.detail) {
                    if let button = lack.button, let url = lack.link.flatMap(URL.init(string:)) { Button(button) { openURL(url) } }
                }
            }
        }
        if Install.endsSoon, let end = Install.end {
            Section {
                card("exclamationmark.triangle", .orange, "Install WinDrop Again Soon", "iOS opens it only until \(end.formatted(date: .abbreviated, time: .shortened)).") { EmptyView() }
            }
        }
    }

    private var progress: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Lines(title: model.activity, detail: model.detail).lineLimit(2)
                Button { model.stop() } label: { Cross() }.accessibilityLabel("Stop")
            }
            ProgressView(value: min(max(model.fraction ?? 0, 0), 1)).accessibilityLabel("Progress")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    private func card(_ symbol: String, _ color: Color, _ title: String, _ detail: String?, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(width: 40).accessibilityHidden(true)
            Lines(title: title, detail: detail)
            button()
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    // MARK: The files

    @ViewBuilder private func row(_ file: Stored) -> some View {
        let label = HStack(spacing: 12) {
            Thumbnail(file: file)
            VStack(alignment: .leading, spacing: 0) {
                Text(file.name).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                Text(detail(file)).font(.subheadline).foregroundStyle(Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.new.contains(file.name), !editing.isEditing { Circle().fill(.tint).frame(width: 10, height: 10).accessibilityElement().accessibilityLabel("New") }
        }
        .accessibilityElement(children: .combine)
        if editing.isEditing {
            label
        } else {
            Button { open(file) } label: { label }
                // Without the destructive role, because that would remove the row before the question is answered.
                .swipeActions { Button("Delete", systemImage: "trash") { ask([file.name]) }.tint(.red) }
                .contextMenu {
                    ShareLink(item: file.place)
                    Button("Delete", systemImage: "trash", role: .destructive) { ask([file.name]) }
                }
                .modifier(asks(if: doomed == [file.name]))
        }
    }

    private func detail(_ file: Stored) -> String {
        file.count.map { "\($0) \($0 == 1 ? "file" : "files"), \(words(file.size))" } ?? words(file.size)
    }

    /// Shows the file, or the folder in the Files app.
    private func open(_ file: Stored) {
        // It may have been moved in the Files app meanwhile.
        guard FileManager.default.fileExists(atPath: file.place.path) else { return model.refresh() }
        model.seen(file.name)
        if file.isFolder { model.openFolder(file.name) } else { preview = file.place }
    }

    private var total: String {
        "\(model.files.count) \(model.files.count == 1 ? "item" : "items"), \(words(model.files.reduce(Int64(0)) { $0 + $1.size }))"
    }

    // MARK: Deleting

    private func ask(_ names: Set<String>) { (doomed, asking) = (names, !names.isEmpty) }

    private func kind(of names: Set<String>) -> String { names.count == 1 ? "Item" : "Items" }

    /// The question belongs to what was pressed, because iOS lets it come out of there.
    private func asks(if here: Bool) -> DeleteQuestion {
        DeleteQuestion(
            title: doomed.count == 1 ? "Delete \u{201C}\(doomed.first ?? "")\u{201D}?" : "Delete \(doomed.count) Items?",
            message: model.files.contains { $0.isFolder && doomed.contains($0.name) } ? "Everything in the folder is deleted from this iPhone too. This can't be undone." : "This can't be undone.",
            button: doomed.count == 1 ? "Delete" : "Delete \(doomed.count) Items",
            shown: Binding { asking && here } set: { if !$0 { asking = false } }
        ) {
            model.delete(doomed)
            select(false)
        }
    }

    #if targetEnvironment(simulator)
    /// For the pictures of Checks.
    private func pose() async {
        Log.shared.add("on the screen")
        guard let look = Model.look else { return }
        try? await Task.sleep(for: .seconds(2))
        switch look {
        case "settings": path = [.settings]
        case "help": path = [.settings, .help]
        case "select": select(true); chosen = Set(model.files.prefix(3).map(\.name).filter { $0 != model.files.first?.name })
        case "delete": ask(Set(model.files.prefix(1).map(\.name)))
        default: break
        }
        try? await Task.sleep(for: .seconds(1))
        Log.shared.add("shows \(look)")
    }
    #endif
}

private struct DeleteQuestion: ViewModifier {
    let title, message, button: String
    @Binding var shown: Bool
    let delete: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: $shown, titleVisibility: .visible) {
            Button(button, role: .destructive, action: delete)
        } message: {
            Text(message)
        }
    }
}

/// A heading and what there is to say about it.
private struct Lines: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Small to look at, but as large to the finger as Apple asks for.
private struct Cross: View {
    var body: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.title)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .padding(.trailing, -8)
    }
}
