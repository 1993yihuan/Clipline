import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
    func checkImmediateReflowOnDelete(panelWidth: CGFloat? = nil) throws {
        let savedKeep = Line.keepOnLine
        let savedKeepMinutes = Line.keepMinutes
        let savedZoom = Zoom.isEnabled
        defer {
            Line.keepOnLine = savedKeep
            Line.keepMinutes = savedKeepMinutes
            UserDefaults.standard.set(savedZoom, forKey: "zoomOn")
            GrabView.resetHoverCursorStateForTesting()
        }
        GrabView.resetHoverCursorStateForTesting()

        let effectiveWidth = panelWidth ?? SelectionPanelHarness.defaultPanelWidth
        let widthTag = panelWidth.map { "\(Int($0))-" } ?? ""
        func allGrabs(_ view: NSView) -> [GrabView] {
            SelectionPanelHarness.collectGrabViews(view)
        }

        // 1. Revealed single delete immediately removes card, fires onFall at pre-removal frame,
        // and reflows remaining cards while the pointer stays inside the line.
        Line.keepOnLine = nil
        let line1 = self.line()
        let aURL = try png("Reflow-\(widthTag)A.png", red: 0.2)
        let bURL = try png("Reflow-\(widthTag)B.png", red: 0.5)
        let cURL = try png("Reflow-\(widthTag)C.png", red: 0.8)
        let aID = line1.hang(aURL, quietly: true)!
        let bID = line1.hang(bURL, quietly: true)!
        let cID = line1.hang(cURL, quietly: true)!

        let harness1 = SelectionPanelHarness(line: line1, panelWidth: effectiveWidth)
        let delegate = harness1.delegate

        var fallRecords: [(id: UUID, frame: CGRect?, cg: CGImage?)] = []
        line1.onFall = { item in
            let frame = delegate.cardFrame(for: item.id)
            let cg = line1.resolvedThumb(for: item).cgImage(forProposedRect: nil, context: nil, hints: nil)
            fallRecords.append((item.id, frame, cg))
            delegate.fall(item)
        }

        pump(0.25)
        harness1.stopMouseTimer()
        delegate.wanted = false
        let section1Cleanup = { harness1.tearDown() }
        defer { section1Cleanup() }

        let preRectB = line1.hitRects[bID]!
        let preScreenMidXB = delegate.panel.frame.minX + preRectB.midX
        let insidePt = NSPoint(x: delegate.panel.frame.minX + preRectB.midX,
                               y: delegate.panel.frame.maxY - preRectB.midY)
        delegate.tick(at: insidePt)
        try check(delegate.photoKeysFor == bID, "Stationary pointer inside revealed line targets card B before delete")

        let prevShownVersion = line1.shownVersion
        line1.pressCorner(bID)
        try check(line1.items.map(\.id) == [cID, aID]
                  && line1.shown.map(\.id) == [cID, aID]
                  && line1.liveCount == 2
                  && line1.shownVersion > prevShownVersion
                  && line1.hitRects[bID] == nil,
                  "Deleting card B removes it immediately without waiting for mouse exit or 0.6s delay")
        try check(fallRecords.count == 1
                  && fallRecords[0].id == bID
                  && fallRecords[0].cg != nil
                  && abs((fallRecords[0].frame?.midX ?? 0) - preScreenMidXB) < 1.0,
                  "onFall captures card B's exact pre-removal screen frame and image before removal")

        let width = delegate.panel.frame.width
        let expectedCX = Layout.x(index: 0, count: 2, width: width, visible: line1.visibleCount, scroll: 0)
        let expectedAX = Layout.x(index: 1, count: 2, width: width, visible: line1.visibleCount, scroll: 0)
        pumpUntil(timeout: 0.8) {
            guard let postRectA = line1.hitRects[aID], let postRectC = line1.hitRects[cID] else { return false }
            return abs(postRectC.midX - expectedCX) < 1.0 && abs(postRectA.midX - expectedAX) < 1.0
        }
        let postRectA = line1.hitRects[aID]
        let postRectC = line1.hitRects[cID]
        try check(postRectA != nil && postRectC != nil
                  && abs(postRectC!.midX - expectedCX) < 1.0
                  && abs(postRectA!.midX - expectedAX) < 1.0,
                  "Remaining cards C and A immediately reflow to 2-card positions while revealed")

        // Put back restores card B to its exact middle index.
        line1.putBack()
        try check(line1.items.map(\.url) == [cURL, bURL, aURL],
                  "putBack after immediate delete restores card B to its original middle index")
        section1Cleanup()

        // 2. Batch delete, takeDown(toTheLeft:), clear(), overflow, and expire() reflow immediately.
        // Use a dedicated Line instead of reusing line1, whose maxItems was clamped by Section 1's updateCapacity()
        // to the current screen width (which is 4 on 1024px CI displays).
        let batchLine = self.line()
        let dURL = try png("Reflow-\(widthTag)D.png", red: 0.9)
        let eURL = try png("Reflow-\(widthTag)E.png", red: 0.1)
        let batchAID = batchLine.hang(aURL, quietly: true)!
        let batchBID = batchLine.hang(bURL, quietly: true)!
        let batchCID = batchLine.hang(cURL, quietly: true)!
        let dID = batchLine.hang(dURL, quietly: true)!
        let eID = batchLine.hang(eURL, quietly: true)!
        batchLine.pin(batchAID, quietly: true)
        batchLine.discard([batchBID, dID])
        try check(batchLine.items.map(\.id) == [batchAID, eID, batchCID] && batchLine.liveCount == 3,
                  "Batch discard immediately removes all selected items and reflows")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, eURL, dURL, cURL, bURL] && batchLine.keptCount == 1,
                  "putBack restores batch-deleted items in exact original relative order with pin state")

        let curDID = batchLine.items.first { $0.url == dURL }!.id
        batchLine.takeDown(curDID, toTheLeft: true)
        pumpUntil(timeout: 1.5) { batchLine.items.map(\.url) == [aURL, dURL, cURL, bURL] }
        try check(batchLine.items.map(\.url) == [aURL, dURL, cURL, bURL],
                  "takeDown(toTheLeft:) removes left loose items immediately while keeping pinned and right items")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, eURL, dURL, cURL, bURL],
                  "putBack restores staggered takeDown items in original order")

        batchLine.clear()
        pumpUntil(timeout: 1.5) { batchLine.items.map(\.url) == [aURL] }
        try check(batchLine.items.map(\.url) == [aURL],
                  "clear() immediately removes all unpinned items leaving only pinned item")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, eURL, dURL, cURL, bURL],
                  "putBack restores cleared items in original order")

        // Mixed pinned (byHand) + inbox + external delete & undo
        let mixLine = self.line()
        let mixHand = try png("Reflow-\(widthTag)MixHand.png")
        let mixInbox = try png("Reflow-\(widthTag)MixInbox.png", in: Inbox.folder)
        let mixExt = try png("Reflow-\(widthTag)MixExt.png")
        _ = mixLine.hangKept(mixHand)
        let mixHandID = mixLine.items[0].id
        let mixInboxID = mixLine.hang(mixInbox, quietly: true)!
        let mixExtID = mixLine.hang(mixExt, quietly: true)!
        mixLine.discard([mixHandID, mixInboxID, mixExtID])
        try check(mixLine.items.isEmpty && !FileManager.default.fileExists(atPath: mixInbox.path)
                  && FileManager.default.fileExists(atPath: mixHand.path)
                  && FileManager.default.fileExists(atPath: mixExt.path),
                  "Mixed batch discard immediately clears all items with correct trash/preserve file semantics (items=\(mixLine.items.map(\.url.lastPathComponent)), inboxExists=\(FileManager.default.fileExists(atPath: mixInbox.path)), handExists=\(FileManager.default.fileExists(atPath: mixHand.path)), extExists=\(FileManager.default.fileExists(atPath: mixExt.path)))")
        mixLine.putBack()
        try check(mixLine.items.map(\.url) == [mixHand, mixExt, mixInbox]
                  && mixLine.items[0].kept && mixLine.items[0].byHand
                  && !mixLine.items[1].kept && !mixLine.items[2].kept
                  && FileManager.default.fileExists(atPath: mixInbox.path),
                  "putBack restores mixed pinned/inbox/external batch with exact order and flags")

        // Expire() & overflow letGo() remove immediately
        let expLine = self.line()
        expLine.maxItems = 2
        Line.keepMinutes = 1
        let expOld = try png("Reflow-\(widthTag)ExpOld.png")
        let expNew = try png("Reflow-\(widthTag)ExpNew.png")
        let expOldID = expLine.hang(expOld, quietly: true)!
        _ = expLine.hang(expNew, quietly: true)!
        expLine.items[1].hungAt = Date().addingTimeInterval(-120)
        expLine.expire(now: Date())
        try check(expLine.items.map(\.url) == [expNew] && !expLine.items.contains { $0.id == expOldID },
                  "expire() immediately removes expired cards")

        // 3. Scrollable line scroll clamping & knotX sync on delete.
        let scrollLine = self.line()
        Line.keepOnLine = 100
        scrollLine.visibleCount = 4
        let handPin = try png("Reflow-\(widthTag)ScrollPin.png")
        _ = scrollLine.hangKept(handPin)
        let scrollPinID = scrollLine.items[0].id
        var scrollIDs: [UUID] = []
        for i in 0..<5 {
            scrollIDs.append(scrollLine.hang(try png("Reflow-\(widthTag)Scroll-\(i).png"), quietly: true)!)
        }
        // Total 6 items, visible 4 => maxScroll = 2 * spacing
        scrollLine.scroll(by: 10_000)
        try check(abs(scrollLine.scroll - 2 * Layout.spacing) < 0.5 && scrollLine.canScroll,
                  "Scrollable line reaches 2-spacing max scroll before delete")
        scrollLine.discard(scrollIDs[4])
        try check(scrollLine.items.count == 5
                  && abs(scrollLine.scroll - Layout.spacing) < 0.5
                  && scrollLine.canScroll,
                  "Deleting a card on a max-scrolled line immediately clamps scroll to new maximum")
        scrollLine.discard(scrollIDs[3])
        try check(scrollLine.items.count == 4
                  && !scrollLine.canScroll
                  && scrollLine.scroll == 0,
                  "Deleting down to visibleCount disables canScroll and clamps scroll to 0")
        try check(Layout.knotX(for: scrollLine, width: width) != nil,
                  "Knot stays visible while pinned card remains")
        scrollLine.discard(scrollPinID)
        try check(scrollLine.keptCount == 0
                  && scrollLine.lastKeptIndex == nil
                  && Layout.knotX(for: scrollLine, width: width) == nil,
                  "Deleting the last pinned card immediately clears lastKeptIndex and knotX")

        // 4. Search mode deletion: immediate removal, NO -40pt upward ghost, and GrabView guard.
        let searchLine = self.line()
        Line.keepOnLine = 100
        searchLine.visibleCount = 4
        let m1URL = root.appendingPathComponent("ReflowMatch-\(widthTag)1.dat")
        let m2URL = root.appendingPathComponent("ReflowMatch-\(widthTag)2.dat")
        try Data("match1".utf8).write(to: m1URL)
        try Data("match2".utf8).write(to: m2URL)
        let h1URL = try png("ReflowOther-\(widthTag)1.png", red: 0.9)
        let m1ID = searchLine.hang(m1URL, quietly: true)!
        let m2ID = searchLine.hang(m2URL, quietly: true)!
        let h1ID = searchLine.hang(h1URL, quietly: true)!
        for i in 0..<3 {
            _ = searchLine.hang(try png("ReflowOtherExtra-\(widthTag)\(i).png"), quietly: true)
        }
        searchLine.scroll(by: 2 * Layout.spacing) // scroll = 2 * spacing before search
        let searchHarness = SelectionPanelHarness(line: searchLine, panelWidth: effectiveWidth, updateCapacity: false)
        let searchDelegate = searchHarness.delegate
        let searchDropView = searchHarness.dropView
        searchLine.scroll(by: 2 * Layout.spacing)
        searchLine.query = "ReflowMatch"
        pump(0.2)
        searchHarness.stopMouseTimer()
        searchDelegate.wanted = false
        let searchCleanup = { searchHarness.tearDown() }
        defer { searchCleanup() }

        // Verify CardRemovalModifier distinguishes search-hidden item vs deleted item.
        try check(searchLine.itemIndexByID[h1ID] != nil && !searchLine.shown.contains { $0.id == h1ID },
                  "Search-hidden item stays in itemIndexByID so its removal keeps the search rise transition")
        let m1Grab = allGrabs(searchDropView).first { $0.url == m1URL }!
        let m1PreFrame = searchDelegate.cardFrame(for: m1ID)
        searchLine.discard(m1ID)
        try check(searchLine.itemIndexByID[m1ID] == nil
                  && !searchLine.items.contains { $0.id == m1ID }
                  && searchLine.shown.map(\.id) == [m2ID]
                  && m1PreFrame != nil,
                  "Deleting in search mode removes card immediately from items and shown (itemIndexByID == nil suppresses -40pt ghost)")
        try check(m1Grab.hitTest(NSPoint(x: m1Grab.bounds.midX, y: m1Grab.bounds.midY)) == nil
                  && !m1Grab.isHovered,
                  "Deleted card's GrabView immediately refuses hitTest and hover even during removal transition")
        let m2CenteredX = Layout.x(index: 0, count: 1, width: searchDelegate.panel.frame.width,
                                   visible: searchLine.visibleCount, scroll: 0)
        pumpUntil(timeout: 0.8) {
            abs((searchLine.hitRects[m2ID]?.midX ?? 0) - m2CenteredX) < 1.0
        }
        try check(abs((searchLine.hitRects[m2ID]?.midX ?? 0) - m2CenteredX) < 1.0,
                  "Remaining search result reflows immediately after deleting sibling in search mode")
        searchLine.query = ""
        // 6 items initially - 1 deleted = 5 items, visibleCount = 4 => maxScroll = 1 * spacing
        try check(abs(searchLine.scroll - Layout.spacing) < 0.5,
                  "Clearing search after deleting in search mode clamps scroll to updated item count")
        searchCleanup()

        // 5. Stationary mouse under reflow: hover, cornerHovering, pointingHand, photoKeysFor, and Zoom refresh.
        let hoverLine = self.line()
        Line.keepOnLine = 100
        UserDefaults.standard.set(true, forKey: "zoomOn")
        hoverLine.visibleCount = 4
        var hoverURLs: [URL] = []
        var hoverIDs: [UUID] = []
        for i in 0..<5 {
            let u = try png("ReflowHover-\(widthTag)\(i).png", red: CGFloat(i) * 0.2)
            hoverURLs.append(u)
            hoverIDs.append(hoverLine.hang(u, quietly: true)!)
        }
        // With visibleCount = 4, 5 items ([4,3,2,1,0]), scroll = 0: visible cards on screen are indices 0,1,2,3 (IDs 4,3,2,1).
        let hoverHarness = SelectionPanelHarness(line: hoverLine, panelWidth: effectiveWidth, updateCapacity: false)
        let hoverDelegate = hoverHarness.delegate
        let hoverDropView = hoverHarness.dropView
        pump(0.25)
        hoverHarness.stopMouseTimer()
        hoverDelegate.wanted = false
        defer { hoverHarness.tearDown(hideZoom: true) }

        let card1ID = hoverIDs[1]
        let card2ID = hoverIDs[2]
        let rectCard2 = hoverLine.hitRects[card2ID]!
        let stationaryCornerScreen = NSPoint(
            x: hoverDelegate.panel.frame.minX + rectCard2.minX + 10,
            y: hoverDelegate.panel.frame.maxY - (rectCard2.minY + 10)
        )
        let grabCard2 = allGrabs(hoverDropView).first { $0.url == hoverURLs[2] }!
        hoverDelegate.tick(at: stationaryCornerScreen)
        pump(0.4)
        hoverDelegate.tick(at: stationaryCornerScreen)
        try check(grabCard2.isHovered && grabCard2.hoveredCorner == .leading
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand
                  && !hoverDelegate.panel.ignoresMouseEvents
                  && hoverDelegate.photoKeysFor == card2ID
                  && hoverDelegate.zoom.shownID == card2ID,
                  "Stationary cursor on card 2 corner activates hover, corner border, pointingHand, Delete hotkey, and Zoom")

        // Delete card 2 WITHOUT moving the mouse: card 2 clears immediately, and card 1 slides left into slot 2 under stationaryCornerScreen.
        hoverLine.pressCorner(card2ID)
        hoverDelegate.tick(at: stationaryCornerScreen)
        let grabCard1 = allGrabs(hoverDropView).first { $0.url == hoverURLs[1] }!
        try check(!hoverLine.items.contains { $0.id == card2ID }
                  && !grabCard2.isHovered && grabCard2.hoveredCorner == nil
                  && hoverDelegate.zoom.shownID != card2ID,
                  "Immediately after card 2 deletes, deleted card 2 clears hover, corner state, and old Zoom")

        pumpUntil(timeout: 0.8, step: 0.02) {
            hoverDelegate.tick(at: stationaryCornerScreen)
            return grabCard1.isHovered
                && GrabView.isPointingHandCursorActive
                && hoverDelegate.photoKeysFor == card1ID
        }
        try check(!grabCard2.isHovered && grabCard2.hoveredCorner == nil
                  && grabCard1.isHovered
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand
                  && !hoverDelegate.panel.ignoresMouseEvents
                  && hoverDelegate.photoKeysFor == card1ID,
                  "Sliding card 1 takes over hover, pointingHand, and hotkey under stationary cursor")
        // Once the spring finishes sliding card 1 into slot 2 and Zoom's 0.35s delay elapses,
        // card 1 activates cornerHovering border and Zoom.
        pumpUntil(timeout: 1.5, step: 0.03) {
            hoverDelegate.tick(at: stationaryCornerScreen)
            return grabCard1.isHovered && grabCard1.hoveredCorner == .leading && hoverDelegate.zoom.shownID == card1ID
        }
        hoverDelegate.tick(at: stationaryCornerScreen)
        try check(grabCard1.isHovered && grabCard1.hoveredCorner == .leading
                  && GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.pointingHand
                  && hoverDelegate.zoom.shownID == card1ID,
                  "Once reflow settles under stationary cursor, card 1 activates cornerHovering border and Zoom (card1=\(card1ID), zoomShown=\(String(describing: hoverDelegate.zoom.shownID)), zoomCand=\(String(describing: hoverDelegate.zoom.candidate)), corner=\(String(describing: grabCard1.hoveredCorner)), g1Origin=\(grabCard1.convert(NSPoint.zero, to: nil)), r1=\(String(describing: hoverLine.hitRects[card1ID])))")

        // Now delete cards until stationaryCornerScreen sits over empty gap/space.
        hoverLine.pressCorner(hoverIDs[1])
        hoverLine.pressCorner(hoverIDs[0])
        hoverLine.pressCorner(hoverIDs[3])
        hoverLine.pressCorner(hoverIDs[4])
        pumpUntil(timeout: 0.6, step: 0.02) {
            hoverDelegate.tick(at: stationaryCornerScreen)
            return hoverDelegate.panel.ignoresMouseEvents
                && GrabView.activeHoveredViewCount == 0
                && !GrabView.isPointingHandCursorActive
                && NSCursor.current == NSCursor.arrow
                && hoverDelegate.photoKeysFor == nil
        }
        try check(hoverDelegate.panel.ignoresMouseEvents
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow
                  && hoverDelegate.photoKeysFor == nil,
                  "Deleting remaining cards clears hover/cursor, restores arrow cursor and panel pass-through, and releases photo hotkeys")
        pumpUntil(timeout: 0.6, step: 0.02) {
            hoverDelegate.tick(at: stationaryCornerScreen)
            return hoverDelegate.zoom.shownID == nil
        }
        try check(hoverDelegate.zoom.shownID == nil,
                  "Zoom closes cleanly after card under stationary cursor is deleted leaving empty space")

        // 6. Cross-feature: trailing pin corner + background cursor reinforcement + immediate reflow & deletion cleanup.
        try check(!NSApp.isActive, "Background reinforcement cross-feature check runs while inactive")
        GrabView.resetHoverCursorStateForTesting()
        let crossLine = self.line()
        Line.keepOnLine = nil
        let crossA = try png("ReflowCross-\(widthTag)A.png", red: 0.25)
        let crossB = try png("ReflowCross-\(widthTag)B.png", red: 0.75)
        let crossAID = crossLine.hang(crossA, quietly: true)!
        let crossBID = crossLine.hang(crossB, quietly: true)!
        let crossHarness = SelectionPanelHarness(line: crossLine, panelWidth: effectiveWidth, updateCapacity: false)
        let crossDelegate = crossHarness.delegate
        let crossDropView = crossHarness.dropView
        pump(0.25)
        crossHarness.stopMouseTimer()
        crossDelegate.wanted = false
        defer { crossHarness.tearDown(hideZoom: true) }

        let rectCrossB = crossLine.hitRects[crossBID]!
        let stationaryTrailingScreen = NSPoint(
            x: crossDelegate.panel.frame.minX + rectCrossB.maxX - 10,
            y: crossDelegate.panel.frame.maxY - (rectCrossB.minY + 10)
        )
        let grabCrossB = allGrabs(crossDropView).first { $0.url == crossB }!
        let grabCrossA = allGrabs(crossDropView).first { $0.url == crossA }!
        crossDelegate.tick(at: stationaryTrailingScreen)
        try check(grabCrossB.isHovered && grabCrossB.hoveredCorner == .trailing
                  && BackgroundCursor.isEnabled
                  && GrabView.isPointingHandCursorActive
                  && GrabView.pendingCursorReinforcementCountForTesting == 2,
                  "Hovering trailing pin corner while inactive activates trailing border and schedules background cursor reinforcement")

        // Delete card B while stationary cursor sits on its trailing pin corner; card A slides into slot 0? Wait: with 2 cards -> 1 card, card A centers.
        // Verify deleted card B immediately clears trailing hover and leaves no stale hover; then move to centered card A's trailing corner and click to pin.
        crossLine.pressCorner(crossBID)
        crossDelegate.tick(at: stationaryTrailingScreen)
        try check(!crossLine.items.contains { $0.id == crossBID }
                  && !grabCrossB.isHovered && grabCrossB.hoveredCorner == nil,
                  "Deleting card while hovering trailing pin corner immediately clears deleted card hover and trailing border")

        pumpUntil(timeout: 1.5, step: 0.03) {
            crossDelegate.tick(at: stationaryTrailingScreen)
            return abs((crossLine.hitRects[crossAID]?.midX ?? 0) - Layout.x(index: 0, count: 1, width: crossDelegate.panel.frame.width, visible: crossLine.visibleCount, scroll: 0)) < 1.0
        }
        let rectCrossACentered = crossLine.hitRects[crossAID]!
        let centeredTrailingScreen = NSPoint(
            x: crossDelegate.panel.frame.minX + rectCrossACentered.maxX - 10,
            y: crossDelegate.panel.frame.maxY - (rectCrossACentered.minY + 10)
        )
        pumpUntil(timeout: 0.6, step: 0.03) {
            crossDelegate.tick(at: centeredTrailingScreen)
            return grabCrossA.isHovered && grabCrossA.hoveredCorner == .trailing
                && GrabView.isPointingHandCursorActive
        }
        try check(grabCrossA.isHovered && grabCrossA.hoveredCorner == .trailing
                  && GrabView.isPointingHandCursorActive,
                  "Remaining card A activates trailing pin corner hover after immediate reflow")

        // Click trailing pin corner on remaining card A to pin it, then unpin and delete via leading corner click.
        let pinLocal = NSPoint(x: grabCrossA.bounds.width - 10, y: grabCrossA.bounds.height - 10)
        let pinWin = grabCrossA.convert(pinLocal, to: nil)
        let pinDown = NSEvent.mouseEvent(with: .leftMouseDown, location: pinWin, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: crossDelegate.panel.windowNumber,
                                         context: nil, eventNumber: 301, clickCount: 1, pressure: 1)!
        let pinUp = NSEvent.mouseEvent(with: .leftMouseUp, location: pinWin, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: crossDelegate.panel.windowNumber,
                                       context: nil, eventNumber: 302, clickCount: 1, pressure: 1)!
        grabCrossA.mouseDown(with: pinDown)
        grabCrossA.mouseUp(with: pinUp)
        pump(0.1)
        try check(crossLine.items.first { $0.id == crossAID }?.kept == true
                  && crossLine.corner(of: crossAID) == nil
                  && crossLine.pinAction(of: crossAID) == .unpin,
                  "Reflowed card A still supports top-right pin corner interaction")

        crossLine.unpin(crossAID)
        pump(0.1)
        let leadingLocal = NSPoint(x: 10, y: grabCrossA.bounds.height - 10)
        let leadingWin = grabCrossA.convert(leadingLocal, to: nil)
        grabCrossA.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: leadingWin, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: crossDelegate.panel.windowNumber,
                                                       context: nil, eventNumber: 303, clickCount: 0, pressure: 0)!)
        try check(grabCrossA.isHovered && grabCrossA.hoveredCorner == .leading
                  && GrabView.pendingCursorReinforcementCountForTesting == 2,
                  "Unpinned card A restores leading corner hover and schedules background reinforcement")

        grabCrossA.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: leadingWin, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: crossDelegate.panel.windowNumber,
                                                      context: nil, eventNumber: 304, clickCount: 1, pressure: 1)!)
        grabCrossA.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp, location: leadingWin, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: crossDelegate.panel.windowNumber,
                                                    context: nil, eventNumber: 305, clickCount: 1, pressure: 1)!)
        let applyCountAfterDelete = GrabView.pointingHandApplyCountForTesting
        try check(crossLine.items.isEmpty
                  && !grabCrossA.isHovered && grabCrossA.hoveredCorner == nil
                  && GrabView.activeHoveredViewCount == 0
                  && !GrabView.isPointingHandCursorActive
                  && GrabView.pendingCursorReinforcementCountForTesting == 0
                  && NSCursor.current == NSCursor.arrow,
                  "Clicking leading corner to delete last card immediately clears hover, cancels background cursor reinforcement, and restores arrow cursor")
        pump(0.28)
        try check(!GrabView.isPointingHandCursorActive
                  && NSCursor.current == NSCursor.arrow
                  && GrabView.pointingHandApplyCountForTesting == applyCountAfterDelete,
                  "No cancelled background cursor reinforcement fires after deleting the last card")
    }
}
