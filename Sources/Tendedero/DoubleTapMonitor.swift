import AppKit
import CoreGraphics
import Foundation

enum TapSide: String, Equatable, Hashable, Sendable {
    case left
    case right
}

enum ModifierPollEvent: Equatable, Sendable {
    case down(TapSide)
    case up(TapSide)
    case interference
}

struct ModifierPollSnapshot: Equatable, Sendable {
    var leftDown: Bool
    var rightDown: Bool
    var aggregateFlag: Bool
    var otherModifiers: Bool
    var mouseButtonsPressed: Bool
    var keyDownCount: UInt64

    init(
        leftDown: Bool,
        rightDown: Bool,
        aggregateFlag: Bool,
        otherModifiers: Bool = false,
        mouseButtonsPressed: Bool = false,
        keyDownCount: UInt64 = 0
    ) {
        self.leftDown = leftDown
        self.rightDown = rightDown
        self.aggregateFlag = aggregateFlag
        self.otherModifiers = otherModifiers
        self.mouseButtonsPressed = mouseButtonsPressed
        self.keyDownCount = keyDownCount
    }

    var anyDown: Bool { leftDown || rightDown || aggregateFlag }

    /// Both physical sides held simultaneously, or hardware state disagreeing with AppKit flags,
    /// is ambiguous and must cancel rather than fabricate a tap.
    var isAmbiguous: Bool {
        (leftDown && rightDown) || (aggregateFlag != (leftDown || rightDown))
    }

    var side: TapSide? {
        guard !isAmbiguous, aggregateFlag else { return nil }
        return leftDown ? .left : .right
    }
}

/// Converts raw hardware + flag snapshots into clean side transitions while suppressing
/// stale typing deltas on wakeup from 0 Hz pause and blocking mid-press interference.
struct ModifierPollState: Sendable {
    private var previous: ModifierPollSnapshot?
    private var blockedUntilRelease = false
    private var reportedInterference = false

    mutating func reset() {
        previous = nil
        blockedUntilRelease = false
        reportedInterference = false
    }

    mutating func consume(_ current: ModifierPollSnapshot, resumingFromPause: Bool = false) -> [ModifierPollEvent] {
        defer { previous = current }
        guard let previous else {
            blockedUntilRelease = current.anyDown
            return []
        }

        // Unrelated modifier activity while idle and resuming from 0 Hz pause should only refresh
        // the baseline without waking the 120 Hz loop or emitting spurious interference.
        if resumingFromPause && !previous.anyDown && !current.anyDown {
            blockedUntilRelease = false
            reportedInterference = false
            return []
        }

        // Ignore keyDown deltas accumulated while paused before the modifier went down.
        let keyDownChanged = (resumingFromPause && !previous.anyDown)
            ? false
            : (current.keyDownCount != previous.keyDownCount)

        let interference = keyDownChanged
            || current.otherModifiers
            || current.mouseButtonsPressed
            || current.isAmbiguous

        if interference {
            blockedUntilRelease = current.anyDown
            guard !reportedInterference else { return [] }
            reportedInterference = true
            return [.interference]
        }
        reportedInterference = false

        if blockedUntilRelease {
            if !current.anyDown { blockedUntilRelease = false }
            return []
        }

        guard previous.side != current.side else { return [] }
        if let old = previous.side {
            if current.side != nil {
                blockedUntilRelease = true
                return [.interference]
            }
            return [.up(old)]
        }
        if let new = current.side {
            return [.down(new)]
        }
        return []
    }
}

struct DoubleTapConfig: Equatable, Sendable {
    var maxHoldDuration: TimeInterval
    var maxGapBetweenTaps: TimeInterval

    init(maxHoldDuration: TimeInterval = 0.4, maxGapBetweenTaps: TimeInterval = 0.35) {
        self.maxHoldDuration = maxHoldDuration
        self.maxGapBetweenTaps = maxGapBetweenTaps
    }
}

enum DoubleTapState: Equatable, Sendable {
    case idle
    case firstDown(side: TapSide, at: TimeInterval)
    case awaitingSecondDown(side: TapSide, at: TimeInterval)
    case secondDown(side: TapSide, at: TimeInterval)
}

/// Pure state machine recognizing same-side modifier double-taps without accessibility access.
/// Triggers once when the second quick tap is released inside the configured hold/gap windows.
struct DoubleTapRecognizer: Sendable {
    enum Outcome: Equatable, Sendable {
        case none
        case triggered(TapSide)
        case reset
    }

    let config: DoubleTapConfig
    private(set) var state: DoubleTapState = .idle

    init(config: DoubleTapConfig = DoubleTapConfig()) {
        self.config = config
    }

    var isActive: Bool {
        state != .idle
    }

    mutating func reset() {
        state = .idle
    }

    @discardableResult
    mutating func timeout(at time: TimeInterval) -> Outcome {
        switch state {
        case .idle:
            return .none
        case .firstDown(_, let downAt):
            guard time - downAt > config.maxHoldDuration else { return .none }
        case .awaitingSecondDown(_, let upAt):
            guard time - upAt > config.maxGapBetweenTaps else { return .none }
        case .secondDown(_, let downAt):
            guard time - downAt > config.maxHoldDuration else { return .none }
        }
        state = .idle
        return .reset
    }

    mutating func handle(_ event: ModifierPollEvent, at time: TimeInterval) -> Outcome {
        let expired = timeout(at: time) == .reset
        switch event {
        case .interference:
            if expired { return .reset }
            guard state != .idle else { return .none }
            state = .idle
            return .reset

        case .down(let side):
            switch state {
            case .idle:
                state = .firstDown(side: side, at: time)
                return .none
            case .awaitingSecondDown(let expected, _) where expected == side:
                state = .secondDown(side: side, at: time)
                return .none
            case .firstDown, .awaitingSecondDown, .secondDown:
                state = .idle
                return .reset
            }

        case .up(let side):
            switch state {
            case .idle:
                return expired ? .reset : .none
            case .firstDown(let held, let downAt) where held == side:
                guard time - downAt <= config.maxHoldDuration else {
                    state = .idle
                    return .reset
                }
                state = .awaitingSecondDown(side: side, at: time)
                return .none
            case .secondDown(let held, let downAt) where held == side:
                state = .idle
                guard time - downAt <= config.maxHoldDuration else {
                    return .reset
                }
                return .triggered(side)
            case .firstDown, .awaitingSecondDown, .secondDown:
                state = .idle
                return .reset
            }
        }
    }
}

enum DoubleTapPollingMode: Equatable, Sendable {
    case paused
    case idle
    case active

    var interval: TimeInterval? {
        switch self {
        case .paused: return nil
        case .idle: return 1.0 / 60.0
        case .active: return 1.0 / 120.0
        }
    }

    var tolerance: TimeInterval {
        switch self {
        case .paused: return 0
        case .idle: return 0.002
        case .active: return 0
        }
    }
}

struct DoubleTapSchedule: Sendable {
    /// Covers both `maxGapBetweenTaps` (0.35s) and `maxHoldDuration` (0.4s) once a tap begins.
    static let activeTailDuration: TimeInterval = 0.55

    private(set) var highRateUntil: TimeInterval = 0

    mutating func reset() {
        highRateUntil = 0
    }

    mutating func noteActivity(at now: TimeInterval) {
        let target = now + Self.activeTailDuration
        if target > highRateUntil {
            highRateUntil = target
        }
    }

    func mode(
        hasTargets: Bool,
        hasActiveSequence: Bool,
        anyKeyDown: Bool,
        now: TimeInterval,
        hasFlagsMonitor: Bool
    ) -> DoubleTapPollingMode {
        guard hasTargets else { return .paused }
        if hasActiveSequence || anyKeyDown || now < highRateUntil {
            return .active
        }
        return hasFlagsMonitor ? .paused : .idle
    }
}

/// Passive, accessibility-free double-tap monitor driven by `.flagsChanged` wakeups and
/// adaptive 0 Hz / 120 Hz sampling of `CGEventSource.keyState`.
@MainActor
final class DoubleTapMonitor {
    private struct TargetTracker {
        var pollState = ModifierPollState()
        var recognizer = DoubleTapRecognizer()
    }

    private var bindings: [TapModifier: () -> Void] = [:]
    private var trackers: [TapModifier: TargetTracker] = [:]
    private var paused = false

    private var timer: Timer?
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var rateMode: DoubleTapPollingMode = .paused
    private var schedule = DoubleTapSchedule()

    private var hasFlagsMonitor: Bool { globalFlagsMonitor != nil }
    var isActive: Bool { !paused && !bindings.isEmpty }
    var currentPollingMode: DoubleTapPollingMode { rateMode }

    deinit {
        timer?.invalidate()
        if let globalFlagsMonitor { NSEvent.removeMonitor(globalFlagsMonitor) }
        if let localFlagsMonitor { NSEvent.removeMonitor(localFlagsMonitor) }
    }

    func update(bindings newBindings: [TapModifier: () -> Void]) {
        bindings = newBindings
        for tap in Array(trackers.keys) where newBindings[tap] == nil {
            trackers[tap] = nil
        }
        for tap in newBindings.keys where trackers[tap] == nil {
            var tracker = TargetTracker()
            _ = tracker.pollState.consume(sample(for: tap))
            trackers[tap] = tracker
        }
        syncLifecycle()
    }

    func setPaused(_ isPaused: Bool) {
        guard paused != isPaused else { return }
        paused = isPaused
        resetBaselines()
        syncLifecycle()
    }

    func resetBaselines() {
        schedule.reset()
        for tap in bindings.keys {
            var tracker = TargetTracker()
            _ = tracker.pollState.consume(sample(for: tap))
            trackers[tap] = tracker
        }
        syncTimerCadence(anyKeyDown: false, hasActiveSequence: false, now: ProcessInfo.processInfo.systemUptime)
    }

    private func syncLifecycle() {
        guard isActive else {
            stopMonitoring()
            return
        }
        ensureMonitorsInstalled()
        syncTimerCadence(
            anyKeyDown: false,
            hasActiveSequence: trackers.values.contains { $0.recognizer.isActive },
            now: ProcessInfo.processInfo.systemUptime
        )
    }

    private func ensureMonitorsInstalled() {
        if globalFlagsMonitor == nil {
            globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleFlagsChanged()
                }
            }
        }
        if localFlagsMonitor == nil {
            localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleFlagsChanged()
                }
                return event
            }
        }
    }

    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        rateMode = .paused
        schedule.reset()
        if let globalFlagsMonitor { NSEvent.removeMonitor(globalFlagsMonitor) }
        globalFlagsMonitor = nil
        if let localFlagsMonitor { NSEvent.removeMonitor(localFlagsMonitor) }
        localFlagsMonitor = nil
    }

    private func handleFlagsChanged() {
        guard isActive else { return }
        let resumingFromPause = (rateMode == .paused)
        if !resumingFromPause {
            schedule.noteActivity(at: ProcessInfo.processInfo.systemUptime)
        }
        poll(resumingFromPause: resumingFromPause)
    }

    private func poll(resumingFromPause: Bool = false) {
        guard isActive else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var anyKeyDown = false
        var hasActiveSequence = false
        var actionsToFire: [() -> Void] = []

        let flags = NSEvent.modifierFlags
        let mousePressed = NSEvent.pressedMouseButtons != 0
        let keyDownCount = UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown))

        for tap in bindings.keys {
            guard var tracker = trackers[tap] else { continue }
            let snapshot = sample(for: tap, flags: flags, mousePressed: mousePressed, keyDownCount: keyDownCount)
            if snapshot.anyDown {
                anyKeyDown = true
            }
            let events = tracker.pollState.consume(snapshot, resumingFromPause: resumingFromPause)
            if events.isEmpty {
                _ = tracker.recognizer.timeout(at: now)
            } else {
                for event in events {
                    if case .triggered = tracker.recognizer.handle(event, at: now),
                       let action = bindings[tap] {
                        actionsToFire.append(action)
                    }
                }
            }
            if snapshot.anyDown || !events.isEmpty || tracker.recognizer.isActive {
                schedule.noteActivity(at: now)
            }
            if tracker.recognizer.isActive {
                hasActiveSequence = true
            }
            trackers[tap] = tracker
        }

        syncTimerCadence(anyKeyDown: anyKeyDown, hasActiveSequence: hasActiveSequence, now: now)
        for action in actionsToFire {
            action()
        }
    }

    private func syncTimerCadence(anyKeyDown: Bool, hasActiveSequence: Bool, now: TimeInterval) {
        let nextMode = schedule.mode(
            hasTargets: isActive,
            hasActiveSequence: hasActiveSequence,
            anyKeyDown: anyKeyDown,
            now: now,
            hasFlagsMonitor: hasFlagsMonitor
        )
        guard nextMode != rateMode else { return }
        rateMode = nextMode
        timer?.invalidate()
        timer = nil
        guard let interval = nextMode.interval else { return }
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        newTimer.tolerance = nextMode.tolerance
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func sample(
        for tap: TapModifier,
        flags: NSEvent.ModifierFlags = NSEvent.modifierFlags,
        mousePressed: Bool = NSEvent.pressedMouseButtons != 0,
        keyDownCount: UInt64 = UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown))
    ) -> ModifierPollSnapshot {
        let state = CGEventSourceStateID.combinedSessionState
        return ModifierPollSnapshot(
            leftDown: CGEventSource.keyState(state, key: tap.leftKeyCode),
            rightDown: CGEventSource.keyState(state, key: tap.rightKeyCode),
            aggregateFlag: flags.contains(tap.modifierFlag),
            otherModifiers: !flags.intersection(tap.foreignModifierFlags).isEmpty,
            mouseButtonsPressed: mousePressed,
            keyDownCount: keyDownCount
        )
    }
}
