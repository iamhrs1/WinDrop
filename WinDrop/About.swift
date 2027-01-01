import SwiftUI

/// The versions, how long the app works, and disconnecting.
struct About: View {
    @ObservedObject private var model = Model.shared
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Version", value: "\(Install.version) (\(Install.build))")
                    if model.paired { LabeledContent("On your PC", value: model.pcVersion ?? "Known after the next share") }
                    if let end = Install.end { LabeledContent("Works until", value: end.formatted(date: .long, time: .omitted)) }
                } footer: {
                    if Install.end != nil { Text("After that day iOS no longer opens WinDrop until you install it again. Your files stay if you don't delete the app.") }
                }
                if model.paired {
                    Section {
                        Button("Disconnect from PC", role: .destructive) { asking = true }
                    } footer: {
                        Text("To connect to another PC, just scan its code.")
                    }
                }
            }
            .navigationTitle("About WinDrop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Disconnect from your PC?", isPresented: $asking, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { model.disconnect(); dismiss() }
            } message: {
                Text("It can't send you anything until you scan its code again. Your files stay on this iPhone.")
            }
        }
    }
}
