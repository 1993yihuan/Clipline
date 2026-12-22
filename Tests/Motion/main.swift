import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct CheckFailed: Error { let message: String }

@MainActor final class MotionChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var passed = 0
    var window: NSWindow?

    init(root: URL) { self.root = root }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func pump(_ seconds: TimeInterval = 0.08) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func png(_ name: String, red: CGFloat = 0.3) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 240, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 140))
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        return url
    }

    // MARK: 1. Empirical SwiftUI 3D/2D Render Sign Verification

    func testRenderedSwiftUISigns() throws {
        let motionState = CardMotionState()
        let id = UUID()
        let card = CardMotionInput(id: id, rect: CGRect(x: 100, y: 20, width: 100, height: 100), isSuppressed: false)
        let itemState = motionState.card(for: id)

        // Drive cursor far right and far below, stepping so smoothing reaches strong tilt.
        var t: TimeInterval = 100
        for _ in 0..<25 {
            motionState.step(mouseInPanel: CGPoint(x: 1200, y: 900), cards: [card], now: t)
            t += 1.0 / 30.0
        }
        try check(itemState.yaw > 3.5 && itemState.yaw <= 5.5,
                  "Cursor right produces positive yaw within cap (yaw=\(itemState.yaw))")
        try check(itemState.pitch < -3.0 && itemState.pitch >= -5.0,
                  "Cursor below produces negative pitch within cap (pitch=\(itemState.pitch))")

        let yawSign = itemState.yaw >= 0 ? 1.0 : -1.0
        let pitchSign = itemState.pitch >= 0 ? 1.0 : -1.0

        // Drive CardMotionHost with higher probe caps to verify rendered perspective signs directly.
        var probeConfig = CardMotionConfig()
        probeConfig.maxYawDegrees = 25
        probeConfig.maxPitchDegrees = 0
        probeConfig.tiltSmoothingRate = 200
        let yawEngineState = CardMotionState(config: probeConfig)
        yawEngineState.step(mouseInPanel: CGPoint(x: 3000, y: 70), cards: [card], now: 1.0)
        yawEngineState.step(mouseInPanel: CGPoint(x: 3000, y: 70), cards: [card], now: 1.05)

        let yawView = CardMotionHost(
            motion: yawEngineState.card(for: id),
            content: Rectangle().fill(Color.red).frame(width: 100, height: 100)
        )
        .frame(width: 200, height: 200)
        .background(Color.blue)
        let yawImg = ImageRenderer(content: yawView).cgImage!
        let yawRep = NSBitmapImageRep(cgImage: yawImg)
        let leftH = (0..<200).filter { (yawRep.colorAt(x: 75, y: $0)?.redComponent ?? 0) > 0.5 }.count
        let rightH = (0..<200).filter { (yawRep.colorAt(x: 125, y: $0)?.redComponent ?? 0) > 0.5 }.count
        try check(leftH > rightH && yawSign > 0,
                  "3D yaw facing mouse right renders left edge taller than right edge (leftH=\(leftH), rightH=\(rightH))")

        var pitchConfig = CardMotionConfig()
        pitchConfig.maxYawDegrees = 0
        pitchConfig.maxPitchDegrees = 25
        pitchConfig.tiltSmoothingRate = 200
        let pitchEngineState = CardMotionState(config: pitchConfig)
        pitchEngineState.step(mouseInPanel: CGPoint(x: 150, y: 3000), cards: [card], now: 1.0)
        pitchEngineState.step(mouseInPanel: CGPoint(x: 150, y: 3000), cards: [card], now: 1.05)

        let pitchView = CardMotionHost(
            motion: pitchEngineState.card(for: id),
            content: Rectangle().fill(Color.red).frame(width: 100, height: 100)
        )
        .frame(width: 200, height: 200)
        .background(Color.blue)
        let pitchImg = ImageRenderer(content: pitchView).cgImage!
        let pitchRep = NSBitmapImageRep(cgImage: pitchImg)
        let topW = (0..<200).filter { (pitchRep.colorAt(x: $0, y: 75)?.redComponent ?? 0) > 0.5 }.count
        let bottomW = (0..<200).filter { (pitchRep.colorAt(x: $0, y: 125)?.redComponent ?? 0) > 0.5 }.count
        try check(topW > bottomW && pitchSign < 0,
                  "3D pitch facing mouse below renders top edge wider than bottom edge (topW=\(topW), bottomW=\(bottomW))")

        // Also verify rendered perspective at production small angles (yaw=+5.5°, pitch=-5.0°).
        let prodYawState = CardMotionState()
        var ty: TimeInterval = 1.0
        for _ in 0..<30 {
            prodYawState.step(mouseInPanel: CGPoint(x: 3000, y: 70), cards: [card], now: ty)
            ty += 1.0 / 30.0
        }
        let prodYawImg = ImageRenderer(content: CardMotionHost(
            motion: prodYawState.card(for: id),
            content: Rectangle().fill(Color.red).frame(width: 100, height: 100)
        ).frame(width: 200, height: 200).background(Color.blue)).cgImage!
        let prodYawRep = NSBitmapImageRep(cgImage: prodYawImg)
        let prodLeftH = (0..<200).filter { (prodYawRep.colorAt(x: 75, y: $0)?.redComponent ?? 0) > 0.5 }.count
        let prodRightH = (0..<200).filter { (prodYawRep.colorAt(x: 125, y: $0)?.redComponent ?? 0) > 0.5 }.count
        try check(prodRightH > 0 && prodLeftH > prodRightH,
                  "Production yaw (~5.5°) renders left edge taller than right without clipping (leftH=\(prodLeftH), rightH=\(prodRightH))")

        let prodPitchState = CardMotionState()
        var tp: TimeInterval = 1.0
        for _ in 0..<30 {
            prodPitchState.step(mouseInPanel: CGPoint(x: 150, y: 3000), cards: [card], now: tp)
            tp += 1.0 / 30.0
        }
        let prodPitchImg = ImageRenderer(content: CardMotionHost(
            motion: prodPitchState.card(for: id),
            content: Rectangle().fill(Color.red).frame(width: 100, height: 100)
        ).frame(width: 200, height: 200).background(Color.blue)).cgImage!
        let prodPitchRep = NSBitmapImageRep(cgImage: prodPitchImg)
        let prodTopW = (0..<200).filter { (prodPitchRep.colorAt(x: $0, y: 75)?.redComponent ?? 0) > 0.5 }.count
        let prodBottomW = (0..<200).filter { (prodPitchRep.colorAt(x: $0, y: 125)?.redComponent ?? 0) > 0.5 }.count
        try check(prodBottomW > 0 && prodTopW > prodBottomW,
                  "Production pitch (~-5.0°) renders top edge wider than bottom without clipping (topW=\(prodTopW), bottomW=\(prodBottomW))")

        // Verify 2D swipe breeze left->right pushes bottom of card rightward.
        var breezeConfig = CardMotionConfig()
        breezeConfig.maxYawDegrees = 0
        breezeConfig.maxPitchDegrees = 0
        breezeConfig.maxBreezeDegrees = 20
        breezeConfig.minBreezeDegrees = 18
        let breezeState = CardMotionState(config: breezeConfig)
        breezeState.step(mouseInPanel: CGPoint(x: 50, y: 70), cards: [card], now: 1.0)
        breezeState.step(mouseInPanel: CGPoint(x: 150, y: 70), cards: [card], now: 1.03)
        breezeState.step(mouseInPanel: CGPoint(x: 150, y: 70), cards: [card], now: 1.08)
        breezeState.step(mouseInPanel: CGPoint(x: 150, y: 70), cards: [card], now: 1.13)

        let breezeHost = CardMotionHost(
            motion: breezeState.card(for: id),
            content: Rectangle().fill(Color.red).frame(width: 20, height: 100)
        )
        .frame(width: 200, height: 200)
        .background(Color.blue)
        let breezeImg = ImageRenderer(content: breezeHost).cgImage!
        let breezeRep = NSBitmapImageRep(cgImage: breezeImg)
        let bottomXs = (0..<200).filter { (breezeRep.colorAt(x: $0, y: 135)?.redComponent ?? 0) > 0.5 }
        let avgX = Double(bottomXs.reduce(0, +)) / Double(max(1, bottomXs.count))
        try check(avgX > 105,
                  "Left-to-right swipe pushes card bottom rightward (avgX=\(avgX))")
    }

    // MARK: 2. Full-screen 3D Bounds & Orientation

    func testFullScreen3DBounds() throws {
        var engine = CardMotionEngine()
        let id = UUID()
        let card = CardMotionInput(id: id, rect: CGRect(x: 500, y: 20, width: 150, height: 112), isSuppressed: false)

        var t: TimeInterval = 0
        var out = CardMotionOutput.zero
        for _ in 0..<40 {
            out = engine.step(mouseInPanel: CGPoint(x: 5000, y: 3000), cards: [card], now: t)[id]!
            t += 1.0 / 30.0
        }
        try check(out.yaw > 5.0 && out.yaw <= 5.5 && abs(out.yaw) <= 6.0,
                  "Far-right cursor saturates yaw within ±6° (yaw=\(out.yaw))")
        try check(out.pitch < -4.5 && out.pitch >= -5.0 && abs(out.pitch) <= 6.0,
                  "Far-below cursor saturates pitch within ±6° (pitch=\(out.pitch))")

        for _ in 0..<60 {
            out = engine.step(mouseInPanel: CGPoint(x: -5000, y: -3000), cards: [card], now: t)[id]!
            t += 1.0 / 30.0
        }
        try check(out.yaw < -5.0 && out.yaw >= -5.5 && abs(out.yaw) <= 6.0,
                  "Far-left cursor saturates negative yaw within ±6° (yaw=\(out.yaw))")
        try check(out.pitch > 4.5 && out.pitch <= 5.0 && abs(out.pitch) <= 6.0,
                  "Far-above cursor saturates positive pitch within ±6° (pitch=\(out.pitch))")
    }

    // MARK: 3. 2D Swipe Velocity Mapping, Soft Cap & Damped Oscillation

    func testSwipeSpeedMappingAndOscillation() throws {
        let id = UUID()
        let card = CardMotionInput(id: id, rect: CGRect(x: 300, y: 20, width: 150, height: 112), isSuppressed: false)

        func peakForSwipe(startX: CGFloat = 260, dxPerStep: CGFloat, dt: TimeInterval, steps: Int = 55) -> (minAngle: Double, maxAngle: Double, final: CardMotionOutput, needsTickAtEnd: Bool) {
            var engine = CardMotionEngine()
            var t: TimeInterval = 1.0
            let x1 = startX + dxPerStep
            _ = engine.step(mouseInPanel: CGPoint(x: startX, y: 76), cards: [card], now: t)
            t += dt
            var minA = 0.0
            var maxA = 0.0
            var last = engine.step(mouseInPanel: CGPoint(x: x1, y: 76), cards: [card], now: t)[id]!
            minA = min(minA, last.breezeAngle)
            maxA = max(maxA, last.breezeAngle)
            // Park cursor below the card (same x) so the card swings freely without hover-settling.
            for _ in 0..<steps {
                t += 1.0 / 30.0
                last = engine.step(mouseInPanel: CGPoint(x: x1, y: 200), cards: [card], now: t)[id]!
                minA = min(minA, last.breezeAngle)
                maxA = max(maxA, last.breezeAngle)
            }
            return (minA, maxA, last, engine.needsTick)
        }

        // Stale jump (> 0.15s gap) triggers no swipe breeze.
        let staleJump = peakForSwipe(dxPerStep: 45, dt: 1.0)
        try check(abs(staleJump.minAngle) == 0 && abs(staleJump.maxAngle) == 0,
                  "Stale jump (>0.15s) below threshold triggers no swipe breeze")

        var engineSlow = CardMotionEngine()
        _ = engineSlow.step(mouseInPanel: CGPoint(x: 298, y: 76), cards: [card], now: 1.0)
        // vx = 4 / 0.1 = 40 pt/s (< 75 pt/s)
        let subThreshold = engineSlow.step(mouseInPanel: CGPoint(x: 302, y: 76), cards: [card], now: 1.1)[id]!
        let nextSub = engineSlow.step(mouseInPanel: CGPoint(x: 302, y: 76), cards: [card], now: 1.133)[id]!
        try check(subThreshold.breezeAngle == 0 && nextSub.breezeAngle == 0,
                  "Sub-threshold speed (40 pt/s) across edge does not trigger breeze")

        // Slow swipe: vx = 150 pt/s (15pt in 0.1s)
        var slowEngine = CardMotionEngine()
        _ = slowEngine.step(mouseInPanel: CGPoint(x: 292, y: 76), cards: [card], now: 1.0)
        _ = slowEngine.step(mouseInPanel: CGPoint(x: 307, y: 76), cards: [card], now: 1.10)
        var slowPeak = 0.0
        for i in 1...15 {
            let o = slowEngine.step(mouseInPanel: CGPoint(x: 307, y: 200), cards: [card], now: 1.10 + Double(i) / 30.0)[id]!
            slowPeak = min(slowPeak, o.breezeAngle)
        }

        // Fast flick: 80pt in 0.0333s => 2400 pt/s
        let fastSwipe = peakForSwipe(dxPerStep: 80, dt: 1.0 / 30.0, steps: 65)
        try check(slowPeak < -1.5 && abs(slowPeak) < abs(fastSwipe.minAngle),
                  "Fast swipe (\(fastSwipe.minAngle)°) swings wider than slow swipe (\(slowPeak)°)")
        try check(abs(fastSwipe.minAngle) <= 7.2 && fastSwipe.maxAngle > 0.2,
                  "Fast swipe stays within soft cap (<=7.2°) and rebounds past zero (rebound=\(fastSwipe.maxAngle))")
        try check(fastSwipe.final.breezeAngle == 0,
                  "Damped breeze settles back to 0° after oscillation")

        // Right-to-left swipe: positive peak
        var rtlEngine = CardMotionEngine()
        _ = rtlEngine.step(mouseInPanel: CGPoint(x: 460, y: 76), cards: [card], now: 1.0)
        _ = rtlEngine.step(mouseInPanel: CGPoint(x: 420, y: 76), cards: [card], now: 1.033) // -40pt => -1200 pt/s
        var rtlMax = 0.0
        for i in 1...15 {
            let o = rtlEngine.step(mouseInPanel: CGPoint(x: 420, y: 200), cards: [card], now: 1.033 + Double(i) / 30.0)[id]!
            rtlMax = max(rtlMax, o.breezeAngle)
        }
        try check(rtlMax > 3.5 && rtlMax <= 7.2,
                  "Right-to-left swipe produces positive breezeAngle (leftward bottom swing, peak=\(rtlMax))")
    }

    // MARK: 4. Neighbor Delayed Tail Waves & Boundary Safety

    func testNeighborTailWavesAndBoundaries() throws {
        let c0 = CardMotionInput(id: UUID(), rect: CGRect(x: 100, y: 20, width: 140, height: 112), isSuppressed: false)
        let c1 = CardMotionInput(id: UUID(), rect: CGRect(x: 264, y: 20, width: 140, height: 112), isSuppressed: false)
        let c2 = CardMotionInput(id: UUID(), rect: CGRect(x: 428, y: 20, width: 140, height: 112), isSuppressed: false)
        let cards = [c0, c1, c2]

        var engine = CardMotionEngine()
        // Swipe left-to-right across c0 only (entering c0 at x=120, stopping before c1 at x=230)
        _ = engine.step(mouseInPanel: CGPoint(x: 80, y: 76), cards: cards, now: 1.00)
        _ = engine.step(mouseInPanel: CGPoint(x: 160, y: 76), cards: cards, now: 1.04) // +80pt / 0.04s = 2000 pt/s

        let early = engine.step(mouseInPanel: CGPoint(x: 160, y: 200), cards: cards, now: 1.07)
        try check(early[c0.id]!.breezeAngle < -0.5 && early[c1.id]!.breezeAngle == 0 && early[c2.id]!.breezeAngle == 0,
                  "Neighbor c1 waits for tail delay before swinging")

        var c0Peak = 0.0
        var c1Peak = 0.0
        var c2Peak = 0.0
        for i in 1...25 {
            let out = engine.step(mouseInPanel: CGPoint(x: 160, y: 200), cards: cards, now: 1.07 + Double(i) / 30.0)
            c0Peak = min(c0Peak, out[c0.id]!.breezeAngle)
            c1Peak = min(c1Peak, out[c1.id]!.breezeAngle)
            c2Peak = min(c2Peak, out[c2.id]!.breezeAngle)
        }
        try check(c1Peak < -1.0 && abs(c1Peak) < abs(c0Peak) * 0.6,
                  "Downwind neighbor c1 receives lighter delayed tail wave (c0=\(c0Peak), c1=\(c1Peak))")
        try check(c2Peak == 0, "Non-adjacent card c2 stays unaffected by c0 tail wave")

        // Middle card swipe: downwind neighbor gets stronger wave than upwind neighbor.
        var midEngine = CardMotionEngine()
        _ = midEngine.step(mouseInPanel: CGPoint(x: 250, y: 76), cards: cards, now: 1.00)
        _ = midEngine.step(mouseInPanel: CGPoint(x: 320, y: 76), cards: cards, now: 1.04) // hits c1 only
        var leftPeak = 0.0
        var rightPeak = 0.0
        for i in 1...25 {
            let out = midEngine.step(mouseInPanel: CGPoint(x: 320, y: 200), cards: cards, now: 1.04 + Double(i) / 30.0)
            leftPeak = min(leftPeak, out[c0.id]!.breezeAngle)
            rightPeak = min(rightPeak, out[c2.id]!.breezeAngle)
        }
        try check(rightPeak < -1.0 && leftPeak < -0.3 && abs(rightPeak) > abs(leftPeak),
                  "Downwind neighbor gets stronger tail wave than upwind neighbor (downwind=\(rightPeak), upwind=\(leftPeak))")

        // Suppressed neighbor must not receive tail wave.
        let supCards = [c0, CardMotionInput(id: c1.id, rect: c1.rect, isSuppressed: true), c2]
        var supEngine = CardMotionEngine()
        _ = supEngine.step(mouseInPanel: CGPoint(x: 80, y: 76), cards: supCards, now: 1.00)
        _ = supEngine.step(mouseInPanel: CGPoint(x: 160, y: 76), cards: supCards, now: 1.04)
        var supC1Peak = 0.0
        for i in 1...15 {
            let out = supEngine.step(mouseInPanel: CGPoint(x: 160, y: 200), cards: supCards, now: 1.04 + Double(i) / 30.0)
            supC1Peak = min(supC1Peak, out[c1.id]!.breezeAngle)
        }
        try check(supC1Peak == 0, "Suppressed neighbor skips delayed tail wave")

        // Single-card line boundary safety.
        var singleEngine = CardMotionEngine()
        _ = singleEngine.step(mouseInPanel: CGPoint(x: 80, y: 76), cards: [c0], now: 1.0)
        let singleOut = singleEngine.step(mouseInPanel: CGPoint(x: 160, y: 76), cards: [c0], now: 1.04)
        try check(singleOut.count == 1, "Single-card boundary handles swipes safely without neighbors")

        // Continuous sweep across c0 -> c1 -> c2 remains bounded.
        var sweepEngine = CardMotionEngine()
        _ = sweepEngine.step(mouseInPanel: CGPoint(x: 60, y: 76), cards: cards, now: 1.00)
        _ = sweepEngine.step(mouseInPanel: CGPoint(x: 180, y: 76), cards: cards, now: 1.033)
        _ = sweepEngine.step(mouseInPanel: CGPoint(x: 340, y: 76), cards: cards, now: 1.066)
        _ = sweepEngine.step(mouseInPanel: CGPoint(x: 500, y: 76), cards: cards, now: 1.100)
        var maxSweepAngle = 0.0
        for i in 1...25 {
            let out = sweepEngine.step(mouseInPanel: CGPoint(x: 620, y: 76), cards: cards, now: 1.100 + Double(i) / 30.0)
            for c in cards {
                maxSweepAngle = max(maxSweepAngle, abs(out[c.id]!.breezeAngle))
            }
        }
        try check(maxSweepAngle <= 7.2,
                  "Continuous sweep stays within maxBreezeDegrees (maxAngle=\(maxSweepAngle))")
    }

    // MARK: 5. Edge Jitter & Cooldown

    func testEdgeJitterAndCooldown() throws {
        let id = UUID()
        let card = CardMotionInput(id: id, rect: CGRect(x: 300, y: 20, width: 150, height: 112), isSuppressed: false)
        var engine = CardMotionEngine()

        // Tiny 1.5pt edge jitter back and forth
        var t: TimeInterval = 1.0
        _ = engine.step(mouseInPanel: CGPoint(x: 299.0, y: 76), cards: [card], now: t)
        for i in 1...10 {
            t += 1.0 / 30.0
            let x: CGFloat = i.isMultiple(of: 2) ? 299.0 : 300.5
            let o = engine.step(mouseInPanel: CGPoint(x: x, y: 76), cards: [card], now: t)[id]!
            try check(o.breezeAngle == 0, "1.5pt edge jitter never triggers breeze")
        }

        // Cooldown prevents re-trigger within 210ms
        _ = engine.step(mouseInPanel: CGPoint(x: 260, y: 76), cards: [card], now: 2.00)
        _ = engine.step(mouseInPanel: CGPoint(x: 330, y: 76), cards: [card], now: 2.03) // hit 1
        _ = engine.step(mouseInPanel: CGPoint(x: 330, y: 76), cards: [card], now: 2.06)
        let vAfterFirst = engine.states[id]!.breezeVelocity
        // Re-cross edge at 2.12s (inside 210ms cooldown)
        _ = engine.step(mouseInPanel: CGPoint(x: 260, y: 76), cards: [card], now: 2.09)
        _ = engine.step(mouseInPanel: CGPoint(x: 330, y: 76), cards: [card], now: 2.12)
        try check(engine.states[id]!.lastDirectHitTime == 2.03,
                  "Re-crossing within 210ms cooldown is ignored")
        _ = vAfterFirst

        // Crossing again after cooldown (>= 2.25s) updates lastDirectHitTime
        _ = engine.step(mouseInPanel: CGPoint(x: 260, y: 76), cards: [card], now: 2.15)
        _ = engine.step(mouseInPanel: CGPoint(x: 260, y: 76), cards: [card], now: 2.24)
        _ = engine.step(mouseInPanel: CGPoint(x: 330, y: 76), cards: [card], now: 2.27)
        try check(engine.states[id]!.lastDirectHitTime == 2.27,
                  "Crossing after cooldown expires triggers cleanly")
    }

    // MARK: 6. Hover Stillness & Suppression Convergence

    func testStabilityAndSuppression() throws {
        let id = UUID()
        let rect = CGRect(x: 300, y: 20, width: 150, height: 112)
        let normalCard = CardMotionInput(id: id, rect: rect, isSuppressed: false)
        let suppressedCard = CardMotionInput(id: id, rect: rect, isSuppressed: true)

        var engine = CardMotionEngine()
        // Tilt card first with mouse outside, then move onto card edge (offset from center) and rest steady.
        var t: TimeInterval = 1.0
        for _ in 0..<10 {
            _ = engine.step(mouseInPanel: CGPoint(x: 700, y: 400), cards: [normalCard], now: t)
            t += 1.0 / 30.0
        }
        // Rest near top-left corner of card (dx = -60, dy = -40)
        for _ in 0..<25 {
            _ = engine.step(mouseInPanel: CGPoint(x: 315, y: 35), cards: [normalCard], now: t)
            t += 1.0 / 30.0
        }
        let settledOut = engine.step(mouseInPanel: CGPoint(x: 315, y: 35), cards: [normalCard], now: t)[id]!
        try check(abs(settledOut.pitch) < 0.05 && abs(settledOut.yaw) < 0.05,
                  "Hovering stationary on card flattens 3D tilt to ~0° (pitch=\(settledOut.pitch), yaw=\(settledOut.yaw))")

        // Slowly sliding toward corner button keeps settled card steady.
        t += 0.1
        let slowAim = engine.step(mouseInPanel: CGPoint(x: 312, y: 32), cards: [normalCard], now: t)[id]!
        try check(abs(slowAim.pitch) < 0.05 && abs(slowAim.yaw) < 0.05,
                  "Slow aiming inside settled card keeps 3D tilt steady at 0°")

        // Suppression (pressed/dragging/held) rapidly levels both 3D and 2D swing.
        var supEngine = CardMotionEngine()
        _ = supEngine.step(mouseInPanel: CGPoint(x: 240, y: 76), cards: [normalCard], now: 1.00)
        _ = supEngine.step(mouseInPanel: CGPoint(x: 340, y: 76), cards: [normalCard], now: 1.033)
        for i in 1...4 {
            _ = supEngine.step(mouseInPanel: CGPoint(x: 800, y: 400), cards: [normalCard], now: 1.033 + Double(i) / 30.0)
        }
        var supOut = CardMotionOutput.zero
        for i in 1...15 {
            supOut = supEngine.step(mouseInPanel: CGPoint(x: 800, y: 400), cards: [suppressedCard], now: 1.2 + Double(i) / 30.0)[id]!
        }
        try check(abs(supOut.pitch) < 0.05 && abs(supOut.yaw) < 0.05 && abs(supOut.breezeAngle) < 0.05,
                  "Suppressed card (pressed/dragging/held) converges to 0° (out=\(supOut))")

        // Global suppression (menu open) freezes and converges.
        var menuEngine = CardMotionEngine()
        _ = menuEngine.step(mouseInPanel: CGPoint(x: 800, y: 400), cards: [normalCard], now: 1.0)
        for i in 1...20 {
            supOut = menuEngine.step(mouseInPanel: CGPoint(x: 800, y: 400), cards: [normalCard], globalSuppressed: true, now: 1.0 + Double(i) / 30.0)[id]!
        }
        try check(abs(supOut.pitch) < 0.05 && abs(supOut.yaw) < 0.05 && abs(supOut.breezeAngle) == 0,
                  "Menu-open global suppression converges cards to 0°")
    }

    // MARK: 7. Reduce Motion, Reset & Zero-Churn Stationary Invariant

    func testReduceMotionResetAndZeroChurn() throws {
        let motionState = CardMotionState()
        let id = UUID()
        let card = CardMotionInput(id: id, rect: CGRect(x: 300, y: 20, width: 150, height: 112), isSuppressed: false)
        let itemState = motionState.card(for: id)

        var notifications = 0
        let cancellable = itemState.objectWillChange.sink { _ in notifications += 1 }
        defer { cancellable.cancel() }

        motionState.step(mouseInPanel: CGPoint(x: 240, y: 76), cards: [card], now: 1.0)
        motionState.step(mouseInPanel: CGPoint(x: 340, y: 76), cards: [card], now: 1.033)
        for i in 1...4 {
            motionState.step(mouseInPanel: CGPoint(x: 900, y: 500), cards: [card], now: 1.033 + Double(i) / 30.0)
        }
        try check(abs(itemState.yaw) > 0.5 || abs(itemState.breezeAngle) > 0.5,
                  "Active motion produces non-zero state before disable/reset")

        // Reduce Motion immediately zeroes state and stops updates.
        motionState.setDisabled(true)
        try check(itemState.pitch == 0 && itemState.yaw == 0 && itemState.breezeAngle == 0 && !motionState.needsTick,
                  "Reduce Motion immediately zeroes angles and clears needsTick")

        let countWhileDisabled = notifications
        let published = motionState.step(mouseInPanel: CGPoint(x: 1200, y: 600), cards: [card], now: 2.0)
        try check(published == 0 && notifications == countWhileDisabled,
                  "Disabled motion produces zero SwiftUI objectWillChange notifications")

        // Re-enable and run until settled, then verify zero-churn invariant.
        motionState.setDisabled(false)
        var t: TimeInterval = 3.0
        for _ in 0..<80 {
            motionState.step(mouseInPanel: CGPoint(x: 900, y: 500), cards: [card], now: t)
            t += 1.0 / 30.0
        }
        try check(!motionState.needsTick, "Motion settles to needsTick == false when mouse is stationary")

        let beforeIdle = notifications
        for _ in 0..<10 {
            let p = motionState.step(mouseInPanel: CGPoint(x: 900, y: 500), cards: [card], now: t)
            t += 1.0 / 30.0
            try check(p == 0, "Settled stationary tick publishes 0 changes")
        }
        try check(notifications == beforeIdle, "Settled stationary loop triggers zero objectWillChange notifications")

        // Reset (panel hidden) zeroes active state while preserving mounted CardMotionItemState identity.
        let hostState = motionState.card(for: id)
        motionState.step(mouseInPanel: CGPoint(x: 200, y: 50), cards: [card], now: t)
        motionState.reset()
        try check(hostState.pitch == 0 && hostState.yaw == 0 && hostState.breezeAngle == 0 && !motionState.needsTick,
                  "Reset on hide zeroes angles and clears needsTick")

        var tAfterReset = t + 0.05
        motionState.step(mouseInPanel: CGPoint(x: 240, y: 76), cards: [card], now: tAfterReset)
        tAfterReset += 0.033
        motionState.step(mouseInPanel: CGPoint(x: 340, y: 76), cards: [card], now: tAfterReset)
        for _ in 0..<4 {
            tAfterReset += 1.0 / 30.0
            motionState.step(mouseInPanel: CGPoint(x: 900, y: 500), cards: [card], now: tAfterReset)
        }
        try check(abs(hostState.yaw) > 0.5 && abs(hostState.breezeAngle) > 0.5,
                  "Mounted CardMotionItemState identity survives reset() and receives subsequent 3D/2D updates (yaw=\(hostState.yaw), breeze=\(hostState.breezeAngle))")
    }

    // MARK: 8. LineView + HitRectsKey Stability & Gust Compatibility

    func testLiveLineViewHitRectStability() throws {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)

        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 10
        line.visibleCount = 8
        line.revealed = true

        try FileManager.default.createDirectory(at: NoteFolder.url, withIntermediateDirectories: true)
        let noteURL = NoteFolder.url.appendingPathComponent("motion-note-\(UUID().uuidString).txt")
        let linkURL = NoteFolder.url.appendingPathComponent("motion-link-\(UUID().uuidString).txt")
        try "Motion Note\nLine body".write(to: noteURL, atomically: true, encoding: .utf8)
        try "https://clipline.app/guide".write(to: linkURL, atomically: true, encoding: .utf8)
        let folderURL = root.appendingPathComponent("MotionFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: noteURL)
            try? FileManager.default.removeItem(at: linkURL)
        }

        let u1 = try png("one.png", red: 0.2)
        let u2 = try png("two.png", red: 0.7)
        _ = line.hang(u1)
        _ = line.hang(u2)
        _ = line.hang(noteURL)
        _ = line.hang(linkURL)
        _ = line.hang(folderURL)
        _ = line.hangSecret("motion-secret", for: 30)
        for item in line.items { line.markArrived(item.id) }

        let motionState = CardMotionState()
        let w = NSWindow(contentRect: NSRect(x: 80, y: 200, width: 1120, height: Layout.panelHeight),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: LineView(line: line, motion: motionState))
        w.orderFront(nil)
        self.window = w
        pump(0.45)

        try check(line.hitRects.count == 6, "Live LineView populates hitRects for all 6 card types")
        for (idx, item) in line.shown.enumerated() {
            let expectedSize = PeggedView.cardSize(for: item)
            let expectedX = Layout.x(index: idx, count: line.shown.count, width: 1120,
                                     visible: line.visibleCount, scroll: line.scroll, pinned: line.pinnedLead)
            let expectedMinY = Layout.ropeY(x: expectedX, width: 1120) - Layout.pinAbove + PeggedView.cardOffsetBelowTop
            let actual = line.hitRects[item.id]!
            try check(abs(actual.width - expectedSize.width) < 0.5
                      && abs(actual.height - expectedSize.height) < 0.5
                      && abs(actual.minY - expectedMinY) < 0.5,
                      "Static hitRect matches cardSize and shifts down by cardOffsetBelowTop excluding clothespin (actual=\(actual), expectedSize=\(expectedSize), expectedMinY=\(expectedMinY))")
        }
        let initialVersion = line.hitRectsVersion
        let initialRects = line.hitRects

        let inputs = line.shown.compactMap { item -> CardMotionInput? in
            guard let rect = line.hitRects[item.id] else { return nil }
            return CardMotionInput(id: item.id, rect: rect, isSuppressed: false)
        }
        var t: TimeInterval = 1.0
        for i in 0..<24 {
            let mx = CGFloat(100 + i * 32)
            motionState.step(mouseInPanel: CGPoint(x: mx, y: 76), cards: inputs, now: t)
            t += 1.0 / 30.0
            pump(0.015)
        }

        try check(line.hitRectsVersion == initialVersion && line.hitRects == initialRects,
                  "Active 3D tilt and 2D swipe breeze do not jitter hitRects or increment hitRectsVersion")

        let firstID = line.items[0].id
        try check(abs(motionState.card(for: firstID).yaw) > 0.1 || abs(motionState.card(for: firstID).breezeAngle) > 0.1,
                  "Motion state actively drove live LineView card angles")

        // Existing gust/copy feedback still integrates cleanly without breaking hitRects.
        let genBefore = line.copyGeneration
        line.copy(firstID)
        pump(0.05)
        let genAfterFirst = line.copyGeneration
        try check(line.copiedIDs.contains(firstID)
                  && genAfterFirst == genBefore + 1
                  && line.hitRectsVersion == initialVersion,
                  "Copy feedback composes with CardMotionHost without disturbing hitRects")
        line.copy(firstID)
        pump(0.32)
        try check(line.copiedIDs.contains(firstID)
                  && line.copyGeneration == genAfterFirst + 1
                  && line.hitRectsVersion == initialVersion,
                  "Rapid re-click replays copy feedback token without disturbing hitRects")
        w.orderOut(nil)
    }

    // MARK: 9. In-app CardMotionPreference Integration

    func testCardMotionPreferenceAndCombinedDisableGate() throws {
        UserDefaults.standard.removeObject(forKey: "cardMotionOff")
        defer { UserDefaults.standard.removeObject(forKey: "cardMotionOff") }

        try check(CardMotionPreference.isEnabled == true, "CardMotionPreference defaults to enabled")
        try check(AppDelegate.isCardMotionDisabled == AppDelegate.reducesMotion,
                  "Combined motion gate matches system Reduce Motion when in-app toggle is enabled")

        CardMotionPreference.isEnabled = false
        try check(CardMotionPreference.isEnabled == false && AppDelegate.isCardMotionDisabled == true,
                  "Disabling CardMotionPreference disables card motion regardless of system setting")

        CardMotionPreference.isEnabled = true
        try check(CardMotionPreference.isEnabled == true && AppDelegate.isCardMotionDisabled == AppDelegate.reducesMotion,
                  "Re-enabling CardMotionPreference restores effective card motion state")
    }

    // MARK: 10. Hanging Copy Tag Typography & Rendering

    func testCopiedHangingTagTypographyAndRendering() throws {
        try check(CopiedTagTypography.layoutMode(for: "已复制") == .stackedCJK
                  && CopiedTagTypography.layoutMode(for: "복사됨") == .stackedCJK,
                  "Short CJK and Hangul copy strings use stacked vertical layout")
        for nonStacked in ["Copied", "コピーしました", "Copiado", "Copié", "Скопировано", "Αντιγράφηκε", "कॉपी हो गया"] {
            try check(CopiedTagTypography.layoutMode(for: nonStacked) == .rotatedVertical,
                      "Latin/Kana/Cyrillic/long string '\(nonStacked)' uses rotated vertical layout")
        }

        for (label, scheme, scale) in [
            ("已复制", ColorScheme.light, CGFloat(1.0)),
            ("已复制", ColorScheme.dark, CGFloat(0.8)),
            ("Copied", ColorScheme.light, CGFloat(1.35)),
            ("Скопировано", ColorScheme.dark, CGFloat(1.0)),
        ] {
            let tag = CopiedHangingTag(copyTrigger: 1, reduceMotion: true, scale: scale, text: label)
                .environment(\.colorScheme, scheme)
                .padding(6)
            let renderer = ImageRenderer(content: tag)
            renderer.scale = 2.0
            let cg = renderer.cgImage
            try check(cg != nil && (cg?.width ?? 0) > 20 && (cg?.height ?? 0) > (cg?.width ?? 0),
                      "CopiedHangingTag renders slender vertical tag for '\(label)' (scheme=\(scheme), scale=\(scale), size=\(cg?.width ?? 0)x\(cg?.height ?? 0))")
        }
    }

    // MARK: 11. Rope-Tethered Tag Anchoring

    func testCopiedHangingTagRopeAnchoring() throws {
        for width in [CGFloat(960), CGFloat(1440)] {
            for scale in [CGFloat(0.8), CGFloat(1.0), CGFloat(1.35)] {
                let tagWidth = CopiedHangingTag.tagWidth(scale: scale)
                for cardWidth in [CGFloat(100), CGFloat(150), CGFloat(202)] {
                    for cardX in [width * 0.22, width * 0.50, width * 0.78] {
                        let anchor = Layout.copiedTagAnchor(
                            cardX: cardX,
                            cardWidth: cardWidth,
                            width: width,
                            scale: scale
                        )
                        let expectedY = Layout.ropeY(x: anchor.x, width: width)
                        try check(abs(anchor.y - expectedY) < 0.0001,
                                  "Tag anchor y (\(anchor.y)) matches rope parabola Layout.ropeY(x: \(anchor.x), width: \(width)) = \(expectedY)")

                        let cardRight = cardX + cardWidth / 2
                        let tagLeft = anchor.x - tagWidth / 2
                        try check(anchor.x > cardRight && tagLeft >= cardRight - 4.0 * scale,
                                  "Tag anchor sits past card right edge and clears Pin corner button (anchor.x=\(anchor.x), cardRight=\(cardRight), tagLeft=\(tagLeft))")
                    }
                }
            }
        }

        // Verify scrolled card x updates anchor along the rope curve rather than keeping card center ropeY.
        let width: CGFloat = 1440
        let scrollOffset: CGFloat = -120
        let cardX = Layout.x(index: 1, count: 4, width: width, visible: 4, scroll: scrollOffset)
        let cardWidth: CGFloat = 150
        let anchor = Layout.copiedTagAnchor(cardX: cardX, cardWidth: cardWidth, width: width, scale: 1.0)
        try check(abs(anchor.y - Layout.ropeY(x: anchor.x, width: width)) < 0.0001
                  && abs(anchor.y - Layout.ropeY(x: cardX, width: width)) > 0.1,
                  "Scrolled off-center tag tracks rope parabola at tagX instead of card center x")
    }

    func runAll() throws {
        Inbox.useIsolatedFoldersForTesting(folder: root.appendingPathComponent("inbox", isDirectory: true))
        defer { Inbox.resetTestingOverrides() }
        try testRenderedSwiftUISigns()
        try testFullScreen3DBounds()
        try testSwipeSpeedMappingAndOscillation()
        try testNeighborTailWavesAndBoundaries()
        try testEdgeJitterAndCooldown()
        try testStabilityAndSuppression()
        try testReduceMotionResetAndZeroChurn()
        try testLiveLineViewHitRectStability()
        try testCardMotionPreferenceAndCombinedDisableGate()
        try testCopiedHangingTagTypographyAndRendering()
        try testCopiedHangingTagRopeAnchoring()
    }
}

@main
enum MotionTestMain {
    @MainActor static func main() {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory())
            .appendingPathComponent("motion-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let checks = MotionChecks(root: root)
        do {
            try checks.runAll()
            print("ALL \(checks.passed) MOTION CHECKS PASSED")
        } catch {
            fputs("MOTION CHECK FAILED: \(error)\n", stderr)
            exit(1)
        }
    }
}
