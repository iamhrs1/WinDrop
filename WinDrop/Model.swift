import Photos
import UIKit
import UserNotifications

/// What the PC wants to share, as it comes over Bluetooth.
struct Offer: Codable, Equatable {
    let o: String       // number of the offer
    let a: String       // the PC's address and port
    let n: String       // file name
    let b: Int64        // bytes
    let v: String       // hello, live or ios

    var isPhoto: Bool { n.hasSuffix(".jpg") }
    var size: String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}

/// Takes an offer from the pop-up to the finished file.
@MainActor
final class Model: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Model()

    /// Kept on disk, because iOS may end the app between the pop-up and the last byte.
    private struct Job: Codable {
        let offer: Offer
        var accepted = false
        var resume: Data?
    }
    private struct Answer: Encodable { let o, e, s: String; let v: String? }
    private struct Report: Encodable { let o: String; let h, x, p: String?; let s: String; let log: [String] }
    private struct Reply: Decodable { let problem: String? }

    @Published private(set) var paired = false
    @Published private(set) var activity = "Waiting for your PC"
    @Published private(set) var fraction: Double?
    @Published private(set) var permissions: [(name: String, state: String, ok: Bool)] = []

    private var pairing: Pairing?
    private var radio: Radio?
    private var web: Web?
    private var job: Job? { didSet { save() } }
    private var downloading = false
    private var finishing = false
    private var background = UIBackgroundTaskIdentifier.invalid
    private var shownPercent = -1
    private var afterDownloads: (() -> Void)?

    // MARK: Starting

    /// Runs at every start, also when iOS starts the app in the background.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "offer", actions: [
            UNNotificationAction(identifier: "accept", title: "Accept"),
            UNNotificationAction(identifier: "decline", title: "Decline", options: .destructive),
        ], intentIdentifiers: [], options: .customDismissAction)])

        Log.shared.add("app started, \(state)")
        if let data = UserDefaults.standard.data(forKey: "job") { job = try? JSONDecoder().decode(Job.self, from: data) }
        if let saved = Pairing.load() { use(saved) }
        checkPermissions()
        #if targetEnvironment(simulator)
        startCheck()
        #endif
    }

    private func use(_ pairing: Pairing) {
        // The same code again: only look for the PC anew.
        if pairing == self.pairing {
            radio?.release()
            return
        }
        radio?.stop()
        web?.close()
        self.pairing = pairing
        paired = true
        web = Web(pairing: pairing, progress: { [weak self] in self?.progressed($0) }, ended: { [weak self] in self?.downloaded($0) })
        web?.allTold = { [weak self] in
            self?.afterDownloads?()
            self?.afterDownloads = nil
        }
        #if !targetEnvironment(simulator)
        radio = Radio(service: pairing.service,
                      offered: { [weak self] in self?.offered($0, $1) },
                      signalled: { [weak self] in self?.signalled() },
                      log: { Log.shared.add($0) })
        #endif
        if job?.accepted == true { fetch() }
    }

    /// The code was scanned. iOS asks for each permission in turn, and all must be answered while the app is open.
    func pair(_ url: URL) {
        guard let new = Pairing(url) else { return Log.shared.add("this isn't a code from WinDrop") }
        Log.shared.add("code scanned")
        job = nil
        UserDefaults.standard.removeObject(forKey: "pc")
        activity = "Connecting to your PC"
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
                DispatchQueue.main.async {
                    new.save()
                    self.use(new)
                    self.checkPermissions()
                }
            }
        }
    }

    func checkPermissions() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                let pop = settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
                let stays = settings.alertStyle == .alert
                let photos = PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized
                self.permissions = [
                    ("Pop-ups", pop ? (stays ? "On, stay until answered" : "On, disappear by themselves") : "Off", pop),
                    ("Adding to Photos", photos ? "On" : "Off", photos),
                    ("Bluetooth", self.radio?.status ?? "Not started", self.radio.map { $0.status != "Off" && $0.status != "Not allowed" } ?? false),
                ]
            }
        }
    }

    /// iOS started the app because its own download made progress.
    func downloadsMoved(_ done: @escaping () -> Void) {
        Log.shared.add("iOS woke the app for its download")
        afterDownloads = done
    }

    // MARK: The offer

    private func offered(_ box: Data, _ way: String) {
        guard let text = pairing?.open(box), let offer = try? JSONDecoder().decode(Offer.self, from: text) else {
            return Log.shared.add("an offer that isn't from this PC")
        }
        take(offer, way)
    }

    private func take(_ offer: Offer, _ way: String) {
        if offer.o == UserDefaults.standard.string(forKey: "last") { return }     // already finished or declined
        if offer.o == job?.offer.o {
            if job?.accepted == true { fetch() }
            return
        }
        Log.shared.add("offer \(offer.o): \(offer.n), \(offer.size), noticed by \(way), \(state)")
        stayAwake()
        job = Job(offer: offer)
        (downloading, finishing, fraction, shownPercent) = (false, false, nil, -1)

        if offer.v == "hello" {
            tell("shown", way)
            tell("accepted")
            finish(hash: nil, photos: nil, problem: nil)     // the first request, for which iOS asks about the local network
            return
        }
        let note = UNMutableNotificationContent()
        note.title = offer.isPhoto ? "Your PC wants to share a photo" : "Your PC wants to share a file"
        note.body = offer.isPhoto ? offer.size : "\(offer.n), \(offer.size)"
        note.sound = .default
        note.categoryIdentifier = "offer"
        note.userInfo = ["offer": offer.o]
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.add(UNNotificationRequest(identifier: "offer", content: note, trigger: nil)) { error in
            DispatchQueue.main.async {
                if let error { return Log.shared.add("no pop-up: \(error.localizedDescription)") }
                Log.shared.add("pop-up shown")
                self.tell("shown", way)
            }
        }
        activity = "Your PC wants to share \(offer.n)"
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let (action, number) = (response.actionIdentifier, response.notification.request.content.userInfo["offer"] as? String)
        DispatchQueue.main.async {
            if let number { self.answered(action, number) }
            done()
        }
    }

    private func answered(_ action: String, _ number: String) {
        guard let offer = job?.offer, offer.o == number else { return Log.shared.add("an old pop-up was answered") }
        stayAwake()
        switch action {
        case "accept", UNNotificationDefaultActionIdentifier:
            Log.shared.add("accepted by \(action == "accept" ? "button" : "tap"), \(state)")
            job?.accepted = true
            tell("accepted")
            fetch()
        case "decline":
            Log.shared.add("declined")
            tell("declined")
            close(offer, "Declined")
        default:
            Log.shared.add("pop-up swiped away")
        }
    }

    // MARK: The file

    /// Starts or goes on. Harmless if it is already running.
    private func fetch() {
        guard let job, job.accepted, !downloading, !finishing else { return }
        if job.offer.v == "hello" { return finish(hash: nil, photos: nil, problem: nil) }
        downloading = true
        Log.shared.add("download \(job.resume == nil ? "starts" : "goes on"), \(state)")
        activity = "Receiving \(job.offer.n)"
        web?.download(job.offer, resume: job.resume)
    }

    private func progressed(_ bytes: Int64) {
        guard let offer = job?.offer, offer.b > 0 else { return }
        let percent = Int(bytes * 100 / offer.b)
        guard percent != shownPercent else { return }
        if percent / 25 > max(shownPercent, 0) / 25 { Log.shared.add("\(percent)%, \(state)") }
        shownPercent = percent
        fraction = Double(bytes) / Double(offer.b)
    }

    private func downloaded(_ result: Result<URL, Error>) {
        guard let offer = job?.offer, !finishing else { return }
        downloading = false
        stayAwake()
        switch result {
        case .success(let file):
            Log.shared.add("all received, \(state)")
            finishing = true
            activity = "Checking \(offer.n)"
            check(file, offer)
        case .failure(let error as Web.Refused):
            Log.shared.add(error.localizedDescription)
            close(offer, "Your PC ended the share")
        case .failure(let error):
            let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            Log.shared.add("download broke off (\((error as NSError).code), \((error as NSError).userInfo[NSUnderlyingErrorKey].map { "\($0)" } ?? "no detail")), \(data == nil ? "from the start" : "can go on"), \(state)")
            if let data { job?.resume = data }
            // Tried again soon, and also at every signal from the PC in case the app sleeps until then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.fetch() }
        }
    }

    private func check(_ file: URL, _ offer: Offer) {
        DispatchQueue.global(qos: .userInitiated).async {
            let hash = Result { try Web.hash(file) }
            DispatchQueue.main.async {
                switch hash {
                case .failure(let error):
                    self.finish(hash: nil, photos: nil, problem: "The file can't be read: \(error.localizedDescription)")
                case .success(let hash) where offer.isPhoto:
                    self.addToPhotos(file, offer) { self.finish(hash: hash, photos: $0, problem: nil) }
                case .success(let hash):
                    // Only test data, so nothing is kept.
                    try? FileManager.default.removeItem(at: file)
                    self.finish(hash: hash, photos: nil, problem: nil)
                }
            }
        }
    }

    private func addToPhotos(_ file: URL, _ offer: Offer, done: @escaping (String) -> Void) {
        // Photos recognises a picture by the ending of its name and refuses it without one.
        let picture = file.appendingPathExtension("jpg")
        try? FileManager.default.removeItem(at: picture)
        do { try FileManager.default.moveItem(at: file, to: picture) } catch { return done("not saved: \(error.localizedDescription)") }
        PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = offer.n
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: picture, options: options)
        } completionHandler: { ok, error in
            DispatchQueue.main.async {
                try? FileManager.default.removeItem(at: picture)
                let result = ok ? "saved" : "not saved: \(error?.localizedDescription ?? "no reason")"
                Log.shared.add("Photos: \(result)")
                done(result)
            }
        }
    }

    // MARK: Telling the PC

    /// Bluetooth is there before Wi-Fi, so short answers go that way if they can.
    private func tell(_ what: String, _ way: String? = nil) {
        guard let offer = job?.offer else { return }
        let answer = Answer(o: offer.o, e: what, s: state, v: way)
        if let radio, radio.canAnswer, let text = try? JSONEncoder().encode(answer), let box = pairing?.seal(text) {
            radio.send(box)
        } else {
            web?.post(offer, "answer", answer) { result in
                if case .failure(let error) = result { Log.shared.add("telling \"\(what)\" failed: \(error.localizedDescription)") }
            }
        }
    }

    /// Repeats the report until the PC has it. While connecting, this waits for the answer to iOS's question about the network.
    private func finish(hash: String?, photos: String?, problem: String?, tries: Int = 60) {
        guard let offer = job?.offer else { return }
        finishing = true
        let count = Log.shared.lines.count
        let report = Report(o: offer.o, h: hash, x: problem, p: photos, s: state, log: Log.shared.unsent)
        web?.post(offer, "report", report) { result in
            guard self.job?.offer.o == offer.o else { return }
            switch result {
            case .success(let data):
                Log.shared.markSent(upTo: count)
                let wrong = problem ?? (try? JSONDecoder().decode(Reply.self, from: data))?.problem
                let arrived = photos == nil || photos == "saved" ? "\(offer.n) has arrived" : "The photo arrived, but Photos didn't take it"
                self.close(offer, wrong ?? (offer.v == "hello" ? "Connected to your PC" : arrived))
            case .failure(let error):
                if tries == 60 { Log.shared.add("reporting failed: \(error.localizedDescription)") }
                if tries == 1 || error is Web.Refused { return self.close(offer, "Your PC can't be reached") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard self.job?.offer.o == offer.o else { return }
                    self.finish(hash: hash, photos: photos, problem: problem, tries: tries - 1)
                }
            }
        }
    }

    private func close(_ offer: Offer, _ text: String) {
        Log.shared.add("finished: \(text)")
        UserDefaults.standard.set(offer.o, forKey: "last")
        job = nil
        (activity, fraction, downloading, finishing) = (text, nil, false, false)
        if offer.v != "hello", text != "Declined" {
            let note = UNMutableNotificationContent()
            note.title = text
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "result", content: note, trigger: nil))
        }
        // A moment later, so a "declined" on its way over Bluetooth still arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.radio?.release()
            self.checkPermissions()
            self.rest()
        }
    }

    // MARK: Staying awake

    /// A signal from the PC gives the app a few more seconds.
    private func signalled() {
        stayAwake()
        fetch()
    }

    private func stayAwake() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "receive") {
            Log.shared.add("iOS's time limit is over")
            self.rest()
        }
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

    private func save() {
        UserDefaults.standard.set(job.flatMap { try? JSONEncoder().encode($0) }, forKey: "job")
    }

    // MARK: Checking in the simulator, which has no Bluetooth

    #if targetEnvironment(simulator)
    /// Checks/pc.py plays the PC. The offer comes from the command line and is accepted at once.
    private func startCheck() {
        guard let code = UserDefaults.standard.string(forKey: "code"), let url = URL(string: code), let pairing = Pairing(url),
              let text = UserDefaults.standard.string(forKey: "offer").flatMap({ Data(base64Encoded: $0) }),
              let offer = try? JSONDecoder().decode(Offer.self, from: text) else { return }
        Log.shared.add("calculates like the PC: \(Pairing.calculatesLikeThePC)")
        use(pairing)
        take(offer, "check")
        guard offer.v != "hello" else { return }
        job?.accepted = true
        tell("accepted")
        fetch()
    }
    #endif
}
