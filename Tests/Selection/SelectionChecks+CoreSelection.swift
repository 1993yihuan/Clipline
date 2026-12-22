import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
    func run() throws {
        Inbox.useIsolatedFoldersForTesting(folder: root.appendingPathComponent("inbox", isDirectory: true))
        defer { Inbox.resetTestingOverrides() }
        try checkWindowReattachment()
        let a = try png("A.png"), b = try png("B.png", red: 0.7), c = try png("C.png", red: 0.9)
        let line = line()
        let aID = line.hang(a, quietly: true)!, bID = line.hang(b, quietly: true)!, cID = line.hang(c, quietly: true)!
        show(line)
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        let before = pasteboard.changeCount
        click(try grab(c), shift: true)
        click(try grab(a), shift: true)
        pump(0.65)
        try check(line.selectedItems.map(\.id) == [cID, aID], "Shift toggles individual photos in line order and survives release")
        try check(pasteboard.changeCount == before, "Shift selection does not copy or open a long-press editor")
        click(try grab(c), shift: true)
        try check(line.selectedIDs == [aID], "Shift-clicking a selected photo removes it")
        click(try grab(c), shift: true)

        let menu = try grab(a).menuProvider()
        let titles = menu.items.map(\.title)
        // b is not selected: its own menu, which takes everything down too.
        let single = try grab(b).menuProvider().items.map(\.title)
        try check(single.contains("Take everything down"), "A single photo's menu takes everything down")
        try check(titles.contains("2 selected"), "Selection menu states how many photos it affects")
        try check(["Copy", "Open", "Show in Finder", "Share…", "Pin", "Save to Desktop (inbox or Desktop only)", "Take down"].allSatisfy(titles.contains),
                  "Selection menu exposes the requested batch actions")
        try check(["Quick Look", "Hold", "Markup", "Move to Trash", "Take down everything to the left", "Take everything down"].allSatisfy { !titles.contains($0) },
                  "Single-photo editors and unrelated removal actions are absent from the selection menu")
        try check(menu.items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false, "External originals cannot be moved by Save to Desktop")
        line.clearSelection()
        line.toggleSelection(bID)
        try fire("Copy", in: menu)
        try check(copiedURLs == [c, a], "An open menu acts on its captured selection, not later changes")
        try check(pasteboard.pasteboardItems?.allSatisfy { $0.data(forType: .png) != nil } == true,
                  "Every copied photo has both PNG and file representations")
        try check(line.copiedIDs == [aID, cID], "Copy feedback covers every copied photo")
        pumpUntil(timeout: 3.0) { line.copiedIDs.isEmpty }
        try check(line.copiedIDs.isEmpty, "Batch copy feedback expires")

        line.clearSelection()
        let beforeImmediate = pasteboard.changeCount
        click(try grab(a))
        try check(pasteboard.changeCount == beforeImmediate + 1 && line.copiedIDs == [aID] && copiedURLs == [a],
                  "Single click copies immediately and lights up copiedIDs without waiting for double-click timeout")
        click(try grab(c), shift: true)
        try check(pasteboard.changeCount == beforeImmediate + 1 && line.selectedIDs == [cID] && copiedURLs == [a],
                  "Shift-click immediately after a click toggles selection without copying again")
        click(try grab(b))
        try check(line.selectedIDs.isEmpty && line.copiedIDs == [bID] && copiedURLs == [b],
                  "An ordinary click clears selection and copies the clicked photo immediately")

        // Re-clicking the same card or another card refreshes copiedIDs, copyGeneration, and the 1.2s timer without cross-talk.
        let genBeforeReclick = line.copyGeneration
        pump(0.7)
        click(try grab(b))
        pump(0.7)
        try check(line.copiedIDs == [bID] && line.copyGeneration == genBeforeReclick + 1,
                  "Re-clicking the same card advances copyGeneration and refreshes its 1.2s copied feedback timer")
        pumpUntil(timeout: 2.0) { line.copiedIDs.isEmpty }
        try check(line.copiedIDs.isEmpty, "Refreshed copied feedback expires after 1.2s")
        click(try grab(a))
        pump(0.7)
        click(try grab(c))
        pump(0.7)
        try check(line.copiedIDs == [cID] && copiedURLs == [c],
                  "Clicking another card updates copiedIDs without the earlier timer clearing it")
        pumpUntil(timeout: 2.0) { line.copiedIDs.isEmpty }
        try check(line.copiedIDs.isEmpty, "Latest card's copied feedback expires cleanly")

        // Double-clicking a regular card opens and clears the immediate single-click copied badge.
        let clickLine = self.line()
        let openTarget = try png("DoubleClickOpen.png")
        let openID = clickLine.hang(openTarget, quietly: true)!
        let secretID = clickLine.hangSecret("tendedero-secret-123", for: 60)!
        show(clickLine)
        try FileManager.default.removeItem(at: openTarget)
        click(try grab(openTarget))
        try check(clickLine.copiedIDs == [openID], "Single click on an openable card marks it copied immediately")
        click(try grab(openTarget), count: 2)
        try check(clickLine.copiedIDs.isEmpty, "Double-clicking a regular card opens it and clears the single-click copied badge")

        // Secret cards also copy immediately on single click and keep copying on double click.
        func allGrabViews(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabViews)
        }
        guard let secretView = allGrabViews(window.contentView!).first(where: { $0.secret?() == "tendedero-secret-123" }) else {
            throw CheckFailed(message: "Missing GrabView for secret card")
        }
        let secretBefore = pasteboard.changeCount
        click(secretView)
        try check(pasteboard.changeCount == secretBefore + 1
                  && pasteboard.string(forType: .string) == "tendedero-secret-123"
                  && clickLine.copiedIDs == [secretID],
                  "Secret card copies immediately on single click without double-click delay")
        click(secretView, count: 2)
        try check(pasteboard.changeCount == secretBefore + 2
                  && pasteboard.string(forType: .string) == "tendedero-secret-123"
                  && clickLine.copiedIDs == [secretID],
                  "Double-clicking a secret card still copies and keeps copied feedback")
        show(line)

        let gestures = GrabView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        gestures.url = a
        var singles = 0, doubles = 0, holds = 0, toggles = 0, discards = 0
        gestures.onClick = { singles += 1 }
        gestures.onDoubleClick = { doubles += 1 }
        gestures.onLongPress = { holds += 1 }
        gestures.onSelect = { toggles += 1 }
        gestures.onDiscard = { discards += 1 }
        click(gestures, shift: true)
        click(gestures, shift: true, count: 2)
        pump(0.65)
        try check(toggles == 2 && singles == 0 && doubles == 0 && holds == 0, "Rapid Shift clicks never copy, open or mark up")
        click(gestures)
        click(gestures, count: 2)
        try check(singles == 1 && doubles == 1, "Double-click sequence triggers immediate single click once and opens once")
        click(gestures, count: 3)
        try check(singles == 1 && doubles == 1, "Triple-click (clickCount > 2) never triggers copy or double-click")
        // Dragging past threshold must not trigger click copy.
        var externalDragItems: [NSDraggingItem] = []
        gestures.externalDragSessionHandler = { items, _ in
            externalDragItems = items
            return true
        }
        let dragStart = gestures.convert(NSPoint(x: 50, y: 40), to: nil)
        let dragEnd = gestures.convert(NSPoint(x: 70, y: 40), to: nil)
        let dragDown = NSEvent.mouseEvent(with: .leftMouseDown, location: dragStart, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let dragMove = NSEvent.mouseEvent(with: .leftMouseDragged, location: dragEnd, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                          context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        let dragUp = NSEvent.mouseEvent(with: .leftMouseUp, location: dragEnd, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                        context: nil, eventNumber: 3, clickCount: 1, pressure: 1)!
        gestures.mouseDown(with: dragDown)
        gestures.mouseDragged(with: dragMove)
        gestures.mouseUp(with: dragUp)
        let draggedURL = (externalDragItems.first?.item as? URL)?.standardizedFileURL
        try check(singles == 1 && GrabView.isDragging && externalDragItems.count == 1 && draggedURL == a.standardizedFileURL,
                  "Dragging never triggers copy and hands off to external drag")
        GrabView.isDragging = false
        // Long press opens Markup without triggering click copy.
        let holdDown = NSEvent.mouseEvent(with: .leftMouseDown, location: dragStart, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                          context: nil, eventNumber: 4, clickCount: 1, pressure: 1)!
        let holdUp = NSEvent.mouseEvent(with: .leftMouseUp, location: dragStart, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                        context: nil, eventNumber: 5, clickCount: 1, pressure: 1)!
        gestures.mouseDown(with: holdDown)
        pumpUntil(timeout: 2.0, step: 0.02) { holds == 1 }
        gestures.mouseUp(with: holdUp)
        try check(holds == 1 && singles == 1, "Long press opens Markup without triggering copy")
        // Corner cross click discards without triggering copy.
        let crossPoint = gestures.convert(NSPoint(x: 8, y: gestures.bounds.height - 8), to: nil)
        let crossDown = NSEvent.mouseEvent(with: .leftMouseDown, location: crossPoint, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                           context: nil, eventNumber: 6, clickCount: 1, pressure: 1)!
        let crossUp = NSEvent.mouseEvent(with: .leftMouseUp, location: crossPoint, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                         context: nil, eventNumber: 7, clickCount: 1, pressure: 1)!
        gestures.mouseDown(with: crossDown)
        gestures.mouseUp(with: crossUp)
        try check(discards == 1 && singles == 1, "Corner cross click discards without triggering copy")

        line.toggleSelection(cID)
        line.toggleSelection(aID)
        try fire("Pin", in: try grab(a).menuProvider())
        try check(line.items.map(\.id) == [cID, aID, bID], "Batch pin keeps the selected photos' relative order")
        try check(!line.canDiscard([cID, aID]), "Pinned screenshots are protected from batch discard")
        let pinnedMenu = try grab(a).menuProvider()
        try check(pinnedMenu.items.first { $0.title == "Take down" }?.isEnabled == false, "Pinned selection disables Take down")
        try fire("Unpin", in: pinnedMenu)
        try check(line.items.map(\.id) == [cID, aID, bID] && line.keptCount == 0, "Batch unpin preserves relative order")
        let d = try png("D.png")
        let savedMenu = try grab(a).menuProvider()
        let dID = line.hang(d, quietly: true)!
        try fire("Take down", in: savedMenu)
        try check(line.items.map(\.id) == [dID, bID], "Batch removal does not include new arrivals")
        try check(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: c.path), "Taking down external photos preserves both originals")
        try check(line.selectedIDs.isEmpty, "Removed photos leave the selection immediately")
        line.putBack()
        try check(line.items.map(\.url) == [d, c, a, b], "One undo restores the whole batch in its original order")
        try check(line.canPutBack, "Undoing removal leaves the earlier pin actions available")

        let restored = Line(pasteboard: pasteboard)
        try check(restored.selectedIDs.isEmpty && restored.items.map(\.url) == [d, c, a, b], "Order persists but transient selection does not")
        line.putBack()
        try check(line.items.filter(\.kept).map(\.url) == [c, a], "One undo restores the whole batch's pinned state")
        line.putBack()
        try check(line.keptCount == 0 && line.items.map(\.url) == [d, c, b, a],
                  "Undoing batch pin restores positions after a later discard and undo")
        try check(!line.canPutBack, "Each batch uses one undo step")
        line.clearSelection()
        line.toggleSelection(bID)
        _ = try grab(d).menuProvider()
        try check(line.selectedIDs.isEmpty, "Right-clicking an unselected photo returns to its single-photo menu")
        line.toggleSelection(bID)
        line.setHeld(bID, true)
        line.toggleSelection(bID)
        try check(line.selectedIDs.isEmpty, "Held photos cannot remain selected or be selected through their faded trace")
        line.copy(bID)
        try check(copiedURLs == [b], "Copy from a held photo still works")

        let trashLine = self.line()
        defer { if trashLine.canPutBack { trashLine.putBack() } }
        let i1 = try png("Inbox 1.png", in: Inbox.folder), i2 = try png("Inbox 2.png", in: Inbox.folder)
        let ids = [trashLine.hang(i1, quietly: true)!, trashLine.hang(i2, quietly: true)!, trashLine.hang(a, quietly: true)!]
        ids.forEach(trashLine.toggleSelection)
        trashLine.copy(ids)
        let originalData = [try Data(contentsOf: i1), try Data(contentsOf: i2)]
        var undoActions = 0
        trashLine.onUndoableAction = { undoActions += 1 }
        trashLine.discard(ids)
        try check(undoActions == 1, "A batch acquires the undo interaction once, not again for each file")
        try check(!FileManager.default.fileExists(atPath: i1.path) && !FileManager.default.fileExists(atPath: i2.path)
                  && FileManager.default.fileExists(atPath: a.path), "Mixed removal trashes inbox copies and preserves external originals")
        try check(copiedURLs.count == 3 && copiedURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
                  "Moving copied photos to Trash keeps every clipboard file URL valid")
        trashLine.putBack()
        try check(try Data(contentsOf: i1) == originalData[0] && Data(contentsOf: i2) == originalData[1], "Undo restores both trashed files byte for byte")
        try check(copiedURLs == [a, i2, i1] && trashLine.items.map(\.url) == [a, i2, i1], "Undo restores batch clipboard URLs and order")

        let saveLine = self.line()
        let s1 = try png("Save 1.png", in: Inbox.folder), s2 = try png("Save 2.png", in: Inbox.folder)
        let s1ID = saveLine.hang(s1, quietly: true)!, s2ID = saveLine.hang(s2, quietly: true)!
        _ = saveLine.hang(a, quietly: true)
        saveLine.pin(s1ID)
        let savedBytes = [try Data(contentsOf: s1), try Data(contentsOf: s2)]
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let saved1 = desktop.appendingPathComponent(s1.lastPathComponent)
        let saved2 = desktop.appendingPathComponent(s2.lastPathComponent)
        // An unrelated namesake on the Desktop must never be overwritten.
        let unrelated = Data("already on Desktop".utf8)
        try unrelated.write(to: saved1)
        let renamed1 = desktop.appendingPathComponent("Save 1 2.png")
        saveLine.copy([s1ID, s2ID])
        saveLine.saveToDesktop([s1ID, s2ID])
        try check(saveLine.liveCount == 1 && copiedURLs == [renamed1, saved2], "Batch save records the actual destinations and updates clipboard URLs")
        try check(try Data(contentsOf: saved1) == unrelated, "Saving never overwrites an existing Desktop file")
        // Simulate the Desktop watcher noticing the moved screenshot.
        _ = saveLine.hang(renamed1, quietly: true)
        saveLine.putBack()
        try check(try Data(contentsOf: s1) == savedBytes[0] && Data(contentsOf: s2) == savedBytes[1],
                  "One undo moves both saved files back byte for byte")
        try check(saveLine.items.map(\.url) == [s1, a, s2] && saveLine.keptCount == 1,
                  "Undoing save restores pin state and order without a duplicate Desktop card")
        try check(copiedURLs == [s1, s2] && !FileManager.default.fileExists(atPath: renamed1.path)
                  && !FileManager.default.fileExists(atPath: saved2.path), "Undoing save removes only the moved copies and repairs clipboard URLs")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0, "Undo history continues to the pin action before saving")

        let singleID = saveLine.items.first { $0.url == s2 }!.id
        saveLine.pin(singleID)
        saveLine.saveToDesktop(singleID)
        let replacement = try png("Save 2.png", in: Inbox.folder, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        saveLine.putBack()
        let restored2 = Inbox.folder.appendingPathComponent("Save 2 2.png")
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: restored2) == savedBytes[1],
                  "Undoing a single save preserves a newer file at the original path")
        try check(saveLine.canPutBack && saveLine.liveCount == 3, "Single save also creates exactly one undo step")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0,
                  "Earlier pin undo follows a restored file's new name without touching its namesake")

        let noChange = self.line()
        let noChangeID = noChange.hang(a, quietly: true)!
        noChange.unpin([noChangeID])
        noChange.saveToDesktop([noChangeID])
        try check(!noChange.canPutBack, "Disabled and no-op batch actions do not create undo records")

        let mixed = self.line()
        let m1 = try png("Mixed inbox 1.png", in: Inbox.folder)
        let m2 = try png("Mixed inbox 2.png", in: Inbox.folder)
        let alreadySaved = try png("Already on Desktop.png", in: desktop)
        let mixedURLs = [m1, alreadySaved, m2, b]
        let mixedBytes = try mixedURLs.map { try Data(contentsOf: $0) }
        let mixedIDs = mixedURLs.map { mixed.hang($0, quietly: true)! }
        mixedIDs.forEach(mixed.toggleSelection)
        show(mixed)
        let mixedMenu = try grab(m1).menuProvider()
        try check(mixedMenu.items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Desktop and external photos do not disable saving selected inbox photos")
        mixed.copy(mixedIDs)
        try fire("Save to Desktop", in: mixedMenu)
        let moved1 = desktop.appendingPathComponent(m1.lastPathComponent)
        let moved2 = desktop.appendingPathComponent(m2.lastPathComponent)
        let desktopCopy = desktop.appendingPathComponent("Already on Desktop 2.png")
        try check(mixed.items.map(\.url) == [b]
                  && copiedURLs == [b, moved2, alreadySaved, moved1],
                  "Mixed save moves inbox files, copies Desktop files, and keeps clipboard URLs on the Desktop originals")
        try check(try Data(contentsOf: alreadySaved) == mixedBytes[1] && Data(contentsOf: b) == mixedBytes[3]
                  && Data(contentsOf: desktopCopy) == mixedBytes[1],
                  "Mixed save creates a numbered Desktop copy without changing either external original")
        mixed.putBack()
        try check(try mixedURLs.map { try Data(contentsOf: $0) } == mixedBytes
                  && mixed.items.map(\.url) == [b, m2, alreadySaved, m1] && !mixed.canPutBack
                  && !FileManager.default.fileExists(atPath: desktopCopy.path),
                  "One undo restores the moved files and order, removes the new copy, and preserves the Desktop original")
        mixed.clearSelection()
        show(mixed)
        let savedID = mixed.items.first { $0.url == alreadySaved }!.id
        mixed.toggleSelection(savedID)
        mixed.toggleSelection(mixedIDs[3])
        let savedOnlyMenu = try grab(alreadySaved).menuProvider()
        try fire("Save to Desktop", in: savedOnlyMenu)
        try check(mixed.canPutBack && copiedURLs == [b, m2, alreadySaved, m1]
                  && FileManager.default.fileExists(atPath: desktopCopy.path),
                  "A selection containing Desktop files can save again even without any inbox files")
        mixed.putBack()
        mixed.clearSelection()
        // A fresh host avoids outgoing cards left by the synchronous runner.
        show(mixed)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single Desktop photo offers an enabled Save to Desktop action")
        try check(try grab(b).menuProvider().items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false,
                  "A photo outside the inbox and Desktop keeps its original location rule")
        try check(try grab(m1).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single inbox photo still offers Save to Desktop")
        mixed.toggleSelection(mixed.items.first { $0.url == alreadySaved }!.id)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Single-photo and selection menus both allow another Desktop copy")
        mixed.clearSelection()
        let heldInboxID = mixed.items.first { $0.url == m1 }!.id
        mixed.setHeld(heldInboxID, true)
        show(mixed)
        try fire("Save to Desktop", in: try grab(m1).menuProvider())
        try check(FileManager.default.fileExists(atPath: moved1.path) && !FileManager.default.fileExists(atPath: m1.path),
                  "The existing single-photo save still works for an inbox photo held in hand")
        mixed.putBack()

        let handLine = self.line()
        _ = handLine.hangKept(a)
        let hand = handLine.items[0].id
        handLine.toggleSelection(hand)
        handLine.unpin([hand])
        try check(handLine.items[0].kept, "Photos hung by hand remain pinned when unpinning a batch")
        handLine.discard([hand])
        try check(FileManager.default.fileExists(atPath: a.path) && handLine.liveCount == 0, "Taking down a manually hung photo preserves its file")
        handLine.putBack()

        let eviction = self.line()
        eviction.maxItems = 2
        let oldest = eviction.hang(a, quietly: true)!
        _ = eviction.hang(b, quietly: true)
        eviction.toggleSelection(oldest)
        _ = eviction.hang(c, quietly: true)
        try check(eviction.selectedIDs.isEmpty && FileManager.default.fileExists(atPath: a.path), "Capacity eviction clears stale selection without deleting an external file")

        // Keep on line reads what earlier versions saved the same way: 0 is as
        // many as fit, and 25, 50 and 100 stay themselves. Any number up to
        // 100 is a choice now; anything else falls back to as many as fit.
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "keepOnLine")
        var readings: [Int?] = []
        for stored in [0, 25, 50, 100, 1, 37, 101, -3] {
            defaults.set(stored, forKey: "keepOnLine")
            readings.append(Line.keepOnLine)
        }
        defaults.set(saved, forKey: "keepOnLine")
        try check(readings == [nil, 25, 50, 100, 1, 37, nil, nil], "Keep on line reads earlier settings unchanged and any number from 1 to 100")

        // A full line lets its oldest screenshot go, but out of the box the
        // file stays in Tendedero's folder.
        let overflow = self.line()
        overflow.maxItems = 2
        let first = try png("Overflow 1.png", in: Inbox.folder)
        let firstID = overflow.hang(first, quietly: true)!
        _ = overflow.hang(try png("Overflow 2.png", in: Inbox.folder), quietly: true)
        _ = overflow.hang(try png("Overflow 3.png", in: Inbox.folder), quietly: true)
        try check(!overflow.items.contains { $0.id == firstID } && FileManager.default.fileExists(atPath: first.path),
                  "A full line keeps the file of the screenshot it lets go")

        // In the folder you chose for screenshots, your hand sends a new
        // screenshot to the Trash; the line by itself never does.
        let chosen = root.appendingPathComponent("chosen", isDirectory: true)
        Inbox.setTestingCustomFolder(chosen)
        defer { Inbox.setTestingCustomFolder(nil) }
        let mine = self.line()
        mine.maxItems = 2
        let c1 = try png("Chosen 1.png", in: chosen), c2 = try png("Chosen 2.png", in: chosen)
        let c3 = try png("Chosen 3.png", in: chosen), old = try png("Chosen old.png", in: chosen)
        let c1ID = mine.hang(c1, quietly: true)!, c2ID = mine.hang(c2, quietly: true)!
        try check(mine.corner(of: c1ID) == .trash, "A screenshot in the chosen folder shows the cross that trashes")
        mine.discard(c2ID)
        try check(!FileManager.default.fileExists(atPath: c2.path), "The cross sends a screenshot in the chosen folder to the Trash")
        mine.putBack()
        try check(FileManager.default.fileExists(atPath: c2.path), "Put back returns it to the chosen folder")
        _ = mine.hang(c3, quietly: true)
        try check(!mine.items.contains { $0.id == c1ID } && FileManager.default.fileExists(atPath: c1.path),
                  "A full line keeps the file of a screenshot in the chosen folder")
        let oldLine = self.line()
        let oldID = oldLine.hang(old, quietly: true, byHand: true)!
        try check(oldLine.corner(of: oldID) == .hide, "A file hung by hand from the chosen folder is only taken off the line")
        let outside = self.line()
        let outsideID = outside.hang(try png("Elsewhere.png"), quietly: true)!
        try check(outside.corner(of: outsideID) == .hide, "A file outside every screenshot folder is only taken off the line")

        // A copied image is private: off a full line, it goes to the Trash.
        let copies = self.line()
        copies.maxItems = 1
        let copied = try png("Clipboard 2026-12-08 at 00.00.00.png", in: Inbox.folder)
        _ = copies.hang(copied, quietly: true)
        _ = copies.hang(try png("Overflow 4.png", in: Inbox.folder), quietly: true)
        try check(!FileManager.default.fileExists(atPath: copied.path), "A full line sends a copied image it lets go to the Trash")

        // As many pinned as the line keeps: what comes next still hangs.
        let pinnedFull = self.line()
        pinnedFull.maxItems = 1
        let pinnedID = pinnedFull.hang(try png("Pinned 1.png"), quietly: true)!
        pinnedFull.pin(pinnedID, quietly: true)
        let newID = pinnedFull.hang(try png("New on a pinned line.png"), quietly: true)!
        try check(pinnedFull.items.contains { $0.id == newID },
                  "A photo that just came never falls off a line full of pinned ones")
        try check(pinnedFull.hangKept(try png("Hung by hand.png")) && pinnedFull.items.filter(\.byHand).count == 1,
                  "Hang on Tendedero pins a photo even on a full line")
        try checkKeyboard()
        try checkNewestLeftOrder()
        try checkViewportWindowingAndCaches()
        try checkHEICCopies()
        try checkLargeAndLazyClipboardCopies()
        try checkRTFNoteImmediateLazyCopy()
        try checkImmediateRevealPassThroughAndSlideCorridor()
        try checkScrollableGapAndDragScrollBehavior()
        try checkScrollableGapAndDragScrollBehavior(panelWidth: 1024)
        try checkMicroJitterClickVsDrag()
        try checkActiveSwayAndTiltHitTestingAndInteractions()
        try checkDeleteFallAnimations()
        try checkImmediateReflowOnDelete()
        try checkImmediateReflowOnDelete(panelWidth: 1024)
        try checkCardHoverCursorAndCornerBorder()
        try checkPinCornerButtonAndDecoupling()
        try checkDesktopCopies()
        try checkEditedElsewhere()
        try checkHotKeyLeakPrevention()
    }
}
