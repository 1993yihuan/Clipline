import AppKit

/// A transparent strip along the top of the screen that floats over every
/// app and every Space except full screen ones, never takes focus, and lets clicks pass through
/// everywhere except over the photos.
final class LinePanel: NSPanel {
    enum RevealFallbackAction {
        case copy(UUID)
        case open(UUID)
        case toggleSelect(UUID)
        case hangBack(UUID)
        case press(UUID?)
        case clearSelection
    }

    struct RevealFallbackTarget {
        let id: UUID
        let isSecret: Bool
        let isHeld: Bool
        let isSelected: Bool
    }

    init(content: NSView) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        // Every Space, full screen ones included. Whether the line comes down
        // over a full screen app is up to the user, see FullScreen.showLineOver.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        contentView = content
    }

    /// Two-finger swipes and the scroll wheel, for moving along a long line.
    var onScroll: ((NSEvent) -> Void)?
    /// Resolves a visible card whose slide-down corridor contains a flipped panel point.
    var onRevealFallbackHit: ((CGPoint) -> RevealFallbackTarget?)?
    /// Dispatches click/selection actions when a reveal-corridor click misses GrabView.
    var onRevealFallbackAction: ((RevealFallbackAction) -> Void)?
    /// Gap left-drag panning hooks for scrollable lines.
    var canGapDragScroll: () -> Bool = { false }
    var onGapDragScrollBegin: () -> Bool = { false }
    var onGapDragScrollUpdate: (CGFloat) -> Void = { _ in }
    var onGapDragScrollEnd: () -> Void = {}
    var onCancelActiveDragScroll: () -> Void = {}

    private struct GapDragState {
        let start: NSPoint
        var last: NSPoint
        var active: Bool
    }

    private var pendingFallbackClick: (id: UUID, start: NSPoint)?
    private var consumedFallbackMouseUp = false
    private var gapDrag: GapDragState?

    static let gapDragThreshold: CGFloat = 4

    func resetRevealFallbackClick() {
        if pendingFallbackClick != nil {
            pendingFallbackClick = nil
            onRevealFallbackAction?(.press(nil))
        }
        consumedFallbackMouseUp = false
    }

    func syncGrabViewHovers(atScreenPoint screenPoint: NSPoint) {
        guard let contentView else { return }
        func walk(_ view: NSView) {
            if let grab = view as? GrabView {
                grab.syncHover(atScreenPoint: screenPoint, syncCursor: false)
            } else {
                for subview in view.subviews {
                    walk(subview)
                }
            }
        }
        walk(contentView)
        GrabView.syncCursor()
    }

    func resetGapDrag() {
        guard let drag = gapDrag else { return }
        gapDrag = nil
        if drag.active {
            onGapDragScrollEnd()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .scrollWheel:
            if let onScroll {
                onScroll(event)
            } else {
                super.sendEvent(event)
            }
        case .leftMouseDown:
            if hitsGrabView(at: event.locationInWindow) {
                resetRevealFallbackClick()
                resetGapDrag()
                super.sendEvent(event)
                return
            }
            if handleRevealFallbackMouseDown(event) {
                resetGapDrag()
                return
            }
            if handleGapDragMouseDown(event) { return }
            super.sendEvent(event)
        case .leftMouseDragged:
            if handleRevealFallbackMouseDragged(event) { return }
            if handleGapDragMouseDragged(event) { return }
            super.sendEvent(event)
        case .leftMouseUp:
            if handleRevealFallbackMouseUp(event) { return }
            if handleGapDragMouseUp(event) { return }
            super.sendEvent(event)
        case .rightMouseDown:
            resetRevealFallbackClick()
            resetGapDrag()
            onCancelActiveDragScroll()
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }

    private func hitsGrabView(at windowPoint: NSPoint) -> Bool {
        guard let contentView else { return false }
        let point = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
        var hit = contentView.hitTest(point)
        while let view = hit {
            if view is GrabView { return true }
            hit = view.superview
        }
        return false
    }

    private func handleRevealFallbackMouseDown(_ event: NSEvent) -> Bool {
        guard let onRevealFallbackHit, let onRevealFallbackAction else { return false }
        if hitsGrabView(at: event.locationInWindow) {
            resetRevealFallbackClick()
            return false
        }
        let flipped = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
        guard let target = onRevealFallbackHit(flipped) else {
            resetRevealFallbackClick()
            return false
        }
        if event.modifierFlags.contains(.shift) {
            if !target.isHeld && !target.isSecret {
                onRevealFallbackAction(.toggleSelect(target.id))
            }
            consumedFallbackMouseUp = true
            return true
        }
        if !target.isSelected {
            onRevealFallbackAction(.clearSelection)
        }
        if target.isHeld {
            onRevealFallbackAction(.hangBack(target.id))
            consumedFallbackMouseUp = true
            return true
        }
        if event.clickCount == 2 {
            onRevealFallbackAction(target.isSecret ? .copy(target.id) : .open(target.id))
            consumedFallbackMouseUp = true
            return true
        }
        if event.clickCount > 2 {
            consumedFallbackMouseUp = true
            return true
        }
        pendingFallbackClick = (id: target.id, start: event.locationInWindow)
        consumedFallbackMouseUp = false
        onRevealFallbackAction(.press(target.id))
        return true
    }

    private func handleRevealFallbackMouseDragged(_ event: NSEvent) -> Bool {
        if consumedFallbackMouseUp { return true }
        guard let pending = pendingFallbackClick else { return false }
        let dist = hypot(event.locationInWindow.x - pending.start.x, event.locationInWindow.y - pending.start.y)
        if dist > GrabView.dragThreshold {
            pendingFallbackClick = nil
            consumedFallbackMouseUp = true
            onRevealFallbackAction?(.press(nil))
        }
        return true
    }

    private func handleRevealFallbackMouseUp(_ event: NSEvent) -> Bool {
        if consumedFallbackMouseUp {
            consumedFallbackMouseUp = false
            return true
        }
        guard let pending = pendingFallbackClick else { return false }
        pendingFallbackClick = nil
        onRevealFallbackAction?(.press(nil))
        let dist = hypot(event.locationInWindow.x - pending.start.x, event.locationInWindow.y - pending.start.y)
        if dist <= GrabView.dragThreshold {
            onRevealFallbackAction?(.clearSelection)
            onRevealFallbackAction?(.copy(pending.id))
        }
        return true
    }

    private func handleGapDragMouseDown(_ event: NSEvent) -> Bool {
        guard canGapDragScroll() else {
            resetGapDrag()
            return false
        }
        gapDrag = GapDragState(start: event.locationInWindow, last: event.locationInWindow, active: false)
        return true
    }

    private func handleGapDragMouseDragged(_ event: NSEvent) -> Bool {
        guard var drag = gapDrag else { return false }
        guard canGapDragScroll() else {
            resetGapDrag()
            return true
        }
        let p = event.locationInWindow
        if !drag.active {
            let dist = hypot(p.x - drag.start.x, p.y - drag.start.y)
            guard dist > Self.gapDragThreshold else { return true }
            guard onGapDragScrollBegin() else {
                gapDrag = nil
                return true
            }
            drag.active = true
            let dx = p.x - drag.start.x
            drag.last = p
            gapDrag = drag
            onGapDragScrollUpdate(dx)
            return true
        }
        let dx = p.x - drag.last.x
        drag.last = p
        gapDrag = drag
        onGapDragScrollUpdate(dx)
        return true
    }

    private func handleGapDragMouseUp(_ event: NSEvent) -> Bool {
        guard let drag = gapDrag else { return false }
        gapDrag = nil
        if drag.active {
            onGapDragScrollEnd()
        }
        return true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The line hangs on the screen you are using, which is the one with the
    /// pointer: that is where you just took the screenshot.
    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens.first
    }

    func placeOnScreen(_ screen: NSScreen? = nil) {
        guard let visible = (screen ?? LinePanel.screenUnderPointer())?.visibleFrame else { return }
        let target = NSRect(x: visible.minX, y: visible.maxY - Layout.panelHeight,
                            width: visible.width, height: Layout.panelHeight)
        if frame != target { setFrame(target, display: true) }
    }
}
