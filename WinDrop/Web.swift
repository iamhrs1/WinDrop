import CryptoKit
import Foundation

/// Fetches the file and reports to the PC. Encrypted, and only with the PC whose certificate was in the code.
/// There are two ways to download, which the trial compares: "live" runs inside the app, which Bluetooth signals keep
/// awake. "ios" hands the download to iOS, which goes on while the app sleeps but decides itself when.
final class Web: NSObject, URLSessionDownloadDelegate {
    private let pairing: Pairing
    private let progress: (Int64) -> Void
    /// The file, or why it stopped. The server's refusal can't be repaired by trying again.
    private let ended: (Result<URL, Error>) -> Void
    /// iOS has told everything about downloads that ran while the app slept.
    var allTold: (() -> Void)?

    struct Refused: LocalizedError {
        let status: Int
        var errorDescription: String? { "The PC answered \(status)." }
    }

    private var arrived: Result<URL, Error>?

    private lazy var live = make(.ephemeral)
    /// Made when it is needed. There must never be two with the same name.
    private var madeByIOS: URLSession?
    private var ios: URLSession {
        if let madeByIOS { return madeByIOS }
        let setup = URLSessionConfiguration.background(withIdentifier: "windrop.download")
        setup.isDiscretionary = false
        setup.sessionSendsLaunchEvents = true
        let session = make(setup)
        madeByIOS = session
        return session
    }

    /// Everything runs on the main queue.
    init(pairing: Pairing, progress: @escaping (Int64) -> Void, ended: @escaping (Result<URL, Error>) -> Void) {
        self.pairing = pairing
        self.progress = progress
        self.ended = ended
    }

    private func make(_ setup: URLSessionConfiguration) -> URLSession {
        setup.allowsCellularAccess = false      // the PC is only on Wi-Fi
        setup.connectionProxyDictionary = [:]
        setup.requestCachePolicy = .reloadIgnoringLocalCacheData
        setup.timeoutIntervalForRequest = 15
        return URLSession(configuration: setup, delegate: self, delegateQueue: .main)
    }

    func close() {
        live.invalidateAndCancel()
        madeByIOS?.invalidateAndCancel()
    }

    // MARK: Downloading

    /// Goes on with a download iOS already has, or with `resume`, or starts from the beginning.
    func download(_ offer: Offer, resume: Data?) {
        guard let request = self.request(offer, "file/\(offer.o)") else { return }
        let session = offer.v == "ios" ? ios : live
        session.getAllTasks { tasks in
            DispatchQueue.main.async {
                let mine = tasks.filter { $0.taskDescription == offer.o && $0.state != .canceling }
                // Only older downloads; short messages to the PC run in the same session.
                tasks.filter { $0 is URLSessionDownloadTask && $0.taskDescription != offer.o }.forEach { $0.cancel() }
                guard mine.isEmpty else { return }
                let task = resume.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: request)
                task.taskDescription = offer.o
                task.resume()
            }
        }
    }

    // MARK: Telling the PC

    func post(_ offer: Offer, _ path: String, _ body: some Encodable, done: @escaping (Result<Data, Error>) -> Void) {
        guard var request = self.request(offer, path) else { return done(.failure(URLError(.badURL))) }
        request.httpMethod = "POST"
        request.httpBody = try? JSONEncoder().encode(body)
        live.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { done(.failure(error)) } else if status / 100 == 2 { done(.success(data ?? Data())) } else { done(.failure(Refused(status: status))) }
        }.resume()
    }

    private func request(_ offer: Offer, _ path: String) -> URLRequest? {
        guard let url = URL(string: "https://\(offer.a)/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Answers

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)) == pairing.fingerprint
        else {
            Log.shared.add("this isn't the paired PC")
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten)
    }

    /// iOS deletes the file when this returns, so it is moved at once.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        arrived = Result {
            guard status == 200 || status == 206 else { throw Refused(status: status) }
            let place = URL.temporaryDirectory.appending(path: "windrop-\(downloadTask.taskDescription ?? "file")")
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: location, to: place)
            return place
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task is URLSessionDownloadTask else { return }
        let result = arrived
        arrived = nil
        if let error {
            // Stopped by this app because a newer offer has come.
            if (error as NSError).code == NSURLErrorCancelled, (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] == nil { return }
            ended(.failure(error))
        } else {
            ended(result ?? .failure(URLError(.unknown)))
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { allTold?() }

    /// SHA-256 in small pieces, so that a large file doesn't fill the memory.
    static func hash(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sum = SHA256()
        while try autoreleasepool(invoking: { () throws -> Bool in
            guard let part = try handle.read(upToCount: 4 << 20), !part.isEmpty else { return false }
            sum.update(data: part)
            return true
        }) {}
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
