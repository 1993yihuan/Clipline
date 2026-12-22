import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
    func checkActiveSwayAndTiltHitTestingAndInteractions() throws {
        let testLine = self.line()
        let p1 = try png("MotionClick-1.png", red: 0.2)
        let p2 = try png("MotionClick-2.png", red: 0.5)
        let p3 = try png("MotionClick-3.png", red: 0.85)
        let p1ID = testLine.hang(p1, quietly: true)!
        let p2ID = testLine.hang(p2, quietly: true)!
        let p3ID = testLine.hang(p3, quietly: true)!
        for item in testLine.items { testLine.markArrived(item.id) }

        let harness = SelectionPanelHarness(line: testLine)
        let delegate = harness.delegate
        let dropView = harness.dropView
        defer {
            GrabView.isDragging = false
            harness.tearDown()
        }

        // Wait past the 0.35s reveal slide corridor so clicks must hit GrabView directly via NSHostingView.hitTest.
        pump(0.5)
        // Stop background 30Hz mouseTimer so real cursor position doesn't race with deterministic motionState.step.
        harness.stopMouseTimer()
        // CI runners may enable macOS Reduce Motion; explicitly enable motionState for deterministic stepping.
        delegate.motionState.setDisabled(false)
        delegate.motionState.reset()
        try check(!delegate.isInRevealTransition() && testLine.hitRects.count == 3,
                  "Line settles past reveal transition with live hitRects for all cards")

        func grabView(in _: NSView, for url: URL) throws -> GrabView {
            try harness.grabView(for: url)
        }
        func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            harness.screenPoint(flippedX: flippedX, flippedY: flippedY)
        }
        func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            harness.windowPoint(flippedX: flippedX, flippedY: flippedY)
        }
        func sendPanelMouse(_ type: NSEvent.EventType, flippedX: CGFloat, flippedY: CGFloat,
                            shift: Bool = false, count: Int = 1) {
            harness.sendMouse(type, flippedX: flippedX, flippedY: flippedY, shift: shift, count: count)
        }

        var simTime: TimeInterval = 10.0
        func driveMotion(targetID: UUID, sweepLeftToRight: Bool = true) throws -> (rect: CGRect, state: CardMotionItemState) {
            let inputs = testLine.shown.compactMap { item -> CardMotionInput? in
                guard let rect = testLine.hitRects[item.id] else { return nil }
                return CardMotionInput(id: item.id, rect: rect, isSuppressed: false)
            }
            guard let targetRect = testLine.hitRects[targetID] else {
                throw CheckFailed(message: "Missing hitRect for card \(targetID)")
            }
            let startX = sweepLeftToRight ? targetRect.minX - 60 : targetRect.maxX + 60
            let crossX = sweepLeftToRight ? targetRect.maxX + 420 : targetRect.minX - 420
            let sweepY = targetRect.midY
            // Clear any prior hover stillness on targetID before swiping.
            delegate.motionState.step(mouseInPanel: CGPoint(x: startX, y: targetRect.maxY + 260), cards: inputs, now: simTime)
            simTime += 1.0 / 30.0
            delegate.motionState.step(mouseInPanel: CGPoint(x: startX, y: sweepY), cards: inputs, now: simTime)
            simTime += 1.0 / 30.0
            delegate.motionState.step(mouseInPanel: CGPoint(x: crossX, y: sweepY), cards: inputs, now: simTime)
            let farPoint = CGPoint(x: sweepLeftToRight ? targetRect.maxX + 720 : targetRect.minX - 720,
                                   y: targetRect.maxY + 360)
            let state = delegate.motionState.card(for: targetID)
            for _ in 0..<15 {
                simTime += 1.0 / 30.0
                delegate.motionState.step(mouseInPanel: farPoint, cards: inputs, now: simTime)
                if abs(state.pitch) > 0.5 && abs(state.yaw) > 0.5 && abs(state.breezeAngle) > 0.5 {
                    break
                }
            }
            pump(0.02)
            try check(abs(state.pitch) > 0.5 && abs(state.yaw) > 0.5 && abs(state.breezeAngle) > 0.5,
                      "Card motion is actively tilted in 3D and swaying (pitch=\(state.pitch), yaw=\(state.yaw), breeze=\(state.breezeAngle))")
            return (targetRect, state)
        }

        // 1. Direct hitTest and immediate click copy during active 3D tilt + breeze (with animation stepping mid-click).
        let (r1, state1) = try driveMotion(targetID: p1ID)
        let grab1 = try grabView(in: dropView, for: p1)
        let grab1ID = ObjectIdentifier(grab1)
        let p1CenterWin = windowPoint(flippedX: r1.midX, flippedY: r1.midY)
        try check(delegate.panel.contentView?.hitTest(p1CenterWin) === grab1,
                  "NSHostingView.hitTest hits GrabView directly even with active 3D rotation3DEffect and breeze")

        // Moving onto card via mouseMoved handler flips ignoresMouseEvents immediately without waiting for tick().
        delegate.panel.ignoresMouseEvents = true
        delegate.handleRevealedMouseMove(at: screenPoint(flippedX: r1.midX, flippedY: r1.midY))
        try check(!delegate.panel.ignoresMouseEvents,
                  "Revealed mouseMoved immediately clears panel pass-through on entering card")

        pasteboard.clearContents()
        pasteboard.setString("before-active-motion", forType: .string)
        let beforeMotionCopy = pasteboard.changeCount
        sendPanelMouse(.leftMouseDown, flippedX: r1.midX, flippedY: r1.midY)
        let prevPitch = state1.pitch
        let inputsMidClick = testLine.shown.compactMap { item -> CardMotionInput? in
            guard let rect = testLine.hitRects[item.id] else { return nil }
            return CardMotionInput(id: item.id, rect: rect, isSuppressed: false)
        }
        simTime += 1.0 / 30.0
        delegate.motionState.step(mouseInPanel: CGPoint(x: r1.maxX + 420, y: r1.maxY + 300),
                                  cards: inputsMidClick, now: simTime)
        pump(0.015)
        try check(abs(state1.pitch - prevPitch) > 0.01,
                  "Card motion continues animating between mouseDown and mouseUp")
        sendPanelMouse(.leftMouseUp, flippedX: r1.midX, flippedY: r1.midY)
        try check(pasteboard.changeCount == beforeMotionCopy + 1
                  && testLine.copiedIDs == [p1ID]
                  && copiedURLs == [p1],
                  "Single click during active 3D tilt and sway completes copy immediately without waiting for settle")
        try check(ObjectIdentifier(try grabView(in: dropView, for: p1)) == grab1ID,
                  "GrabView instance identity is preserved across hover and copy updates")

        // Moving into gap via mouseMoved immediately restores pass-through without waiting for tick().
        let gapX = (r1.maxX + (testLine.hitRects[p2ID]?.minX ?? r1.maxX + 24)) / 2
        delegate.handleRevealedMouseMove(at: screenPoint(flippedX: gapX, flippedY: r1.midY))
        try check(delegate.panel.ignoresMouseEvents,
                  "Revealed mouseMoved immediately restores pass-through when moving into gap")

        // 2. Shift-click selection during active 3D tilt + breeze.
        let (r2, _) = try driveMotion(targetID: p2ID)
        delegate.handleRevealedMouseMove(at: screenPoint(flippedX: r2.midX, flippedY: r2.midY))
        let beforeShiftPB = pasteboard.changeCount
        sendPanelMouse(.leftMouseDown, flippedX: r2.midX, flippedY: r2.midY, shift: true)
        sendPanelMouse(.leftMouseUp, flippedX: r2.midX, flippedY: r2.midY, shift: true)
        try check(testLine.selectedIDs == [p2ID] && pasteboard.changeCount == beforeShiftPB,
                  "Shift-click during active 3D tilt and sway toggles selection without copying")

        // 3. Double-click open during active 3D tilt + breeze (real down/up clickCount 1 -> 2 sequence).
        _ = try driveMotion(targetID: p1ID)
        try FileManager.default.removeItem(at: p1)
        sendPanelMouse(.leftMouseDown, flippedX: r1.midX, flippedY: r1.midY, count: 1)
        sendPanelMouse(.leftMouseUp, flippedX: r1.midX, flippedY: r1.midY, count: 1)
        sendPanelMouse(.leftMouseDown, flippedX: r1.midX, flippedY: r1.midY, count: 2)
        sendPanelMouse(.leftMouseUp, flippedX: r1.midX, flippedY: r1.midY, count: 2)
        try check(testLine.copiedIDs.isEmpty && testLine.selectedIDs.isEmpty,
                  "Double-click during active 3D tilt and sway opens card and clears copied badge and selection (copied=\(testLine.copiedIDs), selected=\(testLine.selectedIDs), hit=\(String(describing: delegate.panel.contentView?.hitTest(p1CenterWin))))")

        // 4. Drag (> 7pt) during active 3D tilt + breeze launches external drag without changing card order when !canScroll.
        let (r3BeforeDrag, _) = try driveMotion(targetID: p3ID, sweepLeftToRight: false)
        let grab3ForDrag = try grabView(in: dropView, for: p3)
        var p3ExternalDrags = 0
        grab3ForDrag.externalDragSessionHandler = { _, _ in
            p3ExternalDrags += 1
            return true
        }
        let targetSlotX = (testLine.hitRects[p1ID]?.minX ?? 40)
        sendPanelMouse(.leftMouseDown, flippedX: r3BeforeDrag.midX, flippedY: r3BeforeDrag.midY)
        sendPanelMouse(.leftMouseDragged, flippedX: r3BeforeDrag.midX + 12, flippedY: r3BeforeDrag.midY)
        sendPanelMouse(.leftMouseDragged, flippedX: targetSlotX, flippedY: r3BeforeDrag.midY)
        try check(!testLine.canScroll && p3ExternalDrags == 1 && GrabView.isDragging && testLine.draggingID == p3ID
                  && testLine.items.map(\.id) == [p3ID, p2ID, p1ID],
                  "Drag (> 7pt) during active 3D tilt and sway launches external drag without changing card order")
        GrabView.isDragging = false
        testLine.draggingID = nil
        sendPanelMouse(.leftMouseUp, flippedX: targetSlotX, flippedY: r3BeforeDrag.midY)
        grab3ForDrag.externalDragSessionHandler = nil
        pump(0.05)

        // 5. Corner cross click during active 3D tilt + breeze & deleted card hit-testing guard.
        let (r3Corner, _) = try driveMotion(targetID: p3ID)
        let grab3 = try grabView(in: dropView, for: p3)
        let beforeCornerPB = pasteboard.changeCount
        let cornerX = r3Corner.minX + 10
        let cornerY = r3Corner.minY + 10
        sendPanelMouse(.leftMouseDown, flippedX: cornerX, flippedY: cornerY)
        sendPanelMouse(.leftMouseUp, flippedX: cornerX, flippedY: cornerY)
        pump(0.05)
        try check(!testLine.items.contains(where: { $0.id == p3ID })
                  && testLine.items.map(\.id) == [p2ID, p1ID]
                  && pasteboard.changeCount == beforeCornerPB,
                  "Corner cross click during active 3D tilt and sway removes card immediately without copying")
        try check(grab3.hitTest(windowPoint(flippedX: r3Corner.midX, flippedY: r3Corner.midY)) == nil,
                  "Removed card immediately disables GrabView hitTest even during SwiftUI transition")

        // 6. GrabView hover callback tracks enter/exit and clears when hit testing is disabled.
        let hoverView = GrabView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        var hoverStates: [Bool] = []
        hoverView.onHoverChange = { hoverStates.append($0) }
        let hoverEvent = NSEvent.enterExitEvent(with: .mouseEntered, location: NSPoint(x: 20, y: 20),
                                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: 0, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
        let exitEvent = NSEvent.enterExitEvent(with: .mouseExited, location: NSPoint(x: 200, y: 200),
                                               modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: 0, context: nil, eventNumber: 2, trackingNumber: 0, userData: nil)!
        hoverView.mouseEntered(with: hoverEvent)
        hoverView.isHitTestingEnabled = false
        pump(0.02)
        hoverView.isHitTestingEnabled = true
        hoverView.mouseEntered(with: hoverEvent)
        hoverView.mouseExited(with: exitEvent)
        try check(hoverStates == [true, false, true, false],
                  "GrabView hover state tracks enter/exit and clears when hit testing disables")
    }

    func checkDeleteFallAnimations() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: NoteFolder.url, withIntermediateDirectories: true)

        func makeNote(_ name: String, text: String) throws -> URL {
            let url = NoteFolder.url.appendingPathComponent("fall-check-\(UUID().uuidString)-\(name)")
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }

        func makePDF(_ name: String, in folder: URL) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var box = CGRect(x: 0, y: 0, width: 160, height: 220)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
                throw CheckFailed(message: "Could not create PDF fixture")
            }
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 0.9, green: 0.94, blue: 1.0, alpha: 1))
            ctx.fill(box)
            ctx.endPDFPage()
            ctx.closePDF()
            return url
        }

        // 1. Line-level verification across all 4 card types and removal paths.
        let noteTrashURL = try makeNote("trash.txt", text: "Trash note title\nBody line for fall animation")
        let noteDesktopURL = try makeNote("desktop.txt", text: "Desktop note title\nMove to desktop")
        let notePruneURL = try makeNote("prune.txt", text: "Prune note title\nExternal deletion")
        let noteTakeDownURL = try makeNote("takedown.txt", text: "TakeDown note\nStaggered removal")
        let imgInboxURL = try png("Fall-Inbox.png", in: Inbox.folder, red: 0.8)
        let imgExtURL = try png("Fall-External.png", red: 0.4)
        let fileInboxURL = try makePDF("Fall-Doc.pdf", in: Inbox.folder)
        let folderExtURL = root.appendingPathComponent("FallFolder-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folderExtURL, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: folderExtURL.appendingPathComponent("item.txt"))

        defer {
            for u in [noteTrashURL, noteDesktopURL, notePruneURL, noteTakeDownURL] {
                try? fm.removeItem(at: u)
            }
        }

        let testLine = self.line()
        var fallen: [(id: UUID, kind: PeggedKind, isSecret: Bool, cg: CGImage?)] = []
        testLine.onFall = { item in
            let cg = testLine.resolvedThumb(for: item).cgImage(forProposedRect: nil, context: nil, hints: nil)
            fallen.append((item.id, item.kind, item.isSecret, cg))
        }

        let noteTrashID = testLine.hang(noteTrashURL, quietly: true)!
        let noteDesktopID = testLine.hang(noteDesktopURL, quietly: true)!
        let notePruneID = testLine.hang(notePruneURL, quietly: true)!
        let noteTakeDownID = testLine.hang(noteTakeDownURL, quietly: true)!
        let imgInboxID = testLine.hang(imgInboxURL, quietly: true)!
        let imgExtID = testLine.hang(imgExtURL, quietly: true)!
        let fileInboxID = testLine.hang(fileInboxURL, quietly: true)!
        let folderExtID = testLine.hang(folderExtURL, quietly: true)!
        let secretDiscardID = testLine.hangSecret("s3cr3t-discard", for: 30)!

        // Populate Note.peek as PeggedView does on render before external deletion.
        _ = Note.cached(notePruneURL)
        try check(testLine.items.first { $0.id == noteTrashID }?.thumb.representations.isEmpty == true,
                  "Text note starts with unrasterized placeholder thumb before deletion")

        // 1a. Text note trash (pressCorner -> discard -> trash)
        testLine.pressCorner(noteTrashID)
        try check(!fm.fileExists(atPath: noteTrashURL.path)
                  && !testLine.items.contains(where: { $0.id == noteTrashID })
                  && fallen.contains(where: { $0.id == noteTrashID && $0.cg != nil }),
                  "Trashing text note via pressCorner removes it immediately and triggers onFall with non-nil CGImage")
        testLine.putBack()
        try fm.removeItem(at: noteTrashURL)

        // 1b. Text note saveToDesktop (moves note out of NoteFolder before drop)
        testLine.saveToDesktop(noteDesktopID)
        let desktopNoteTarget = root.appendingPathComponent("desktop", isDirectory: true)
            .appendingPathComponent(noteDesktopURL.lastPathComponent)
        try check(!testLine.items.contains(where: { $0.id == noteDesktopID })
                  && fm.fileExists(atPath: desktopNoteTarget.path)
                  && fallen.contains(where: { $0.id == noteDesktopID && $0.cg != nil }),
                  "Moving inbox text note to Desktop removes it immediately and triggers onFall with non-nil CGImage")
        testLine.putBack()
        try fm.removeItem(at: noteDesktopURL)

        // 1c. Text note prune (external deletion while Note.peek is cached)
        try fm.removeItem(at: notePruneURL)
        testLine.prune()
        pumpUntil(timeout: 2.0) {
            !testLine.items.contains(where: { $0.id == notePruneID })
        }
        try check(fallen.contains(where: { $0.id == notePruneID && $0.cg != nil }),
                  "Pruning externally deleted text note renders cached Note via onFall with non-nil CGImage")

        // 1d. Generic file trash & external folder discard
        let expectedFolderSub = FileThumbnail.metadataSubtitle(for: folderExtURL)
        testLine.discard(fileInboxID)
        try check(!fm.fileExists(atPath: fileInboxURL.path)
                  && !testLine.items.contains(where: { $0.id == fileInboxID })
                  && fallen.contains(where: { $0.id == fileInboxID && $0.cg != nil }),
                  "Trashing generic file removes it immediately and triggers onFall with non-nil CGImage")
        testLine.putBack()

        testLine.discard(folderExtID)
        try check(fm.fileExists(atPath: folderExtURL.path)
                  && FileThumbnail.metadataSubtitle(for: folderExtURL) == expectedFolderSub
                  && !testLine.items.contains(where: { $0.id == folderExtID })
                  && fallen.contains(where: { $0.id == folderExtID && $0.cg != nil }),
                  "Discarding generic folder removes it immediately, triggers onFall with non-nil CGImage, and preserves subtitle")
        _ = testLine.steps.popLast()

        // 1e. Image trash/discard & secret discard
        testLine.discard(imgInboxID)
        try check(!fm.fileExists(atPath: imgInboxURL.path)
                  && fallen.contains(where: { $0.id == imgInboxID && $0.cg != nil }),
                  "Trashing inbox image triggers onFall with non-nil CGImage")
        testLine.putBack()

        testLine.discard(imgExtID)
        testLine.discard(secretDiscardID)
        try check(fallen.contains(where: { $0.id == imgExtID && $0.cg != nil })
                  && fallen.contains(where: { $0.id == secretDiscardID && $0.isSecret && $0.cg != nil }),
                  "Discarding external image and secret card both trigger onFall with non-nil CGImage")

        // 1f. Secret timeout auto-fall
        let secretTimeoutID = testLine.hangSecret("s3cr3t-timeout", for: 0.08)!
        pumpUntil(timeout: 2.0) {
            fallen.contains(where: { $0.id == secretTimeoutID })
        }
        try check(fallen.contains(where: { $0.id == secretTimeoutID && $0.isSecret && $0.cg != nil }),
                  "Secret card expiration timeout triggers onFall with non-nil CGImage")

        // 1g. Staggered takeDown / clear
        testLine.clear()
        pumpUntil(timeout: 2.0) {
            fallen.contains(where: { $0.id == noteTakeDownID })
                && fallen.contains(where: { $0.id == imgInboxID })
                && fallen.contains(where: { $0.id == fileInboxID })
        }
        try check(fallen.contains(where: { $0.id == noteTakeDownID && $0.cg != nil })
                  && fallen.contains(where: { $0.id == imgInboxID && $0.cg != nil })
                  && fallen.contains(where: { $0.id == fileInboxID && $0.cg != nil }),
                  "takeDown/clear triggers onFall with non-nil CGImage for all inbox items")
        testLine.putBack()
        try check(fm.fileExists(atPath: noteTakeDownURL.path)
                  && fm.fileExists(atPath: imgInboxURL.path)
                  && fm.fileExists(atPath: fileInboxURL.path),
                  "putBack restores all items trashed by takeDown/clear")

        // 2. Restored deferred-decode items (needsAsyncThumb == true, empty thumb) deleted before async decode completes.
        let asyncImgURL = try png("Fall-Deferred.png", in: Inbox.folder, red: 0.9)
        let asyncFileURL = try makePDF("Fall-Deferred.pdf", in: Inbox.folder)
        let asyncNoteURL = try makeNote("deferred.txt", text: "Deferred note\nLine 2")
        defer { try? fm.removeItem(at: asyncNoteURL) }

        let prepLine = self.line()
        _ = prepLine.hang(asyncImgURL, quietly: true)!
        _ = prepLine.hang(asyncFileURL, quietly: true)!
        _ = prepLine.hang(asyncNoteURL, quietly: true)!
        prepLine.save()

        let restoredLine = Line(pasteboard: pasteboard, desktop: root.appendingPathComponent("desktop", isDirectory: true))
        restoredLine.maxItems = 100
        restoredLine.visibleCount = 8
        restoredLine.revealed = true
        // Cancel background async decoding immediately to simulate deletion while needsAsyncThumb == true.
        restoredLine.thumbnailTask?.cancel()
        restoredLine.thumbnailTask = nil

        var restoredFallen: [(id: UUID, kind: PeggedKind, cg: CGImage?)] = []
        restoredLine.onFall = { item in
            let cg = restoredLine.resolvedThumb(for: item).cgImage(forProposedRect: nil, context: nil, hints: nil)
            restoredFallen.append((item.id, item.kind, cg))
        }
        let rImg = restoredLine.items.first { $0.url.standardizedFileURL == asyncImgURL.standardizedFileURL }!
        let rFile = restoredLine.items.first { $0.url.standardizedFileURL == asyncFileURL.standardizedFileURL }!
        let rNote = restoredLine.items.first { $0.url.standardizedFileURL == asyncNoteURL.standardizedFileURL }!
        try check(rImg.thumb.representations.isEmpty && rImg.needsAsyncThumb
                  && rFile.thumb.representations.isEmpty && rFile.needsAsyncThumb
                  && rNote.thumb.representations.isEmpty,
                  "Restored items start with unrasterized placeholder thumbs before async pipeline finishes")

        restoredLine.trash(rImg.id, quietly: true)
        restoredLine.trash(rFile.id, quietly: true)
        restoredLine.trash(rNote.id, quietly: true)
        try check(restoredFallen.count == 3
                  && restoredFallen.allSatisfy { $0.cg != nil },
                  "Trashing deferred-decode image, deferred generic file, and text note before async decode yields valid CGImages")
        restoredLine.putBack()
        restoredLine.putBack()
        restoredLine.putBack()
        try check(restoredLine.steps.isEmpty
                  && fm.fileExists(atPath: asyncImgURL.path)
                  && fm.fileExists(atPath: asyncFileURL.path)
                  && fm.fileExists(atPath: asyncNoteURL.path),
                  "putBack restores all deferred-decode trashed items from Trash")
        try? fm.removeItem(at: asyncNoteURL)

        // 3. End-to-end AppDelegate.fall -> CaptureFlight.fall integration + search-state cardFrame.
        let e2eNoteURL = try makeNote("e2e.txt", text: "E2E Fall Note\nVisible on line")
        let e2eImgURL = try png("E2E-Fall.png", in: Inbox.folder, red: 0.6)
        let e2eFileURL = try makePDF("E2E-Fall.pdf", in: Inbox.folder)
        defer { try? fm.removeItem(at: e2eNoteURL) }

        let e2eLine = self.line()
        let e2eNoteID = e2eLine.hang(e2eNoteURL, quietly: true)!
        let e2eImgID = e2eLine.hang(e2eImgURL, quietly: true)!
        let e2eFileID = e2eLine.hang(e2eFileURL, quietly: true)!
        let e2eSecretID = e2eLine.hangSecret("e2e-secret", for: 30)!

        let harness = SelectionPanelHarness(line: e2eLine)
        let delegate = harness.delegate
        defer { harness.tearDown() }
        pump(0.15)

        // Search filtering cardFrame alignment: matching item uses shown layout; filtered-out item returns nil.
        e2eLine.query = "E2E Fall Note"
        try check(e2eLine.isSearching && e2eLine.shown.map(\.id) == [e2eNoteID]
                  && delegate.cardFrame(for: e2eNoteID) != nil
                  && delegate.cardFrame(for: e2eImgID) == nil,
                  "cardFrame respects active search filtering (shown item has frame, filtered-out item returns nil)")
        e2eLine.query = ""

        if !AppDelegate.reducesMotion {
            let baselineFalls = CaptureFlight.fallsInProgress
            e2eLine.trash(e2eNoteID, quietly: true)
            e2eLine.trash(e2eImgID, quietly: true)
            e2eLine.trash(e2eFileID, quietly: true)
            e2eLine.discard(e2eSecretID, quietly: true)
            try check(CaptureFlight.fallsInProgress >= baselineFalls + 4,
                      "AppDelegate.fall launches CaptureFlight.fall for all 4 card types (fallsInProgress=\(CaptureFlight.fallsInProgress))")
            pump(0.75)
            try check(CaptureFlight.fallsInProgress == baselineFalls,
                      "CaptureFlight.fall animations complete and recycle cleanly")
            while !e2eLine.steps.isEmpty {
                e2eLine.putBack()
            }
            try check(fm.fileExists(atPath: e2eNoteURL.path)
                      && fm.fileExists(atPath: e2eImgURL.path)
                      && fm.fileExists(atPath: e2eFileURL.path),
                      "putBack restores all e2e trashed items from Trash")
            try? fm.removeItem(at: e2eNoteURL)
        }
    }
}
