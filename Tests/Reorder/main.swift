import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct CheckFailed: Error { let message: String }

@MainActor final class ReorderChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var passed = 0
    var window: NSWindow!

    init(root: URL) { self.root = root }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func pump(_ seconds: TimeInterval = 0.08) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func png(_ name: String, in folder: URL? = nil, red: CGFloat = 0.3) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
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

    func freshLine(resetDefaults: Bool = true) -> Line {
        if resetDefaults {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        }
        UserDefaults.standard.set(true, forKey: "soundOff")
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try! FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        line.visibleCount = 8
        line.revealed = true
        return line
    }

    func show(_ line: Line, width: CGFloat = 1100) {
        window?.orderOut(nil)
        window = NSWindow(contentRect: NSRect(x: 80, y: 200, width: width, height: Layout.panelHeight),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LineView(line: line))
        window.orderFront(nil)
        pump(0.45)
    }

    func grab(_ url: URL) throws -> GrabView {
        func all(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        guard let view = all(window.contentView!).first(where: { $0.url == url }) else {
            throw CheckFailed(message: "No GrabView for \(url.lastPathComponent)")
        }
        return view
    }

    func mouseEvent(_ type: NSEvent.EventType, windowPoint: NSPoint, clickCount: Int = 1,
                    modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        )!
    }

    func slotX(_ index: Int, in line: Line, width: CGFloat) -> CGFloat {
        Layout.x(index: index, count: line.shown.count, width: width,
                 visible: line.visibleCount, scroll: line.scroll, pinned: line.pinnedLead)
    }

    func run() throws {
        Inbox.useIsolatedFoldersForTesting(folder: root.appendingPathComponent("inbox", isDirectory: true))
        defer { Inbox.resetTestingOverrides() }
        try checkInsertionReorderPersistenceAndNumbers()
        try checkHysteresisAndNoOp()
        try checkUndoAndInterleavedActions()
        try checkDropDuringReorderUndoConsistency()
        try checkZoneIsolationAndByHand()
        try checkBoundariesSearchSelectionHeldDrop()
        try checkSecretReorder()
        try checkScrollingVisibleRangeOnly()
        try checkRealGrabViewDragAndDownwardCancel()
        print("\(passed) reorder checks passed")
    }

    func checkInsertionReorderPersistenceAndNumbers() throws {
        let line = freshLine()
        let a = try png("A.png"), b = try png("B.png", red: 0.5), c = try png("C.png", red: 0.7), d = try png("D.png", red: 0.9)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        let dID = line.hang(d, quietly: true)!
        let width: CGFloat = 1100

        let startX = slotX(3, in: line, width: width)
        let targetX = slotX(1, in: line, width: width) - 20
        try check(line.beginReorder(dID, atWindowX: startX - 6, windowY: 100, startWindowX: startX, startWindowY: 100, panelWidth: width),
                  "beginReorder succeeds for an eligible loose card")
        try check(line.updateReorder(windowX: targetX, windowY: 100, panelWidth: width),
                  "updateReorder succeeds across multiple cards")
        try check(line.items.map(\.id) == [aID, dID, bID, cID],
                  "Insertion reorder moves dragged item into target slot while shifting neighbors")
        try check(line.numbered(1) == cID && line.numbered(2) == bID && line.numbered(3) == dID && line.numbered(4) == aID,
                  "Command-number shortcuts reflect the live reordered sequence")
        try check(line.neighbours(of: dID, toTheLeft: true).map(\.id) == [aID]
                  && line.neighbours(of: dID, toTheLeft: false).map(\.id) == [bID, cID],
                  "Left/right neighbour actions follow the new order")

        line.commitReorder()
        try check(line.reorder == nil && line.settleToken(for: dID) == 1,
                  "commitReorder clears active reorder state and triggers settle sway")

        let restored = freshLine(resetDefaults: false)
        try check(restored.items.map(\.url.lastPathComponent) == ["A.png", "D.png", "B.png", "C.png"],
                  "Committed reorder persists across Line restart")
    }

    func checkHysteresisAndNoOp() throws {
        let line = freshLine()
        let a = try png("H-A.png"), b = try png("H-B.png", red: 0.6), c = try png("H-C.png", red: 0.9)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        let width: CGFloat = 1100

        let x1 = slotX(1, in: line, width: width)
        let x2 = slotX(2, in: line, width: width)
        let mid = (x1 + x2) / 2

        var undoCalls = 0
        line.onUndoableAction = { undoCalls += 1 }

        // Move slightly inside slot 2 and release -> no-op.
        try check(line.beginReorder(cID, atWindowX: x2 - 6, windowY: 100, startWindowX: x2, startWindowY: 100, panelWidth: width),
                  "No-op reorder can begin")
        line.updateReorder(windowX: mid - 6, windowY: 100, panelWidth: width) // inside hysteresis band (14pt)
        try check(line.items.map(\.id) == [aID, bID, cID],
                  "Hysteresis prevents premature swap just past midpoint")
        line.updateReorder(windowX: x2 - 2, windowY: 100, panelWidth: width)
        line.commitReorder()
        try check(!line.canPutBack && undoCalls == 0 && line.items.map(\.id) == [aID, bID, cID],
                  "Releasing in original slot creates no undo record and keeps order")

        // Cross midpoint - hysteresis, then jiggle back inside hysteresis band -> no oscillation.
        line.beginReorder(cID, atWindowX: x2 - 6, windowY: 100, startWindowX: x2, startWindowY: 100, panelWidth: width)
        line.updateReorder(windowX: mid - 16, windowY: 100, panelWidth: width)
        try check(line.items.map(\.id) == [aID, cID, bID],
                  "Crossing past midpoint minus hysteresis swaps adjacent cards")
        line.updateReorder(windowX: mid + 8, windowY: 100, panelWidth: width)
        try check(line.items.map(\.id) == [aID, cID, bID],
                  "Hysteresis prevents oscillation when pointer jiggles just right of midpoint")
        line.updateReorder(windowX: mid + 16, windowY: 100, panelWidth: width)
        try check(line.items.map(\.id) == [aID, bID, cID],
                  "Crossing past midpoint plus hysteresis moves back cleanly")
        line.commitReorder()
    }

    func checkUndoAndInterleavedActions() throws {
        let line = freshLine()
        let a = try png("U-A.png"), b = try png("U-B.png", red: 0.4), c = try png("U-C.png", red: 0.7), d = try png("U-D.png", red: 0.9)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        let dID = line.hang(d, quietly: true)!
        let width: CGFloat = 1100

        var undoCount = 0
        line.onUndoableAction = { undoCount += 1 }

        // Step 1: move D from 3 to 1 -> [A, D, B, C]
        line.beginReorder(dID, atWindowX: slotX(3, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: slotX(1, in: line, width: width) - 20, windowY: 100, panelWidth: width)
        line.commitReorder()
        try check(line.items.map(\.id) == [aID, dID, bID, cID] && line.canPutBack && undoCount == 1,
                  "Committed move pushes one undoable step")

        // Step 2: discard B -> [A, D, C]
        line.discard(bID)
        try check(line.items.filter { !$0.falling }.map(\.id) == [aID, dID, cID],
                  "Subsequent discard removes B")

        // Undo discard -> restores B, then undo reorder -> restores [A, B, C, D]
        line.putBack()
        try check(line.items.filter { !$0.falling }.map(\.url.lastPathComponent) == ["U-A.png", "U-D.png", "U-B.png", "U-C.png"],
                  "First undo puts discarded B back in reordered position")
        line.putBack()
        try check(line.items.filter { !$0.falling }.map(\.url.lastPathComponent) == ["U-A.png", "U-B.png", "U-C.png", "U-D.png"],
                  "Second undo restores original order before reorder")
        let persisted = freshLine(resetDefaults: false)
        try check(persisted.items.map(\.url.lastPathComponent) == ["U-A.png", "U-B.png", "U-C.png", "U-D.png"],
                  "Undoing reorder persists the restored order")
    }

    func checkDropDuringReorderUndoConsistency() throws {
        // Case 1: Another card to the left drops mid-drag while the dragged card stays in place -> no-op, no undo, no redundant save.
        let line1 = freshLine()
        let a1 = try png("D1-A.png"), b1 = try png("D1-B.png", red: 0.4), c1 = try png("D1-C.png", red: 0.7), d1 = try png("D1-D.png", red: 0.9)
        let a1ID = line1.hang(a1, quietly: true)!
        let b1ID = line1.hang(b1, quietly: true)!
        let c1ID = line1.hang(c1, quietly: true)!
        let d1ID = line1.hang(d1, quietly: true)!
        let width: CGFloat = 1100
        var undoCalls = 0
        line1.onUndoableAction = { undoCalls += 1 }

        line1.beginReorder(d1ID, atWindowX: slotX(3, in: line1, width: width), windowY: 100, panelWidth: width)
        line1.drop(a1ID, quietly: true)
        UserDefaults.standard.set(["__sentinel__"], forKey: "pegged")
        line1.commitReorder()
        try check(!line1.canPutBack && undoCalls == 0
                  && line1.items.filter { !$0.falling }.map(\.id) == [b1ID, c1ID, d1ID],
                  "Unmoved card after left-side drop does not create a spurious undo step")
        try check(UserDefaults.standard.stringArray(forKey: "pegged") == ["__sentinel__"],
                  "Unmoved card after left-side drop does not trigger redundant persistence")

        // Case 2: Another card to the left drops mid-drag AND dragged card moves -> undo restores exact relative position.
        let line2 = freshLine()
        let a2 = try png("D2-A.png"), b2 = try png("D2-B.png", red: 0.4), c2 = try png("D2-C.png", red: 0.7), d2 = try png("D2-D.png", red: 0.9)
        let a2ID = line2.hang(a2, quietly: true)!
        let b2ID = line2.hang(b2, quietly: true)!
        let c2ID = line2.hang(c2, quietly: true)!
        let d2ID = line2.hang(d2, quietly: true)!

        line2.beginReorder(d2ID, atWindowX: slotX(3, in: line2, width: width), windowY: 100, panelWidth: width)
        line2.updateReorder(windowX: slotX(0, in: line2, width: width) - 20, windowY: 100, panelWidth: width)
        line2.drop(a2ID, quietly: true)
        line2.commitReorder()
        try check(line2.canPutBack && line2.items.filter { !$0.falling }.map(\.id) == [d2ID, b2ID, c2ID],
                  "Moved card after left-side drop commits reorder and records undo step")
        line2.putBack()
        try check(line2.items.filter { !$0.falling }.map(\.id) == [b2ID, c2ID, d2ID],
                  "Undo after left-side drop restores dragged card to its exact relative slot")

        // Case 3: Pinned card moves left while another pinned card drops -> undo stays in pinned zone relative slot.
        let line3 = freshLine()
        let k0 = try png("D3-K0.png"), k1 = try png("D3-K1.png", red: 0.4), k2 = try png("D3-K2.png", red: 0.6), l0 = try png("D3-L0.png", red: 0.9)
        let k0ID = line3.hang(k0, quietly: true)!
        let k1ID = line3.hang(k1, quietly: true)!
        let k2ID = line3.hang(k2, quietly: true)!
        line3.pin(k0ID, quietly: true)
        line3.pin(k1ID, quietly: true)
        line3.pin(k2ID, quietly: true)
        let l0ID = line3.hang(l0, quietly: true)!

        line3.beginReorder(k2ID, atWindowX: slotX(2, in: line3, width: width), windowY: 100, panelWidth: width)
        line3.updateReorder(windowX: slotX(0, in: line3, width: width) - 20, windowY: 100, panelWidth: width)
        line3.drop(k0ID, quietly: true)
        line3.commitReorder()
        try check(line3.items.filter { !$0.falling }.map(\.id) == [k2ID, k1ID, l0ID],
                  "Moved pinned card after pinned drop commits within pinned zone")
        line3.putBack()
        try check(line3.items.filter { !$0.falling }.map(\.id) == [k1ID, k2ID, l0ID],
                  "Undo after pinned drop restores pinned card relative slot without crossing knot")
    }

    func checkZoneIsolationAndByHand() throws {
        let line = freshLine()
        let k0 = try png("K0.png"), k1 = try png("K1.png", red: 0.4), k2 = try png("K2.png", red: 0.5)
        let l0 = try png("L0.png", red: 0.7), l1 = try png("L1.png", red: 0.8), l2 = try png("L2.png", red: 0.9)
        let k0ID = line.hang(k0, quietly: true)!
        let k1ID = line.hang(k1, quietly: true)!
        line.pin(k0ID, quietly: true)
        line.pin(k1ID, quietly: true)
        let k2ID = line.hang(k2, quietly: true, byHand: true)!
        let l0ID = line.hang(l0, quietly: true)!
        let l1ID = line.hang(l1, quietly: true)!
        let l2ID = line.hang(l2, quietly: true)!
        let width: CGFloat = 1100

        // Drag pinned K0 past the right edge: must stay inside pinned zone [0...2], never cross knot.
        line.beginReorder(k0ID, atWindowX: slotX(0, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: width - 40, windowY: 100, panelWidth: width)
        line.commitReorder()
        try check(line.items.map(\.id) == [k1ID, k2ID, k0ID, l0ID, l1ID, l2ID]
                  && line.pinnedLead == 3
                  && line.items.prefix(3).allSatisfy(\.kept)
                  && line.items[1].byHand
                  && line.corner(of: k2ID) == .hide,
                  "Pinned card reorders within pinned zone without crossing knot or altering byHand state")

        // Drag loose L2 past the left edge: must stop at first loose index (3), never cross knot.
        line.beginReorder(l2ID, atWindowX: slotX(5, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: 20, windowY: 100, panelWidth: width)
        line.commitReorder()
        try check(line.items.map(\.id) == [k1ID, k2ID, k0ID, l2ID, l0ID, l1ID]
                  && line.pinnedLead == 3
                  && !line.items[3].kept,
                  "Loose card stops at knot boundary and never becomes pinned")

        line.putBack()
        line.putBack()
        try check(line.items.map(\.id) == [k0ID, k1ID, k2ID, l0ID, l1ID, l2ID],
                  "Undo restores both loose and pinned reorders accurately")
    }

    func checkBoundariesSearchSelectionHeldDrop() throws {
        let line = freshLine()
        let a = try png("B-A.png"), b = try png("B-B.png", red: 0.6), c = try png("B-C.png", red: 0.9)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        let width: CGFloat = 1100

        // Search disables reorder and cancels an active reorder.
        line.query = "B-A"
        try check(!line.canReorder(aID) && !line.beginReorder(aID, atWindowX: 500, windowY: 100, panelWidth: width),
                  "Search mode disables reordering")
        line.query = ""

        line.beginReorder(cID, atWindowX: slotX(2, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: slotX(0, in: line, width: width) - 20, windowY: 100, panelWidth: width)
        try check(line.items.map(\.id) == [cID, aID, bID], "Pre-search reorder temporarily moved C")
        line.query = "B-A"
        try check(line.reorder == nil && line.items.map(\.id) == [aID, bID, cID],
                  "Entering search mid-drag cancels reorder and restores original order")
        line.query = ""

        // Multi-select disables reorder.
        line.toggleSelection(aID)
        line.toggleSelection(bID)
        try check(!line.canReorder(aID) && !line.beginReorder(aID, atWindowX: 500, windowY: 100, panelWidth: width),
                  "Multi-select (>= 2) disables in-line reorder")
        line.clearSelection()

        // Held card disables reorder.
        line.setHeld(aID, true)
        try check(!line.canReorder(aID) && !line.beginReorder(aID, atWindowX: 500, windowY: 100, panelWidth: width),
                  "Held card cannot be dragged to reorder")
        line.setHeld(aID, false)
        line.land(aID)

        // Cancel restores order without creating undo step.
        line.beginReorder(cID, atWindowX: slotX(2, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: slotX(0, in: line, width: width) - 20, windowY: 100, panelWidth: width)
        line.cancelReorder()
        try check(line.reorder == nil && line.items.map(\.id) == [aID, bID, cID] && !line.canPutBack,
                  "cancelReorder restores snapshot order without leaving an undo step")

        // Dropping the dragged item mid-reorder cancels cleanly.
        line.beginReorder(bID, atWindowX: slotX(1, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: slotX(0, in: line, width: width) - 20, windowY: 100, panelWidth: width)
        line.drop(bID, quietly: true)
        try check(line.reorder == nil && line.items.contains { $0.id == bID && $0.falling },
                  "Dropping the dragged item mid-reorder clears reorder state safely")
    }

    func checkSecretReorder() throws {
        let line = freshLine()
        let a = try png("S-A.png"), b = try png("S-B.png", red: 0.7)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let sID = line.hangSecret("top-secret-password", for: 60)!
        let width: CGFloat = 1100

        line.beginReorder(sID, atWindowX: slotX(2, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: slotX(0, in: line, width: width) - 20, windowY: 100, panelWidth: width)
        line.commitReorder()
        try check(line.items.map(\.id) == [sID, aID, bID],
                  "Secret card can temporarily reorder within loose zone")

        let savedPaths = UserDefaults.standard.stringArray(forKey: "pegged") ?? []
        try check(!savedPaths.contains(where: { $0.contains("password") }) && savedPaths.count == 2,
                  "Secret card is never persisted to UserDefaults on reorder")

        line.putBack()
        try check(line.items.map(\.id) == [aID, bID, sID],
                  "Undo restores secret card to its original position by UUID")
    }

    func checkScrollingVisibleRangeOnly() throws {
        let line = freshLine()
        Line.keepOnLine = 100
        line.visibleCount = 8
        var ids: [UUID] = []
        for i in 0..<12 {
            ids.append(line.hang(try png("Scroll-\(i).png"), quietly: true)!)
        }
        line.pin(ids[0], quietly: true)
        line.pin(ids[1], quietly: true)
        let width: CGFloat = 1600
        // At scroll == 0, loose indices 2...5 are behind the knot; 6...11 are visible.
        line.beginReorder(ids[11], atWindowX: slotX(11, in: line, width: width), windowY: 100, panelWidth: width)
        line.updateReorder(windowX: 50, windowY: 100, panelWidth: width)
        line.commitReorder()
        let movedIndex = line.items.firstIndex { $0.id == ids[11] }
        try check(movedIndex == 6,
                  "Scrolling line restricts drag reorder to visible loose cards (stopped at index 6, got \(String(describing: movedIndex)))")
        Line.keepOnLine = nil
    }

    func checkRealGrabViewDragAndDownwardCancel() throws {
        let line = freshLine()
        let a = try png("G-A.png"), b = try png("G-B.png", red: 0.6), c = try png("G-C.png", red: 0.9)
        let aID = line.hang(a, quietly: true)!
        let bID = line.hang(b, quietly: true)!
        let cID = line.hang(c, quietly: true)!
        show(line, width: 1100)

        let width = window.contentView!.bounds.width
        let cView = try grab(c)
        let start = cView.convert(NSPoint(x: cView.bounds.midX, y: cView.bounds.midY), to: nil)
        let targetX = slotX(0, in: line, width: width) - 20

        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        let beforePB = pasteboard.changeCount
        var markupOpened = false
        // Wait > holdDuration after drag starts to ensure drag cancels long-press timer.
        cView.onLongPress = { markupOpened = true }

        // Slight pointer jitter (<= 7pt) during click must still copy rather than swallowing as reorder.
        cView.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: start))
        cView.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: start.x - 6, y: start.y)))
        try check(!GrabView.isDragging && line.reorder == nil,
                  "GrabView ignores <= 7pt click jitter instead of starting reorder")
        cView.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: NSPoint(x: start.x - 6, y: start.y)))
        try check(pasteboard.changeCount == beforePB + 1 && line.copiedIDs == [cID],
                  "Releasing after <= 7pt jitter still triggers single-click copy")

        let beforeDragPB = pasteboard.changeCount
        cView.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: start))
        cView.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: start.x - 10, y: start.y)))
        try check(GrabView.isDragging && line.reorder?.draggedID == cID,
                  "GrabView enters in-line reorder after moving > 7pt")

        cView.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: targetX, y: start.y)))
        pump(0.55)
        try check(!markupOpened && line.items.map(\.id) == [cID, aID, bID],
                  "Dragging in GrabView reorders cards and cancels long-press Markup timer")

        cView.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: NSPoint(x: targetX, y: start.y)))
        pump(0.45)
        try check(!GrabView.isDragging && line.reorder == nil && pasteboard.changeCount == beforeDragPB,
                  "Releasing GrabView finishes reorder without triggering single-click copy")
        try check(line.settleToken(for: cID) == 1 && line.canPutBack,
                  "Releasing GrabView records undo step and increments settle token")

        // Right-click during reorder cancels cleanly.
        let cViewAfter = try grab(c)
        let cCenter = cViewAfter.convert(NSPoint(x: cViewAfter.bounds.midX, y: cViewAfter.bounds.midY), to: nil)
        cViewAfter.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: cCenter))
        cViewAfter.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: cCenter.x + 10, y: cCenter.y)))
        cViewAfter.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: slotX(2, in: line, width: width) + 20, y: cCenter.y)))
        try check(line.items.map(\.id) == [aID, bID, cID], "Drag moved C back to right before right-click interrupt")
        cViewAfter.rightMouseDown(with: mouseEvent(.rightMouseDown, windowPoint: NSPoint(x: slotX(2, in: line, width: width), y: cCenter.y)))
        try check(!GrabView.isDragging && line.reorder == nil && line.items.map(\.id) == [cID, aID, bID],
                  "Right-click mid-drag cancels reorder and resets GrabView.isDragging")

        // Downward drag below panel threshold (y < -12) cancels reorder and hands off to external drag.
        let cViewDown = try grab(c)
        var externalDragItems: [NSDraggingItem] = []
        cViewDown.externalDragSessionHandler = { items, _ in
            externalDragItems = items
            return true
        }
        let downStart = cViewDown.convert(NSPoint(x: cViewDown.bounds.midX, y: cViewDown.bounds.midY), to: nil)
        cViewDown.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: downStart))
        cViewDown.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: downStart.x + 10, y: downStart.y)))
        cViewDown.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: slotX(2, in: line, width: width) + 20, y: downStart.y)))
        try check(line.items.map(\.id) == [aID, bID, cID], "Card reorders horizontally before dropping below panel")
        cViewDown.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: NSPoint(x: slotX(2, in: line, width: width), y: -20)))
        let handedOffURL = (externalDragItems.first?.item as? URL)?.standardizedFileURL
        try check(line.reorder == nil && line.items.map(\.id) == [cID, aID, bID] && line.draggingID == cID && GrabView.isDragging
                  && externalDragItems.count == 1 && handedOffURL == c.standardizedFileURL,
                  "Dragging downward below panel cancels in-line reorder and starts external drag")
        cViewDown.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: NSPoint(x: slotX(2, in: line, width: width), y: -20)))
        line.draggingID = nil
        GrabView.isDragging = false
    }

    func cleanUp() {
        window?.orderOut(nil)
        pasteboard.releaseGlobally()
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }
}

@main struct RunReorderChecks {
    @MainActor static func main() {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        guard Bundle.main.bundleIdentifier == "local.tendedero.reorder-checks", CommandLine.arguments.count == 2 else {
            fatalError("Run with scripts/test-reorder.sh")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let checks = ReorderChecks(root: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        defer { checks.cleanUp() }
        do {
            try checks.run()
        } catch {
            print("FAIL: \(error)")
            exit(1)
        }
    }
}
