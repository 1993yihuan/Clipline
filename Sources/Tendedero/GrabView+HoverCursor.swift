import AppKit

extension GrabView {
    static var pendingCursorReinforcementCountForTesting: Int {
        cursorReinforcementWorkItems.count
    }

    var isEligibleForActiveHover: Bool {
        guard isHovered, effectiveHitTestingEnabled, !isAnyDragScrolling() else { return false }
        if let window {
            return window.isVisible && !window.ignoresMouseEvents
        }
        return true
    }

    static var activeHoveredViewCount: Int {
        activeHoverViews.allObjects.filter(\.isEligibleForActiveHover).count
    }

    static var isPointingHandCursorActive: Bool {
        hasAppliedPointingHandCursor
    }

    static func resetHoverCursorStateForTesting() {
        for view in activeHoverViews.allObjects {
            view.isHovered = false
            view.hoveredCorner = nil
            view.lastNotifiedHovered = false
            view.lastNotifiedHoveredCorner = nil
        }
        activeHoverViews.removeAllObjects()
        isDragging = false
        isShowingMenu = false
        cancelCursorReinforcement()
        if hasAppliedPointingHandCursor || NSCursor.current == NSCursor.pointingHand {
            NSCursor.arrow.set()
        }
        hasAppliedPointingHandCursor = false
        pointingHandApplyCountForTesting = 0
    }

    func updateActiveHoverRegistry() {
        if isEligibleForActiveHover {
            if !Self.activeHoverViews.contains(self) {
                Self.activeHoverViews.add(self)
            }
        } else {
            Self.activeHoverViews.remove(self)
        }
    }

    private static func pruneInactiveHoverViews() {
        for view in activeHoverViews.allObjects where !view.isEligibleForActiveHover {
            activeHoverViews.remove(view)
        }
    }

    private static func applyPointingHandCursor() {
        NSCursor.pointingHand.set()
        hasAppliedPointingHandCursor = true
        pointingHandApplyCountForTesting &+= 1
    }

    static func cancelCursorReinforcement() {
        cursorReinforcementGeneration &+= 1
        for item in cursorReinforcementWorkItems.values {
            item.cancel()
        }
        cursorReinforcementWorkItems.removeAll()
    }

    private static func scheduleCursorReinforcement() {
        cancelCursorReinforcement()
        let generation = cursorReinforcementGeneration
        for delay in cursorReinforcementDelays {
            let token = UUID()
            let workItem = DispatchWorkItem {
                MainActor.assumeIsolated {
                    cursorReinforcementWorkItems.removeValue(forKey: token)
                    guard cursorReinforcementGeneration == generation else { return }
                    pruneInactiveHoverViews()
                    let hasHover = activeHoverViews.allObjects.contains(where: \.isEligibleForActiveHover)
                    if !hasHover || isDragging || isShowingMenu {
                        syncCursor()
                        return
                    }
                    guard !NSApp.isActive else { return }
                    applyPointingHandCursor()
                }
            }
            cursorReinforcementWorkItems[token] = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    static func syncCursor() {
        pruneInactiveHoverViews()
        let hasHover = activeHoverViews.allObjects.contains(where: \.isEligibleForActiveHover)
        if hasHover && !isDragging && !isShowingMenu {
            BackgroundCursor.enable()
            // While inactive, the foreground app can overwrite the WindowServer
            // cursor without updating NSCursor.current in our process.
            if !hasAppliedPointingHandCursor || NSCursor.current != NSCursor.pointingHand || !NSApp.isActive {
                applyPointingHandCursor()
            }
            if !NSApp.isActive {
                scheduleCursorReinforcement()
            } else {
                cancelCursorReinforcement()
            }
            return
        }
        cancelCursorReinforcement()
        if hasAppliedPointingHandCursor || NSCursor.current == NSCursor.pointingHand {
            NSCursor.arrow.set()
            hasAppliedPointingHandCursor = false
        }
    }

    func deliverHoverCallbacksIfNeeded() {
        if lastNotifiedHovered != isHovered {
            lastNotifiedHovered = isHovered
            onHoverChange(isHovered)
        }
        if lastNotifiedHoveredCorner != hoveredCorner {
            lastNotifiedHoveredCorner = hoveredCorner
            onHoveredCornerChange(hoveredCorner)
        }
    }

    func setHoverState(hovered: Bool, hoveredCorner: CornerButton?, deferStateUpdate: Bool = false, syncCursor: Bool = true) {
        let effectiveHovered = hovered && effectiveHitTestingEnabled
        let effectiveCorner: CornerButton?
        if effectiveHovered, let hoveredCorner, cornerRect(for: hoveredCorner) != nil {
            effectiveCorner = hoveredCorner
        } else {
            effectiveCorner = nil
        }
        let changed = isHovered != effectiveHovered || self.hoveredCorner != effectiveCorner
        isHovered = effectiveHovered
        self.hoveredCorner = effectiveCorner

        updateActiveHoverRegistry()
        if syncCursor && (changed || isEligibleForActiveHover) {
            Self.syncCursor()
        }

        guard changed else { return }
        if deferStateUpdate {
            DispatchQueue.main.async { [weak self] in
                self?.deliverHoverCallbacksIfNeeded()
            }
        } else {
            deliverHoverCallbacksIfNeeded()
        }
    }

    func revalidateHoveredCorner() {
        guard let current = hoveredCorner else { return }
        let stillEnabled = (current == .leading && hasLeadingCorner) || (current == .trailing && hasTrailingCorner)
        if !stillEnabled {
            setHoverState(hovered: isHovered, hoveredCorner: nil, deferStateUpdate: window != nil)
        }
    }

    func clearHoverForRelayout() {
        pressedCorner = nil
        setHoverState(hovered: false, hoveredCorner: nil, deferStateUpdate: window != nil)
    }

    func pointerLocationInBounds() -> NSPoint? {
        guard effectiveHitTestingEnabled,
              !isAnyDragScrolling(),
              let window,
              window.isVisible,
              !window.ignoresMouseEvents else { return nil }
        let screenPoint = NSEvent.mouseLocation
        guard window.frame.contains(screenPoint) else { return nil }
        let localPoint = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        return bounds.contains(localPoint) ? localPoint : nil
    }

    func syncHover(atScreenPoint screenPoint: NSPoint, syncCursor: Bool = true) {
        guard effectiveHitTestingEnabled,
              !isAnyDragScrolling(),
              let window,
              window.isVisible,
              !window.ignoresMouseEvents else {
            setHoverState(hovered: false, hoveredCorner: nil, syncCursor: syncCursor)
            return
        }
        let localPoint = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let inside = bounds.contains(localPoint)
        setHoverState(hovered: inside, hoveredCorner: inside ? cornerButton(at: localPoint) : nil, syncCursor: syncCursor)
    }
}
