import Foundation

/// What happened and when. The PC gets the lines with the next report, so a missed pop-up can be explained afterwards.
final class Log: ObservableObject {
    static let shared = Log()

    @Published private(set) var lines: [String] = []
    private var sent = 0
    private let file = URL.applicationSupportDirectory.appending(path: "log.txt")
    private let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "MM-dd HH:mm:ss.SSS"
        return clock
    }()

    /// Lines that the PC doesn't have yet survive a restart of the app.
    private init() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if let text = try? String(contentsOf: file, encoding: .utf8) { lines = text.split(separator: "\n").suffix(500).map(String.init) }
    }

    func add(_ text: String) {
        lines.append(clock.string(from: .now) + " " + text)
        if lines.count > 1000 { lines.removeFirst(200); sent = max(0, sent - 200) }
        save()
    }

    var unsent: [String] { Array(lines[sent...].suffix(400)) }

    /// `end` is the number of lines there were when `unsent` was read.
    func markSent(upTo end: Int) {
        sent = min(max(sent, end), lines.count)
        save()
    }

    private func save() {
        try? lines[sent...].joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
