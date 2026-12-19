import Foundation

/// Resolves Tendedero's Application Support folder and preferred language for release notes.
enum TendederoUpdatePaths {
    static let supportFolderName = "Tendedero"

    static func dataDirectory(
        supportDirectory: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    ) -> URL {
        let base = supportDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(supportFolderName, isDirectory: true)
    }

    static var prefersChinese: Bool {
        let preferred = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return preferred.lowercased().hasPrefix("zh")
    }
}

/// User-configurable background update check preferences stored inside `update-reminder.json`.
struct UpdateReminderSettings: Codable, Equatable, Sendable {
    static let defaultCheckIntervalSeconds: TimeInterval = 24 * 60 * 60
    static let defaultFailureBackoffSeconds: TimeInterval = 60 * 60
    static let defaultLaunchDelaySeconds: TimeInterval = 10
    static let defaultRemindLaterCooldownSeconds: TimeInterval = 24 * 60 * 60

    var autoCheckEnabled: Bool
    var checkIntervalSeconds: TimeInterval
    var failureBackoffSeconds: TimeInterval
    var remindLaterCooldownSeconds: TimeInterval

    static let standard = UpdateReminderSettings()

    init(autoCheckEnabled: Bool = true,
         checkIntervalSeconds: TimeInterval = defaultCheckIntervalSeconds,
         failureBackoffSeconds: TimeInterval = defaultFailureBackoffSeconds,
         remindLaterCooldownSeconds: TimeInterval = defaultRemindLaterCooldownSeconds) {
        self.autoCheckEnabled = autoCheckEnabled
        self.checkIntervalSeconds = max(60, checkIntervalSeconds)
        self.failureBackoffSeconds = max(60, failureBackoffSeconds)
        self.remindLaterCooldownSeconds = max(60, remindLaterCooldownSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case autoCheckEnabled
        case checkIntervalSeconds
        case failureBackoffSeconds
        case remindLaterCooldownSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let autoCheckEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoCheckEnabled) ?? true
        let checkInterval = try container.decodeIfPresent(TimeInterval.self, forKey: .checkIntervalSeconds)
            ?? Self.defaultCheckIntervalSeconds
        let failureBackoff = try container.decodeIfPresent(TimeInterval.self, forKey: .failureBackoffSeconds)
            ?? Self.defaultFailureBackoffSeconds
        let remindLaterCooldown = try container.decodeIfPresent(TimeInterval.self, forKey: .remindLaterCooldownSeconds)
            ?? Self.defaultRemindLaterCooldownSeconds
        self.init(autoCheckEnabled: autoCheckEnabled,
                  checkIntervalSeconds: checkInterval,
                  failureBackoffSeconds: failureBackoff,
                  remindLaterCooldownSeconds: remindLaterCooldown)
    }
}

/// Persistent update check and prompt-suppression state stored in `dataDirectory/update-reminder.json`.
struct UpdateReminderState: Codable, Equatable, Sendable {
    var settings: UpdateReminderSettings
    var lastCheckedAt: Date?
    var lastFailedAt: Date?
    var etag: String?
    var cachedCandidate: UpdateCandidate?
    var skippedVersion: SemanticVersion?
    var lastRemindedVersion: SemanticVersion?
    var lastRemindedAt: Date?

    static let empty = UpdateReminderState()

    init(settings: UpdateReminderSettings = .standard,
         lastCheckedAt: Date? = nil,
         lastFailedAt: Date? = nil,
         etag: String? = nil,
         cachedCandidate: UpdateCandidate? = nil,
         skippedVersion: SemanticVersion? = nil,
         lastRemindedVersion: SemanticVersion? = nil,
         lastRemindedAt: Date? = nil) {
        self.settings = settings
        self.lastCheckedAt = lastCheckedAt
        self.lastFailedAt = lastFailedAt
        self.etag = etag
        self.cachedCandidate = cachedCandidate
        self.skippedVersion = skippedVersion
        self.lastRemindedVersion = lastRemindedVersion
        self.lastRemindedAt = lastRemindedAt
    }

    private enum CodingKeys: String, CodingKey {
        case settings
        case lastCheckedAt
        case lastFailedAt
        case etag
        case cachedCandidate
        case skippedVersion
        case lastRemindedVersion
        case lastRemindedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.settings = try container.decodeIfPresent(UpdateReminderSettings.self, forKey: .settings) ?? .standard
        self.lastCheckedAt = try container.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        self.lastFailedAt = try container.decodeIfPresent(Date.self, forKey: .lastFailedAt)
        self.etag = try container.decodeIfPresent(String.self, forKey: .etag)
        self.cachedCandidate = try container.decodeIfPresent(UpdateCandidate.self, forKey: .cachedCandidate)
        self.skippedVersion = try container.decodeIfPresent(SemanticVersion.self, forKey: .skippedVersion)
        self.lastRemindedVersion = try container.decodeIfPresent(SemanticVersion.self, forKey: .lastRemindedVersion)
        self.lastRemindedAt = try container.decodeIfPresent(Date.self, forKey: .lastRemindedAt)
    }
}

enum UpdateReminderStoreError: Error, Equatable, Sendable {
    case decoding(String)
}

/// Persists `update-reminder.json` inside `~/Library/Application Support/Tendedero/`.
struct UpdateReminderStore: Sendable {
    static let fileName = "update-reminder.json"

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    var fileURL: URL {
        directory.appendingPathComponent(Self.fileName, isDirectory: false)
    }

    func load() throws -> UpdateReminderState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .empty }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(UpdateReminderState.self, from: data)
        } catch {
            throw UpdateReminderStoreError.decoding(String(describing: error))
        }
    }

    func save(_ state: UpdateReminderState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

/// Pure presentation decision derived from the current candidate, version, and suppression state.
struct UpdateReminderPresentation: Equatable, Sendable {
    var availableCandidate: UpdateCandidate?
    var showStatusBadge: Bool
    var showAboutBadge: Bool
    var shouldShowPromptWindow: Bool
    var skippedVersion: SemanticVersion?

    static let none = UpdateReminderPresentation(
        availableCandidate: nil,
        showStatusBadge: false,
        showAboutBadge: false,
        shouldShowPromptWindow: false,
        skippedVersion: nil
    )

    init(availableCandidate: UpdateCandidate?,
         showStatusBadge: Bool,
         showAboutBadge: Bool,
         shouldShowPromptWindow: Bool,
         skippedVersion: SemanticVersion?) {
        self.availableCandidate = availableCandidate
        self.showStatusBadge = showStatusBadge
        self.showAboutBadge = showAboutBadge
        self.shouldShowPromptWindow = shouldShowPromptWindow
        self.skippedVersion = skippedVersion
    }
}

/// Pure policy decisions for background update checks, badges, prompt cooldowns, and release notes.
enum UpdateReminderPolicy {
    static func shouldRunBackgroundCheck(now: Date,
                                         state: UpdateReminderState,
                                         settings: UpdateReminderSettings? = nil) -> Bool {
        let effectiveSettings = settings ?? state.settings
        guard effectiveSettings.autoCheckEnabled else { return false }

        if let lastFailed = state.lastFailedAt,
           lastFailed >= (state.lastCheckedAt ?? .distantPast) {
            let sinceFailure = now.timeIntervalSince(lastFailed)
            if sinceFailure >= 0 && sinceFailure < effectiveSettings.failureBackoffSeconds {
                return false
            }
        }

        guard let lastChecked = state.lastCheckedAt else {
            return true
        }
        return now.timeIntervalSince(lastChecked) >= effectiveSettings.checkIntervalSeconds
    }

    /// Clears stale candidate/skip/remind-later records once the running app reaches or surpasses them.
    static func reconciledState(forCurrentVersion current: SemanticVersion?,
                                state: UpdateReminderState) -> UpdateReminderState {
        guard let current else { return state }
        var copy = state
        var purgedCandidateOrSkip = false
        if let cached = copy.cachedCandidate, cached.version <= current {
            copy.cachedCandidate = nil
            purgedCandidateOrSkip = true
        }
        if let skipped = copy.skippedVersion, skipped <= current {
            copy.skippedVersion = nil
            purgedCandidateOrSkip = true
        }
        if let reminded = copy.lastRemindedVersion, reminded <= current {
            copy.lastRemindedVersion = nil
            copy.lastRemindedAt = nil
        }
        if purgedCandidateOrSkip {
            copy.etag = nil
        }
        return copy
    }

    static func isVersionSkipped(_ version: SemanticVersion, in state: UpdateReminderState) -> Bool {
        guard let skipped = state.skippedVersion else { return false }
        return version <= skipped
    }

    static func presentation(for candidate: UpdateCandidate?,
                             currentVersion: SemanticVersion?,
                             now: Date,
                             state: UpdateReminderState,
                             settings: UpdateReminderSettings? = nil) -> UpdateReminderPresentation {
        let reconciled = reconciledState(forCurrentVersion: currentVersion, state: state)
        let effectiveSettings = settings ?? reconciled.settings

        guard let candidate else {
            return UpdateReminderPresentation(
                availableCandidate: nil,
                showStatusBadge: false,
                showAboutBadge: false,
                shouldShowPromptWindow: false,
                skippedVersion: reconciled.skippedVersion
            )
        }
        if let currentVersion, candidate.version <= currentVersion {
            return UpdateReminderPresentation(
                availableCandidate: nil,
                showStatusBadge: false,
                showAboutBadge: false,
                shouldShowPromptWindow: false,
                skippedVersion: reconciled.skippedVersion
            )
        }
        if isVersionSkipped(candidate.version, in: reconciled) {
            return UpdateReminderPresentation(
                availableCandidate: nil,
                showStatusBadge: false,
                showAboutBadge: false,
                shouldShowPromptWindow: false,
                skippedVersion: reconciled.skippedVersion
            )
        }

        let shouldShowPrompt: Bool
        if reconciled.lastRemindedVersion == candidate.version,
           let remindedAt = reconciled.lastRemindedAt {
            let elapsed = now.timeIntervalSince(remindedAt)
            shouldShowPrompt = elapsed >= effectiveSettings.remindLaterCooldownSeconds
        } else {
            shouldShowPrompt = true
        }

        return UpdateReminderPresentation(
            availableCandidate: candidate,
            showStatusBadge: true,
            showAboutBadge: true,
            shouldShowPromptWindow: shouldShowPrompt,
            skippedVersion: reconciled.skippedVersion
        )
    }

    static func shouldRecordRemindLaterOnWindowClose(isProgrammaticClose: Bool,
                                                     isActivelyUpdating: Bool) -> Bool {
        !isProgrammaticClose && !isActivelyUpdating
    }

    static func recordingBackgroundSuccess(state: UpdateReminderState,
                                           outcome: UpdateCheckOutcome,
                                           etag: String?,
                                           currentVersion: SemanticVersion?,
                                           now: Date) -> UpdateReminderState {
        var copy = reconciledState(forCurrentVersion: currentVersion, state: state)
        copy.lastCheckedAt = now
        copy.lastFailedAt = nil
        if let etag, !etag.isEmpty {
            copy.etag = etag
        }
        switch outcome {
        case .upToDate:
            copy.cachedCandidate = nil
        case .available(let candidate):
            copy.cachedCandidate = candidate
        }
        return reconciledState(forCurrentVersion: currentVersion, state: copy)
    }

    static func recordingBackgroundNotModified(state: UpdateReminderState,
                                               etag: String?,
                                               currentVersion: SemanticVersion?,
                                               now: Date) -> UpdateReminderState {
        var copy = reconciledState(forCurrentVersion: currentVersion, state: state)
        copy.lastCheckedAt = now
        copy.lastFailedAt = nil
        if let etag, !etag.isEmpty {
            copy.etag = etag
        }
        return copy
    }

    static func recordingBackgroundFailure(state: UpdateReminderState, now: Date) -> UpdateReminderState {
        var copy = state
        copy.lastFailedAt = now
        return copy
    }

    static func recordingRemindLater(state: UpdateReminderState,
                                     version: SemanticVersion,
                                     now: Date) -> UpdateReminderState {
        var copy = state
        copy.lastRemindedVersion = version
        copy.lastRemindedAt = now
        return copy
    }

    static func recordingSkipVersion(state: UpdateReminderState,
                                     version: SemanticVersion) -> UpdateReminderState {
        var copy = state
        copy.skippedVersion = version
        if copy.lastRemindedVersion == version {
            copy.lastRemindedVersion = nil
            copy.lastRemindedAt = nil
        }
        return copy
    }

    static func clearingSkippedVersion(state: UpdateReminderState) -> UpdateReminderState {
        var copy = state
        copy.skippedVersion = nil
        return copy
    }

    /// Extracts the localized release-notes section (`## 新增与改进` for zh-Hans,
    /// `## What's New & Improved` / `## What's New` for English), falling back to a trimmed summary.
    static func extractReleaseSummary(
        from body: String,
        isChineseLanguage: Bool = TendederoUpdatePaths.prefersChinese,
        maxFallbackLines: Int = 8
    ) -> String {
        let normalized = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        let targetHeadings: [String] = isChineseLanguage
            ? ["## 新增与改进"]
            : ["## What's New & Improved", "## What's New"]

        if let start = lines.firstIndex(where: { targetHeadings.contains($0.trimmingCharacters(in: .whitespaces)) }) {
            var collected: [String] = []
            for line in lines.dropFirst(start + 1) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("## ") || trimmed == "---" {
                    break
                }
                collected.append(line)
            }
            let sectionText = trimBlankLines(collected).joined(separator: "\n")
            if !sectionText.isEmpty {
                return sectionText
            }
        }

        var fallbackLines: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" {
                break
            }
            if !trimmed.isEmpty {
                fallbackLines.append(trimmed)
            }
            if fallbackLines.count >= max(1, maxFallbackLines) {
                break
            }
        }
        return fallbackLines.joined(separator: "\n")
    }

    private static func trimBlankLines(_ lines: [String]) -> [String] {
        var start = 0
        var end = lines.count
        while start < end, lines[start].trimmingCharacters(in: .whitespaces).isEmpty {
            start += 1
        }
        while end > start, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            end -= 1
        }
        return Array(lines[start..<end])
    }
}
