import CryptoKit
import Foundation

/// Talks to Tendedero's GitHub releases: reads published releases only, and never hands
/// the app a file it could not verify against the SHA-256 digest GitHub published.
final class UpdateClient: Sendable {
    enum ReleasesFetchResponse: Sendable {
        case modified(releases: [ReleaseInfo], etag: String?)
        case notModified(etag: String?)
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Reads the release list rather than `/releases/latest` so `UpdatePolicy` filters drafts
    /// and prereleases in one testable place.
    func fetchReleases(ifNoneMatch etag: String?,
                       completion: @escaping @Sendable (Result<ReleasesFetchResponse, UpdateFailure>) -> Void) {
        var request = URLRequest(url: UpdatePolicy.releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tendedero-UpdateChecker", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        } else {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        request.timeoutInterval = 30
        session.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(.downloadFailed(error.localizedDescription)))
                return
            }
            if let http = response as? HTTPURLResponse {
                let responseETag = http.value(forHTTPHeaderField: "ETag")
                if http.statusCode == 304 {
                    completion(.success(.notModified(etag: responseETag ?? etag)))
                    return
                }
                if !(200...299).contains(http.statusCode) {
                    completion(.failure(.downloadFailed(String(format: L("GitHub returned HTTP %d"), http.statusCode))))
                    return
                }
                guard let data else {
                    completion(.failure(.downloadFailed(L("No data received"))))
                    return
                }
                do {
                    let releases = try JSONDecoder().decode([ReleaseInfo].self, from: data)
                    completion(.success(.modified(releases: releases, etag: responseETag)))
                } catch {
                    completion(.failure(.downloadFailed(String(format: L("Could not parse release metadata: %@"), error.localizedDescription))))
                }
                return
            }
            guard let data else {
                completion(.failure(.downloadFailed(L("No data received"))))
                return
            }
            do {
                let releases = try JSONDecoder().decode([ReleaseInfo].self, from: data)
                completion(.success(.modified(releases: releases, etag: nil)))
            } catch {
                completion(.failure(.downloadFailed(String(format: L("Could not parse release metadata: %@"), error.localizedDescription))))
            }
        }.resume()
    }

    /// Thread-safe handle to an active download; `cancel()` delegates to thread-safe URLSession APIs.
    final class Download: @unchecked Sendable {
        private let task: URLSessionDownloadTask
        private let session: URLSession
        var sessionForTesting: URLSession { session }
        init(task: URLSessionDownloadTask, session: URLSession) {
            self.task = task
            self.session = session
        }
        func cancel() {
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    /// Downloads one asset with progress and checks it against the release's digest.
    func download(_ candidate: UpdateCandidate,
                  into directory: URL,
                  configuration: URLSessionConfiguration = .default,
                  progress: @escaping @Sendable (Double) -> Void,
                  completion: @escaping @Sendable (Result<URL, UpdateFailure>) -> Void) -> Download? {
        guard let url = candidate.asset.downloadURL else {
            completion(.failure(.downloadFailed(L("Invalid download URL"))))
            return nil
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(Self.sanitizedFileName(candidate.asset.name), isDirectory: false)
        let delegate = DownloadDelegate(destination: destination,
                                        expectedDigest: candidate.digest,
                                        progress: progress,
                                        completion: completion)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        let task = session.downloadTask(with: request)
        task.resume()
        return Download(task: task, session: session)
    }

    static func sanitizedFileName(_ rawName: String) -> String {
        let trimmed = rawName.split(separator: "/").last.map(String.init)?
            .split(separator: "\\").last.map(String.init)?
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "." {
            return "Tendedero-update.dmg"
        }
        return trimmed
    }

    /// SHA-256 of a file, streamed so a disk image never has to be held in memory.
    static func sha256(of file: URL) throws -> String {
        var hasher = SHA256()
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Thread-safe URLSession download delegate; `completionGate` guarantees single-shot completion
/// invoked strictly outside any lock.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let expectedDigest: String
    private let progress: @Sendable (Double) -> Void
    private let completion: @Sendable (Result<URL, UpdateFailure>) -> Void
    private let completionGate = SingleShotCompletionGate()

    init(destination: URL,
         expectedDigest: String,
         progress: @escaping @Sendable (Double) -> Void,
         completion: @escaping @Sendable (Result<URL, UpdateFailure>) -> Void) {
        self.destination = destination
        self.expectedDigest = expectedDigest
        self.progress = progress
        self.completion = completion
    }

    private func finish(_ result: Result<URL, UpdateFailure>, session: URLSession) {
        guard completionGate.claim() else { return }
        session.finishTasksAndInvalidate()
        completion(result)
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: location)
            finish(.failure(.downloadFailed(String(format: L("GitHub returned HTTP %d"), http.statusCode))), session: session)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            let actual = try UpdateClient.sha256(of: destination)
            guard let expected = UpdatePolicy.expectedDigestHex(expectedDigest) else {
                try? FileManager.default.removeItem(at: destination)
                finish(.failure(.downloadFailed(L("Unrecognized release digest"))), session: session)
                return
            }
            guard actual == expected else {
                try? FileManager.default.removeItem(at: destination)
                finish(.failure(.digestMismatch(expected: expected, actual: actual)), session: session)
                return
            }
            finish(.success(destination), session: session)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            finish(.failure(.downloadFailed(error.localizedDescription)), session: session)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let cancelled = (error as? URLError)?.code == .cancelled
        finish(.failure(.downloadFailed(cancelled ? L("Cancelled") : error.localizedDescription)), session: session)
    }
}
