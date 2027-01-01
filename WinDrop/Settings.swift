import SwiftUI
import UIKit

/// The PC, what iOS allows, and the versions.
struct Settings: View {
    @ObservedObject private var model = Model.shared
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Your PC", value: model.paired ? "Connected" : "Not Connected")
                if model.paired {
                    Button("Disconnect", role: .destructive) { asking = true }
                        .confirmationDialog("Disconnect from Your PC?", isPresented: $asking, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { model.disconnect(); dismiss() }
                        } message: {
                            Text("It can't send you anything until you scan its code again. Your files stay on this iPhone.")
                        }
                }
            } footer: {
                if model.paired { Text("To connect another PC, scan its code with the Camera app.") }
            }
            Section {
                if model.paired {
                    LabeledContent("Notifications", value: model.notifies.map { $0 ? "On" : "Off" } ?? "")
                    LabeledContent("Bluetooth", value: model.noBluetooth ? "Off" : "On")
                }
                NavigationLink("If No Pop-Up Appears", value: Page.help)
                ShareLink(item: Log.shared.lines.joined(separator: "\n")) { Text("Share the Log") }
            }
            Section {
                LabeledContent("Version", value: Install.version)
                if model.paired { LabeledContent("On Your PC", value: model.pcVersion ?? "After the next share") }
                if let end = Install.end { LabeledContent("Works Until", value: end.formatted(date: .long, time: .omitted)) }
            } footer: {
                if Install.end != nil { Text("After that day, install WinDrop again. Your files stay if you don't delete the app.") }
            }
        }
        .navigationTitle("Settings")
    }
}

/// What to do when a share on the PC isn't noticed here.
struct Help: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                Label("Open WinDrop. It looks for your PC right away.", systemImage: "app.badge")
                Label("Don't close WinDrop in the app switcher. iOS wakes it only if you leave it there.", systemImage: "square.stack")
                Label("Turn on Bluetooth on both, and join the same Wi-Fi.", systemImage: "wifi")
                Label("A Focus can hide pop-ups. Allow WinDrop in it.", systemImage: "moon")
            }
            Section {
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            } footer: {
                Text("Notifications, Bluetooth and Local Network have to be on for WinDrop.")
            }
        }
        .navigationTitle("If No Pop-Up Appears")
        .navigationBarTitleDisplayMode(.inline)
    }
}
