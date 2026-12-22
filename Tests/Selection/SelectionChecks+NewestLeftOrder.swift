import AppKit
import Foundation
@testable import TendederoCore

extension SelectionChecks {
    func checkNewestLeftOrder() throws {
        try checkInsertionAndPinUnpinLeftmost()
        try checkOverflowEvictsOldestRightmost()
        try checkScrollLayoutBoundsAndDirections()
        try checkKeyboardNavigationAndSearchCopyFirst()
        try checkPersistenceOrderMigrationAndIdempotency()
        try checkHeadPriorityThumbnailPipeline()
    }

    private func checkInsertionAndPinUnpinLeftmost() throws {
        let line = self.line()
        let a = try png("Order-A.png", red: 0.1)
        let b = try png("Order-B.png", red: 0.2)
        let c = try png("Order-C.png", red: 0.3)
        let p1 = try png("Order-P1.png", red: 0.4)
        let p2 = try png("Order-P2.png", red: 0.5)
        let d = try png("Order-D.png", red: 0.6)
        let e = try png("Order-E.png", red: 0.7)
        let p3 = try png("Order-P3.png", red: 0.8)

        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        try check(line.items.map(\.id) == [cID, bID, aID],
                  "Loose hangs insert at the leftmost slot (newest -> oldest)")

        let p1ID = line.hang(p1, quietly: true, byHand: true)!
        let p2ID = line.hang(p2, quietly: true, byHand: true)!
        try check(line.items.map(\.id) == [p2ID, p1ID, cID, bID, aID] && line.keptCount == 2,
                  "byHand hangs insert at index 0 (leftmost of pinned zone)")

        line.scroll = 120
        let droppedLoose = line.hangDropped([d, e], zone: .loose, quietly: true)
        try check(line.items.map(\.id) == [p2ID, p1ID] + droppedLoose + [cID, bID, aID] && line.scroll == 0,
                  "hangDropped(.loose) inserts at leftmost of loose zone and resets scroll to 0")

        let droppedPinned = line.hangDropped([p3], zone: .pinned, quietly: true)
        try check(line.items.map(\.id) == droppedPinned + [p2ID, p1ID] + droppedLoose + [cID, bID, aID],
                  "hangDropped(.pinned) inserts at leftmost of pinned zone")

        let secretID = line.hangSecret("newest-left-secret", for: 30)!
        try check(line.items.map(\.id).prefix(4) == [droppedPinned[0], p2ID, p1ID, secretID],
                  "hangSecret inserts at pinnedLead (leftmost of loose zone)")
        line.drop(secretID, quietly: true)

        // Pin moves card to index 0 (leftmost of pinned zone).
        line.pin(bID, quietly: true)
        try check(line.items.first?.id == bID && line.items[0].kept,
                  "pin(_:) moves card to leftmost index 0 of pinned zone")

        // Unpin moves card to leftmost of loose zone (immediately right of knot).
        line.unpin(bID)
        try check(line.items[line.keptCount].id == bID && !line.items[line.keptCount].kept,
                  "unpin(_:) moves card to leftmost of loose zone (keptCount)")

        // Undo unpin then undo pin restores original loose position.
        line.putBack()
        try check(line.items.first?.id == bID && line.items[0].kept,
                  "putBack after unpin restores leftmost pinned position")
        line.putBack()
        try check(line.items.map(\.id) == droppedPinned + [p2ID, p1ID] + droppedLoose + [cID, bID, aID],
                  "putBack after pin restores original loose index")
    }

    private func checkOverflowEvictsOldestRightmost() throws {
        let line = self.line()
        line.maxItems = 3
        let p = try png("Evict-Pinned.png", red: 0.1)
        let o1 = try png("Evict-Old1.png", red: 0.2)
        let o2 = try png("Evict-Old2.png", red: 0.3)
        let n1 = try png("Evict-New1.png", red: 0.4)
        let n2 = try png("Evict-New2.png", red: 0.5)

        let pID = line.hang(p, quietly: true, byHand: true)!
        _ = line.hang(o1, quietly: true)
        let o2ID = line.hang(o2, quietly: true)!
        // Line is [p, o2, o1] (count == 3). Hanging n1 evicts o1 (rightmost oldest), keeping [p, n1, o2].
        let n1ID = line.hang(n1, quietly: true)!
        try check(line.items.map(\.id) == [pID, n1ID, o2ID],
                  "hang overflow evicts rightmost (oldest) loose card while keeping pinned and newer cards")

        // hangDropped(.loose) with [n2] evicts o2 (rightmost oldest), keeping [p, n2, n1].
        let n2IDs = line.hangDropped([n2], zone: .loose, quietly: true)
        try check(line.items.map(\.id) == [pID] + n2IDs + [n1ID],
                  "hangDropped overflow evicts rightmost (oldest) loose card")

        // Secret overflow also evicts rightmost loose card.
        let sID = line.hangSecret("evict-secret", for: 30)!
        try check(line.items.map(\.id) == [pID, sID, n2IDs[0]],
                  "hangSecret overflow evicts rightmost (oldest) loose card")
        line.drop(sID, quietly: true)

        // trim() evicts from rightmost oldest.
        let o1ID = line.hang(o1, quietly: true)! // [p, o1, n2]
        line.maxItems = 2
        line.trim()
        try check(line.items.map(\.id) == [pID, o1ID],
                  "trim() evicts rightmost (oldest) loose card down to maxItems")
    }

    private func checkScrollLayoutBoundsAndDirections() throws {
        let savedKeep = Line.keepOnLine
        defer { Line.keepOnLine = savedKeep }

        let line = self.line()
        Line.keepOnLine = 100
        line.visibleCount = 4
        var pIDs: [UUID] = []
        var lIDs: [UUID] = []
        for i in 0..<2 {
            pIDs.append(line.hang(try png("ScrollOrder-P\(i).png", red: 0.1), quietly: true, byHand: true)!)
        }
        for i in 0..<6 {
            lIDs.append(line.hang(try png("ScrollOrder-L\(i).png", red: CGFloat(i) * 0.15), quietly: true)!)
        }
        // Order: [p1, p0, l5, l4, l3, l2, l1, l0]
        let harness = SelectionPanelHarness(line: line, panelWidth: 1024, updateCapacity: false, revealed: true)
        let delegate = harness.delegate
        line.visibleCount = 4
        pump(0.35)
        harness.stopMouseTimer()
        defer { harness.tearDown() }

        let width = delegate.panel.frame.width
        let firstSlot = width / 2 - CGFloat(line.visibleCount - 1) * Layout.spacing / 2
        let pinned0X = Layout.x(index: 0, count: line.items.count, width: width, visible: 4, scroll: 0, pinned: 2)
        let newestLooseX = Layout.x(index: 2, count: line.items.count, width: width, visible: 4, scroll: 0, pinned: 2)
        let knotX = Layout.knotX(for: line, width: width)!
        try check(abs(pinned0X - firstSlot) < 0.5
                  && abs(newestLooseX - (firstSlot + 2 * Layout.spacing)) < 0.5
                  && abs(knotX - (firstSlot + 1.5 * Layout.spacing)) < 0.5,
                  "At scroll=0, pinned items anchor at firstSlot and newest loose hangs immediately right of knot")

        // Oldest rightmost items past width are out of fallbackHitRects at scroll=0.
        let rectsAtZero = Layout.fallbackHitRects(for: line, width: width)
        try check(rectsAtZero[pIDs[1]] != nil && rectsAtZero[lIDs[5]] != nil && rectsAtZero[lIDs[0]] == nil,
                  "At scroll=0, pinned and newest loose cards are hittable while far-right oldest cards are clipped")

        // Trackpad swipe left (deltaX < 0) increases scroll and pulls older cards in from right.
        let wheelLeft = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -Int32(Layout.spacing), wheel3: 0)!)!
        delegate.panel.sendEvent(wheelLeft)
        pump(0.15)
        try check(abs(line.scroll - Layout.spacing) < 0.5,
                  "Swiping left (deltaX < 0) increases scroll to bring older cards in from the right")
        let pinned0ScrolledX = Layout.x(index: 0, count: line.items.count, width: width, visible: 4, scroll: line.scroll, pinned: 2)
        try check(abs(pinned0ScrolledX - firstSlot) < 0.5,
                  "Pinned items remain anchored on the left while loose cards scroll")

        let rectsScrolled = Layout.fallbackHitRects(for: line, width: width)
        try check(rectsScrolled[lIDs[5]] == nil && rectsScrolled[lIDs[4]] != nil,
                  "Loose card scrolled behind knotX is excluded from hit rects while next loose card remains hittable")

        // Vertical wheel down (deltaY < 0) advances right toward older; wheel up (deltaY > 0) returns left.
        let vWheelDown = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -40, wheel2: 0, wheel3: 0)!)!
        delegate.panel.sendEvent(vWheelDown)
        try check(abs(line.scroll - (Layout.spacing + 40)) < 0.5,
                  "Vertical scroll down (deltaY < 0) increases scroll toward older cards")
        let vWheelUp = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 40, wheel2: 0, wheel3: 0)!)!
        delegate.panel.sendEvent(vWheelUp)
        let wheelRight = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(Layout.spacing), wheel3: 0)!)!
        delegate.panel.sendEvent(wheelRight)
        try check(abs(line.scroll) < 0.5,
                  "Swiping right (deltaX > 0) returns scroll to 0")
    }

    private func checkKeyboardNavigationAndSearchCopyFirst() throws {
        let savedKeep = Line.keepOnLine
        defer { Line.keepOnLine = savedKeep }

        // Search copyFirstMatch picks leftmost (newest) matching card.
        let searchLine = self.line()
        Line.keepOnLine = 100
        let oldMatch = root.appendingPathComponent("SearchMatch-Old.dat")
        let newMatch = root.appendingPathComponent("SearchMatch-New.dat")
        try Data("old".utf8).write(to: oldMatch)
        try Data("new".utf8).write(to: newMatch)
        let oldID = searchLine.hang(oldMatch, quietly: true)!
        let newID = searchLine.hang(newMatch, quietly: true)!

        let harness = SelectionPanelHarness(line: searchLine)
        defer { harness.tearDown() }
        searchLine.query = "SearchMatch"
        try check(searchLine.shown.map(\.id) == [newID, oldID],
                  "Search results preserve newest-left order")
        harness.delegate.copyFirstMatch()
        try check(copiedURLs.map(\.standardizedFileURL) == [newMatch.standardizedFileURL]
                  && searchLine.copiedIDs == [newID],
                  "Search Return (copyFirstMatch) copies the leftmost newest match")

        // Arrow navigation when line has ONLY pinned items starts at index 0.
        let pinnedOnly = self.line()
        Line.keepOnLine = 100
        let pA = pinnedOnly.hang(try png("PinnedOnly-A.png"), quietly: true, byHand: true)!
        let pB = pinnedOnly.hang(try png("PinnedOnly-B.png"), quietly: true, byHand: true)!
        pinnedOnly.moveHighlight(by: 1)
        try check(pinnedOnly.highlighted == pB,
                  "When only pinned cards exist, first arrow selects leftmost pinned card")
        pinnedOnly.moveHighlight(by: 1)
        try check(pinnedOnly.highlighted == pA,
                  "Right arrow moves across pinned cards from left to right")
    }

    private func checkPersistenceOrderMigrationAndIdempotency() throws {
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        defaults.set(true, forKey: "soundOff")

        let k1 = try png("Mig-Kept1.png", red: 0.1).standardizedFileURL
        let k2 = try png("Mig-Kept2.png", red: 0.2).standardizedFileURL
        let oldL = try png("Mig-LooseOld.png", red: 0.3).standardizedFileURL
        let midL = try png("Mig-LooseMid.png", red: 0.4).standardizedFileURL
        let newL = try png("Mig-LooseNew.png", red: 0.5).standardizedFileURL

        // Write legacy v1 order: [k1, k2, oldL, midL, newL] without lineOrderVersion.
        defaults.set([k1.path, k2.path, oldL.path, midL.path, newL.path], forKey: "pegged")
        defaults.set([k1.path, k2.path], forKey: "kept")
        defaults.set([k1.path], forKey: "byHand")
        defaults.removeObject(forKey: "lineOrderVersion")

        let migrated = Line(pasteboard: pasteboard, desktop: root.appendingPathComponent("desktop", isDirectory: true))
        let expectedURLs = [k1, k2, newL, midL, oldL]
        try check(migrated.items.map { $0.url.standardizedFileURL } == expectedURLs,
                  "Legacy v1 restore keeps pinned order unchanged and reverses loose cards to newest-left")
        try check(defaults.integer(forKey: "lineOrderVersion") == Line.currentOrderVersion,
                  "Legacy restore writes lineOrderVersion = 2 after migration")
        try check(defaults.stringArray(forKey: "pegged")?.map { URL(fileURLWithPath: $0).standardizedFileURL } == expectedURLs,
                  "Legacy restore persists migrated order immediately")

        // Second restore must be a no-op (idempotent).
        let secondRestore = Line(pasteboard: pasteboard, desktop: root.appendingPathComponent("desktop", isDirectory: true))
        try check(secondRestore.items.map { $0.url.standardizedFileURL } == expectedURLs,
                  "Subsequent restore is idempotent and does not reverse loose cards a second time")
    }

    private func checkHeadPriorityThumbnailPipeline() throws {
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        defaults.set(true, forKey: "soundOff")

        let line = self.line()
        line.visibleCount = 3
        var urls: [URL] = []
        for i in 0..<6 {
            let u = try png("ThumbPrio-\(i).png", red: CGFloat(i) * 0.15)
            urls.append(u)
            _ = line.hang(u, quietly: true)
        }
        line.save()

        let restored = Line(pasteboard: pasteboard, desktop: root.appendingPathComponent("desktop", isDirectory: true))
        restored.visibleCount = 3
        restored.startThumbnailPipeline(maxPixels: 320)
        pumpUntil(timeout: 3.0) { !restored.isLoadingThumbnails }
        try check(!restored.isLoadingThumbnails && restored.items.allSatisfy { !$0.needsAsyncThumb },
                  "Head-priority thumbnail pipeline finishes decoding all items cleanly")
    }
}
