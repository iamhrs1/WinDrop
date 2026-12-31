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
                .onChange(of: phase) { if phase == .active { Model.shared.checkPermissions() } }
        }
    }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Model.shared.start()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Model.shared.downloadsMoved(completionHandler)
    }
}

/// Bare on purpose: what is going on, what is allowed, and the log.
struct MainView: View {
    @ObservedObject private var model = Model.shared
    @ObservedObject private var log = Log.shared

    var body: some View {
        NavigationStack {
            List {
                if model.paired {
                    Section {
                        Text(model.activity)
                        if let fraction = model.fraction { ProgressView(value: min(max(fraction, 0), 1)) }
                    }
                    Section {
                        ForEach(model.permissions, id: \.name) { item in
                            LabeledContent(item.name) { Text(item.state).foregroundStyle(item.ok ? Color.secondary : Color.red) }
                        }
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    } footer: {
                        Text("For pop-ups that stay until you answer, choose Notifications, then Banner Style, then Persistent. Don't swipe WinDrop away in the app switcher, or iOS stops waking it.")
                    }
                    Section("Log") {
                        ForEach(Array(log.lines.suffix(60).enumerated().reversed()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                        }
                    }
                } else {
                    Text("Start WinDrop on your PC, choose Connect iPhone, and scan the code with the Camera app.")
                }
            }
            .navigationTitle("WinDrop")
        }
    }
}
