import AppKit
import Foundation

/// What the updater can do for one release candidate. The live implementation talks to GitHub and
/// installs; a test can pass its own so the states are exercised without a network or an install.
protocol UpdateServicing: AnyObject, Sendable {
    var quitsAfterInstall: Bool { get }
    func fetchReleases(ifNoneMatch etag: String?,
                       completion: @escaping @Sendable (Result<UpdateClient.ReleasesFetchResponse, UpdateFailure>) -> Void)
    func prepare(_ candidate: UpdateCandidate,
                 progress: @escaping @Sendable (Double) -> Void,
                 completion: @escaping @Sendable (Result<UpdateInstaller.Prepared, UpdateFailure>) -> Void) -> (@Sendable () -> Void)?
    func install(_ prepared: UpdateInstaller.Prepared, target: URL) -> Result<Void, UpdateFailure>
}

/// Thread-safe live updater; every `prepare` call isolates its active `Download` handle inside a
/// dedicated `DownloadHandleLifecycle`, so no mutable state is shared on `self`.
final class LiveUpdateService: UpdateServicing, Sendable {
    let quitsAfterInstall = true
    private let client = UpdateClient()
    private let workRoot: URL
    private let launchIdentity: BundleIdentity?

    init(workRoot: URL? = nil, launchIdentity: BundleIdentity? = LaunchBundle.identity) {
        self.launchIdentity = launchIdentity
        if let workRoot {
            self.workRoot = workRoot
        } else {
            let data = TendederoUpdatePaths.dataDirectory()
            self.workRoot = data.appendingPathComponent("Updates", isDirectory: true)
                .appendingPathComponent(String(ProcessInfo.processInfo.processIdentifier), isDirectory: true)
        }
    }

    func fetchReleases(ifNoneMatch etag: String?,
                       completion: @escaping @Sendable (Result<UpdateClient.ReleasesFetchResponse, UpdateFailure>) -> Void) {
        client.fetchReleases(ifNoneMatch: etag, completion: completion)
    }

    func prepare(_ candidate: UpdateCandidate,
                 progress: @escaping @Sendable (Double) -> Void,
                 completion: @escaping @Sendable (Result<UpdateInstaller.Prepared, UpdateFailure>) -> Void) -> (@Sendable () -> Void)? {
        let staging = workRoot.appendingPathComponent("staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let handleLifecycle = DownloadHandleLifecycle<UpdateClient.Download> { $0.cancel() }
        let download = client.download(candidate, into: workRoot.appendingPathComponent("download", isDirectory: true),
                                       progress: progress) { result in
            handleLifecycle.finish()
            switch result {
            case .failure(let failure):
                completion(.failure(failure))
            case .success(let dmg):
                let extracted = UpdateInstaller.extract(dmg: dmg, into: staging)
                switch extracted {
                case .failure(let failure):
                    completion(.failure(failure))
                case .success(let prepared):
                    let macOS = ProcessInfo.processInfo.operatingSystemVersion
                    let problems = PackageValidation.problems(in: prepared.facts,
                                                              expectedVersion: candidate.version,
                                                              architecture: UpdatePolicy.Architecture.current,
                                                              macOS: (macOS.majorVersion, macOS.minorVersion))
                    guard problems.isEmpty else {
                        completion(.failure(.invalidPackage(problems.joined(separator: L("; ")))))
                        return
                    }
                    completion(.success(prepared))
                }
            }
        }
        handleLifecycle.attach(download)
        return {
            handleLifecycle.cancel()
        }
    }

    func install(_ prepared: UpdateInstaller.Prepared, target: URL) -> Result<Void, UpdateFailure> {
        let reporting = UpdateInstaller.Reporting.live(in: workRoot)
        return UpdateInstaller.install(prepared: prepared, target: target,
                                       launchedFrom: launchIdentity,
                                       runningPID: ProcessInfo.processInfo.processIdentifier,
                                       reporting: reporting)
    }
}

@MainActor
final class UpdateModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate(SemanticVersion)
        case available(UpdateCandidate)
        case downloading(Double)
        case installing
        case failed(String)
    }

    enum BackgroundCheckResult {
        case modified(UpdateCheckOutcome, etag: String?)
        case notModified(etag: String?)
        case superseded
    }

    @Published private(set) var phase: Phase = .idle
    var onManualCheckCompleted: ((Result<(UpdateCheckOutcome, String?), UpdateFailure>) -> Void)?
    let currentVersionText: String
    let currentVersion: SemanticVersion?

    private let service: UpdateServicing
    private var cancelPreparation: (() -> Void)?
    private var pendingCandidate: UpdateCandidate?
    private var attempt = 0
    private var checkToken = 0
    private let target: URL
    private let launchIdentity: BundleIdentity?

    init(bundle: Bundle = .main,
         service: UpdateServicing = LiveUpdateService(),
         target: URL? = nil,
         launchIdentity: BundleIdentity? = LaunchBundle.identity) {
        self.service = service
        self.target = target ?? bundle.bundleURL
        self.launchIdentity = launchIdentity
        self.currentVersionText = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? L("Unknown")
        self.currentVersion = SemanticVersion(string: currentVersionText)
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    func check() {
        guard !isBusy else { return }
        guard let current = currentVersion else {
            let message = String(format: L("Unrecognized current version (%@); update check stopped"), currentVersionText)
            phase = .failed(message)
            onManualCheckCompleted?(.failure(.downloadFailed(message)))
            return
        }
        phase = .checking
        checkToken += 1
        let token = checkToken
        service.fetchReleases(ifNoneMatch: nil) { [weak self] result in
            Task { @MainActor in
                guard let self, token == self.checkToken else { return }
                switch result {
                case .failure(let failure):
                    self.phase = .failed(failure.description)
                    self.onManualCheckCompleted?(.failure(failure))
                case .success(.notModified):
                    let failure = UpdateFailure.downloadFailed(L("GitHub returned no releases"))
                    self.phase = .failed(failure.description)
                    self.onManualCheckCompleted?(.failure(failure))
                case .success(.modified(let releases, let etag)):
                    switch UpdatePolicy.select(current: current, releases: releases) {
                    case .failure(let failure):
                        self.phase = .failed(failure.description)
                        self.onManualCheckCompleted?(.failure(failure))
                    case .success(.upToDate(let version)):
                        self.phase = .upToDate(version)
                        self.onManualCheckCompleted?(.success((.upToDate(current: version), etag)))
                    case .success(.available(let candidate)):
                        self.phase = .available(candidate)
                        self.onManualCheckCompleted?(.success((.available(candidate), etag)))
                    }
                }
            }
        }
    }

    func performBackgroundCheck(ifNoneMatch etag: String?,
                                completion: @escaping @MainActor @Sendable (Result<BackgroundCheckResult, UpdateFailure>) -> Void) {
        guard !isBusy, let current = currentVersion else {
            completion(.success(.superseded))
            return
        }
        let token = checkToken
        service.fetchReleases(ifNoneMatch: etag) { [weak self] result in
            Task { @MainActor in
                guard let self else {
                    completion(.success(.superseded))
                    return
                }
                guard token == self.checkToken, !self.isBusy else {
                    completion(.success(.superseded))
                    return
                }
                switch result {
                case .failure(let failure):
                    completion(.failure(failure))
                case .success(.notModified(let responseETag)):
                    completion(.success(.notModified(etag: responseETag)))
                case .success(.modified(let releases, let responseETag)):
                    switch UpdatePolicy.select(current: current, releases: releases) {
                    case .failure(let failure):
                        completion(.failure(failure))
                    case .success(.upToDate(let version)):
                        self.phase = .upToDate(version)
                        completion(.success(.modified(.upToDate(current: version), etag: responseETag)))
                    case .success(.available(let candidate)):
                        self.phase = .available(candidate)
                        completion(.success(.modified(.available(candidate), etag: responseETag)))
                    }
                }
            }
        }
    }

    func restoreCachedCandidateIfNeeded(_ candidate: UpdateCandidate) {
        guard !isBusy else { return }
        switch phase {
        case .idle, .upToDate, .failed:
            phase = .available(candidate)
        case .available(let existing):
            if candidate.version > existing.version {
                phase = .available(candidate)
            }
        case .checking, .downloading, .installing:
            break
        }
    }

    func downloadAndInstall() {
        guard case .available(let candidate) = phase else { return }
        if let failure = UpdateTargetCheck.failure(launched: launchIdentity,
                                                   current: BundleIdentity(app: target)) {
            phase = .failed(failure.description)
            return
        }
        pendingCandidate = candidate
        attempt += 1
        let currentAttempt = attempt
        phase = .downloading(0)
        cancelPreparation = service.prepare(candidate, progress: { [weak self] value in
            Task { @MainActor in
                guard let self, currentAttempt == self.attempt, case .downloading = self.phase else { return }
                self.phase = .downloading(value)
            }
        }, completion: { [weak self] result in
            Task { @MainActor in
                guard let self, currentAttempt == self.attempt else { return }
                self.cancelPreparation = nil
                switch result {
                case .failure(let failure):
                    self.phase = .failed(failure.description)
                case .success(let prepared):
                    self.phase = .installing
                    let service = self.service
                    let target = self.target
                    Task { @MainActor [weak self] in
                        let outcome = await Task.detached {
                            service.install(prepared, target: target)
                        }.value
                        guard let self, currentAttempt == self.attempt else { return }
                        switch outcome {
                        case .failure(let failure):
                            self.phase = .failed(failure.description)
                        case .success:
                            if service.quitsAfterInstall {
                                NSApp.terminate(nil)
                            }
                        }
                    }
                }
            }
        })
    }

    func cancelDownload() {
        guard case .downloading = phase, let candidate = pendingCandidate else { return }
        attempt += 1
        cancelPreparation?()
        cancelPreparation = nil
        pendingCandidate = nil
        phase = .available(candidate)
    }
}
