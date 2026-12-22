import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
    func checkImmediateRevealPassThroughAndSlideCorridor() throws {
        let testLine = self.line()
        let p1 = try png("Reveal-1.png"), p2 = try png("Reveal-2.png", red: 0.75)
        let p1ID = testLine.hang(p1, quietly: true)!
        let p2ID = testLine.hang(p2, quietly: true)!

        let harness = SelectionPanelHarness(line: testLine, revealed: false)
        let delegate = harness.delegate
        let dropView = harness.dropView
        defer { harness.tearDown() }

        // Simulate stale tucked-away negative hitRects before SwiftUI reports post-reveal coordinates.
        testLine.hitRects = [p1ID: CGRect(x: 100, y: -220, width: 140, height: 100)]
        try check(delegate.panel.ignoresMouseEvents, "Panel starts mouse-transparent while tucked away")

        delegate.setRevealed(true)
        let fallback = Layout.fallbackHitRects(for: testLine, width: delegate.panel.frame.width)
        guard let r1 = fallback[p1ID], let r2 = fallback[p2ID] else {
            throw CheckFailed(message: "Missing deterministic fallback hitRects for revealed cards")
        }
        func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            harness.screenPoint(flippedX: flippedX, flippedY: flippedY)
        }
        func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            harness.windowPoint(flippedX: flippedX, flippedY: flippedY)
        }
        func sendPanelClick(flippedX: CGFloat, flippedY: CGFloat, shift: Bool = false, count: Int = 1) {
            harness.sendClick(flippedX: flippedX, flippedY: flippedY, shift: shift, count: count)
        }

        delegate.updateMousePassThrough(screenPoint(flippedX: r1.midX, flippedY: r1.midY))
        try check(!delegate.panel.ignoresMouseEvents,
                  "On reveal, panel disables mouse pass-through over card via fallback geometry before SwiftUI reports hitRects")

        let gapX = (r1.maxX + r2.minX) / 2
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: r1.midY))
        try check(delegate.panel.ignoresMouseEvents,
                  "On reveal, gaps between cards stay mouse-transparent")

        let corridorY: CGFloat = 4
        delegate.updateMousePassThrough(screenPoint(flippedX: r1.midX, flippedY: corridorY))
        try check(!delegate.panel.ignoresMouseEvents,
                  "During slide-down reveal window, upper corridor above card accepts mouse events")

        // Verify onHitRectsChanged updates pass-through immediately without waiting for tick().
        testLine.hitRects = [p1ID: r1, p2ID: r2]
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: corridorY))
        try check(delegate.panel.ignoresMouseEvents, "Gap stays transparent after hitRects update")
        delegate.panel.ignoresMouseEvents = true
        let savedHitRects = testLine.hitRects
        testLine.hitRects = [:]
        testLine.hitRects = savedHitRects
        // Even if cursor isn't over card in test environment, verify corridor click routing works cleanly:
        let beforeCorridorCopy = pasteboard.changeCount
        sendPanelClick(flippedX: r1.midX, flippedY: corridorY)
        try check(pasteboard.changeCount == beforeCorridorCopy + 1 && testLine.copiedIDs == [p1ID],
                  "Clicking slide-down corridor when GrabView is not hit copies card immediately")

        sendPanelClick(flippedX: r2.midX, flippedY: corridorY, shift: true)
        try check(testLine.selectedIDs == [p2ID] && pasteboard.changeCount == beforeCorridorCopy + 1,
                  "Shift-clicking slide-down corridor toggles selection without copying")

        let beforeGapClick = pasteboard.changeCount
        sendPanelClick(flippedX: gapX, flippedY: corridorY)
        try check(pasteboard.changeCount == beforeGapClick && testLine.selectedIDs == [p2ID],
                  "Clicking gap during reveal transition does not copy or alter selection")

        try FileManager.default.removeItem(at: p1)
        sendPanelClick(flippedX: r1.midX, flippedY: corridorY, count: 2)
        try check(testLine.copiedIDs.isEmpty && testLine.selectedIDs.isEmpty,
                  "Double-clicking slide-down corridor opens card and clears copied badge and prior selection")

        // When hitTest already hits a GrabView, LinePanel must let GrabView handle it once (no double trigger).
        let directGrab = GrabView(frame: NSRect(x: r2.minX,
                                               y: delegate.panel.frame.height - r2.maxY,
                                               width: r2.width,
                                               height: r2.height))
        var directClickCount = 0
        directGrab.url = p2
        directGrab.onClick = {
            directClickCount += 1
            testLine.copy(p2ID)
        }
        dropView.addSubview(directGrab)
        defer { directGrab.removeFromSuperview() }
        let beforeDirect = pasteboard.changeCount
        sendPanelClick(flippedX: r2.midX, flippedY: r2.midY)
        try check(directClickCount == 1 && pasteboard.changeCount == beforeDirect + 1 && testLine.copiedIDs == [p2ID],
                  "Reveal fallback never double-triggers when hitTest already hits GrabView")

        // Dragging > 7pt out of a slide-down corridor and back within 7pt must not copy on release.
        directGrab.removeFromSuperview()
        let beforeDragOutAndBack = pasteboard.changeCount
        let dragCorridorStart = windowPoint(flippedX: r2.midX, flippedY: corridorY)
        let dragCorridorFar = NSPoint(x: dragCorridorStart.x + 12, y: dragCorridorStart.y)
        let dragEvents: [(NSEvent.EventType, NSPoint)] = [
            (.leftMouseDown, dragCorridorStart),
            (.leftMouseDragged, dragCorridorFar),
            (.leftMouseDragged, dragCorridorStart),
            (.leftMouseUp, dragCorridorStart)
        ]
        for (type, pt) in dragEvents {
            let event = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: delegate.panel.windowNumber,
                                          context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
            delegate.panel.sendEvent(event)
        }
        try check(pasteboard.changeCount == beforeDragOutAndBack && testLine.copiedIDs == [p2ID] && testLine.pressedID == nil,
                  "Dragging > 7pt and back <= 7pt inside slide-down corridor latches cancellation and never copies")

        delegate.setRevealed(false)
        try check(delegate.panel.ignoresMouseEvents, "Tucking away restores panel mouse pass-through immediately")
    }

    func checkScrollableGapAndDragScrollBehavior(panelWidth: CGFloat? = nil) throws {
        let savedKeep = Line.keepOnLine
        defer { Line.keepOnLine = savedKeep }

        let testLine = self.line()
        Line.keepOnLine = 100
        testLine.visibleCount = 4
        let effectiveWidth = panelWidth ?? SelectionPanelHarness.defaultPanelWidth
        let neededCards = max(10, Int(ceil(effectiveWidth / Layout.spacing)) + 4)
        let widthTag = panelWidth.map { "\(Int($0))" } ?? "default"
        var ids: [UUID] = []
        var urls: [URL] = []
        for i in 0..<neededCards {
            let url = try png("GapScroll-\(widthTag)-\(i).png", red: CGFloat(i % 10) * 0.1)
            urls.append(url)
            ids.append(testLine.hang(url, quietly: true)!)
        }

        let harness = SelectionPanelHarness(
            line: testLine,
            panelWidth: effectiveWidth,
            updateCapacity: false,
            revealed: true
        )
        let delegate = harness.delegate
        testLine.visibleCount = 4
        pump(0.45)
        harness.stopMouseTimer()
        defer { harness.tearDown() }

        let rects = delegate.effectiveHitRects()
        let orderedRects = rects.values.sorted { $0.minX < $1.minX }
        try check(orderedRects.count >= 2 && testLine.canScroll,
                  "Scrollable line exposes visible cards and canScroll == true")

        let first = orderedRects[0]
        let second = orderedRects[1]
        let union = orderedRects.reduce(CGRect.null) { $0.union($1) }
        let gapX = (first.maxX + second.minX) / 2
        let midY = first.midY

        func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: delegate.panel.frame.minX + flippedX,
                    y: delegate.panel.frame.maxY - flippedY)
        }
        func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: flippedX, y: delegate.panel.frame.height - flippedY)
        }
        func sendMouse(_ type: NSEvent.EventType, windowPt: NSPoint, flags: NSEvent.ModifierFlags = [], count: Int = 1) {
            let e = NSEvent.mouseEvent(with: type, location: windowPt, modifierFlags: flags,
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: delegate.panel.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            delegate.panel.sendEvent(e)
        }

        // 1. Pass-through envelope checks for scrollable line
        delegate.updateMousePassThrough(screenPoint(flippedX: first.midX, flippedY: midY))
        try check(!delegate.panel.ignoresMouseEvents, "Card center disables mouse pass-through")

        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: midY))
        try check(!delegate.panel.ignoresMouseEvents,
                  "Scrollable line disables mouse pass-through in gaps between visible cards")

        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: union.maxY + 14))
        try check(delegate.panel.ignoresMouseEvents,
                  "Area below visible card band stays mouse-transparent even when scrollable")

        let edgeShift = max(0, union.maxX - (delegate.panel.frame.width - 24))
        if edgeShift > 0 {
            testLine.scroll = edgeShift
            pump(0.1)
        }
        let edgeRects = delegate.effectiveHitRects()
        let edgeUnion = edgeRects.values.reduce(CGRect.null) { $0.union($1) }
        try check(!edgeUnion.isNull && edgeUnion.minX - 12 > 0 && edgeUnion.maxX + 12 < delegate.panel.frame.width,
                  "Scrollable line leaves deterministic left and right outer margins for pass-through checks (minX=\(edgeUnion.minX), maxX=\(edgeUnion.maxX), width=\(delegate.panel.frame.width))")

        delegate.updateMousePassThrough(screenPoint(flippedX: edgeUnion.minX - 12, flippedY: midY))
        try check(delegate.panel.ignoresMouseEvents,
                  "Left edge outside visible card band stays mouse-transparent even when scrollable")

        delegate.updateMousePassThrough(screenPoint(flippedX: edgeUnion.maxX + 12, flippedY: midY))
        try check(delegate.panel.ignoresMouseEvents,
                  "Right edge outside visible card band stays mouse-transparent even when scrollable")

        if edgeShift > 0 {
            testLine.scroll = 0
            pump(0.1)
        }

        // Search mode disables canScroll and restores gap pass-through
        testLine.query = "GapScroll-\(widthTag)-\(neededCards - 1)"
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: midY))
        try check(!testLine.canScroll && delegate.panel.ignoresMouseEvents,
                  "Search mode disables canScroll and restores gap pass-through")
        testLine.query = ""
        pump(0.1)

        // 2. Scroll wheel in gap updates line.scroll (swiping left deltaX < 0 reveals older cards on the right)
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: midY))
        let wheelCG = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -90, wheel3: 0)!
        let wheelEvent = NSEvent(cgEvent: wheelCG)!
        delegate.panel.sendEvent(wheelEvent)
        try check(abs(testLine.scroll - 90) < 0.5,
                  "Scroll wheel delivered to gap updates line.scroll (scroll=\(testLine.scroll))")

        let wheelBackCG = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 90, wheel3: 0)!
        delegate.panel.sendEvent(NSEvent(cgEvent: wheelBackCG)!)
        try check(abs(testLine.scroll) < 0.5, "Scroll wheel back returns scroll to 0")

        // 3. Gap click (<= 4pt) neither scrolls nor copies; gap drag (> 4pt) pans 1:1
        pasteboard.clearContents()
        let beforeGapCopy = pasteboard.changeCount
        let gapWinPt = windowPoint(flippedX: gapX, flippedY: midY)
        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x - 3, y: gapWinPt.y))
        sendMouse(.leftMouseUp, windowPt: NSPoint(x: gapWinPt.x - 3, y: gapWinPt.y))
        try check(testLine.scroll == 0 && !testLine.isDragScrolling && pasteboard.changeCount == beforeGapCopy,
                  "Gap micro-click (<= 4pt) does not scroll or copy")

        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x - 60, y: gapWinPt.y))
        try check(testLine.isDragScrolling && abs(testLine.scroll - 60) < 0.5,
                  "Gap left-drag (> 4pt) enters drag-scroll and pans line 1:1 left (scroll=\(testLine.scroll))")
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x - 110, y: gapWinPt.y))
        try check(abs(testLine.scroll - 110) < 0.5,
                  "Continued gap left-drag keeps 1:1 panning (scroll=\(testLine.scroll))")
        sendMouse(.leftMouseUp, windowPt: NSPoint(x: gapWinPt.x - 110, y: gapWinPt.y))
        try check(!testLine.isDragScrolling && abs(testLine.scroll - 110) < 0.5 && pasteboard.changeCount == beforeGapCopy,
                  "Gap drag release stops drag-scroll cleanly without copying")

        // Right-click during gap drag cancels drag-scroll
        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x - 25, y: gapWinPt.y))
        try check(testLine.isDragScrolling, "Second gap drag enters active drag-scroll")
        sendMouse(.rightMouseDown, windowPt: gapWinPt)
        try check(!testLine.isDragScrolling, "Right-click mid-drag cancels active drag-scroll")
        testLine.scroll = 0
        pump(0.1)

        // 4. Card left-drag: horizontal pans even when card scrolls off-screen; downward starts external drag
        let newestURL = urls.last!
        guard let cardGrab = harness.allGrabViews().first(where: { $0.url == newestURL }) else {
            throw CheckFailed(message: "Missing mounted GrabView for newest card")
        }
        var externalStarts = 0
        var longPresses = 0
        cardGrab.externalDragSessionHandler = { _, _ in
            externalStarts += 1
            return true
        }
        cardGrab.onLongPress = { longPresses += 1 }

        let cardWinStart = cardGrab.convert(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY), to: nil)
        let cardScreenStart = delegate.panel.convertPoint(toScreen: cardWinStart)
        delegate.updateMousePassThrough(cardScreenStart)
        try check(!delegate.panel.ignoresMouseEvents, "Pointer over starting card disables pass-through before drag")
        let beforeCardPB = pasteboard.changeCount
        let cardDown = NSEvent.mouseEvent(with: .leftMouseDown, location: cardWinStart, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: delegate.panel.windowNumber,
                                          context: nil, eventNumber: 10, clickCount: 1, pressure: 1)!
        cardGrab.mouseDown(with: cardDown)
        let cardDrag1 = NSEvent.mouseEvent(with: .leftMouseDragged,
                                           location: NSPoint(x: cardWinStart.x - 80, y: cardWinStart.y),
                                           modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: delegate.panel.windowNumber,
                                           context: nil, eventNumber: 11, clickCount: 1, pressure: 1)!
        cardGrab.mouseDragged(with: cardDrag1)
        pump(0.5) // Exceeds 0.45s holdDuration to verify long press was cancelled
        try check(testLine.isDragScrolling && testLine.dragScrollID == ids.last
                  && abs(testLine.scroll - 80) < 0.5 && externalStarts == 0 && longPresses == 0,
                  "Horizontal drag on card (> 7pt) cancels long press and pans line 1:1 without starting external drag")

        // Drag far enough left that the starting card scrolls completely past the left edge,
        // disabling its hit testing while drag-scroll event delivery stays unbroken.
        let offscreenDragX = ceil(delegate.panel.frame.width / 2) + 200
        let cardDragFar = NSEvent.mouseEvent(with: .leftMouseDragged,
                                             location: NSPoint(x: cardWinStart.x - offscreenDragX, y: cardWinStart.y),
                                             modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: delegate.panel.windowNumber,
                                             context: nil, eventNumber: 12, clickCount: 1, pressure: 1)!
        cardGrab.mouseDragged(with: cardDragFar)
        pump(0.15)
        try check(cardGrab.window != nil && !cardGrab.isHitTestingEnabled
                  && cardGrab.hitTest(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY)) == nil
                  && testLine.isDragScrolling && testLine.scroll >= offscreenDragX - 0.5,
                  "Starting card GrabView stays mounted with isHitTestingEnabled == false and keeps receiving drag updates off-screen (scroll=\(testLine.scroll), width=\(delegate.panel.frame.width), isHitTestingEnabled=\(cardGrab.isHitTestingEnabled))")

        let cardDragFurther = NSEvent.mouseEvent(with: .leftMouseDragged,
                                                 location: NSPoint(x: cardWinStart.x - offscreenDragX - 40, y: cardWinStart.y),
                                                 modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: delegate.panel.windowNumber,
                                                 context: nil, eventNumber: 13, clickCount: 1, pressure: 1)!
        cardGrab.mouseDragged(with: cardDragFurther)
        try check(testLine.scroll >= offscreenDragX + 39.5 && testLine.isDragScrolling,
                  "Off-screen GrabView with isHitTestingEnabled == false still delivers subsequent mouseDragged updates")

        // Dragging across edge/empty space while drag-scrolling must not flicker pass-through or card hover
        let prevHover = cardGrab.onHoverChange
        var cardHoverLog: [Bool] = []
        cardGrab.onHoverChange = { state in
            cardHoverLog.append(state)
            prevHover(state)
        }
        let hoverEventDuringScroll = NSEvent.enterExitEvent(
            with: .mouseEntered,
            location: NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: delegate.panel.windowNumber,
            context: nil, eventNumber: 14, trackingNumber: 0, userData: nil
        )!
        cardGrab.mouseEntered(with: hoverEventDuringScroll)
        delegate.handleRevealedMouseMove(at: screenPoint(flippedX: gapX, flippedY: union.maxY + 20))
        try check(!delegate.panel.ignoresMouseEvents && cardHoverLog.isEmpty,
                  "Active drag-scroll suppresses hover re-entry and panel pass-through jitter")

        let cardUp = NSEvent.mouseEvent(with: .leftMouseUp,
                                        location: NSPoint(x: cardWinStart.x - offscreenDragX - 40, y: cardWinStart.y),
                                        modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: delegate.panel.windowNumber,
                                        context: nil, eventNumber: 15, clickCount: 1, pressure: 1)!
        cardGrab.mouseUp(with: cardUp)
        cardGrab.onHoverChange = prevHover
        try check(!testLine.isDragScrolling && pasteboard.changeCount == beforeCardPB && testLine.copiedIDs.isEmpty,
                  "Releasing card drag-scroll ends panning cleanly without triggering click copy")

        // Hover state is cleared on drag-scroll start (no stale hover zoom/close badge)
        testLine.scroll = 0
        pump(0.35)
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: union.maxY + 20))
        pump(0.02)
        let cardCenterWin = cardGrab.convert(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY), to: nil)
        let cardCenterScreen = delegate.panel.convertPoint(toScreen: cardCenterWin)
        let prevVisibleHover = cardGrab.onHoverChange
        var visibleHoverLog: [Bool] = []
        cardGrab.onHoverChange = { state in
            visibleHoverLog.append(state)
            prevVisibleHover(state)
        }
        delegate.updateMousePassThrough(cardCenterScreen)
        cardGrab.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: cardCenterWin, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: delegate.panel.windowNumber,
                                                    context: nil, eventNumber: 16, clickCount: 1, pressure: 1)!)
        cardGrab.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged,
                                                       location: NSPoint(x: cardCenterWin.x - 20, y: cardCenterWin.y),
                                                       modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: delegate.panel.windowNumber,
                                                       context: nil, eventNumber: 17, clickCount: 1, pressure: 1)!)
        try check(visibleHoverLog == [true, false] && testLine.isDragScrolling,
                  "Starting drag-scroll clears any prior card hover state immediately (hoverLog=\(visibleHoverLog))")
        cardGrab.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp,
                                                  location: NSPoint(x: cardCenterWin.x - 20, y: cardCenterWin.y),
                                                  modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: delegate.panel.windowNumber,
                                                  context: nil, eventNumber: 18, clickCount: 1, pressure: 1)!)
        cardGrab.onHoverChange = prevVisibleHover
        testLine.scroll = 0
        pump(0.1)
        let downStart = cardGrab.convert(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY), to: nil)
        let downMouse = NSEvent.mouseEvent(with: .leftMouseDown, location: downStart, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: delegate.panel.windowNumber,
                                           context: nil, eventNumber: 20, clickCount: 1, pressure: 1)!
        cardGrab.mouseDown(with: downMouse)
        let downPull = NSEvent.mouseEvent(with: .leftMouseDragged,
                                          location: NSPoint(x: downStart.x + 2, y: downStart.y - 30),
                                          modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: delegate.panel.windowNumber,
                                          context: nil, eventNumber: 21, clickCount: 1, pressure: 1)!
        cardGrab.mouseDragged(with: downPull)
        try check(externalStarts == 1 && !testLine.isDragScrolling && GrabView.isDragging && testLine.draggingID == ids.last,
                  "Downward pull on scrollable card launches external drag session instead of panning")
        GrabView.isDragging = false
        testLine.draggingID = nil
        cardGrab.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp,
                                                  location: NSPoint(x: downStart.x + 2, y: downStart.y - 30),
                                                  modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: delegate.panel.windowNumber,
                                                  context: nil, eventNumber: 22, clickCount: 1, pressure: 1)!)

        // Multi-selection horizontal drag starts external group drag instead of panning
        testLine.toggleSelection(ids[ids.count - 1])
        testLine.toggleSelection(ids[ids.count - 2])
        let multiStart = cardGrab.convert(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY), to: nil)
        cardGrab.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: multiStart, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: delegate.panel.windowNumber,
                                                    context: nil, eventNumber: 30, clickCount: 1, pressure: 1)!)
        cardGrab.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged,
                                                       location: NSPoint(x: multiStart.x + 30, y: multiStart.y),
                                                       modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: delegate.panel.windowNumber,
                                                       context: nil, eventNumber: 31, clickCount: 1, pressure: 1)!)
        try check(externalStarts == 2 && !testLine.isDragScrolling && testLine.scroll == 0,
                  "Horizontal drag on multi-selected cards starts external drag instead of panning")
        GrabView.isDragging = false
        testLine.draggingID = nil
        testLine.clearSelection()
        cardGrab.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp,
                                                  location: NSPoint(x: multiStart.x + 30, y: multiStart.y),
                                                  modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: delegate.panel.windowNumber,
                                                  context: nil, eventNumber: 32, clickCount: 1, pressure: 1)!)

        // Non-scrollable (!canScroll) horizontal drag starts external drag directly
        Line.keepOnLine = nil
        let nonScrollStart = cardGrab.convert(NSPoint(x: cardGrab.bounds.midX, y: cardGrab.bounds.midY), to: nil)
        cardGrab.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: nonScrollStart, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: delegate.panel.windowNumber,
                                                    context: nil, eventNumber: 40, clickCount: 1, pressure: 1)!)
        cardGrab.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged,
                                                       location: NSPoint(x: nonScrollStart.x + 30, y: nonScrollStart.y),
                                                       modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: delegate.panel.windowNumber,
                                                       context: nil, eventNumber: 41, clickCount: 1, pressure: 1)!)
        try check(!testLine.canScroll && externalStarts == 3 && !testLine.isDragScrolling,
                  "Horizontal drag when not scrollable (!canScroll) launches external drag directly")
        GrabView.isDragging = false
        testLine.draggingID = nil
        cardGrab.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp,
                                                  location: NSPoint(x: nonScrollStart.x + 30, y: nonScrollStart.y),
                                                  modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: delegate.panel.windowNumber,
                                                  context: nil, eventNumber: 42, clickCount: 1, pressure: 1)!)
    }

    func checkMicroJitterClickVsDrag() throws {
        let img = try png("Jitter.png")
        let view = GrabView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        view.url = img
        var clicks = 0
        var dragScrollBegins = 0
        var dragScrollUpdates: [CGFloat] = []
        var dragScrollEnds = 0
        var externalDrags = 0
        view.onClick = { clicks += 1 }
        view.canDragScroll = { true }
        view.isDragScrollActive = { true }
        view.onDragScrollBegin = {
            dragScrollBegins += 1
            return true
        }
        view.onDragScrollUpdate = { dragScrollUpdates.append($0) }
        view.onDragScrollEnd = { dragScrollEnds += 1 }
        view.externalDragSessionHandler = { _, _ in
            externalDrags += 1
            return true
        }

        let start = NSPoint(x: 60, y: 45)
        let jitterEnd = NSPoint(x: start.x + 4.5, y: start.y + 4.0) // hypot ≈ 6.02pt <= 7pt
        for (type, pt) in [(NSEvent.EventType.leftMouseDown, start),
                           (.leftMouseDragged, jitterEnd),
                           (.leftMouseUp, jitterEnd)] {
            let e = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            case .leftMouseUp: view.mouseUp(with: e)
            default: break
            }
        }
        try check(clicks == 1 && dragScrollBegins == 0 && externalDrags == 0 && !GrabView.isDragging,
                  "Micro-jitter (<= 7pt) during single click still copies instead of starting drag")

        let dragEnd = NSPoint(x: start.x + 8.5, y: start.y) // > 7pt horizontal
        for (type, pt) in [(NSEvent.EventType.leftMouseDown, start),
                           (.leftMouseDragged, dragEnd),
                           (.leftMouseUp, dragEnd)] {
            let e = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                       context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            case .leftMouseUp: view.mouseUp(with: e)
            default: break
            }
        }
        try check(clicks == 1 && dragScrollBegins == 1 && dragScrollUpdates == [8.5] && dragScrollEnds == 1 && externalDrags == 0,
                  "Intentional horizontal drag (> 7pt) enters drag-scroll without triggering click copy")
    }
}
