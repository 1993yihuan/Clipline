import Foundation
import SwiftUI

/// In-app preference for card 3D cursor tilt and breeze animations.
enum CardMotionPreference {
    private static let disabledKey = "cardMotionOff"
    private static let enabledCache = CachedDefault { !UserDefaults.standard.bool(forKey: disabledKey) }

    static var isEnabled: Bool {
        get { enabledCache.value }
        set { enabledCache.set(newValue) { UserDefaults.standard.set(!newValue, forKey: disabledKey) } }
    }
}

/// Tuning parameters for full-screen 3D tilt toward the cursor and 2D swipe breeze.
struct CardMotionConfig: Equatable, Sendable {
    var maxYawDegrees: Double = 5.5
    var maxPitchDegrees: Double = 5.0
    var horizontalScale: CGFloat = 320
    var verticalScale: CGFloat = 280

    var minSwipeSpeed: Double = 75
    var minSwipeDistance: CGFloat = 2.5
    var minBreezeDegrees: Double = 2.4
    var maxBreezeDegrees: Double = 7.2
    var swipeSpeedScale: Double = 900

    var triggerCooldown: TimeInterval = 0.21
    var hoverStillnessDelay: TimeInterval = 0.20
    var pointerRestThreshold: CGFloat = 2.5

    var tailDelayDownwind: TimeInterval = 0.075
    var tailScaleDownwind: Double = 0.42
    var tailDelayUpwind: TimeInterval = 0.095
    var tailScaleUpwind: Double = 0.22

    var tiltSmoothingRate: Double = 14.0
    var breezeStiffness: Double = 95.0
    var breezeDamping: Double = 6.2
    var suppressedBreezeStiffness: Double = 220.0
    var suppressedBreezeDamping: Double = 30.0
}

/// Snapshot of one visible card passed to the motion engine each tick.
struct CardMotionInput: Equatable, Sendable {
    let id: UUID
    let rect: CGRect
    let isSuppressed: Bool
}

/// Per-card computed rotation angles in degrees for SwiftUI transforms.
struct CardMotionOutput: Equatable, Sendable {
    var pitch: Double = 0
    var yaw: Double = 0
    var breezeAngle: Double = 0

    static let zero = CardMotionOutput()
}

/// Pure-value physics and interaction engine for card 3D cursor tracking and 2D swipe breeze.
struct CardMotionEngine: Sendable {
    struct CardState: Equatable, Sendable {
        var pitch: Double = 0
        var yaw: Double = 0
        var targetPitch: Double = 0
        var targetYaw: Double = 0
        var breezeAngle: Double = 0
        var breezeVelocity: Double = 0
        var lastDirectHitTime: TimeInterval = -.infinity
    }

    private struct HoverState: Equatable, Sendable {
        let id: UUID
        var anchor: CGPoint
        var since: TimeInterval
        var settled: Bool
    }

    private struct PendingTailWave: Equatable, Sendable {
        let targetID: UUID
        let fireAt: TimeInterval
        let peakDegrees: Double
    }

    let config: CardMotionConfig
    private(set) var isDisabled = false
    private(set) var states: [UUID: CardState] = [:]
    private var hovered: HoverState?
    private var pendingWaves: [PendingTailWave] = []
    private var lastMouse: CGPoint?
    private var lastTimestamp: TimeInterval?

    init(config: CardMotionConfig = CardMotionConfig()) {
        self.config = config
    }

    /// True while any spring, 3D smoothing, delayed tail wave, or hover-settle timer still needs ticks.
    var needsTick: Bool {
        guard !isDisabled else { return false }
        if !pendingWaves.isEmpty { return true }
        if let hovered, !hovered.settled { return true }
        return states.values.contains {
            abs($0.breezeAngle) > 0.001
                || abs($0.breezeVelocity) > 0.001
                || abs($0.pitch - $0.targetPitch) > 0.001
                || abs($0.yaw - $0.targetYaw) > 0.001
        }
    }

    /// Immediately resets all motion state to rest (e.g., when panel hides or Reduce Motion activates).
    mutating func reset() {
        states.removeAll(keepingCapacity: true)
        hovered = nil
        pendingWaves.removeAll(keepingCapacity: true)
        lastMouse = nil
        lastTimestamp = nil
    }

    /// Enables or disables motion; disabling immediately resets all active angles to zero.
    mutating func setDisabled(_ disabled: Bool) {
        guard isDisabled != disabled else { return }
        isDisabled = disabled
        if disabled {
            reset()
        }
    }

    /// Advances the motion simulation for one frame and returns the active outputs per visible card ID.
    @discardableResult
    mutating func step(
        mouseInPanel mouse: CGPoint,
        cards: [CardMotionInput],
        globalSuppressed: Bool = false,
        now: TimeInterval
    ) -> [UUID: CardMotionOutput] {
        guard !isDisabled else { return [:] }

        let activeIDs = Set(cards.map(\.id))
        if states.count > activeIDs.count {
            states = states.filter { activeIDs.contains($0.key) }
        }
        pendingWaves.removeAll { !activeIDs.contains($0.targetID) }

        let rawDt = lastTimestamp.map { now - $0 } ?? (1.0 / 30.0)
        let dt = rawDt > 0 ? min(rawDt, 0.05) : 0
        let swipeDt = (lastTimestamp != nil && rawDt > 0 && rawDt <= 0.15) ? rawDt : nil

        let orderedCards = cards.sorted { $0.rect.midX < $1.rect.midX }

        // Detect swipe crossings before updating hover stillness so a fast whip off a settled card still responds.
        var pointerSpeed: Double = 0
        if let prevMouse = lastMouse, let swipeDt {
            let dx = mouse.x - prevMouse.x
            let vx = Double(dx) / swipeDt
            pointerSpeed = hypot(Double(dx), Double(mouse.y - prevMouse.y)) / swipeDt
            if abs(vx) >= config.minSwipeSpeed, abs(dx) >= config.minSwipeDistance {
                detectSwipes(from: prevMouse, to: mouse, vx: vx, orderedCards: orderedCards,
                             globalSuppressed: globalSuppressed, now: now)
            }
        }

        updateHoverStillness(mouse: mouse, orderedCards: orderedCards,
                             globalSuppressed: globalSuppressed, pointerSpeed: pointerSpeed, now: now)
        deliverDueTailWaves(orderedCards: orderedCards, globalSuppressed: globalSuppressed, now: now)

        var outputs: [UUID: CardMotionOutput] = [:]
        outputs.reserveCapacity(orderedCards.count)

        let smoothAlpha = dt > 0 ? (1.0 - exp(-config.tiltSmoothingRate * dt)) : 0
        let subSteps = dt > 0 ? max(1, Int(ceil(dt / (1.0 / 120.0)))) : 0
        let subDt = subSteps > 0 ? dt / Double(subSteps) : 0

        for card in orderedCards {
            var state = states[card.id] ?? CardState()
            let isHoverSettled = (hovered?.id == card.id && hovered?.settled == true)
            let suppressed = globalSuppressed || card.isSuppressed || isHoverSettled

            let targetYaw: Double
            let targetPitch: Double
            if suppressed {
                targetYaw = 0
                targetPitch = 0
            } else {
                let dx = mouse.x - card.rect.midX
                let dy = mouse.y - card.rect.midY
                // Verified against SwiftUI rotation3DEffect:
                // +yaw (Y axis) brings left edge closer -> card faces right (+dx).
                // -pitch (X axis) brings top edge closer -> card faces down (+dy in flipped panel coords).
                targetYaw = config.maxYawDegrees * tanh(Double(dx) / Double(config.horizontalScale))
                targetPitch = -config.maxPitchDegrees * tanh(Double(dy) / Double(config.verticalScale))
            }

            state.targetYaw = targetYaw
            state.targetPitch = targetPitch
            if smoothAlpha > 0 {
                state.yaw += (targetYaw - state.yaw) * smoothAlpha
                state.pitch += (targetPitch - state.pitch) * smoothAlpha
                if abs(targetYaw - state.yaw) < 0.015 { state.yaw = targetYaw }
                if abs(targetPitch - state.pitch) < 0.015 { state.pitch = targetPitch }
            }

            if subSteps > 0 && (abs(state.breezeAngle) > 0.001 || abs(state.breezeVelocity) > 0.001) {
                let k = suppressed ? config.suppressedBreezeStiffness : config.breezeStiffness
                let c = suppressed ? config.suppressedBreezeDamping : config.breezeDamping
                for _ in 0..<subSteps {
                    let accel = -k * state.breezeAngle - c * state.breezeVelocity
                    state.breezeVelocity += accel * subDt
                    state.breezeAngle += state.breezeVelocity * subDt
                }
                state.breezeAngle = min(max(state.breezeAngle, -config.maxBreezeDegrees), config.maxBreezeDegrees)
                if abs(state.breezeAngle) < 0.015 && abs(state.breezeVelocity) < 0.2 {
                    state.breezeAngle = 0
                    state.breezeVelocity = 0
                }
            }

            states[card.id] = state
            outputs[card.id] = CardMotionOutput(
                pitch: state.pitch,
                yaw: state.yaw,
                breezeAngle: state.breezeAngle
            )
        }

        lastMouse = mouse
        lastTimestamp = now
        return outputs
    }

    // MARK: - Private helpers

    private mutating func detectSwipes(
        from prev: CGPoint,
        to curr: CGPoint,
        vx: Double,
        orderedCards: [CardMotionInput],
        globalSuppressed: Bool,
        now: TimeInterval
    ) {
        guard !globalSuppressed else { return }
        let speed = abs(vx)
        let peakMagnitude = swipePeakDegrees(forSpeed: speed)
        // Verified against SwiftUI rotationEffect(anchor: .top):
        // negative degrees swing the card bottom rightward (wind blowing left -> right, vx > 0).
        let signedPeak = vx > 0 ? -peakMagnitude : peakMagnitude

        for (index, card) in orderedCards.enumerated() {
            guard !card.isSuppressed else { continue }
            var state = states[card.id] ?? CardState()
            guard now - state.lastDirectHitTime >= config.triggerCooldown else { continue }

            let expanded = card.rect.insetBy(dx: -2, dy: -4)
            guard Self.segmentIntersectsRect(prev, curr, rect: expanded) else { continue }

            let wasInside = expanded.contains(prev)
            let isInside = expanded.contains(curr)
            let crossedMidX = (prev.x - card.rect.midX) * (curr.x - card.rect.midX) <= 0 && prev.x != curr.x

            let triggered: Bool
            if !wasInside {
                triggered = true
            } else if !isInside {
                triggered = speed >= 140
            } else if crossedMidX {
                triggered = speed >= 220
            } else {
                triggered = false
            }
            guard triggered else { continue }

            state.lastDirectHitTime = now
            applyImpulse(peakDegrees: signedPeak, to: &state)
            states[card.id] = state
            pendingWaves.removeAll { $0.targetID == card.id }

            scheduleTailWaves(around: index, orderedCards: orderedCards, signedPeak: signedPeak, vx: vx, now: now)
        }
    }

    private mutating func scheduleTailWaves(
        around index: Int,
        orderedCards: [CardMotionInput],
        signedPeak: Double,
        vx: Double,
        now: TimeInterval
    ) {
        let downwindOffset = vx > 0 ? 1 : -1
        let neighbors: [(idx: Int, delay: TimeInterval, scale: Double)] = [
            (index + downwindOffset, config.tailDelayDownwind, config.tailScaleDownwind),
            (index - downwindOffset, config.tailDelayUpwind, config.tailScaleUpwind),
        ]

        for neighbor in neighbors {
            guard neighbor.idx >= 0 && neighbor.idx < orderedCards.count else { continue }
            let target = orderedCards[neighbor.idx]
            guard !target.isSuppressed else { continue }
            // Skip cards already struck directly by the same swipe sweep.
            if let existing = states[target.id], now - existing.lastDirectHitTime < 0.25 {
                continue
            }
            let wavePeak = signedPeak * neighbor.scale
            let fireAt = now + neighbor.delay
            if let existingIdx = pendingWaves.firstIndex(where: { $0.targetID == target.id }) {
                if abs(wavePeak) > abs(pendingWaves[existingIdx].peakDegrees) {
                    pendingWaves[existingIdx] = PendingTailWave(targetID: target.id, fireAt: fireAt, peakDegrees: wavePeak)
                }
            } else {
                pendingWaves.append(PendingTailWave(targetID: target.id, fireAt: fireAt, peakDegrees: wavePeak))
            }
        }
    }

    private mutating func deliverDueTailWaves(
        orderedCards: [CardMotionInput],
        globalSuppressed: Bool,
        now: TimeInterval
    ) {
        guard !pendingWaves.isEmpty else { return }
        let byID = Dictionary(uniqueKeysWithValues: orderedCards.map { ($0.id, $0) })
        var remaining: [PendingTailWave] = []
        remaining.reserveCapacity(pendingWaves.count)

        for wave in pendingWaves {
            if wave.fireAt > now {
                remaining.append(wave)
                continue
            }
            guard !globalSuppressed,
                  let card = byID[wave.targetID],
                  !card.isSuppressed,
                  !(hovered?.id == card.id && hovered?.settled == true) else {
                continue
            }
            var state = states[card.id] ?? CardState()
            if now - state.lastDirectHitTime < config.triggerCooldown {
                continue
            }
            applyImpulse(peakDegrees: wave.peakDegrees, to: &state)
            states[card.id] = state
        }
        pendingWaves = remaining
    }

    private mutating func updateHoverStillness(
        mouse: CGPoint,
        orderedCards: [CardMotionInput],
        globalSuppressed: Bool,
        pointerSpeed: Double,
        now: TimeInterval
    ) {
        guard !globalSuppressed,
              let card = orderedCards.first(where: { !$0.isSuppressed && $0.rect.contains(mouse) }) else {
            hovered = nil
            return
        }

        if var current = hovered, current.id == card.id {
            let dist = hypot(mouse.x - current.anchor.x, mouse.y - current.anchor.y)
            if current.settled {
                // Keep settled cards rock-steady during slow internal aiming (e.g. toward the corner button);
                // only clear settled state on a brisk swipe inside the card.
                if pointerSpeed >= config.minSwipeSpeed && dist > config.pointerRestThreshold * 2 {
                    current.anchor = mouse
                    current.since = now
                    current.settled = false
                }
            } else if dist > config.pointerRestThreshold {
                current.anchor = mouse
                current.since = now
            } else if now - current.since >= config.hoverStillnessDelay {
                current.settled = true
            }
            hovered = current
        } else {
            hovered = HoverState(id: card.id, anchor: mouse, since: now, settled: false)
        }
    }

    private func swipePeakDegrees(forSpeed speed: Double) -> Double {
        let t = max(0.0, (speed - config.minSwipeSpeed) / config.swipeSpeedScale)
        let span = config.maxBreezeDegrees - config.minBreezeDegrees
        return min(config.maxBreezeDegrees, config.minBreezeDegrees + span * tanh(t * 1.15))
    }

    private func applyImpulse(peakDegrees: Double, to state: inout CardState) {
        let k = config.breezeStiffness
        let c = config.breezeDamping
        let w0 = sqrt(k)
        let zeta = c / (2 * w0)
        let wd = w0 * sqrt(max(0.0001, 1 - zeta * zeta))
        let tPeak = atan(sqrt(max(0.0001, 1 - zeta * zeta)) / zeta) / wd
        let peakPerUnitV = exp(-zeta * w0 * tPeak) * sin(wd * tPeak) / wd
        guard peakPerUnitV > 0 else { return }

        let targetV = peakDegrees / peakPerUnitV
        let maxV = config.maxBreezeDegrees / peakPerUnitV
        if state.breezeVelocity * targetV >= 0 {
            let combined = hypot(state.breezeVelocity, targetV)
            state.breezeVelocity = (targetV >= 0 ? 1 : -1) * min(maxV, combined)
        } else {
            state.breezeVelocity = min(max(state.breezeVelocity + targetV, -maxV), maxV)
        }
    }

    private static func segmentIntersectsRect(_ a: CGPoint, _ b: CGPoint, rect: CGRect) -> Bool {
        if rect.contains(a) || rect.contains(b) { return true }
        let dx = b.x - a.x
        let dy = b.y - a.y
        var tMin: CGFloat = 0
        var tMax: CGFloat = 1

        func clip(_ p: CGFloat, _ q: CGFloat) -> Bool {
            if abs(p) < 1e-6 { return q >= 0 }
            let r = q / p
            if p < 0 {
                if r > tMax { return false }
                if r > tMin { tMin = r }
            } else {
                if r < tMin { return false }
                if r < tMax { tMax = r }
            }
            return true
        }

        return clip(-dx, a.x - rect.minX)
            && clip(dx, rect.maxX - a.x)
            && clip(-dy, a.y - rect.minY)
            && clip(dy, rect.maxY - a.y)
    }
}

/// Per-card observable transform state so 30fps ticks only invalidate cards whose angles changed.
@MainActor
final class CardMotionItemState: ObservableObject {
    @Published fileprivate(set) var pitch: Double = 0
    @Published fileprivate(set) var yaw: Double = 0
    @Published fileprivate(set) var breezeAngle: Double = 0

    fileprivate func update(to output: CardMotionOutput) -> Bool {
        let changed = abs(output.pitch - pitch) > 0.0005
            || abs(output.yaw - yaw) > 0.0005
            || abs(output.breezeAngle - breezeAngle) > 0.0005
        guard changed else { return false }
        pitch = output.pitch
        yaw = output.yaw
        breezeAngle = output.breezeAngle
        return true
    }

    fileprivate func resetToZero() {
        _ = update(to: .zero)
    }
}

/// Coordinator bridging `CardMotionEngine` to per-card SwiftUI `CardMotionHost` views without touching `Line`.
@MainActor
final class CardMotionState {
    private var engine: CardMotionEngine
    private var itemStates: [UUID: CardMotionItemState] = [:]

    init(config: CardMotionConfig = CardMotionConfig()) {
        self.engine = CardMotionEngine(config: config)
    }

    var isDisabled: Bool { engine.isDisabled }
    var needsTick: Bool { engine.needsTick }

    func card(for id: UUID) -> CardMotionItemState {
        if let existing = itemStates[id] { return existing }
        let created = CardMotionItemState()
        itemStates[id] = created
        return created
    }

    func setDisabled(_ disabled: Bool) {
        let wasDisabled = engine.isDisabled
        engine.setDisabled(disabled)
        if disabled && !wasDisabled {
            for state in itemStates.values {
                state.resetToZero()
            }
        }
    }

    func reset() {
        engine.reset()
        for state in itemStates.values {
            state.resetToZero()
        }
    }

    @discardableResult
    func step(
        mouseInPanel mouse: CGPoint,
        cards: [CardMotionInput],
        globalSuppressed: Bool = false,
        now: TimeInterval
    ) -> Int {
        guard !engine.isDisabled else { return 0 }

        let activeIDs = Set(cards.map(\.id))
        if itemStates.count > activeIDs.count + 16 {
            itemStates = itemStates.filter { activeIDs.contains($0.key) }
        }

        let outputs = engine.step(mouseInPanel: mouse, cards: cards, globalSuppressed: globalSuppressed, now: now)
        var publishedCount = 0
        for (id, output) in outputs {
            if let itemState = itemStates[id], itemState.update(to: output) {
                publishedCount += 1
            } else if output != .zero && card(for: id).update(to: output) {
                publishedCount += 1
            }
        }
        for (id, itemState) in itemStates where !activeIDs.contains(id) {
            if itemState.update(to: .zero) {
                publishedCount += 1
            }
        }
        return publishedCount
    }
}

/// Applies per-card 2D swipe breeze and 3D cursor tilt outside `PeggedView` so `PeggedView` keeps `Equatable` isolation.
struct CardMotionHost<Content: View>: View {
    @ObservedObject var motion: CardMotionItemState
    let content: Content

    var body: some View {
        content
            .rotationEffect(.degrees(motion.breezeAngle), anchor: .top)
            .rotation3DEffect(.degrees(motion.pitch), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
            .rotation3DEffect(.degrees(motion.yaw), axis: (x: 0, y: 1, z: 0), anchor: .top, perspective: 0.5)
    }
}
