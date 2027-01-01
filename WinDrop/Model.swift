import UIKit
import UserNotifications

/// What the PC wants, as it comes over Bluetooth: to share files, or to connect after its code was scanned.
struct Offer: Codable, Equatable, Identifiable {
    let o: String       // number of the offer
    let a: String       // the PC's address and port
    let v: String       // files or pair
    var k: String?      // photo, video or file
    var c: Int?         // how many
    var b: Int64?       // bytes
    var n: String?      // the name, if it is one file

    var what: String {
        let kind = k ?? "file", count = c ?? 1
        if count != 1 { return "\(count) \(kind)s" }
        return kind == "file" || kind == "folder" ? n.flatMap { $0.isEmpty ? nil : $0 } ?? "a \(kind)" : "a \(kind)"
    }
    var size: String { ByteCountFormatter.string(fromByteCount: b ?? 0, countStyle: .file) }

    var id: String { o }
    /// The same as a heading.
    var title: String { let kind = k ?? "file"; return what == "a \(kind)" ? kind.capitalized : what }
}

/// Something WinDrop needs that is off or not allowed.
struct Lack: Hashable, Identifiable {
    let title: String
    let detail: String
    /// What leads to the place where it can be changed, if an app may open that.
    var button: String?
    var link: String?

    var id: String { title }
}

/// A file the PC has ready.
struct Listed: Codable, Equatable {
    let i: Int
    let n: String
    let b: Int64
    // If it belongs to a folder: the number and name of that, the place in it, and whether this is only an empty folder.
    var f: Int?
    var r: String?
    var p: String?
    var d: Bool?
}

/// Takes an offer from the pop-up to the finished files.
@MainActor
final class Model: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Model()

    /// Kept on disk, because iOS may end the app between the pop-up and the last byte.
    private struct Job: Codable {
        let offer: Offer
        var accepted = false
        var file: Listed?           // arriving now
        var resume: Data?           // where it goes on
        var got: Int64 = 0          // bytes of the files before it
        var total: Int64 = 0
        var saved: [Int: String] = [:]
        /// Files of folders that are here, and the names the folders got.
        var parts: Set<Int> = []
        var folders: [Int: String] = [:]
        var failed: [Int: String] = [:]

        func has(_ number: Int) -> Bool { saved[number] != nil || parts.contains(number) }
    }
    private struct Answer: Encodable { let o, e: String }
    private struct Done: Encodable { let o: String; let i: Int; let x: String? }
    private struct Lines: Encodable { let lines: [String] }
    private struct Files: Decodable { let files: [Listed] }
    private struct NewKey: Decodable { let key: Data }

    @Published private(set) var paired = false
    @Published private(set) var connecting = false
    /// An offer that waits for an answer.
    @Published private(set) var question: Offer?
    @Published private(set) var receiving = false
    /// What is going on, while something is received or connected.
    @Published private(set) var activity = ""
    @Published private(set) var detail: String?
    /// What went wrong last, until the person has put it away.
    @Published var notice: String?
    /// Counts the shares that have arrived completely.
    @Published private(set) var finished = 0
    @Published private(set) var fraction: Double?
    @Published private(set) var trouble: String?
    @Published private(set) var missing: [Lack] = []
    /// Nil until iOS has said it.
    @Published private(set) var notifies: Bool?
    @Published private(set) var noBluetooth = false
    @Published private(set) var files: [Stored] = []
    /// Whether the folder was looked into yet. Before that nobody knows if it is empty.
    @Published private(set) var looked = false
    /// What the last share brought and wasn't opened yet.
    @Published private(set) var new = Set(UserDefaults.standard.stringArray(forKey: "new") ?? [])
    /// Why the waiting offer can't be accepted now.
    @Published private(set) var full: String?
    @Published private(set) var pcVersion = UserDefaults.standard.string(forKey: "pc-version")

    private var pairing: Pairing?
    private var radio: Radio?
    private var web: Web?
    private var job: Job? {
        didSet {
            // With thousands of small files writing it every time would take longer than receiving them. What gets lost in
            // that second the PC knows already.
            if let old = oldValue, let job, old.offer.o == job.offer.o, old.accepted == job.accepted, old.resume == job.resume, old.folders == job.folders { saveSoon() } else { save() }
        }
    }
    private var saving = false
    /// A question to the PC, a download or saving is under way.
    private var busy = false
    /// The files after the current one, as the PC last listed them.
    private var queue: [Listed] = []
    private var refreshing = false
    /// Looks into the folder and deletes, which takes a moment with large folders.
    private let keeper = DispatchQueue(label: "folder", qos: .userInitiated)
    private var lastContact: Date?
    /// How much was there at a moment, and how many bytes came in a second before that.
    private var pace: (at: Date, bytes: Int64, speed: Double)?
    private var acceptedAt = Date.distantPast
    private var background = UIBackgroundTaskIdentifier.invalid

    // MARK: Starting

    /// Runs at every start, also when iOS starts the app in the background.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "offer", actions: [
            UNNotificationAction(identifier: "accept", title: "Accept"),
            UNNotificationAction(identifier: "decline", title: "Decline", options: .destructive),
        ], intentIdentifiers: [])])
        Log.shared.add("app started, version \(Install.version), \(state)")
        UserDefaults.standard.removeObject(forKey: "history")      // from before the folder itself was listed
        refresh()
        if let data = UserDefaults.standard.data(forKey: "share") { job = try? JSONDecoder().decode(Job.self, from: data) }
        if job?.resume == nil { Storage.clearTemporary() }
        if let saved = Pairing.load() {
            paired = true
            use(saved)
            if job?.accepted == true { acceptedAt = .now; receiving = true; announce(); fetch() } else { question = job?.offer; checkRoom(); checkQuestion() }
        }
        check()
        #if targetEnvironment(simulator)
        startCheck()
        #endif
    }

    /// Opening the app also looks for the PC, in case the pop-up didn't come.
    func opened() {
        // After a restart of the iPhone it can only be read once the iPhone was unlocked.
        if pairing == nil, !connecting, let saved = Pairing.load() { paired = true; use(saved) }
        check()
        remind()
        refresh()
        if job == nil, !connecting { radio?.release() } else { fetch(); checkQuestion() }
    }

    private func use(_ pairing: Pairing) {
        web?.close()
        self.pairing = pairing
        web = Web(pairing: pairing, progress: { [weak self] in self?.progressed($0) }, ended: { [weak self] in self?.downloaded($0) }, met: { [weak self, pairing] in if self?.pairing == pairing { self?.met($0) } })
        #if !targetEnvironment(simulator)
        if let radio { return radio.listen(for: pairing.service) }
        radio = Radio(service: pairing.service,
                      offered: { [weak self] in self?.offered($0) },
                      signalled: { [weak self] in self?.signalled() },
                      gone: { [weak self] in self?.gone($0) },
                      changed: { [weak self] in self?.check() },
                      log: { Log.shared.add($0) })
        #endif
    }

    /// What iOS doesn't allow but WinDrop needs.
    private func check() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                var missing: [Lack] = []
                let notifies = settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
                if !notifies { missing.append(Lack(title: "Notifications Are Off", detail: "No pop-up can appear.", button: "Turn On", link: UIApplication.openNotificationSettingsURLString)) }
                if let problem = self.radio?.problem { missing.append(problem) }
                #if targetEnvironment(simulator)
                if let look = Self.look, look != "attention" { missing = [] }
                #endif
                (self.notifies, self.noBluetooth) = (notifies, self.radio?.problem != nil)
                self.missing = self.paired ? missing : []
            }
        }
    }

    /// The day before iOS stops opening the app, because nothing could say it afterwards.
    private func remind() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["end"])
        guard let end = Install.end, case let wait = end.timeIntervalSinceNow - 86400, wait > 0 else { return }
        let note = UNMutableNotificationContent()
        note.title = "WinDrop stops working tomorrow"
        note.body = "Install it again to keep receiving files from your PC."
        center.add(UNNotificationRequest(identifier: "end", content: note, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    private func met(_ version: String?) {
        let version = version ?? "before 2.6"
        guard version != pcVersion else { return }
        pcVersion = version
        UserDefaults.standard.set(version, forKey: "pc-version")
    }

    /// Forgets the PC. What it has sent stays.
    func disconnect() {
        Log.shared.add("disconnected")
        if question != nil { tell("declined") } else if receiving { tell("stopped") }
        drop()
        Pairing.forget()
        pairing = nil       // whatever still comes from it is ignored
        UserDefaults.standard.removeObject(forKey: "pc-version")
        (paired, connecting, trouble, pcVersion, missing, notice) = (false, false, nil, nil, [], nil)
        // A moment later, so that the last answer still arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !self.paired, !self.connecting else { return }
            self.radio?.stop()
            self.web?.close()
            self.web = nil
        }
    }

    // MARK: Connecting a PC

    /// The code was scanned. It holds a key that works only once; the PC then hands over the lasting one.
    func pair(_ url: URL) {
        guard let once = Pairing(url) else {
            trouble = "This code isn't from WinDrop."
            if paired { notice = trouble }
            return
        }
        Log.shared.add("code scanned")
        drop()
        (connecting, trouble, notice, activity, detail) = (true, nil, nil, "Connecting to your PC", "Allow everything iOS asks for.")
        // iOS asks for each permission in turn, and only while the app is open.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            DispatchQueue.main.async { self.use(once) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            guard self.connecting, self.pairing == once || self.pairing == Pairing.load() else { return }
            self.stopConnecting("Your PC wasn't found. Turn on Bluetooth on both, join the same Wi-Fi and scan the code again.")
        }
    }

    /// The first request, for which iOS asks about the local network. Repeated until the person has answered that.
    private func connect(_ offer: Offer, tries: Int = 40) {
        guard connecting, let once = pairing else { return }
        web?.ask(offer, "pair", ["hello": "iPhone"]) { result in
            guard self.connecting, self.pairing == once else { return }
            switch result {
            case .success(let data):
                guard let new = try? JSONDecoder().decode(NewKey.self, from: data), new.key.count == 16 else { return self.stopConnecting("Your PC has another version of WinDrop.") }
                let lasting = Pairing(key: new.key, fingerprint: once.fingerprint)
                self.use(lasting)
                self.confirm(offer, lasting)
            case .failure(let error):
                if tries == 40 { Log.shared.add("connecting failed: \(error.localizedDescription)") }
                if tries == 0 || error is Web.Refused { return self.stopConnecting("This didn't work. Make a new code on your PC and scan it. If iOS asked about the local network, allow it in Settings.") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.connect(offer, tries: tries - 1) }
            }
        }
    }

    private func confirm(_ offer: Offer, _ lasting: Pairing, tries: Int = 5) {
        web?.ask(offer, "paired", ["hello": "iPhone"]) { result in
            switch result {
            case .success:
                lasting.save()
                Log.shared.add("connected")
                (self.paired, self.connecting) = (true, false)
                UserDefaults.standard.set(offer.o, forKey: "last")
                self.check()
                #if targetEnvironment(simulator)
                self.checkNext()
                #endif
            case .failure(let error):
                if tries == 0 || error is Web.Refused { return self.stopConnecting("This didn't work. Make a new code on your PC and scan it.") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.confirm(offer, lasting, tries: tries - 1) }
            }
        }
    }

    private func stopConnecting(_ why: String) {
        Log.shared.add("not connected: \(why)")
        (connecting, trouble, notice) = (false, why, paired ? why : nil)
        if let old = Pairing.load() { use(old) } else { radio?.stop(); pairing = nil }
    }

    // MARK: The offer

    private func offered(_ box: Data) {
        guard let text = pairing?.open(box), let offer = try? JSONDecoder().decode(Offer.self, from: text) else {
            return Log.shared.add("an offer that isn't from this PC")
        }
        take(offer)
    }

    private func take(_ offer: Offer) {
        if offer.v == "pair" { if connecting, !busyConnecting { busyConnecting = true; connect(offer) }; return }
        if offer.o == UserDefaults.standard.string(forKey: "last") { return }     // already finished or declined
        if offer.o == job?.offer.o { return fetch() }
        Log.shared.add("offer \(offer.o): \(offer.c ?? 0) \(offer.k ?? ""), \(offer.size), \(state)")
        stayAwake()
        drop()
        job = Job(offer: offer)
        (question, notice) = (offer, nil)
        checkRoom()
        let note = UNMutableNotificationContent()
        note.title = "Your PC wants to share \(offer.what)"
        note.body = full.map { "\(offer.size). \($0)" } ?? offer.size
        note.sound = .default
        note.categoryIdentifier = "offer"
        note.userInfo = ["offer": offer.o]
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.add(UNNotificationRequest(identifier: "offer", content: note, trigger: nil)) { error in
            DispatchQueue.main.async {
                if let error { Log.shared.add("no pop-up: \(error.localizedDescription)") }
                self.tell("shown")
            }
        }
    }
    private var busyConnecting = false { didSet { if busyConnecting { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.busyConnecting = false } } } }

    /// While the app is open it asks by itself.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(notification.request.identifier == "offer" ? [.sound] : [])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let (action, number) = (response.actionIdentifier, response.notification.request.content.userInfo["offer"] as? String)
        DispatchQueue.main.async {
            if let number, number == self.question?.o {
                if action == "decline" { self.decline() } else { self.accept() }
            }
            done()
        }
    }

    func accept() {
        guard job != nil, question != nil else { return }
        // Before anything arrives, because otherwise the share would break off in the middle. It can still be accepted later.
        checkRoom()
        if let full {
            Log.shared.add("not accepted: \(full)")
            if UIApplication.shared.applicationState != .active { say(full) }
            return
        }
        Log.shared.add("accepted, \(state)")
        stayAwake()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["offer"])
        job?.accepted = true
        (question, receiving, notice, lastContact, acceptedAt) = (nil, true, nil, nil, .now)
        announce()
        if radio?.canAnswer == true { tell("accepted") }
        fetch()
    }

    private func announce() {
        guard let offer = job?.offer else { return }
        (activity, detail, pace) = ("Receiving \(offer.what)", offer.size, nil)
    }

    /// Whether everything that is offered fits on the iPhone.
    private func checkRoom() {
        full = question.flatMap { Storage.lacking(for: $0.b ?? 0) }.map { "Not enough space. Free up \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)) on this iPhone, then accept." }
    }

    private func say(_ text: String) {
        let note = UNMutableNotificationContent()
        note.title = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "result", content: note, trigger: nil))
    }

    func decline() {
        guard question != nil else { return }
        Log.shared.add("declined")
        tell("declined")
        close("Declined", notify: false, problem: false)
    }

    func stop() {
        guard receiving else { return }
        Log.shared.add("stopped")
        tell("stopped")
        close("Stopped", notify: false, problem: false)
    }

    /// The PC has ended the share, or (`surely` false) is out of reach.
    private func gone(_ surely: Bool) {
        guard let offer = question else { return }
        stayAwake()
        DispatchQueue.main.asyncAfter(deadline: .now() + (surely ? 0.5 : 12)) {
            guard self.question == offer, self.radio?.canAnswer != true else { return }
            self.close("Your PC no longer shares \(offer.what)", notify: false)
        }
    }

    /// The share may have ended while the app slept or was closed, and then nothing would take the question away.
    private func checkQuestion() {
        guard let offer = question, radio?.canAnswer != true else { return }
        web?.ask(offer, "answer", Answer(o: offer.o, e: "shown")) { result in
            guard self.question == offer, case .failure(let error) = result else { return }
            if let refused = error as? Web.Refused, [401, 410].contains(refused.status) { return self.close("Your PC no longer shares \(offer.what)", notify: false) }
            self.gone(false)
        }
    }

    // MARK: The files

    /// Starts or goes on. Harmless if it is already running.
    private func fetch() {
        guard let job, job.accepted, !busy else { return }
        busy = true
        if let file = job.file, job.resume != nil { return download(file) }
        web?.ask(job.offer, "answer", Answer(o: job.offer.o, e: "accepted")) { result in
            guard self.job?.offer.o == job.offer.o else { return }
            if case .failure(let error) = result { return self.later(error) }
            self.web?.ask(job.offer, "list", nil as String?) { self.listed(job.offer, $0) }
        }
    }

    private func listed(_ offer: Offer, _ result: Result<Data, Error>) {
        guard var job, job.offer.o == offer.o else { return }
        let files: [Listed]
        switch result {
        case .failure(let error): return later(error)
        case .success(let data):
            lastContact = .now
            guard let list = try? JSONDecoder().decode(Files.self, from: data) else { return close("Your PC has another version of WinDrop") }
            files = list.files
        }
        guard let next = files.first else { return complete() }
        // Already here, but the PC hasn't heard of it.
        if job.has(next.i) { return report(next, problem: nil) }
        if let problem = job.failed[next.i] { return report(next, problem: problem) }
        // The others follow without asking again, which saves time with many small files.
        queue = files.dropFirst().filter { !job.has($0.i) && job.failed[$0.i] == nil }
        job.total = job.got + next.b + queue.reduce(0) { $0 + $1.b }
        self.job = job
        begin(next)
    }

    private func begin(_ file: Listed) {
        guard var job else { return }
        (job.file, job.resume) = (file, nil)
        self.job = job
        if file.d == true {
            do { try keep(nil, file) } catch { return failed(file, "The iPhone couldn't save it: \(error.localizedDescription)") }
            return report(file, problem: nil)
        }
        guard Storage.lacking(for: file.b) == nil else { return failed(file, "Not enough space on the iPhone") }
        download(file)
    }

    private func download(_ file: Listed) {
        guard let job else { return }
        web?.download(job.offer, file, resume: job.resume)
    }

    private func progressed(_ bytes: Int64) {
        guard let job, job.total > 0 else { return }
        lastContact = .now
        let now = Double(job.got + bytes) / Double(job.total)
        if abs(now - (fraction ?? -1)) >= 0.005 { (fraction, detail) = (now, words(job.got + bytes, of: job.total)) }
    }

    /// For example "15.3 MB of 24.6 MB, a few seconds left".
    private func words(_ here: Int64, of all: Int64) -> String {
        if let last = pace {
            let time = Date.now.timeIntervalSince(last.at)
            if time >= 1 {
                let new = Double(max(0, here - last.bytes)) / time
                pace = (.now, here, last.speed == 0 ? new : last.speed * 0.7 + new * 0.3)
            }
        } else { pace = (.now, here, 0) }
        let amount = "\(ByteCountFormatter.string(fromByteCount: here, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: all, countStyle: .file))"
        guard let speed = pace?.speed, speed > 0 else { return amount }
        let left = Double(all - here) / speed
        // Nobody needs hours, and the number has to fit into one.
        let time = left < 10 ? "a few seconds" : left < 50 ? "about \(Int((left / 10).rounded(.up)) * 10) seconds" : left < 90 ? "about a minute" : left < 6000 ? "about \(Int((left / 60).rounded())) minutes" : "more than an hour"
        return "\(amount), \(time) left"
    }

    private func downloaded(_ result: Result<URL, Error>) {
        guard let job, let file = job.file else { return }
        stayAwake()
        switch result {
        case .success(let place):
            lastContact = .now
            do {
                try keep(place, file)
                progressed(0)       // small files are here before they say how far they are
                refreshSoon()
                report(file, problem: nil)
            } catch { failed(file, "The iPhone couldn't save it: \(error.localizedDescription)") }
        case .failure(let error as Web.Refused) where error.status == 404:      // gone on the PC, which knows it
            self.job?.file = nil
            self.job?.resume = nil
            busy = false
            fetch()
        case .failure(let error):
            self.job?.resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data ?? job.resume
            // A start that can't be used any more must not be tried for ever.
            if [NSURLErrorCannotWriteToFile, NSURLErrorCannotOpenFile, NSURLErrorFileDoesNotExist, NSURLErrorUnknown].contains((error as NSError).code) { self.job?.resume = nil }
            Log.shared.add("broke off (\((error as NSError).code)), \(self.job?.resume == nil ? "from the start" : "goes on"), \(state)")
            later(error)
        }
    }

    /// Puts what has arrived where it belongs.
    private func keep(_ place: URL?, _ file: Listed) throws {
        guard var now = job else { return }
        if let number = file.f {
            if now.folders[number] == nil {
                now.folders[number] = try Storage.newFolder(file.r ?? "Folder")
                job = now       // at once, or the next file would make another one
            }
            try Storage.keep(place, at: file.p ?? file.n, in: now.folders[number]!)
            now.parts.insert(file.i)
        } else if let place {
            now.saved[file.i] = try Storage.keep(place, file.n)
        }
        now.got += file.b
        job = now
    }

    private func failed(_ file: Listed, _ why: String) {
        Log.shared.add("not saved: \(why)")
        job?.failed[file.i] = why
        job?.total -= file.b        // or the bar would never get to its end
        report(file, problem: why)
    }

    private func report(_ file: Listed, problem: String?) {
        guard var job else { return }
        (job.file, job.resume) = (nil, nil)
        self.job = job
        let next = queue.isEmpty ? nil : queue.removeFirst()
        // If this gets lost, the PC lists the file again at the end.
        web?.ask(job.offer, "done", Done(o: job.offer.o, i: file.i, x: problem)) { [job] result in
            guard next == nil, self.job?.offer.o == job.offer.o else { return }
            if case .failure(let error) = result { return self.later(error) }
            self.busy = false
            self.fetch()
        }
        if let next { DispatchQueue.main.async { [job] in if self.job?.offer.o == job.offer.o { self.begin(next) } } }
    }

    /// Tried again soon, and also at every signal from the PC in case the app sleeps until then.
    private func later(_ error: Error) {
        guard let job else { return }
        (busy, pace) = (false, nil)
        if let refused = error as? Web.Refused, [401, 410].contains(refused.status) { return close(arrived(job, "Your PC ended the share")) }
        if lastContact == nil, Date.now.timeIntervalSince(acceptedAt) > 20 {
            Log.shared.add("never reached the PC: \(error.localizedDescription)")
            guard radio?.canAnswer == true else { return close("Your PC no longer shares \(job.offer.what)") }
            tell("unreachable")
            return close("Your iPhone can't reach your PC. Join the same Wi-Fi, and allow Local Network for WinDrop in Settings")
        }
        if let lastContact, Date.now.timeIntervalSince(lastContact) > 600 { return close(arrived(job, "The connection to your PC was lost")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.job?.offer.o == job.offer.o { self.fetch() } }
    }

    private func arrived(_ job: Job, _ why: String) -> String {
        let count = job.saved.count + job.parts.count
        return count == 0 ? why : "\(count) \(count == 1 ? "file" : "files") arrived. \(why)"
    }

    private func complete() {
        guard let job else { return }
        func count(_ n: Int, _ one: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(one)s" }
        var parts: [String] = []
        let here = Array(job.saved.values) + Array(job.folders.values)
        if let one = here.first { parts.append("\(here.count == 1 ? one : count(here.count, job.folders.isEmpty ? job.offer.k ?? "file" : "item")) saved to Files") }
        if !job.failed.isEmpty { parts.append("\(count(job.failed.count, "file")) not saved") }
        let problem = parts.isEmpty || !job.failed.isEmpty
        if !problem { finished += 1 }
        close(parts.isEmpty ? "Nothing arrived" : parts.joined(separator: ", "), problem: problem)
    }

    private func close(_ text: String, notify: Bool = true, problem: Bool = true) {
        guard let offer = job?.offer else { return }
        Log.shared.add("finished: \(text), \(state)")
        if let job, job.accepted, !job.saved.isEmpty || !job.folders.isEmpty { mark(Set(job.saved.values).union(job.folders.values)) }
        UserDefaults.standard.set(offer.o, forKey: "last")
        drop()
        refresh()
        notice = problem ? text : nil
        if notify { say(text) }
        let count = Log.shared.lines.count
        web?.ask(offer, "log", Lines(lines: Log.shared.unsent)) { if case .success = $0 { Log.shared.markSent(upTo: count) } }
        // A moment later, so that a last answer on its way over Bluetooth still arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard self.job == nil else { return }
            self.radio?.release()
            self.rest()
        }
    }

    /// Forgets the current offer and stops its download.
    private func drop() {
        job = nil
        queue = []
        web?.cancel()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["offer"])
        (question, full, receiving, fraction, busy, lastContact, pace) = (nil, nil, false, nil, false, nil, nil)
    }

    /// Bluetooth is there before Wi-Fi, so short answers go that way if they can.
    private func tell(_ what: String) {
        guard let offer = job?.offer else { return }
        let answer = Answer(o: offer.o, e: what)
        if let radio, radio.canAnswer, let text = try? JSONEncoder().encode(answer), let box = pairing?.seal(text) {
            radio.send(box)
        } else {
            web?.ask(offer, "answer", answer) { _ in }
        }
    }

    // MARK: What has arrived

    /// Looks what is in the folder now.
    func refresh(done: @escaping () -> Void = {}) {
        keeper.async {
            let now = Storage.all()
            DispatchQueue.main.async {
                (self.files, self.looked) = (now, true)
                #if targetEnvironment(simulator)
                if Self.look == "empty" { self.files = [] }
                #endif
                self.checkRoom()        // something may have been deleted
                done()
            }
        }
    }

    private func mark(_ names: Set<String>) {
        new = names
        UserDefaults.standard.set(Array(names), forKey: "new")
    }

    func seen(_ name: String) { if new.contains(name) { mark(new.subtracting([name])) } }

    /// At most once a second, because many small files can arrive in that time, and never while it is still looking.
    private func refreshSoon() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.refresh { self.refreshing = false }
        }
    }

    func delete(_ names: Set<String>, done: @escaping () -> Void = {}) {
        files.removeAll { names.contains($0.name) }
        keeper.async {
            var problems: [String] = []
            for name in names {
                do { try Storage.delete(name) } catch { problems.append(error.localizedDescription) }
            }
            let now = Storage.all()
            DispatchQueue.main.async { [problems] in
                for problem in problems { Log.shared.add("not deleted: \(problem)") }
                self.files = now
                self.checkRoom()
                done()
            }
        }
    }

    /// Shows the folder in the Files app, or one that is inside it.
    func openFolder(_ name: String? = nil) {
        guard let link = Storage.link(to: name) else { return }
        UIApplication.shared.open(link) { opened in
            Log.shared.add("folder opened: \(opened)")
            if !opened { self.notice = "Open the Files app and choose On My iPhone, then WinDrop." }
        }
    }

    // MARK: Staying awake

    /// A signal from the PC gives the app a few more seconds.
    private func signalled() {
        guard job != nil else { return }
        stayAwake()
        fetch()
    }

    private func stayAwake() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "receive") { self.rest() }
    }

    private func rest() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// Whether the app is open, and whether the iPhone is locked.
    private var state: String {
        let app = switch UIApplication.shared.applicationState {
        case .active: "open"
        case .inactive: "opening"
        default: "background"
        }
        return UIApplication.shared.isProtectedDataAvailable ? app : app + ", locked"
    }

    private func saveSoon() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.saving { self.save() } }
    }

    private func save() {
        saving = false
        UserDefaults.standard.set(job.flatMap { try? JSONEncoder().encode($0) }, forKey: "share")
    }

    // MARK: Checking in the simulator, which has no Bluetooth

    #if targetEnvironment(simulator)
    /// The screen that is to be shown for a picture.
    static let look = UserDefaults.standard.string(forKey: "look")

    /// Checks/pc.py plays the PC. The offers come from the command line: first to connect, then files, accepted at once.
    private func startCheck() {
        if let names = UserDefaults.standard.string(forKey: "delete") {
            let before = Storage.all().count
            delete(Set(names.split(separator: "/").map(String.init))) { Log.shared.add("files before \(before), now \(self.files.count)") }
        }
        if UserDefaults.standard.bool(forKey: "disconnect") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.disconnect() } }
        if Self.look == "receiving" { (receiving, activity, detail, fraction) = (true, "Receiving 3 photos", "15.3 MB of 24.6 MB, a few seconds left", 0.62) }
        if Self.look == "question" { question = Offer(o: "look", a: "", v: "files", k: "photo", c: 3, b: 24_600_000, n: "") }
        // More than any iPhone holds.
        if let offer = checkOffer("huge") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.take(offer); self.accept() } }
        // Left as a question, which the next start finds again.
        if let offer = checkOffer("left") { job = Job(offer: offer) }
        if let name = UserDefaults.standard.string(forKey: "folder") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.openFolder(name) } }
        guard let code = UserDefaults.standard.string(forKey: "code"), let url = URL(string: code), let once = Pairing(url), let offer = checkOffer("pair") else { return }
        Log.shared.add("calculates like the PC: \(Pairing.calculatesLikeThePC)")
        Log.shared.add("reads the end of the signature: \(Install.readsTheEnd)")
        connecting = true
        use(once)
        take(offer)
    }

    private func checkNext() {
        guard let offer = checkOffer("files") else { return }
        take(offer)
        accept()
    }

    private func checkOffer(_ name: String) -> Offer? {
        UserDefaults.standard.string(forKey: name).flatMap { Data(base64Encoded: $0) }.flatMap { try? JSONDecoder().decode(Offer.self, from: $0) }
    }
    #endif
}
