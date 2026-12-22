import AppKit
import CryptoKit
import Foundation
import os
@testable import TendederoCore

private final class MockDownloadURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> (status: Int, data: Data, error: Error?))?

    static func setHandler(_ block: @escaping (URLRequest) -> (status: Int, data: Data, error: Error?)) {
        lock.lock()
        handler = block
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let block = Self.handler
        Self.lock.unlock()
        guard let block, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let outcome = block(request)
        if let error = outcome.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: outcome.status, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Length": "\(outcome.data.count)"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: outcome.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct CheckFailed: Error {
    let message: String
}

final class MockUpdateService: UpdateServicing, @unchecked Sendable {
    var quitsAfterInstall = false
    var fetchResult: Result<UpdateClient.ReleasesFetchResponse, UpdateFailure> = .failure(.noPublishedRelease)
    var prepareResult: Result<UpdateInstaller.Prepared, UpdateFailure> = .failure(.installFailed("mock"))
    var installResult: Result<Void, UpdateFailure> = .success(())
    var fetchCount = 0
    var prepareCount = 0
    var cancelCount = 0
    var installCount = 0
    var deferPrepare = false
    var pendingPrepareCompletion: ((Result<UpdateInstaller.Prepared, UpdateFailure>) -> Void)?
    var pendingProgress: ((Double) -> Void)?

    func fetchReleases(ifNoneMatch etag: String?,
                       completion: @escaping @Sendable (Result<UpdateClient.ReleasesFetchResponse, UpdateFailure>) -> Void) {
        fetchCount += 1
        completion(fetchResult)
    }

    func prepare(_ candidate: UpdateCandidate,
                 progress: @escaping @Sendable (Double) -> Void,
                 completion: @escaping @Sendable (Result<UpdateInstaller.Prepared, UpdateFailure>) -> Void) -> (@Sendable () -> Void)? {
        prepareCount += 1
        if deferPrepare {
            pendingProgress = progress
            pendingPrepareCompletion = completion
            return { [weak self] in
                self?.cancelCount += 1
            }
        }
        progress(0.5)
        completion(prepareResult)
        return { [weak self] in
            self?.cancelCount += 1
        }
    }

    func install(_ prepared: UpdateInstaller.Prepared, target: URL) -> Result<Void, UpdateFailure> {
        installCount += 1
        return installResult
    }
}

private final class MockDownloadHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelCount = 0
    private let onCancel: (@Sendable () -> Void)?

    init(onCancel: (@Sendable () -> Void)? = nil) {
        self.onCancel = onCancel
    }

    func cancel() {
        lock.lock()
        _cancelCount += 1
        lock.unlock()
        onCancel?()
    }

    var cancelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _cancelCount
    }
}

private final class LockedLifecycleRef: @unchecked Sendable {
    private let lock = NSLock()
    private var value: DownloadHandleLifecycle<MockDownloadHandle>?

    func set(_ newValue: DownloadHandleLifecycle<MockDownloadHandle>?) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> DownloadHandleLifecycle<MockDownloadHandle>? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@MainActor
@main
struct UpdateChecks {
    static var passed = 0

    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    static func pumpMainRunLoop(timeout: TimeInterval = 2.0, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if !condition() {
                usleep(5_000)
            }
        }
    }

    static func release(_ tag: String,
                        draft: Bool = false,
                        prerelease: Bool = false,
                        body: String? = nil,
                        assets: [(String, String?)]? = nil) -> ReleaseInfo {
        let defaultDigest = "sha256:" + String(repeating: "a", count: 64)
        let resolved = assets ?? [("Clipline-\(tag.trimmingCharacters(in: CharacterSet(charactersIn: "v"))).dmg", defaultDigest)]
        return ReleaseInfo(
            tagName: tag,
            name: "Clipline \(tag)",
            body: body ?? "Notes \(tag)",
            draft: draft,
            prerelease: prerelease,
            assets: resolved.map { name, digest in
                ReleaseAssetInfo(name: name, size: 1024, digest: digest,
                                 browserDownloadURL: "https://example.com/\(name)")
            }
        )
    }

    static func makeSignedApp(at appURL: URL, version: String, tamperSignature: Bool = false) throws {
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let info: [String: Any] = [
            "CFBundleExecutable": "Tendedero",
            "CFBundleIdentifier": UpdatePolicy.expectedBundleIdentifier,
            "CFBundleShortVersionString": version,
            "LSMinimumSystemVersion": "14.0"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        try version.write(to: resources.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)

        let executable = macOS.appendingPathComponent("Tendedero")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let sign = UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", appURL.path])
        guard sign.status == 0 else {
            throw CheckFailed(message: "codesign failed: \(sign.output)")
        }
        if tamperSignature {
            // Mutate a signed resource after signing so `codesign --verify --strict` fails.
            try "tampered".write(to: resources.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
        }
    }

    static func makeCompiledSignedApp(at appURL: URL, version: String) throws {
        let fm = FileManager.default
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        let info: [String: Any] = [
            "CFBundleExecutable": "Tendedero",
            "CFBundleIdentifier": UpdatePolicy.expectedBundleIdentifier,
            "CFBundleShortVersionString": version,
            "LSMinimumSystemVersion": "14.0"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        let stubSource = appURL.deletingLastPathComponent().appendingPathComponent("stub-\(UUID().uuidString).c")
        try "int main(void) { return 0; }\n".write(to: stubSource, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: stubSource) }
        let executable = macOS.appendingPathComponent("Tendedero")
        let cc = UpdateInstaller.run("/usr/bin/clang", [stubSource.path, "-o", executable.path])
        guard cc.status == 0 else {
            throw CheckFailed(message: "clang failed: \(cc.output)")
        }
        let sign = UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", appURL.path])
        guard sign.status == 0 else {
            throw CheckFailed(message: "codesign failed: \(sign.output)")
        }
    }

    static func main() throws {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tendedero-update-suite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. UpdatePolicy URLs, SemanticVersion & release filtering
        try require(UpdatePolicy.repositoryURL.absoluteString == "https://github.com/1993yihuan/Clipline",
                    "UpdatePolicy.repositoryURL points to 1993yihuan/Clipline")
        try require(UpdatePolicy.releasesURL.absoluteString == "https://api.github.com/repos/1993yihuan/Clipline/releases?per_page=30",
                    "UpdatePolicy.releasesURL points to 1993yihuan/Clipline releases API")
        try require(UpdatePolicy.expectedBundleIdentifier == "app.tendedero.Tendedero",
                    "UpdatePolicy.expectedBundleIdentifier matches app.tendedero.Tendedero")

        try require(SemanticVersion(string: "0.0.1")?.description == "0.0.1"
                    && SemanticVersion(string: "v0.0.2")?.description == "0.0.2"
                    && SemanticVersion(string: "1.2")?.description == "1.2.0",
                    "SemanticVersion parses 2- and 3-part versions with optional v prefix")
        for invalid in ["", "v", "abc", "0.1.7-beta", "1.2.3.4", "１.２.３", "-1.2.3"] {
            try require(SemanticVersion(string: invalid) == nil, "SemanticVersion rejects '\(invalid)'")
        }
        try require(SemanticVersion(major: 0, minor: 0, patch: 1) < SemanticVersion(major: 0, minor: 0, patch: 2)
                    && SemanticVersion(major: 0, minor: 1, patch: 9) < SemanticVersion(major: 0, minor: 1, patch: 10),
                    "SemanticVersion compares numeric components rather than lexicographically")

        let filteredOutcome = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [
                release("v0.2.0", draft: true),
                release("v0.3.0", prerelease: true),
                release("v0.0.2", body: "Published 0.0.2")
            ],
            architecture: .arm64
        )
        guard case .success(.available(let filteredCandidate)) = filteredOutcome,
              filteredCandidate.version == SemanticVersion(major: 0, minor: 0, patch: 2),
              filteredCandidate.notes == "Published 0.0.2" else {
            throw CheckFailed(message: "Drafts and prereleases must be ignored")
        }
        try require(true, "UpdatePolicy filters drafts and prereleases")

        let highestOutcome = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [release("v0.1.7"), release("v0.1.10"), release("v0.1.9")],
            architecture: .arm64
        )
        guard case .success(.available(let highest)) = highestOutcome,
              highest.version.description == "0.1.10" else {
            throw CheckFailed(message: "0.1.10 must beat 0.1.9")
        }
        try require(true, "UpdatePolicy picks highest published semantic version")

        let upToDateOutcome = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 2),
            releases: [release("v0.0.2"), release("v0.0.1")],
            architecture: .arm64
        )
        guard case .success(.upToDate(let currentVer)) = upToDateOutcome,
              currentVer.description == "0.0.2" else {
            throw CheckFailed(message: "Equal/older releases must return upToDate")
        }
        try require(true, "UpdatePolicy never downgrades")

        let emptyOutcome = UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1), releases: [])
        try require(emptyOutcome == .failure(.noPublishedRelease), "Empty release list returns noPublishedRelease")

        // 2. Universal DMG & architecture selection + digest validation
        let digestA = "sha256:" + String(repeating: "a", count: 64)
        let digestB = "sha256:" + String(repeating: "b", count: 64)
        let digestC = "sha256:" + String(repeating: "c", count: 64)

        let universalBoth = release("v0.0.2", assets: [
            ("Clipline.dmg", digestA),
            ("Tendedero-0.0.2.dmg", digestC),
            ("Clipline-0.0.2.dmg", digestB),
            ("SHA256SUMS.txt", digestC)
        ])
        for arch in [UpdatePolicy.Architecture.arm64, .x86_64] {
            let sel = UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                          releases: [universalBoth],
                                          architecture: arch)
            guard case .success(.available(let cand)) = sel,
                  cand.asset.name == "Clipline-0.0.2.dmg" else {
                throw CheckFailed(message: "Universal release should prefer versioned Clipline-0.0.2.dmg for \(arch)")
            }
        }
        try require(true, "Universal DMG prefers Clipline-<version>.dmg over Tendedero-<version>.dmg and Clipline.dmg for both arm64 and x86_64")

        let legacyVersioned = release("v0.0.2", assets: [
            ("Clipline.dmg", digestA),
            ("Tendedero-0.0.2.dmg", digestB)
        ])
        for arch in [UpdatePolicy.Architecture.arm64, .x86_64] {
            let sel = UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                          releases: [legacyVersioned],
                                          architecture: arch)
            guard case .success(.available(let cand)) = sel,
                  cand.asset.name == "Tendedero-0.0.2.dmg" else {
                throw CheckFailed(message: "Universal release should fall back to legacy Tendedero-0.0.2.dmg for \(arch)")
            }
        }
        try require(true, "Universal DMG falls back to legacy Tendedero-<version>.dmg when Clipline-<version>.dmg is absent")

        let genericBoth = release("v0.0.2", assets: [("Tendedero.dmg", digestB), ("Clipline.dmg", digestA)])
        guard case .success(.available(let genericCliplineCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [genericBoth],
            architecture: .x86_64
        ), genericCliplineCand.asset.name == "Clipline.dmg" else {
            throw CheckFailed(message: "Generic Clipline.dmg priority over Tendedero.dmg failed")
        }
        try require(true, "Universal DMG prefers generic Clipline.dmg over Tendedero.dmg")

        let genericLegacyOnly = release("v0.0.2", assets: [("Tendedero.dmg", digestA)])
        guard case .success(.available(let genericCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [genericLegacyOnly],
            architecture: .x86_64
        ), genericCand.asset.name == "Tendedero.dmg" else {
            throw CheckFailed(message: "Generic legacy Tendedero.dmg fallback failed")
        }
        try require(true, "Universal DMG falls back to legacy Tendedero.dmg")

        let archSpecific = release("v0.0.2", assets: [
            ("Clipline-0.0.2.dmg", digestA),
            ("Clipline-0.0.2-apple-silicon.dmg", digestB),
            ("Clipline-0.0.2-intel.dmg", digestC)
        ])
        guard case .success(.available(let armCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1), releases: [archSpecific], architecture: .arm64
        ), armCand.asset.name == "Clipline-0.0.2-apple-silicon.dmg",
              case .success(.available(let intelCand)) = UpdatePolicy.select(
                  current: SemanticVersion(major: 0, minor: 0, patch: 1), releases: [archSpecific], architecture: .x86_64
              ), intelCand.asset.name == "Clipline-0.0.2-intel.dmg" else {
            throw CheckFailed(message: "Architecture-specific DMG must take precedence over generic DMG")
        }
        try require(true, "Architecture-specific DMG wins when present")

        let wrongArchOnly = release("v0.0.2", assets: [("Clipline-0.0.2-intel.dmg", digestA)])
        try require(
            UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                releases: [wrongArchOnly],
                                architecture: .arm64) == .failure(.noAssetForArchitecture("v0.0.2")),
            "Opposite-architecture-only asset is rejected"
        )

        let missingDigest = release("v0.0.2", assets: [("Clipline-0.0.2.dmg", nil)])
        try require(
            UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                releases: [missingDigest],
                                architecture: .arm64) == .failure(.missingDigest("v0.0.2")),
            "Asset missing digest is refused"
        )
        try require(UpdatePolicy.normalizedDigest("SHA256:" + String(repeating: "AB", count: 32)) == "sha256:" + String(repeating: "ab", count: 32)
                    && UpdatePolicy.normalizedDigest("md5:1234") == nil,
                    "Digest normalizer accepts only 64-hex SHA-256")

        // 3. PackageValidation (no LICENSE required)
        let goodFacts = PackageFacts(
            bundleIdentifier: UpdatePolicy.expectedBundleIdentifier,
            shortVersion: "0.0.2",
            minimumSystemVersion: "14.0",
            architectures: ["arm64", "x86_64"],
            hasMainExecutable: true,
            signatureValid: true
        )
        let expected002 = SemanticVersion(major: 0, minor: 0, patch: 2)
        try require(PackageValidation.problems(in: goodFacts, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty,
                    "Valid universal PackageFacts passes without requiring LICENSE")

        var badID = goodFacts; badID.bundleIdentifier = "com.example.other"
        var badVer = goodFacts; badVer.shortVersion = "0.0.1"
        var badArch = goodFacts; badArch.architectures = ["x86_64"]
        var noExec = goodFacts; noExec.hasMainExecutable = false
        var badSig = goodFacts; badSig.signatureValid = false
        var highOS = goodFacts; highOS.minimumSystemVersion = "99.0"
        try require(!PackageValidation.problems(in: badID, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty
                    && !PackageValidation.problems(in: badVer, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty
                    && !PackageValidation.problems(in: badArch, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty
                    && !PackageValidation.problems(in: noExec, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty
                    && !PackageValidation.problems(in: badSig, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty
                    && !PackageValidation.problems(in: highOS, expectedVersion: expected002, architecture: .arm64, macOS: (14, 0)).isEmpty,
                    "PackageValidation flags bundle ID, version, arch, executable, signature, and OS violations")

        // 4. UpdateReminderPolicy & UpdateReminderStore
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        try require(UpdateReminderPolicy.shouldRunBackgroundCheck(now: t0, state: .empty),
                    "Fresh state runs background check immediately")
        var disabled = UpdateReminderState.empty
        disabled.settings.autoCheckEnabled = false
        try require(!UpdateReminderPolicy.shouldRunBackgroundCheck(now: t0, state: disabled),
                    "Auto-check disabled suppresses background checks")

        let checkedState = UpdateReminderPolicy.recordingBackgroundSuccess(
            state: .empty,
            outcome: .upToDate(current: SemanticVersion(major: 0, minor: 0, patch: 1)),
            etag: "\"etag-1\"",
            currentVersion: SemanticVersion(major: 0, minor: 0, patch: 1),
            now: t0
        )
        try require(!UpdateReminderPolicy.shouldRunBackgroundCheck(now: t0.addingTimeInterval(23 * 3600), state: checkedState)
                    && UpdateReminderPolicy.shouldRunBackgroundCheck(now: t0.addingTimeInterval(24 * 3600), state: checkedState),
                    "Background check honors 24h interval")

        let failedAt = t0.addingTimeInterval(24 * 3600)
        let failedState = UpdateReminderPolicy.recordingBackgroundFailure(state: checkedState, now: failedAt)
        try require(!UpdateReminderPolicy.shouldRunBackgroundCheck(now: failedAt.addingTimeInterval(3599), state: failedState)
                    && UpdateReminderPolicy.shouldRunBackgroundCheck(now: failedAt.addingTimeInterval(3600), state: failedState),
                    "Background check honors 1h failure backoff")

        let cand002 = UpdateCandidate(
            version: SemanticVersion(major: 0, minor: 0, patch: 2),
            notes: "## 新增与改进\n\n- 支持应用内更新。\n\n## What's New & Improved\n\n- Added in-app updates.",
            asset: ReleaseAssetInfo(name: "Clipline-0.0.2.dmg", size: 1024, digest: digestA, browserDownloadURL: "https://example.com/Clipline-0.0.2.dmg"),
            digest: digestA
        )
        let cand003 = UpdateCandidate(
            version: SemanticVersion(major: 0, minor: 0, patch: 3),
            notes: "Bug fixes",
            asset: ReleaseAssetInfo(name: "Clipline-0.0.3.dmg", size: 1024, digest: digestB, browserDownloadURL: "https://example.com/Clipline-0.0.3.dmg"),
            digest: digestB
        )
        let current001 = SemanticVersion(major: 0, minor: 0, patch: 1)
        let firstPres = UpdateReminderPolicy.presentation(for: cand002, currentVersion: current001, now: t0, state: .empty)
        try require(firstPres.showStatusBadge && firstPres.showAboutBadge && firstPres.shouldShowPromptWindow,
                    "First discovery activates status badge, sidebar badge, and prompt window")

        let remindedState = UpdateReminderPolicy.recordingRemindLater(state: .empty, version: cand002.version, now: t0)
        let cooldownPres = UpdateReminderPolicy.presentation(for: cand002, currentVersion: current001, now: t0.addingTimeInterval(23 * 3600), state: remindedState)
        let afterCooldownPres = UpdateReminderPolicy.presentation(for: cand002, currentVersion: current001, now: t0.addingTimeInterval(24 * 3600), state: remindedState)
        try require(cooldownPres.showStatusBadge && !cooldownPres.shouldShowPromptWindow && afterCooldownPres.shouldShowPromptWindow,
                    "Remind later keeps badges while suppressing prompt window for 24h")

        let skippedState = UpdateReminderPolicy.recordingSkipVersion(state: remindedState, version: cand002.version)
        let skippedPres = UpdateReminderPolicy.presentation(for: cand002, currentVersion: current001, now: t0.addingTimeInterval(25 * 3600), state: skippedState)
        let higherPres = UpdateReminderPolicy.presentation(for: cand003, currentVersion: current001, now: t0.addingTimeInterval(25 * 3600), state: skippedState)
        try require(!skippedPres.showStatusBadge && !skippedPres.showAboutBadge && !skippedPres.shouldShowPromptWindow
                    && skippedPres.skippedVersion == cand002.version && higherPres.shouldShowPromptWindow,
                    "Skip suppresses same version until cleared or superseded by newer release")

        let restoredPres = UpdateReminderPolicy.presentation(
            for: cand002,
            currentVersion: current001,
            now: t0,
            state: UpdateReminderPolicy.clearingSkippedVersion(state: skippedState)
        )
        try require(restoredPres.showStatusBadge && restoredPres.skippedVersion == nil,
                    "Clearing skipped version restores badges immediately")

        let upgraded = UpdateReminderPolicy.reconciledState(
            forCurrentVersion: cand002.version,
            state: UpdateReminderPolicy.recordingBackgroundSuccess(
                state: skippedState, outcome: .available(cand002), etag: "\"v2\"", currentVersion: current001, now: t0
            )
        )
        try require(upgraded.cachedCandidate == nil && upgraded.skippedVersion == nil && upgraded.etag == nil,
                    "Reconciliation clears stale cache, skip, and ETag after upgrade")

        let storeDir = root.appendingPathComponent("reminder-store", isDirectory: true)
        let store = UpdateReminderStore(directory: storeDir)
        try require(try store.load() == .empty, "Missing reminder store file returns empty state")
        let savedState = UpdateReminderState(
            settings: UpdateReminderSettings(autoCheckEnabled: false, checkIntervalSeconds: 43200, failureBackoffSeconds: 1800, remindLaterCooldownSeconds: 86400),
            lastCheckedAt: t0,
            etag: "\"abc\"",
            cachedCandidate: cand002,
            skippedVersion: cand002.version,
            lastRemindedVersion: cand003.version,
            lastRemindedAt: t0.addingTimeInterval(600)
        )
        try store.save(savedState)
        try require(try store.load() == savedState, "UpdateReminderStore round-trips state losslessly")
        try "{ bad json".data(using: .utf8)!.write(to: store.fileURL, options: .atomic)
        do {
            _ = try store.load()
            throw CheckFailed(message: "Corrupt reminder JSON should throw")
        } catch UpdateReminderStoreError.decoding {
            try require(true, "Corrupt reminder JSON throws explicit decoding error")
        }

        try require(
            UpdateReminderPolicy.extractReleaseSummary(from: cand002.notes, isChineseLanguage: true) == "- 支持应用内更新。"
                && UpdateReminderPolicy.extractReleaseSummary(from: cand002.notes, isChineseLanguage: false) == "- Added in-app updates.",
            "extractReleaseSummary extracts localized zh-Hans and English sections"
        )
        try require(
            UpdateReminderPolicy.shouldRecordRemindLaterOnWindowClose(isProgrammaticClose: false, isActivelyUpdating: false)
                && !UpdateReminderPolicy.shouldRecordRemindLaterOnWindowClose(isProgrammaticClose: false, isActivelyUpdating: true)
                && !UpdateReminderPolicy.shouldRecordRemindLaterOnWindowClose(isProgrammaticClose: true, isActivelyUpdating: false),
            "Window close remind-later policy ignores programmatic close and active updates"
        )

        // 5. SingleShotCompletionGate & DownloadHandleLifecycle
        let gate = SingleShotCompletionGate()
        try require(!gate.hasCompleted && gate.claim() && gate.hasCompleted && !gate.claim(),
                    "SingleShotCompletionGate claims once")

        let handle1 = MockDownloadHandle()
        let lc1 = DownloadHandleLifecycle<MockDownloadHandle> { $0.cancel() }
        try require(lc1.attach(handle1) && lc1.hasActiveHandle, "DownloadHandleLifecycle attaches handle")
        lc1.finish()
        lc1.cancel()
        try require(!lc1.hasActiveHandle && handle1.cancelCount == 0,
                    "DownloadHandleLifecycle releases handle on finish without cancelling")

        let lcRef = LockedLifecycleRef()
        let handle2 = MockDownloadHandle {
            if lcRef.get()?.hasActiveHandle == true {
                fatalError("Lock still held during cancel")
            }
        }
        let lc2 = DownloadHandleLifecycle<MockDownloadHandle> { $0.cancel() }
        lcRef.set(lc2)
        lc2.cancel()
        try require(!lc2.attach(handle2) && handle2.cancelCount == 1,
                    "DownloadHandleLifecycle cancels outside lock when cancel precedes attach")

        for _ in 0..<40 {
            let raceHandle = MockDownloadHandle()
            let raceLC = DownloadHandleLifecycle<MockDownloadHandle> { $0.cancel() }
            let group = DispatchGroup()
            group.enter(); DispatchQueue.global().async { raceLC.attach(raceHandle); group.leave() }
            group.enter(); DispatchQueue.global().async { raceLC.finish(); group.leave() }
            group.enter(); DispatchQueue.global().async { raceLC.cancel(); group.leave() }
            try require(group.wait(timeout: .now() + 5) == .success
                        && !raceLC.hasActiveHandle
                        && raceHandle.cancelCount <= 1,
                        "Concurrent attach/finish/cancel race never cancels more than once")
        }

        // 6. BundleOnDisk, BundleIdentity, UpdateTargetCheck
        let diskApp = root.appendingPathComponent("DiskCheck.app", isDirectory: true)
        try makeSignedApp(at: diskApp, version: "0.0.1")
        let initialIdentity = BundleIdentity(app: diskApp)
        let baseline1 = BundleOnDisk.helperBaseline(of: diskApp)
        try require(initialIdentity != nil && baseline1 != nil, "BundleIdentity and helperBaseline read disk bundle")
        try require(UpdateTargetCheck.verdict(launched: initialIdentity, current: BundleIdentity(app: diskApp)) == .sameBundle
                    && UpdateTargetCheck.failure(launched: initialIdentity, current: BundleIdentity(app: diskApp)) == nil,
                    "Untouched bundle passes UpdateTargetCheck")

        // Rewrite Info.plist only and verify BundleOnDisk bypasses Bundle(path:) cache
        _ = Bundle(path: diskApp.path)?.infoDictionary
        let mutatedInfo: [String: Any] = [
            "CFBundleExecutable": "Tendedero",
            "CFBundleIdentifier": UpdatePolicy.expectedBundleIdentifier,
            "CFBundleShortVersionString": "0.0.9"
        ]
        let mutatedData = try PropertyListSerialization.data(fromPropertyList: mutatedInfo, format: .xml, options: 0)
        try mutatedData.write(to: diskApp.appendingPathComponent("Contents/Info.plist"))
        try require(BundleOnDisk.string("CFBundleShortVersionString", of: diskApp) == "0.0.9"
                    && BundleOnDisk.helperBaseline(of: diskApp) != baseline1
                    && UpdateTargetCheck.verdict(launched: initialIdentity, current: BundleIdentity(app: diskApp)) == .replacedSinceLaunch,
                    "BundleOnDisk and UpdateTargetCheck detect on-disk Info.plist mutation")
        try require(UpdateTargetCheck.verdict(launched: initialIdentity, current: nil) == .unreadable
                    && UpdateTargetCheck.failure(launched: initialIdentity, current: nil) != nil,
                    "Unreadable target is refused")

        // 7. UpdateModel state machine
        let modelTarget = root.appendingPathComponent("ModelTarget.app", isDirectory: true)
        try makeSignedApp(at: modelTarget, version: "0.0.1")
        let modelBundle = Bundle(url: modelTarget)!
        let modelLaunchIdentity = BundleIdentity(app: modelTarget)
        let mockService = MockUpdateService()
        mockService.fetchResult = .success(.modified(releases: [release("v0.0.2", assets: [("Clipline-0.0.2.dmg", digestA)])], etag: "\"e2\""))
        let model = UpdateModel(bundle: modelBundle, service: mockService, target: modelTarget, launchIdentity: modelLaunchIdentity)
        model.check()
        pumpMainRunLoop {
            if case .available = model.phase { return true }
            return false
        }
        guard case .available(let modelCand) = model.phase else {
            throw CheckFailed(message: "UpdateModel.check should reach .available")
        }
        try require(modelCand.version == expected002, "UpdateModel.check moves to .available")

        // Deferred download + cancelDownload restores .available
        mockService.deferPrepare = true
        model.downloadAndInstall()
        guard case .downloading = model.phase else {
            throw CheckFailed(message: "UpdateModel.downloadAndInstall should enter .downloading")
        }
        model.cancelDownload()
        // Late completion from cancelled attempt must be ignored.
        mockService.pendingPrepareCompletion?(.failure(.downloadFailed("late")))
        pumpMainRunLoop(timeout: 0.1) { false }
        guard case .available = model.phase, mockService.cancelCount == 1 else {
            throw CheckFailed(message: "cancelDownload must restore .available and ignore stale callbacks")
        }
        try require(true, "UpdateModel.cancelDownload restores .available and suppresses stale callbacks")

        // Successful download -> installing
        mockService.deferPrepare = false
        let stagedPrepared = UpdateInstaller.Prepared(app: modelTarget, facts: goodFacts, staging: root)
        mockService.prepareResult = .success(stagedPrepared)
        model.downloadAndInstall()
        pumpMainRunLoop { model.phase == .installing && mockService.installCount == 1 }
        try require(model.phase == .installing && mockService.installCount == 1,
                    "UpdateModel reaches .installing and invokes service.install")

        // Tampered target before downloadAndInstall fails immediately without starting prepare
        let beforeTamperPrepare = mockService.prepareCount
        let model2 = UpdateModel(bundle: modelBundle, service: mockService, target: modelTarget, launchIdentity: modelLaunchIdentity)
        model2.restoreCachedCandidateIfNeeded(modelCand)
        try Data("changed".utf8).write(to: BundleOnDisk.executable(of: modelTarget))
        model2.downloadAndInstall()
        guard case .failed = model2.phase, mockService.prepareCount == beforeTamperPrepare else {
            throw CheckFailed(message: "Target mismatch must fail before starting download")
        }
        try require(true, "UpdateModel refuses download when target bundle changed since launch")

        // 8. Real UpdateHelperScript execution (/bin/sh)
        let helperScratch = root.appendingPathComponent("helper-tests", isDirectory: true)
        try FileManager.default.createDirectory(at: helperScratch, withIntermediateDirectories: true)
        let pidLog = helperScratch.appendingPathComponent("spawned.pids")
        defer {
            if let text = try? String(contentsOf: pidLog, encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    if let p = Int32(line.trimmingCharacters(in: .whitespaces)), p > 1 {
                        kill(p, SIGKILL)
                    }
                }
            }
        }

        func deadPID() throws -> pid_t {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            try p.run()
            p.waitUntilExit()
            return p.processIdentifier
        }

        func makeLaunchScript(name: String, mode: String) throws -> URL {
            let url = helperScratch.appendingPathComponent(name)
            let scriptBody: String
            switch mode {
            case "keepAlive":
                scriptBody = """
                #!/bin/sh
                app="$1"
                execPath="$(CDPATH="" cd -- "$app" && /bin/pwd -P)/Contents/MacOS/Tendedero"
                "$execPath" 30 >/dev/null 2>&1 </dev/null &
                echo $! >> "\(pidLog.path)"
                exit 0
                """
            case "fakeNewKeepOld":
                scriptBody = """
                #!/bin/sh
                app="$1"
                ver="$(cat "$app/Contents/Resources/version.txt" 2>/dev/null)"
                if [ "$ver" = "0.0.2" ]; then
                  exit 0
                fi
                "$app/Contents/MacOS/Tendedero" 30 >/dev/null 2>&1 </dev/null &
                echo $! >> "\(pidLog.path)"
                exit 0
                """
            case "crashNewKeepOld":
                scriptBody = """
                #!/bin/sh
                app="$1"
                ver="$(cat "$app/Contents/Resources/version.txt" 2>/dev/null)"
                if [ "$ver" = "0.0.2" ]; then
                  "$app/Contents/MacOS/Tendedero" 0.45 >/dev/null 2>&1 </dev/null &
                  echo $! >> "\(pidLog.path)"
                  exit 0
                fi
                "$app/Contents/MacOS/Tendedero" 30 >/dev/null 2>&1 </dev/null &
                echo $! >> "\(pidLog.path)"
                exit 0
                """
            default:
                fatalError("Unknown mode")
            }
            try scriptBody.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }

        func runHelper(target: URL, staged: URL, backup: URL, stageDir: URL, launch: URL, resultFile: URL, pid: pid_t, confirmTicks: Int = 6, waitTicks: Int = 4, mutateTargetBeforeRun: Bool = false, mutateStagedBeforeRun: Bool = false) throws -> (status: Int32, output: String) {
            let scriptFile = stageDir.appendingPathComponent("install.sh")
            try UpdateHelperScript.script().write(to: scriptFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
            let targetBaseline = BundleOnDisk.helperBaseline(of: target)!
            let stagedBaseline = BundleOnDisk.helperBaseline(of: staged)!
            if mutateTargetBeforeRun {
                try Data("tampered".utf8).write(to: BundleOnDisk.executable(of: target))
            }
            if mutateStagedBeforeRun {
                try Data("tampered".utf8).write(to: BundleOnDisk.executable(of: staged))
            }
            return UpdateInstaller.run("/bin/sh", [
                scriptFile.path, target.path, staged.path, backup.path,
                String(pid), launch.path, String(waitTicks), String(confirmTicks), stageDir.path,
                resultFile.path, "",
                BundleOnDisk.executable(of: target).path, targetBaseline,
                BundleOnDisk.executable(of: staged).path, stagedBaseline
            ])
        }

        // 8a. Successful replacement (with spaces & symlink parent)
        let realDir = helperScratch.appendingPathComponent("real dir", isDirectory: true)
        let linkDir = helperScratch.appendingPathComponent("link dir", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        let okTarget = linkDir.appendingPathComponent("Clipline Test+1[v2].app", isDirectory: true)
        let okStage = linkDir.appendingPathComponent(".tendedero-update-ok", isDirectory: true)
        let okStaged = okStage.appendingPathComponent("Clipline.app", isDirectory: true)
        let okBackup = linkDir.appendingPathComponent("Clipline Test+1[v2].app.pre-0.0.1", isDirectory: true)
        let okResult = helperScratch.appendingPathComponent("ok-result.txt")
        try makeSignedApp(at: okTarget, version: "0.0.1")
        try makeSignedApp(at: okStaged, version: "0.0.2")
        let keepAliveLaunch = try makeLaunchScript(name: "launch-ok.sh", mode: "keepAlive")
        let okRun = try runHelper(target: okTarget, staged: okStaged, backup: okBackup, stageDir: okStage, launch: keepAliveLaunch, resultFile: okResult, pid: try deadPID())
        try require(okRun.status == 0
                    && BundleOnDisk.string("CFBundleShortVersionString", of: okTarget) == "0.0.2"
                    && !FileManager.default.fileExists(atPath: okStage.path),
                    "Helper script succeeds on valid signed bundle (including spaces + symlink parent)")

        // 8b. Signature failure triggers rollback (exit 3)
        let sigCase = helperScratch.appendingPathComponent("sig-fail", isDirectory: true)
        let sigTarget = sigCase.appendingPathComponent("Clipline.app", isDirectory: true)
        let sigStage = sigCase.appendingPathComponent(".tendedero-update-sig", isDirectory: true)
        let sigStaged = sigStage.appendingPathComponent("Clipline.app", isDirectory: true)
        let sigBackup = sigCase.appendingPathComponent("Clipline.app.pre-0.0.1", isDirectory: true)
        let sigResult = sigCase.appendingPathComponent("result.txt")
        try makeSignedApp(at: sigTarget, version: "0.0.1")
        try makeSignedApp(at: sigStaged, version: "0.0.2", tamperSignature: true)
        let sigRun = try runHelper(target: sigTarget, staged: sigStaged, backup: sigBackup, stageDir: sigStage, launch: keepAliveLaunch, resultFile: sigResult, pid: try deadPID())
        try require(sigRun.status == 3
                    && BundleOnDisk.string("CFBundleShortVersionString", of: sigTarget) == "0.0.1"
                    && !FileManager.default.fileExists(atPath: sigBackup.path),
                    "Helper script rolls back automatically when codesign fails (exit 3)")

        // 8c. Target tampered -> exit 7
        let t7Case = helperScratch.appendingPathComponent("target-tamper", isDirectory: true)
        let t7Target = t7Case.appendingPathComponent("Clipline.app", isDirectory: true)
        let t7Stage = t7Case.appendingPathComponent(".tendedero-update-t7", isDirectory: true)
        let t7Staged = t7Stage.appendingPathComponent("Clipline.app", isDirectory: true)
        let t7Backup = t7Case.appendingPathComponent("Clipline.app.pre-0.0.1", isDirectory: true)
        let t7Result = t7Case.appendingPathComponent("result.txt")
        try makeSignedApp(at: t7Target, version: "0.0.1")
        try makeSignedApp(at: t7Staged, version: "0.0.2")
        let t7Run = try runHelper(target: t7Target, staged: t7Staged, backup: t7Backup, stageDir: t7Stage, launch: keepAliveLaunch, resultFile: t7Result, pid: try deadPID(), mutateTargetBeforeRun: true)
        let t7Text = (try? String(contentsOf: t7Result, encoding: .utf8)) ?? ""
        try require(t7Run.status == 7 && t7Text.hasPrefix("target-changed\n"),
                    "Helper script aborts with exit 7 when target bundle is modified on disk")

        // 8d. Staged tampered -> exit 8
        let t8Case = helperScratch.appendingPathComponent("staged-tamper", isDirectory: true)
        let t8Target = t8Case.appendingPathComponent("Clipline.app", isDirectory: true)
        let t8Stage = t8Case.appendingPathComponent(".tendedero-update-t8", isDirectory: true)
        let t8Staged = t8Stage.appendingPathComponent("Clipline.app", isDirectory: true)
        let t8Backup = t8Case.appendingPathComponent("Clipline.app.pre-0.0.1", isDirectory: true)
        let t8Result = t8Case.appendingPathComponent("result.txt")
        try makeSignedApp(at: t8Target, version: "0.0.1")
        try makeSignedApp(at: t8Staged, version: "0.0.2")
        let t8Run = try runHelper(target: t8Target, staged: t8Staged, backup: t8Backup, stageDir: t8Stage, launch: keepAliveLaunch, resultFile: t8Result, pid: try deadPID(), mutateStagedBeforeRun: true)
        try require(t8Run.status == 8 && BundleOnDisk.string("CFBundleShortVersionString", of: t8Target) == "0.0.1",
                    "Helper script aborts with exit 8 when staged bundle is modified")

        // 8e. Live PID never exits -> exit 4
        let liveSleeper = Process()
        liveSleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        liveSleeper.arguments = ["20"]
        try liveSleeper.run()
        defer { if liveSleeper.isRunning { liveSleeper.terminate() } }
        let t4Case = helperScratch.appendingPathComponent("pid-alive", isDirectory: true)
        let t4Target = t4Case.appendingPathComponent("Clipline.app", isDirectory: true)
        let t4Stage = t4Case.appendingPathComponent(".tendedero-update-t4", isDirectory: true)
        let t4Staged = t4Stage.appendingPathComponent("Clipline.app", isDirectory: true)
        let t4Backup = t4Case.appendingPathComponent("Clipline.app.pre-0.0.1", isDirectory: true)
        let t4Result = t4Case.appendingPathComponent("result.txt")
        try makeSignedApp(at: t4Target, version: "0.0.1")
        try makeSignedApp(at: t4Staged, version: "0.0.2")
        let t4Run = try runHelper(target: t4Target, staged: t4Staged, backup: t4Backup, stageDir: t4Stage, launch: keepAliveLaunch, resultFile: t4Result, pid: liveSleeper.processIdentifier, waitTicks: 1)
        let t4Text = (try? String(contentsOf: t4Result, encoding: .utf8)) ?? ""
        try require(t4Run.status == 4 && t4Text.hasPrefix("not-replaced\n") && BundleOnDisk.string("CFBundleShortVersionString", of: t4Target) == "0.0.1",
                    "Helper script aborts with exit 4 if target process stays running")
        liveSleeper.terminate()

        // 8f. Fake launch / crash within observation window rolls back (exit 6)
        let t6Case = helperScratch.appendingPathComponent("crash-rollback", isDirectory: true)
        let t6Target = t6Case.appendingPathComponent("Clipline.app", isDirectory: true)
        let t6Stage = t6Case.appendingPathComponent(".tendedero-update-t6", isDirectory: true)
        let t6Staged = t6Stage.appendingPathComponent("Clipline.app", isDirectory: true)
        let t6Backup = t6Case.appendingPathComponent("Clipline.app.pre-0.0.1", isDirectory: true)
        let t6Result = t6Case.appendingPathComponent("result.txt")
        try makeSignedApp(at: t6Target, version: "0.0.1")
        try makeSignedApp(at: t6Staged, version: "0.0.2")
        let crashLaunch = try makeLaunchScript(name: "launch-crash.sh", mode: "crashNewKeepOld")
        let t6Run = try runHelper(target: t6Target, staged: t6Staged, backup: t6Backup, stageDir: t6Stage, launch: crashLaunch, resultFile: t6Result, pid: try deadPID())
        let t6Text = (try? String(contentsOf: t6Result, encoding: .utf8)) ?? ""
        try require(t6Run.status == 6 && t6Text.hasPrefix("crashed\n") && BundleOnDisk.string("CFBundleShortVersionString", of: t6Target) == "0.0.1",
                    "Helper script rolls back when new app crashes inside observation window (exit 6)")

        // 9. Real hdiutil DMG extraction tests
        let dmgScratch = root.appendingPathComponent("dmg-tests", isDirectory: true)
        let dmgStage = dmgScratch.appendingPathComponent("stage", isDirectory: true)
        let dmgApp = dmgStage.appendingPathComponent("Clipline.app", isDirectory: true)
        try makeCompiledSignedApp(at: dmgApp, version: "0.0.2")
        try FileManager.default.createSymbolicLink(atPath: dmgStage.appendingPathComponent("Applications").path, withDestinationPath: "/Applications")
        let bgDir = dmgStage.appendingPathComponent(".background", isDirectory: true)
        try FileManager.default.createDirectory(at: bgDir, withIntermediateDirectories: true)
        try Data([0x4D, 0x4D, 0x00, 0x2A]).write(to: bgDir.appendingPathComponent("background.tiff"))

        let goodDMG = dmgScratch.appendingPathComponent("Clipline-0.0.2.dmg")
        let createGood = UpdateInstaller.run("/usr/bin/hdiutil", [
            "create", "-volname", "Clipline", "-srcfolder", dmgStage.path, "-ov", "-format", "UDZO", goodDMG.path
        ])
        guard createGood.status == 0 else {
            throw CheckFailed(message: "hdiutil create failed: \(createGood.output)")
        }
        let extractStaging = dmgScratch.appendingPathComponent("extract-good", isDirectory: true)
        try FileManager.default.createDirectory(at: extractStaging, withIntermediateDirectories: true)
        let extractedGood = UpdateInstaller.extract(dmg: goodDMG, into: extractStaging)
        guard case .success(let preparedDMG) = extractedGood else {
            throw CheckFailed(message: "UpdateInstaller.extract failed: \(extractedGood)")
        }
        let dmgProblems = PackageValidation.problems(
            in: preparedDMG.facts,
            expectedVersion: expected002,
            architecture: UpdatePolicy.Architecture.current,
            macOS: (14, 0)
        )
        try require(preparedDMG.app.lastPathComponent == "Clipline.app"
                    && preparedDMG.facts.bundleIdentifier == UpdatePolicy.expectedBundleIdentifier
                    && preparedDMG.facts.hasMainExecutable
                    && preparedDMG.facts.signatureValid
                    && dmgProblems.isEmpty
                    && !FileManager.default.fileExists(atPath: extractStaging.appendingPathComponent("Applications").path),
                    "hdiutil DMG extraction succeeds for valid drag-and-drop DMG and passes PackageValidation")

        // Symlink .app inside DMG must be rejected
        let symStage = dmgScratch.appendingPathComponent("sym-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: symStage, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: symStage.appendingPathComponent("Clipline.app").path, withDestinationPath: "/Applications/Safari.app")
        let symDMG = dmgScratch.appendingPathComponent("Clipline-symlink.dmg")
        let createSym = UpdateInstaller.run("/usr/bin/hdiutil", [
            "create", "-volname", "Clipline", "-srcfolder", symStage.path, "-ov", "-format", "UDZO", symDMG.path
        ])
        guard createSym.status == 0 else {
            throw CheckFailed(message: "hdiutil create symlink dmg failed: \(createSym.output)")
        }
        let symStaging = dmgScratch.appendingPathComponent("extract-sym", isDirectory: true)
        try FileManager.default.createDirectory(at: symStaging, withIntermediateDirectories: true)
        guard case .failure(.invalidPackage) = UpdateInstaller.extract(dmg: symDMG, into: symStaging) else {
            throw CheckFailed(message: "Symlink .app in DMG must be rejected")
        }
        try require(true, "hdiutil DMG extraction rejects symlinked .app bundles")

        // 10. StatusItemBadgeRenderer pixel verification
        let unbadgedImg = StatusItemBadgeRenderer.makeImage(
            symbolName: "tshirt",
            accessibilityDescription: "Clipline",
            hasBadge: false
        )
        try require(unbadgedImg?.isTemplate == true, "Unbadged status item icon stays template image")

        guard let badgedImg = StatusItemBadgeRenderer.makeImage(
            symbolName: "tshirt.fill",
            accessibilityDescription: "Clipline",
            hasBadge: true
        ), !badgedImg.isTemplate else {
            throw CheckFailed(message: "Badged status item icon must be non-template")
        }
        var proposed = NSRect(origin: .zero, size: badgedImg.size)
        guard let cg = badgedImg.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw CheckFailed(message: "Missing CGImage on badged status icon")
        }
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var redPixels = 0
        for y in 0..<h {
            for x in (w / 2)..<w {
                let i = (y * w + x) * 4
                if pixels[i + 3] > 180 && pixels[i] > 180 && pixels[i + 1] < 100 && pixels[i + 2] < 100 {
                    redPixels += 1
                }
            }
        }
        try require(redPixels > 5, "Badged status item icon draws vivid red dot in top-right quadrant")

        // 11. UpdateClient HTTP status validation, URLSession/delegate release, and UpdateInstaller pipe order
        let clientDir = root.appendingPathComponent("client-checks", isDirectory: true)
        try FileManager.default.createDirectory(at: clientDir, withIntermediateDirectories: true)
        let protoConfig = URLSessionConfiguration.ephemeral
        protoConfig.protocolClasses = [MockDownloadURLProtocol.self]
        let payload = Data("valid-update-dmg-bytes".utf8)
        let payloadDigest = "sha256:" + SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let client = UpdateClient()

        try require(UpdateClient.sanitizedFileName("") == "Clipline-update.dmg"
                    && UpdateClient.sanitizedFileName(".") == "Clipline-update.dmg"
                    && UpdateClient.sanitizedFileName("../Clipline-0.0.2.dmg") == "Clipline-0.0.2.dmg",
                    "UpdateClient.sanitizedFileName defaults to Clipline-update.dmg")

        func runDownloadCheck(status: Int, data: Data, error: Error?, digest: String) throws -> (Result<URL, UpdateFailure>, Bool) {
            MockDownloadURLProtocol.setHandler { _ in (status, data, error) }
            let candidate = UpdateCandidate(
                version: SemanticVersion(string: "9.9.9")!,
                notes: "",
                asset: ReleaseAssetInfo(
                    name: "Clipline-9.9.9.dmg",
                    size: data.count,
                    digest: digest,
                    browserDownloadURL: "https://example.invalid/Clipline-9.9.9.dmg"
                ),
                digest: digest
            )
            let sem = DispatchSemaphore(value: 0)
            let resultLock = OSAllocatedUnfairLock<Result<URL, UpdateFailure>?>(initialState: nil)
            weak var weakSession: URLSession?
            weak var weakDelegate: AnyObject?
            autoreleasepool {
                let handle = client.download(candidate, into: clientDir, configuration: protoConfig, progress: { _ in }) { result in
                    resultLock.withLock { $0 = result }
                    sem.signal()
                }
                weakSession = handle?.sessionForTesting
                weakDelegate = handle?.sessionForTesting.delegate
                guard sem.wait(timeout: .now() + 5) == .success else {
                    fatalError("UpdateClient.download timed out")
                }
                _ = handle
            }
            // Wait briefly for URLSession finishTasksAndInvalidate() to release delegate and session.
            let releaseDeadline = Date().addingTimeInterval(2.0)
            while (weakSession != nil || weakDelegate != nil) && Date() < releaseDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if weakSession != nil || weakDelegate != nil {
                throw CheckFailed(message: "Release check failed: weakSessionNil=\(weakSession == nil) weakDelegateNil=\(weakDelegate == nil)")
            }
            let finalResult = resultLock.withLock { $0! }
            return (finalResult, true)
        }

        let (notFoundResult, notFoundReleased) = try runDownloadCheck(
            status: 404,
            data: Data("Not Found".utf8),
            error: nil,
            digest: payloadDigest
        )
        guard case .failure(.downloadFailed(let msg404)) = notFoundResult, msg404.contains("404") else {
            throw CheckFailed(message: "HTTP 404 must return .downloadFailed instead of .digestMismatch (got \(notFoundResult))")
        }
        try require(notFoundReleased, "URLSession and DownloadDelegate release after HTTP error")

        let (badGatewayResult, badGatewayReleased) = try runDownloadCheck(
            status: 502,
            data: Data("Bad Gateway".utf8),
            error: nil,
            digest: payloadDigest
        )
        guard case .failure(.downloadFailed(let msg502)) = badGatewayResult, msg502.contains("502") else {
            throw CheckFailed(message: "HTTP 502 must return .downloadFailed instead of .digestMismatch (got \(badGatewayResult))")
        }
        try require(badGatewayReleased, "URLSession and DownloadDelegate release after HTTP 502")

        let (downloadOkResult, okReleased) = try runDownloadCheck(
            status: 200,
            data: payload,
            error: nil,
            digest: payloadDigest
        )
        guard case .success(let downloadedURL) = downloadOkResult, FileManager.default.fileExists(atPath: downloadedURL.path) else {
            throw CheckFailed(message: "HTTP 200 valid digest download should succeed (got \(downloadOkResult))")
        }
        try require(okReleased, "URLSession and DownloadDelegate release after successful download")

        let (netErrResult, netErrReleased) = try runDownloadCheck(
            status: 200,
            data: Data(),
            error: URLError(.notConnectedToInternet),
            digest: payloadDigest
        )
        guard case .failure(.downloadFailed) = netErrResult else {
            throw CheckFailed(message: "Network failure should return .downloadFailed")
        }
        try require(netErrReleased, "URLSession and DownloadDelegate release after network error")

        // Verify UpdateInstaller.install(waitForExit: true) drains >64KB pipe output before waitUntilExit
        let pipeDir = root.appendingPathComponent("pipe-check", isDirectory: true)
        try FileManager.default.createDirectory(at: pipeDir, withIntermediateDirectories: true)
        let pipeTarget = pipeDir.appendingPathComponent("Clipline.app", isDirectory: true)
        let pipeSource = pipeDir.appendingPathComponent("New/Clipline.app", isDirectory: true)
        try makeSignedApp(at: pipeTarget, version: "0.0.1")
        try makeSignedApp(at: pipeSource, version: "0.0.2")
        let pipeTargetID = BundleIdentity(app: pipeTarget)
        let pipePrepared = UpdateInstaller.Prepared(
            app: pipeSource,
            facts: PackageFacts(
                bundleIdentifier: UpdatePolicy.expectedBundleIdentifier,
                shortVersion: "0.0.2",
                minimumSystemVersion: "14.0",
                architectures: [UpdatePolicy.Architecture.current.rawValue],
                hasMainExecutable: true,
                signatureValid: true
            ),
            staging: root
        )
        let largeOutputQueue = DispatchQueue(label: "test.update.pipe-deadlock")
        let pipeSem = DispatchSemaphore(value: 0)
        var pipeResult: Result<Void, UpdateFailure>?
        largeOutputQueue.async {
            pipeResult = UpdateInstaller.install(
                prepared: pipePrepared,
                target: pipeTarget,
                launchedFrom: pipeTargetID,
                runningPID: 999_999,
                waitForExit: true,
                helperScriptProvider: {
                    """
                    #!/bin/sh
                    i=0
                    while [ "$i" -lt 2500 ]; do
                      printf '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\\n'
                      i=$((i + 1))
                    done
                    exit 0
                    """
                }
            )
            pipeSem.signal()
        }
        guard pipeSem.wait(timeout: .now() + 10) == .success, case .success = pipeResult else {
            throw CheckFailed(message: "UpdateInstaller.install(waitForExit: true) deadlocked or failed on >64KB output: \(String(describing: pipeResult))")
        }
        try require(true, "UpdateInstaller.install(waitForExit: true) drains >160KB pipe output without deadlock")

        print("\(passed) update checks passed")
    }
}
