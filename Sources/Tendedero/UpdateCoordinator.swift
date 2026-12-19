import AppKit
import Foundation

/// Coordinates background update checks, persistent reminder/skip state, status/sidebar
/// badges, and the lightweight update prompt window.
@MainActor
final class UpdateCoordinator: ObservableObject {
    let updateModel: UpdateModel
    @Published private(set) var state: UpdateReminderState
    @Published private(set) var presentation: UpdateReminderPresentation = .none

    var onPresentationChange: ((UpdateReminderPresentation) -> Void)?

    private let store: UpdateReminderStore
    private let isLineVisible: () -> Bool
    private let nowProvider: () -> Date
    private var launchTimer: Timer?
    private var periodicTimer: Timer?
    private var wakeWorkItem: DispatchWorkItem?
    private var deferredPromptWorkItem: DispatchWorkItem?
    private var isBackgroundCheckInFlight = false
    private var hasDeferredPrompt = false
    private lazy var promptController = UpdatePromptWindowController(
        updateModel: updateModel,
        onRemindLater: { [weak self] version in
            self?.remindLater(version: version)
        },
        onSkipVersion: { [weak self] version in
            self?.skipVersion(version)
        }
    )

    init(dataDirectory: URL = TendederoUpdatePaths.dataDirectory(),
         updateModel: UpdateModel? = nil,
         isLineVisible: @escaping () -> Bool,
         nowProvider: @escaping () -> Date = { Date() }) {
        let store = UpdateReminderStore(directory: dataDirectory)
        self.store = store
        let resolvedModel = updateModel ?? UpdateModel()
        self.updateModel = resolvedModel
        self.isLineVisible = isLineVisible
        self.nowProvider = nowProvider
        let loaded: UpdateReminderState
        do {
            loaded = try store.load()
        } catch {
            NSLog("Tendedero: failed to read update-reminder.json, using defaults: %@", "\(error)")
            loaded = .empty
        }
        let currentVersion = resolvedModel.currentVersion
        let reconciled = UpdateReminderPolicy.reconciledState(
            forCurrentVersion: currentVersion,
            state: loaded
        )
        self.state = reconciled
        if reconciled != loaded {
            persistState()
        }
        bindUpdateModel()
    }

    var autoCheckEnabled: Bool {
        state.settings.autoCheckEnabled
    }

    var skippedVersion: SemanticVersion? {
        state.skippedVersion
    }

    static func makeStarted(dataDirectory: URL = TendederoUpdatePaths.dataDirectory(),
                            isLineVisible: @escaping () -> Bool,
                            onPresentationChange: @escaping (UpdateReminderPresentation) -> Void) -> UpdateCoordinator {
        let coordinator = UpdateCoordinator(dataDirectory: dataDirectory, isLineVisible: isLineVisible)
        coordinator.onPresentationChange = onPresentationChange
        coordinator.start()
        return coordinator
    }

    func start() {
        if let cached = state.cachedCandidate {
            updateModel.restoreCachedCandidateIfNeeded(cached)
        }
        refreshPresentation(allowPrompt: false)

        launchTimer?.invalidate()
        launchTimer = Timer.scheduledTimer(
            withTimeInterval: UpdateReminderSettings.defaultLaunchDelaySeconds,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateBackgroundCheck(allowPrompt: true)
            }
        }

        periodicTimer?.invalidate()
        let periodic = Timer.scheduledTimer(
            withTimeInterval: 60 * 60,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateBackgroundCheck(allowPrompt: true)
            }
        }
        periodic.tolerance = 5 * 60
        periodicTimer = periodic
    }

    func stop() {
        launchTimer?.invalidate()
        launchTimer = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
        wakeWorkItem?.cancel()
        wakeWorkItem = nil
        deferredPromptWorkItem?.cancel()
        deferredPromptWorkItem = nil
        promptController.dismiss()
    }

    func handleSystemDidWake() {
        wakeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.evaluateBackgroundCheck(allowPrompt: true)
            }
        }
        wakeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    func handleLineVisibilityDidChange() {
        guard !isLineVisible(), hasDeferredPrompt else { return }
        hasDeferredPrompt = false
        deferredPromptWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.isLineVisible() else {
                    self?.hasDeferredPrompt = true
                    return
                }
                self.presentPromptWindowIfEligible()
            }
        }
        deferredPromptWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        guard state.settings.autoCheckEnabled != enabled else { return }
        state.settings.autoCheckEnabled = enabled
        persistState()
        if enabled {
            evaluateBackgroundCheck(allowPrompt: true)
        }
    }

    func restoreSkippedVersion() {
        guard state.skippedVersion != nil else { return }
        state = UpdateReminderPolicy.clearingSkippedVersion(state: state)
        persistState()
        if let cached = state.cachedCandidate {
            updateModel.restoreCachedCandidateIfNeeded(cached)
        }
        refreshPresentation(allowPrompt: false)
    }

    func remindLater(version: SemanticVersion) {
        state = UpdateReminderPolicy.recordingRemindLater(
            state: state,
            version: version,
            now: nowProvider()
        )
        persistState()
        refreshPresentation(allowPrompt: false)
    }

    func skipVersion(_ version: SemanticVersion) {
        state = UpdateReminderPolicy.recordingSkipVersion(state: state, version: version)
        persistState()
        refreshPresentation(allowPrompt: false)
    }

    // MARK: - Private

    private func bindUpdateModel() {
        updateModel.onManualCheckCompleted = { [weak self] result in
            guard let self else { return }
            let now = self.nowProvider()
            let currentVersion = self.updateModel.currentVersion
            switch result {
            case .success(let (outcome, etag)):
                self.state = UpdateReminderPolicy.recordingBackgroundSuccess(
                    state: self.state,
                    outcome: outcome,
                    etag: etag,
                    currentVersion: currentVersion,
                    now: now
                )
                self.persistState()
                self.refreshPresentation(allowPrompt: false)
            case .failure:
                break
            }
        }
    }

    private func evaluateBackgroundCheck(allowPrompt: Bool) {
        let now = nowProvider()
        let currentVersion = updateModel.currentVersion
        let reconciled = UpdateReminderPolicy.reconciledState(
            forCurrentVersion: currentVersion,
            state: state
        )
        if reconciled != state {
            state = reconciled
            persistState()
        }

        let isBusy = updateModel.isBusy
        guard !isBusy, !isBackgroundCheckInFlight else { return }
        guard UpdateReminderPolicy.shouldRunBackgroundCheck(now: now, state: state) else {
            refreshPresentation(allowPrompt: allowPrompt)
            return
        }

        isBackgroundCheckInFlight = true
        updateModel.performBackgroundCheck(ifNoneMatch: state.etag) { [weak self] result in
            guard let self else { return }
            defer { self.isBackgroundCheckInFlight = false }
            let checkedAt = self.nowProvider()
            let current = self.updateModel.currentVersion
            switch result {
            case .success(.superseded):
                return
            case .failure:
                self.state = UpdateReminderPolicy.recordingBackgroundFailure(state: self.state, now: checkedAt)
                self.persistState()
            case .success(.notModified(let etag)):
                self.state = UpdateReminderPolicy.recordingBackgroundNotModified(
                    state: self.state,
                    etag: etag,
                    currentVersion: current,
                    now: checkedAt
                )
                self.persistState()
                if let cached = self.state.cachedCandidate {
                    self.updateModel.restoreCachedCandidateIfNeeded(cached)
                }
                self.refreshPresentation(allowPrompt: allowPrompt)
            case .success(.modified(let outcome, let etag)):
                self.state = UpdateReminderPolicy.recordingBackgroundSuccess(
                    state: self.state,
                    outcome: outcome,
                    etag: etag,
                    currentVersion: current,
                    now: checkedAt
                )
                self.persistState()
                self.refreshPresentation(allowPrompt: allowPrompt)
            }
        }
    }

    private func refreshPresentation(allowPrompt: Bool) {
        let candidate = activeCandidateFromModelOrCache()
        let currentVersion = updateModel.currentVersion
        let next = UpdateReminderPolicy.presentation(
            for: candidate,
            currentVersion: currentVersion,
            now: nowProvider(),
            state: state
        )
        let changed = next != presentation
        presentation = next
        if changed {
            onPresentationChange?(next)
        }
        if allowPrompt {
            presentPromptWindowIfEligible()
        }
    }

    private func activeCandidateFromModelOrCache() -> UpdateCandidate? {
        let modelCandidate: UpdateCandidate?
        if case .available(let candidate) = updateModel.phase {
            modelCandidate = candidate
        } else {
            modelCandidate = nil
        }
        return modelCandidate ?? state.cachedCandidate
    }

    private func presentPromptWindowIfEligible() {
        guard presentation.shouldShowPromptWindow,
              let candidate = presentation.availableCandidate else {
            return
        }
        guard !isLineVisible() else {
            hasDeferredPrompt = true
            return
        }
        promptController.show(candidate: candidate)
    }

    private func persistState() {
        do {
            try store.save(state)
        } catch {
            NSLog("Tendedero: failed to save update-reminder.json: %@", "\(error)")
        }
    }
}
