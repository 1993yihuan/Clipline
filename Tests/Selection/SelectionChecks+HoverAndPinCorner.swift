import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
    func checkCardHoverCursorAndCornerBorder() throws {
        window?.orderOut(nil)
        GrabView.resetHoverCursorStateForTesting()
        defer { GrabView.resetHoverCursorStateForTesting() }

        func enterEvent(at point: NSPoint, windowNumber: Int = 0) -> NSEvent {
            NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: windowNumber, context: nil,
                                   eventNumber: 100, trackingNumber: 0, userData: nil)!
        }
        func moveEvent(at point: NSPoint, windowNumber: Int = 0) -> NSEvent {
            NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: windowNumber, context: nil,
                               eventNumber: 101, clickCount: 0, pressure: 0)!
        }
        func exitEvent(at point: NSPoint, windowNumber: Int = 0) -> NSEvent {
            NSEvent.enterExitEvent(with: .mouseExited, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: windowNumber, context: nil,
                                   eventNumber: 102, trackingNumber: 0, userData: nil)!
        }

        // 1. Single card hover, pointingHand cursor, and mutually exclusive corner hover transitions.
        let card = GrabView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        var hoverLog: [Bool] = []
        var cornerLog: [GrabView.CornerButton?] = []
        card.onHoverChange = { hoverLog.append($0) }
        card.onHoveredCornerChange = { cornerLog.append($0) }

        let centerPoint = NSPoint(x: 60, y: 45)
        let cornerPoint = NSPoint(x: 10, y: card.bounds.height - 10)
        let trailingPoint = NSPoint(x: card.bounds.width - 10, y: card.bounds.height - 10)
        let cornerEdgeInside = NSPoint(x: GrabView.crossHitSize - 1, y: card.bounds.height - GrabView.crossHitSize)
        let cornerEdgeOutside = NSPoint(x: GrabView.crossHitSize, y: card.bounds.height - 1)
        let trailingEdgeInside = NSPoint(x: card.bounds.width - GrabView.crossHitSize, y: card.bounds.height - GrabView.crossHitSize)
        let trailingEdgeOutside = NSPoint(x: card.bounds.width - GrabView.crossHitSize - 0.5, y: card.bounds.height - 1)

        try check(card.isInCross(point: cornerPoint)
                  && card.isInCross(point: cornerEdgeInside)
                  && !card.isInCross(point: cornerEdgeOutside)
                  && !card.isInCross(point: centerPoint)
                  && card.cornerButton(at: trailingPoint) == .trailing
                  && card.cornerButton(at: trailingEdgeInside) == .trailing
                  && card.cornerButton(at: trailingEdgeOutside) == nil,
                  "Leading and trailing corner geometry matches 26x26 top corner hit boxes")

        let narrowCard = GrabView(frame: NSRect(x: 0, y: 0, width: 40, height: 90))
        let narrowLeading = narrowCard.cornerRect(for: .leading)
        let narrowTrailing = narrowCard.cornerRect(for: .trailing)
        try check(narrowLeading != nil && narrowTrailing != nil
                  && narrowLeading!.maxX <= narrowTrailing!.minX
                  && !narrowLeading!.intersects(narrowTrailing!)
                  && narrowCard.cornerButton(at: NSPoint(x: 19, y: 80)) == .leading
                  && narrowCard.cornerButton(at: NSPoint(x: 20, y: 80)) == .trailing,
                  "Narrow card caps corner hit widths so leading and trailing hit boxes never overlap")

        card.mouseEntered(with: enterEvent(at: centerPoint))
        try check(card.isHovered && card.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Entering card center enables hover and pointingHand cursor without corner border")

        card.mouseMoved(with: moveEvent(at: cornerPoint))
        try check(card.isHovered && card.hoveredCorner == .leading
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Moving into top-left button activates leading corner border while keeping pointingHand cursor")

        card.mouseMoved(with: moveEvent(at: trailingPoint))
        try check(card.isHovered && card.hoveredCorner == .trailing
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Moving into top-right button switches border exclusively to trailing corner")

        card.mouseMoved(with: moveEvent(at: centerPoint))
        try check(card.isHovered && card.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Moving out of corner buttons onto card body clears hoveredCorner while keeping pointingHand cursor")

        card.mouseExited(with: exitEvent(at: NSPoint(x: 160, y: 45)))
        try check(!card.isHovered && card.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Exiting card clears hover, hoveredCorner, and restores arrow cursor")

        // Entering directly inside the top-left button and exiting directly from it.
        card.mouseEntered(with: enterEvent(at: cornerPoint))
        try check(card.isHovered && card.hoveredCorner == .leading && GrabView.isPointingHandCursorActive,
                  "Entering directly on top-left corner activates both card hover and leading corner border")
        card.mouseExited(with: exitEvent(at: NSPoint(x: -10, y: card.bounds.height - 10)))
        try check(!card.isHovered && card.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Exiting directly from top-left corner clears both states and restores arrow cursor")
        try check(hoverLog == [true, false, true, false]
                  && cornerLog == [.leading, .trailing, nil, .leading, nil],
                  "Hover and mutually exclusive corner callbacks fire cleanly in exact sequence")

        // 2. Interleaved enter/exit across adjacent cards (B enter -> A exit) does not flicker cursor to arrow.
        let cardA = GrabView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        let cardB = GrabView(frame: NSRect(x: 140, y: 0, width: 120, height: 90))
        cardA.mouseEntered(with: enterEvent(at: NSPoint(x: 60, y: 45)))
        try check(GrabView.activeHoveredViewCount == 1 && GrabView.isPointingHandCursorActive,
                  "Card A enters hover and activates pointingHand cursor")
        cardB.mouseEntered(with: enterEvent(at: NSPoint(x: 200, y: 45)))
        try check(GrabView.activeHoveredViewCount == 2
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Card B enters before Card A exits")
        cardA.mouseExited(with: exitEvent(at: NSPoint(x: 130, y: 45)))
        try check(!cardA.isHovered && cardB.isHovered
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand,
                  "Card A exiting after Card B entered keeps pointingHand cursor active without flicker")
        cardB.mouseExited(with: exitEvent(at: NSPoint(x: 300, y: 45)))
        try check(!cardB.isHovered
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Exiting the last hovered card restores arrow cursor")

        // 3. Disabling hit testing, hiding/passing through window, and detaching from window clear hover, cornerHovering, and cursor.
        let hostWindow = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 220, height: 140),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        hostWindow.isReleasedWhenClosed = false
        let hostContainer = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 140))
        hostWindow.contentView = hostContainer
        let hostedCard = GrabView(frame: NSRect(x: 20, y: 20, width: 120, height: 90))
        hostContainer.addSubview(hostedCard)
        hostWindow.orderFront(nil)
        defer { hostWindow.orderOut(nil) }

        var hostedHover = false
        var hostedCorner: GrabView.CornerButton?
        hostedCard.onHoverChange = { hostedHover = $0 }
        hostedCard.onHoveredCornerChange = { hostedCorner = $0 }

        let hostedCornerInWin = hostedCard.convert(NSPoint(x: 8, y: hostedCard.bounds.height - 8), to: nil)
        hostedCard.mouseEntered(with: enterEvent(at: hostedCornerInWin, windowNumber: hostWindow.windowNumber))
        try check(hostedCard.isHovered && hostedCard.hoveredCorner == .leading
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive,
                  "Hosted GrabView activates leading corner border and pointingHand inside window")

        hostWindow.ignoresMouseEvents = true
        GrabView.syncCursor()
        try check(GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Click-through host window is excluded from active hover count and restores arrow cursor")

        hostWindow.ignoresMouseEvents = false
        hostedCard.mouseEntered(with: enterEvent(at: hostedCornerInWin, windowNumber: hostWindow.windowNumber))
        try check(GrabView.activeHoveredViewCount == 1 && GrabView.isPointingHandCursorActive,
                  "Interactive host window restores active hover count and pointingHand cursor")

        hostWindow.orderOut(nil)
        GrabView.syncCursor()
        try check(GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Ordered-out host window is excluded from active hover count and restores arrow cursor")

        hostWindow.orderFront(nil)
        hostedCard.mouseEntered(with: enterEvent(at: hostedCornerInWin, windowNumber: hostWindow.windowNumber))
        try check(GrabView.activeHoveredViewCount == 1 && GrabView.isPointingHandCursorActive,
                  "Ordered-front host window restores active hover count and pointingHand cursor")

        hostedCard.isHitTestingEnabled = false
        pumpUntil(timeout: 0.5) {
            !hostedHover && hostedCorner == nil && GrabView.activeHoveredViewCount == 0
                && !GrabView.isPointingHandCursorActive && NSCursor.current == NSCursor.arrow
        }
        try check(!hostedCard.isHovered && hostedCard.hoveredCorner == nil
                  && !hostedHover && hostedCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Disabling hit testing clears card/corner hover and restores arrow cursor (isHovered=\(hostedCard.isHovered), corner=\(String(describing: hostedCard.hoveredCorner)), cbHover=\(hostedHover), cbCorner=\(String(describing: hostedCorner)), count=\(GrabView.activeHoveredViewCount), hand=\(GrabView.isPointingHandCursorActive), cursorIsArrow=\(NSCursor.current == NSCursor.arrow))")

        hostedCard.isHitTestingEnabled = true
        hostedCard.mouseEntered(with: enterEvent(at: hostedCornerInWin, windowNumber: hostWindow.windowNumber))
        pumpUntil(timeout: 0.5) {
            hostedHover && hostedCorner == .leading && GrabView.isPointingHandCursorActive
        }
        try check(hostedCard.isHovered && hostedCard.hoveredCorner == .leading && hostedHover && hostedCorner == .leading
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive,
                  "Re-enabling hit testing and re-entering restores hover and leading corner border state")

        hostedCard.removeFromSuperview()
        pumpUntil(timeout: 0.5) {
            !hostedHover && hostedCorner == nil && GrabView.activeHoveredViewCount == 0
                && !GrabView.isPointingHandCursorActive && NSCursor.current == NSCursor.arrow
        }
        try check(!hostedCard.isHovered && hostedCard.hoveredCorner == nil
                  && !hostedHover && hostedCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Detaching GrabView from window clears hover, hoveredCorner, and restores arrow cursor")

        // 4. PeggedView Equatable sensitivity to hoveredCorner (.leading / .trailing / nil).
        let sampleURL = try png("EquatableCorner.png")
        let sampleLine = self.line()
        let sampleID = sampleLine.hang(sampleURL, quietly: true)!
        let sampleItem = sampleLine.items.first { $0.id == sampleID }!
        let plainPegged = PeggedView(
            item: sampleItem,
            copied: false,
            selected: false,
            dragging: false,
            highlighted: false,
            pressed: false,
            hovering: true,
            hoveredCorner: nil,
            commandNumber: nil,
            gust: 0,
            initiallyArrived: true,
            onArrived: {},
            line: sampleLine
        )
        let leadingPegged = PeggedView(
            item: sampleItem,
            copied: false,
            selected: false,
            dragging: false,
            highlighted: false,
            pressed: false,
            hovering: true,
            hoveredCorner: .leading,
            commandNumber: nil,
            gust: 0,
            initiallyArrived: true,
            onArrived: {},
            line: sampleLine
        )
        let trailingPegged = PeggedView(
            item: sampleItem,
            copied: false,
            selected: false,
            dragging: false,
            highlighted: false,
            pressed: false,
            hovering: true,
            hoveredCorner: .trailing,
            commandNumber: nil,
            gust: 0,
            initiallyArrived: true,
            onArrived: {},
            line: sampleLine
        )
        try check(plainPegged != leadingPegged
                  && plainPegged != trailingPegged
                  && leadingPegged != trailingPegged
                  && plainPegged == plainPegged
                  && leadingPegged == leadingPegged
                  && trailingPegged == trailingPegged,
                  "PeggedView Equatable detects leading and trailing hoveredCorner state changes")

        let copiedGen1 = PeggedView(
            item: sampleItem,
            copied: true,
            copyToken: 1,
            selected: false,
            dragging: false,
            highlighted: false,
            pressed: false,
            commandNumber: nil,
            gust: 0,
            initiallyArrived: true,
            onArrived: {},
            line: sampleLine
        )
        let copiedGen2 = PeggedView(
            item: sampleItem,
            copied: true,
            copyToken: 2,
            selected: false,
            dragging: false,
            highlighted: false,
            pressed: false,
            commandNumber: nil,
            gust: 0,
            initiallyArrived: true,
            onArrived: {},
            line: sampleLine
        )
        try check(copiedGen1 != copiedGen2 && copiedGen1 == copiedGen1,
                  "PeggedView Equatable detects copyToken updates for rapid re-click animation replay")

        // 5. Hiding non-activating LinePanel clears card hover and pointingHand cursor.
        let panelLine = self.line()
        let panelPhoto = try png("PanelHideHover.png")
        _ = panelLine.hang(panelPhoto, quietly: true)
        for item in panelLine.items { panelLine.markArrived(item.id) }
        let panelHarness = SelectionPanelHarness(line: panelLine)
        let delegate = panelHarness.delegate
        defer { panelHarness.tearDown() }
        pump(0.5)
        panelHarness.stopMouseTimer()
        delegate.wanted = false
        delegate.stopMouseTracking()
        GrabView.resetHoverCursorStateForTesting()
        delegate.panel.ignoresMouseEvents = false

        let panelGrab = try panelHarness.grabView(for: panelPhoto)
        let cornerInWindow = panelGrab.convert(NSPoint(x: 8, y: panelGrab.bounds.height - 8), to: nil)
        panelGrab.mouseEntered(with: enterEvent(at: cornerInWindow, windowNumber: delegate.panel.windowNumber))
        try check(panelGrab.isHovered && panelGrab.hoveredCorner == .leading
                  && GrabView.activeHoveredViewCount == 1
                  && GrabView.isPointingHandCursorActive,
                  "Card inside revealed LinePanel enters leading corner hover and pointingHand cursor")
        delegate.setRevealed(false)
        pump(0.05)
        try check(!panelGrab.isHovered && panelGrab.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && GrabView.pendingCursorReinforcementCountForTesting == 0
                  && NSCursor.current == NSCursor.arrow,
                  "Hiding LinePanel clears all GrabView hover/corner states and restores arrow cursor")

        // 6. Background cursor permission, non-active re-application, and reinforcement cancellation.
        try check(!NSApp.isActive, "SelectionChecks runs in non-activating accessory mode")
        GrabView.resetHoverCursorStateForTesting()

        let bgCard = GrabView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        bgCard.mouseEntered(with: enterEvent(at: NSPoint(x: 60, y: 45)))
        try check(BackgroundCursor.hasAttempted
                  && BackgroundCursor.isEnabled
                  && BackgroundCursor.lastStatus == .success
                  && BackgroundCursor.enable(),
                  "Hovering a card enables SetsCursorInBackground with CGError.success (status=\(String(describing: BackgroundCursor.lastStatus)))")
        let initialApplyCount = GrabView.pointingHandApplyCountForTesting
        try check(initialApplyCount == 1 && GrabView.pendingCursorReinforcementCountForTesting == 2,
                  "Initial background hover applies pointingHand once and schedules 2 reinforcement items")

        bgCard.mouseMoved(with: moveEvent(at: NSPoint(x: 62, y: 45)))
        GrabView.syncCursor()
        try check(GrabView.pointingHandApplyCountForTesting == initialApplyCount + 2
                  && GrabView.pendingCursorReinforcementCountForTesting == 2,
                  "Repeated background hover updates re-apply pointingHand without short-circuiting or accumulating pending timers")

        NSCursor.arrow.set()
        try check(NSCursor.current == NSCursor.arrow, "Simulated foreground app overwrites cursor to arrow")
        let beforeReinforceCount = GrabView.pointingHandApplyCountForTesting
        pumpUntil(timeout: 0.8) {
            NSCursor.current == NSCursor.pointingHand
                && GrabView.pointingHandApplyCountForTesting >= beforeReinforceCount + 2
                && GrabView.pendingCursorReinforcementCountForTesting == 0
        }
        try check(NSCursor.current == NSCursor.pointingHand
                  && GrabView.pointingHandApplyCountForTesting >= beforeReinforceCount + 2
                  && GrabView.pendingCursorReinforcementCountForTesting == 0,
                  "Delayed reinforcements restore pointingHand after foreground overwrite and drain cleanly")

        bgCard.mouseMoved(with: moveEvent(at: NSPoint(x: 65, y: 45)))
        try check(GrabView.pendingCursorReinforcementCountForTesting == 2,
                  "Moving while hovered schedules fresh reinforcement items")
        bgCard.mouseExited(with: exitEvent(at: NSPoint(x: 160, y: 45)))
        let afterExitApplyCount = GrabView.pointingHandApplyCountForTesting
        try check(GrabView.pendingCursorReinforcementCountForTesting == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Exiting card cancels pending reinforcement items immediately and restores arrow")
        pump(0.28)
        try check(NSCursor.current == NSCursor.arrow
                  && !GrabView.isPointingHandCursorActive
                  && GrabView.pointingHandApplyCountForTesting == afterExitApplyCount,
                  "No cancelled reinforcement fires after exiting card")

        bgCard.mouseEntered(with: enterEvent(at: NSPoint(x: 60, y: 45)))
        try check(GrabView.pendingCursorReinforcementCountForTesting == 2 && GrabView.isPointingHandCursorActive,
                  "Re-entering card schedules reinforcement items")
        GrabView.isDragging = true
        GrabView.syncCursor()
        let afterDragApplyCount = GrabView.pointingHandApplyCountForTesting
        try check(GrabView.pendingCursorReinforcementCountForTesting == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Starting drag cancels pending reinforcement items and restores arrow")
        pump(0.28)
        try check(NSCursor.current == NSCursor.arrow
                  && !GrabView.isPointingHandCursorActive
                  && GrabView.pointingHandApplyCountForTesting == afterDragApplyCount,
                  "No cancelled reinforcement fires after starting drag")
        GrabView.isDragging = false
        bgCard.mouseExited(with: exitEvent(at: NSPoint(x: 160, y: 45)))

        bgCard.mouseEntered(with: enterEvent(at: NSPoint(x: 60, y: 45)))
        try check(GrabView.pendingCursorReinforcementCountForTesting == 2 && GrabView.isPointingHandCursorActive,
                  "Entering card before context menu schedules reinforcement items")
        GrabView.isShowingMenu = true
        GrabView.syncCursor()
        let afterMenuApplyCount = GrabView.pointingHandApplyCountForTesting
        try check(GrabView.pendingCursorReinforcementCountForTesting == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow,
                  "Showing context menu cancels pending reinforcement items and restores arrow")
        pump(0.28)
        try check(NSCursor.current == NSCursor.arrow
                  && !GrabView.isPointingHandCursorActive
                  && GrabView.pointingHandApplyCountForTesting == afterMenuApplyCount,
                  "No cancelled reinforcement fires while context menu is open")
        GrabView.isShowingMenu = false
        bgCard.mouseExited(with: exitEvent(at: NSPoint(x: 160, y: 45)))
    }

    func checkPinCornerButtonAndDecoupling() throws {
        window?.orderOut(nil)
        GrabView.resetHoverCursorStateForTesting()
        defer { GrabView.resetHoverCursorStateForTesting() }

        func allGrabViews(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabViews)
        }
        func clickLocal(_ view: GrabView, localPoint: NSPoint, shift: Bool = false) {
            let winPoint = view.convert(localPoint, to: nil)
            let flags: NSEvent.ModifierFlags = shift ? [.shift] : []
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPoint, modifierFlags: flags,
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: view.window?.windowNumber ?? 0,
                                          context: nil, eventNumber: 201, clickCount: 1, pressure: 1)!
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPoint, modifierFlags: flags,
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: view.window?.windowNumber ?? 0,
                                        context: nil, eventNumber: 202, clickCount: 1, pressure: 1)!
            view.mouseDown(with: down)
            view.mouseUp(with: up)
        }
        func moveLocal(_ view: GrabView, localPoint: NSPoint) {
            let winPoint = view.convert(localPoint, to: nil)
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: winPoint, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: view.window?.windowNumber ?? 0,
                                           context: nil, eventNumber: 203, clickCount: 0, pressure: 0)!
            view.mouseMoved(with: event)
        }

        let fm = FileManager.default
        let line = self.line()
        let inboxShot = try png("PinCornerInbox.png", in: Inbox.folder)
        let extShot = try png("PinCornerExt.png")
        let handShot = try png("PinCornerHand.png")

        let inboxID = line.hang(inboxShot, quietly: true)!
        let extID = line.hang(extShot, quietly: true)!
        let handID = line.hang(handShot, quietly: true, byHand: true)!
        let secretID = line.hangSecret("pin-corner-secret", for: 60)!
        show(line)

        // 1. Domain corner & pinAction truth table across all 4 card states.
        try check(line.corner(of: inboxID) == .trash && line.pinAction(of: inboxID) == .pin,
                  "Unpinned inbox card exposes .trash leading and .pin trailing actions")
        try check(line.corner(of: extID) == .hide && line.pinAction(of: extID) == .pin,
                  "Unpinned external card exposes .hide leading and .pin trailing actions")
        try check(line.corner(of: handID) == .hide && line.pinAction(of: handID) == nil,
                  "Manually hung (byHand) card exposes .hide leading and nil trailing action")
        try check(line.corner(of: secretID) == .hide && line.pinAction(of: secretID) == nil,
                  "Secret card exposes .hide leading and nil trailing action")

        // 2. GrabArea corner enablement syncs with domain & selection state.
        let inboxGrab = try grab(inboxShot)
        let extGrab = try grab(extShot)
        let handGrab = try grab(handShot)
        guard let secretGrab = allGrabViews(window.contentView!).first(where: { $0.url == nil && $0.secret?() == "pin-corner-secret" }) else {
            throw CheckFailed(message: "Missing GrabView for secret card in pin corner checks")
        }
        try check(inboxGrab.hasLeadingCorner && inboxGrab.hasTrailingCorner
                  && extGrab.hasLeadingCorner && extGrab.hasTrailingCorner
                  && handGrab.hasLeadingCorner && !handGrab.hasTrailingCorner
                  && secretGrab.hasLeadingCorner && !secretGrab.hasTrailingCorner,
                  "GrabArea enables/disables leading and trailing corner hit boxes per card type")

        // 3. Clicking trailing corner on unpinned card pins it, clears stale hover, and supports undo.
        let extTopLeft = NSPoint(x: 10, y: extGrab.bounds.height - 10)
        let extTopRight = NSPoint(x: extGrab.bounds.width - 10, y: extGrab.bounds.height - 10)
        moveLocal(extGrab, localPoint: extTopRight)
        try check(extGrab.isHovered && extGrab.hoveredCorner == .trailing,
                  "Hovering top-right of unpinned card activates trailing corner border")
        clickLocal(extGrab, localPoint: extTopRight)
        pump(0.1)
        try check(line.items.first { $0.id == extID }?.kept == true
                  && line.corner(of: extID) == nil
                  && line.pinAction(of: extID) == .unpin
                  && line.keptCount == 2,
                  "Clicking top-right pin corner pins card into kept section and clears leading corner")
        try check(!extGrab.hasLeadingCorner && extGrab.hasTrailingCorner
                  && !extGrab.isHovered && extGrab.hoveredCorner == nil,
                  "Pinning card disables leading hit box, keeps trailing hit box, and clears stale hover after relayout")

        // 4. Ordinary pinned card protects leading corner from accidental deletion/unpin.
        let beforePinnedCornerPB = pasteboard.changeCount
        line.pressCorner(extID)
        try check(line.items.first { $0.id == extID }?.kept == true,
                  "pressCorner (Delete shortcut) is a no-op on ordinary pinned card")
        moveLocal(extGrab, localPoint: extTopLeft)
        try check(extGrab.hoveredCorner == nil,
                  "Hovering hidden top-left corner of ordinary pinned card does not highlight leading border")
        clickLocal(extGrab, localPoint: extTopLeft)
        try check(line.items.first { $0.id == extID }?.kept == true
                  && pasteboard.changeCount == beforePinnedCornerPB + 1,
                  "Clicking hidden top-left corner of ordinary pinned card copies card without deleting or unpinning")

        // 5. Clicking trailing corner on ordinary pinned card unpins it and supports undo.
        moveLocal(extGrab, localPoint: extTopRight)
        try check(extGrab.hoveredCorner == .trailing,
                  "Hovering top-right of ordinary pinned card activates trailing corner border")
        clickLocal(extGrab, localPoint: extTopRight)
        pump(0.1)
        try check(line.items.first { $0.id == extID }?.kept == false
                  && line.corner(of: extID) == .hide
                  && line.pinAction(of: extID) == .pin
                  && !extGrab.isHovered && extGrab.hoveredCorner == nil,
                  "Clicking top-right unpin corner returns card to loose section and clears stale hover")

        line.putBack()
        pump(0.1)
        try check(line.items.first { $0.id == extID }?.kept == true,
                  "Undo restores pinned state after trailing-corner unpin")
        line.putBack()
        pump(0.1)
        try check(line.items.first { $0.id == extID }?.kept == false,
                  "Second undo restores unpinned state after trailing-corner pin")

        // 6. byHand and secret cards never show or trigger trailing pin/unpin, while keeping leading take-down.
        let handTopRight = NSPoint(x: handGrab.bounds.width - 10, y: handGrab.bounds.height - 10)
        moveLocal(handGrab, localPoint: handTopRight)
        try check(handGrab.hoveredCorner == nil, "byHand card never activates trailing corner border")
        clickLocal(handGrab, localPoint: handTopRight)
        try check(line.items.first { $0.id == handID }?.kept == true,
                  "Clicking top-right of byHand card never unpins it")
        line.pressPinCorner(handID)
        try check(line.items.first { $0.id == handID }?.kept == true,
                  "pressPinCorner is a no-op for byHand card")
        let handTopLeft = NSPoint(x: 10, y: handGrab.bounds.height - 10)
        clickLocal(handGrab, localPoint: handTopLeft)
        try check(!line.items.contains { $0.id == handID }
                  && fm.fileExists(atPath: handShot.path),
                  "Leading corner on byHand card still takes down without deleting file")

        let secretTopRight = NSPoint(x: secretGrab.bounds.width - 10, y: secretGrab.bounds.height - 10)
        moveLocal(secretGrab, localPoint: secretTopRight)
        try check(secretGrab.hoveredCorner == nil, "Secret card never activates trailing corner border")
        clickLocal(secretGrab, localPoint: secretTopRight)
        try check(line.items.first { $0.id == secretID }?.kept == false,
                  "Clicking top-right of secret card never pins it")
        line.pressPinCorner(secretID)
        try check(line.items.first { $0.id == secretID }?.kept == false,
                  "pressPinCorner is a no-op for secret card")
        clickLocal(secretGrab, localPoint: NSPoint(x: 10, y: secretGrab.bounds.height - 10))
        try check(!line.items.contains { $0.id == secretID },
                  "Leading corner on secret card still takes it down")

        // 7. Selection state disables trailing corner hit box/border and prioritizes checkmark;
        //    Shift-click anywhere (including top-right) toggles selection without pinning.
        let inboxTopRight = NSPoint(x: inboxGrab.bounds.width - 10, y: inboxGrab.bounds.height - 10)
        moveLocal(inboxGrab, localPoint: inboxTopRight)
        try check(inboxGrab.isHovered && inboxGrab.hoveredCorner == .trailing,
                  "Unselected card activates trailing corner border before selection")
        clickLocal(inboxGrab, localPoint: inboxTopRight, shift: true)
        pump(0.1)
        try check(line.selectedIDs.contains(inboxID)
                  && line.items.first { $0.id == inboxID }?.kept == false
                  && !inboxGrab.hasTrailingCorner
                  && inboxGrab.hasLeadingCorner
                  && inboxGrab.hoveredCorner == nil,
                  "Shift-clicking top-right selects card without pinning, disables trailing corner, and clears trailing border")
        let beforeSelectedRightClickPB = pasteboard.changeCount
        clickLocal(inboxGrab, localPoint: inboxTopRight)
        try check(line.items.first { $0.id == inboxID }?.kept == false
                  && line.selectedIDs.isEmpty
                  && pasteboard.changeCount == beforeSelectedRightClickPB + 1,
                  "Plain-clicking top-right on selected card copies and clears selection instead of pinning")
        clickLocal(inboxGrab, localPoint: NSPoint(x: 10, y: inboxGrab.bounds.height - 10))
        try check(!line.items.contains { $0.id == inboxID }
                  && !fm.fileExists(atPath: inboxShot.path),
                  "Leading corner on unpinned inbox card trashes it as before")
    }
}
