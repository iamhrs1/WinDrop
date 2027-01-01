import CryptoKit
import Foundation

/// Talks to the PC over Wi-Fi: encrypted, and only with the PC whose certificate was in the code.
/// The downloads run inside the app, which the PC's Bluetooth signals keep awake.
final class Web: NSObject, URLSessionDownloadDelegate {
    private let pairing: Pairing
    private let progress: (Int64) -> Void
    /// The file, or why it stopped.
    private let ended: (Result<URL, Error>) -> Void
    /// The version of the PC program, nil if it doesn't say.
    private let met: (String?) -> Void

    /// The PC's answer. Trying again doesn't change it.
    struct Refused: LocalizedError {
        let status: Int
        var errorDescription: String? { "The PC answered \(status)." }
    }

    private var arrived: Result<URL, Error>?
    private var current: URLSessionDownloadTask?

    private lazy var session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.allowsCellularAccess = false      // the PC is only on Wi-Fi
        setup.connectionProxyDictionary = [:]
        setup.requestCachePolicy = .reloadIgnoringLocalCacheData
        setup.timeoutIntervalForRequest = 15
        return URLSession(configuration: setup, delegate: self, delegateQueue: .main)
    }()

    /// Everything runs on the main queue.
    init(pairing: Pairing, progress: @escaping (Int64) -> Void, ended: @escaping (Result<URL, Error>) -> Void, met: @escaping (String?) -> Void) {
        self.pairing = pairing
        self.met = met
        self.progress = progress
        self.ended = ended
    }

    func close() { current = nil; session.finishTasksAndInvalidate() }

    // MARK: Downloading

    func download(_ offer: Offer, _ file: Listed, resume: Data?) {
        guard let request = request(offer, "file/\(file.i)") else { return ended(.failure(URLError(.badURL))) }
        let task = resume.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: request)
        cancel()
        current = task
        task.resume()
    }

    func cancel() {
        let old = current
        current = nil       // so that its end isn't reported
        old?.cancel()
        if case .success(let place) = arrived { try? FileManager.default.removeItem(at: place) }
        arrived = nil
    }

    // MARK: Asking

    /// With a body it is sent, without one the answer is only fetched.
    func ask(_ offer: Offer, _ path: String, _ body: (some Encodable)?, done: @escaping (Result<Data, Error>) -> Void) {
        guard var request = request(offer, path) else { return done(.failure(URLError(.badURL))) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try? JSONEncoder().encode(body)
        }
        session.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status / 100 == 2 { self.met((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "WinDrop-Version")) }
            if let error { done(.failure(error)) } else if status / 100 == 2 { done(.success(data ?? Data())) } else { done(.failure(Refused(status: status))) }
        }.resume()
    }

    private func request(_ offer: Offer, _ path: String) -> URLRequest? {
        guard let url = URL(string: "https://\(offer.a)/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        request.setValue("1", forHTTPHeaderField: "WinDrop-Folders")      // otherwise the PC packs folders
        request.setValue(Install.version, forHTTPHeaderField: "WinDrop-Version")
        return request
    }

    // MARK: Answers

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)) == pairing.fingerprint
        else {
            Log.shared.add("this isn't the connected PC")
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if downloadTask == current { progress(totalBytesWritten) }
    }

    /// iOS deletes the file when this returns, so it is moved at once.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard downloadTask == current else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        arrived = Result {
            guard status == 200 || status == 206 else { throw Refused(status: status) }
            let place = URL.temporaryDirectory.appending(path: "arrived-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: location, to: place)
            return place
        }
    }

    /// Says where the time went when an answer was slow to begin.
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let begun = metrics.transactionMetrics.first?.fetchStartDate else { return }
        let last = metrics.transactionMetrics.last
        let waited = (last?.responseStartDate ?? metrics.taskInterval.end).timeIntervalSince(begun)
        guard waited > 3 else { return }
        func at(_ date: Date?) -> String { date.map { String(format: "%.1f", $0.timeIntervalSince(begun)) } ?? "never" }
        Log.shared.add("slow: \(task.originalRequest?.url?.path() ?? ""), \(metrics.transactionMetrics.count) tries, reused \(last?.isReusedConnection ?? false), connecting \(at(last?.connectStartDate)), encrypted \(at(last?.secureConnectionEndDate)), asked \(at(last?.requestStartDate)), answered \(at(last?.responseStartDate))")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task == current else { return }
        current = nil
        let result = arrived
        arrived = nil
        if let error { ended(.failure(error)) } else { ended(result ?? .failure(URLError(.unknown))) }
    }
}
