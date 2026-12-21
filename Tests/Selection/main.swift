import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct CheckFailed: Error { let message: String }

@MainActor final class SelectionChecks {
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

    func pump(_ seconds: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func pumpUntil(timeout: TimeInterval = 2.0, step: TimeInterval = 0.02, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(step))
        }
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

    func line() -> Line {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try! FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        line.visibleCount = 8
        line.revealed = true
        return line
    }

    func show(_ line: Line) {
        window?.orderOut(nil)
        window = NSWindow(contentRect: NSRect(x: 80, y: 200, width: 1100, height: 250),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Tendedero selection checks — synthetic images"
        window.contentView = NSHostingView(rootView: LineView(line: line))
        window.orderFront(nil)
        pump(0.7)
    }

    func grab(_ url: URL) throws -> GrabView {
        func all(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        guard let view = all(window.contentView!).first(where: { $0.url == url }) else {
            throw CheckFailed(message: "No native card for \(url.lastPathComponent)")
        }
        return view
    }

    func click(_ view: GrabView, shift: Bool = false, count: Int = 1) {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: shift ? [.shift] : [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                                          context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    func fire(_ title: String, in menu: NSMenu) throws {
        guard let item = menu.items.first(where: { $0.title == title }), item.isEnabled, let action = item.action else {
            throw CheckFailed(message: "Missing enabled menu action: \(title)")
        }
        NSApp.sendAction(action, to: item.target, from: item)
        pump()
    }

    var copiedURLs: [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }
    }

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
        try check(line.selectedItems.map(\.id) == [aID, cID], "Shift toggles individual photos in line order and survives release")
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
        try check(copiedURLs == [a, c], "An open menu acts on its captured selection, not later changes")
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

        // Re-clicking the same card or another card refreshes copiedIDs and the 1.2s timer without cross-talk.
        pump(0.7)
        click(try grab(b))
        pump(0.7)
        try check(line.copiedIDs == [bID], "Re-clicking the same card refreshes its 1.2s copied feedback timer")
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
        try check(line.items.map(\.id) == [aID, cID, bID], "Batch pin keeps the selected photos' relative order")
        try check(!line.canDiscard([aID, cID]), "Pinned screenshots are protected from batch discard")
        let pinnedMenu = try grab(a).menuProvider()
        try check(pinnedMenu.items.first { $0.title == "Take down" }?.isEnabled == false, "Pinned selection disables Take down")
        try fire("Unpin", in: pinnedMenu)
        try check(line.items.map(\.id) == [aID, cID, bID] && line.keptCount == 0, "Batch unpin preserves relative order")
        let d = try png("D.png")
        let savedMenu = try grab(a).menuProvider()
        let dID = line.hang(d, quietly: true)!
        try fire("Take down", in: savedMenu)
        try check(line.items.map(\.id) == [bID, dID], "Batch removal does not include new arrivals")
        try check(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: c.path), "Taking down external photos preserves both originals")
        try check(line.selectedIDs.isEmpty, "Removed photos leave the selection immediately")
        line.putBack()
        try check(line.items.map(\.url) == [a, c, b, d], "One undo restores the whole batch in its original order")
        try check(line.canPutBack, "Undoing removal leaves the earlier pin actions available")

        let restored = Line(pasteboard: pasteboard)
        try check(restored.selectedIDs.isEmpty && restored.items.map(\.url) == [a, c, b, d], "Order persists but transient selection does not")
        line.putBack()
        try check(line.items.filter(\.kept).map(\.url) == [a, c], "One undo restores the whole batch's pinned state")
        line.putBack()
        try check(line.keptCount == 0 && line.items.map(\.url) == [a, b, c, d],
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
        try check(copiedURLs == [i1, i2, a] && trashLine.items.map(\.url) == [i1, i2, a], "Undo restores batch clipboard URLs and order")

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
        try check(saveLine.items.map(\.url) == [s1, s2, a] && saveLine.keptCount == 1,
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
                  && copiedURLs == [moved1, alreadySaved, moved2, b],
                  "Mixed save moves inbox files, copies Desktop files, and keeps clipboard URLs on the Desktop originals")
        try check(try Data(contentsOf: alreadySaved) == mixedBytes[1] && Data(contentsOf: b) == mixedBytes[3]
                  && Data(contentsOf: desktopCopy) == mixedBytes[1],
                  "Mixed save creates a numbered Desktop copy without changing either external original")
        mixed.putBack()
        try check(try mixedURLs.map { try Data(contentsOf: $0) } == mixedBytes
                  && mixed.items.map(\.url) == mixedURLs && !mixed.canPutBack
                  && !FileManager.default.fileExists(atPath: desktopCopy.path),
                  "One undo restores the moved files and order, removes the new copy, and preserves the Desktop original")
        mixed.clearSelection()
        show(mixed)
        let savedID = mixed.items.first { $0.url == alreadySaved }!.id
        mixed.toggleSelection(savedID)
        mixed.toggleSelection(mixedIDs[3])
        let savedOnlyMenu = try grab(alreadySaved).menuProvider()
        try fire("Save to Desktop", in: savedOnlyMenu)
        try check(mixed.canPutBack && copiedURLs == mixedURLs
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
    }

    func checkViewportWindowingAndCaches() throws {
        func allGrabViews(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabViews)
        }
        let defaults = UserDefaults.standard
        let savedSize = defaults.object(forKey: "lineSize")
        let savedTrash = defaults.object(forKey: "overflowToTrash")
        let savedMinutes = defaults.object(forKey: "keepMinutes")
        defer {
            defaults.set(savedSize, forKey: "lineSize")
            defaults.set(savedTrash, forKey: "overflowToTrash")
            defaults.set(savedMinutes, forKey: "keepMinutes")
            Line.keepOnLine = nil
        }

        defaults.set("large", forKey: "lineSize")
        try check(Layout.size == .large, "Layout.size cache invalidates immediately on UserDefaults update")
        defaults.set("medium", forKey: "lineSize")
        try check(Layout.size == .medium, "Layout.size cache restores medium immediately")
        defaults.set(true, forKey: "overflowToTrash")
        defaults.set(45, forKey: "keepMinutes")
        try check(Line.trashesOverflow && Line.keepMinutes == 45,
                  "Line cached UserDefaults flags reflect external defaults writes immediately")

        let line = self.line()
        Line.keepOnLine = 100
        line.visibleCount = 6
        var ids: [UUID] = []
        for i in 0..<30 {
            let id = line.hang(try png("Win-\(i).png"), quietly: true)!
            ids.append(id)
        }
        line.pin(ids[0], quietly: true)
        line.pin(ids[1], quietly: true)
        show(line)

        let initialGrabCount = allGrabViews(window.contentView!).count
        let initialHits = Set(line.hitRects.keys)
        try check(line.items.count == 30 && initialGrabCount < 20 && initialGrabCount >= 6,
                  "Viewport windowing mounts only visible, pinned, and buffered cards (\(initialGrabCount)/30)")
        try check(!initialHits.isEmpty && initialHits.count <= 8 && !initialHits.contains(ids[10]),
                  "Viewport windowing keeps hitRects restricted to on-screen cards")
        try check(initialHits.allSatisfy { line.hasArrived($0) },
                  "Mounted cards record arrived state so scrolling back will not replay drop-in")

        line.scroll(by: 1600)
        pump(0.2)
        let scrolledGrabCount = allGrabViews(window.contentView!).count
        let scrolledHits = Set(line.hitRects.keys)
        try check(scrolledGrabCount < 20 && scrolledHits != initialHits && scrolledHits.contains(ids[0]),
                  "Scrolling shifts visible hit regions while keeping pinned anchors and bounded mounted views")
    }

    /// Preview saves over a file by writing a new one and renaming it into
    /// place. The card on the line has to show the new picture.
    func checkEditedElsewhere() throws {
        let fm = FileManager.default
        let original = try png("Edited.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        let before = line.items.first { $0.id == id }!.thumb
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === before, "An untouched photo keeps its card")
        let context = CGContext(data: nil, width: 140, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 140, height: 240))
        let temporary = root.appendingPathComponent(".Edited.png.sb-temp")
        let output = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: temporary.path)
        _ = try fm.replaceItemAt(original, withItemAt: temporary)
        line.refreshEdited(); pump(0.4)
        let after = line.items.first { $0.id == id }!.thumb
        try check(after !== before && after.size.height > after.size.width, "A photo saved over in another app shows the new picture")
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === after, "A photo is read again only once per edit")
    }

    func checkDesktopCopies() throws {
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let original = try png("Repeat.png", in: desktop)
        let namesake = try png("Repeat 2.png", in: desktop, red: 0.9)
        let bytes = try Data(contentsOf: original)
        let namesakeBytes = try Data(contentsOf: namesake)
        let copy = desktop.appendingPathComponent("Repeat 3.png")
        let nextCopy = desktop.appendingPathComponent("Repeat 4.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        line.pin(id)
        line.copy(id)
        show(line)
        try fire("Save to Desktop", in: try grab(original).menuProvider())
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: original) == bytes
                  && Data(contentsOf: namesake) == namesakeBytes,
                  "Single save creates the next available numbered copy without overwriting Desktop originals")
        try check(line.liveCount == 0 && line.isDesktopSave(copy) && copiedURLs == [original],
                  "A copied Desktop photo leaves the line, suppresses re-hang, and keeps the original clipboard URL")
        // A user may hang the copy by hand before undoing its creation.
        let copyID = line.hang(copy, quietly: true)!
        line.copy(copyID)
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && line.keptCount == 1
                  && line.items.first?.url == original,
                  "Undo removes only the new copy and its card, restoring the original photo and pin state")
        try check(try copiedURLs.count == 1 && copiedURLs[0] != original && Data(contentsOf: copiedURLs[0]) == bytes,
                  "An undone copy remains recoverable in Trash and its copied file URL stays valid")
        line.putBack()
        try check(!line.canPutBack && line.keptCount == 0, "Undo continues to an earlier pin after undoing a Desktop copy")

        let firstID = line.items.first!.id
        line.saveToDesktop(firstID)
        let secondID = line.hang(original, quietly: true)!
        line.saveToDesktop(secondID)
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: nextCopy) == bytes,
                  "Saving the same Desktop original again allocates another free numbered filename")
        line.putBack()
        try check(fm.fileExists(atPath: copy.path) && !fm.fileExists(atPath: nextCopy.path),
                  "One undo removes only the most recent copy")
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && !line.canPutBack,
                  "A second undo removes the earlier copy without duplicating an original already back on the line")

        line.saveToDesktop(line.items.first!.id)
        let parked = root.appendingPathComponent("Moved Desktop copy.png")
        try fm.moveItem(at: copy, to: parked)
        let replacement = try png(copy.lastPathComponent, in: desktop, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        _ = line.hang(replacement, quietly: true)
        line.putBack()
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: parked) == bytes
                  && Data(contentsOf: original) == bytes && line.liveCount == 2,
                  "Undo preserves a different file now using the copy's name and the copy moved elsewhere")

        line.saveToDesktop(line.items.first { $0.url == original }!.id)
        let changedOriginal = try png(original.lastPathComponent, in: desktop, red: 0.6)
        let changedBytes = try Data(contentsOf: changedOriginal)
        line.putBack()
        try check(try Data(contentsOf: original) == changedBytes && !fm.fileExists(atPath: nextCopy.path)
                  && Data(contentsOf: replacement) == replacementBytes,
                  "Undo never overwrites later edits to the Desktop original or touches a namesake")
    }

    /// Exercise real directory events, delayed file checks, and overlapping
    /// watchers. The earlier menu-only checks could not catch a saved image
    /// being picked up again by the Desktop safety watcher.
    func checkDesktopWatchers() async throws {
        // Folder listings can use /private/var where the test root uses
        // /var. Compare standardized URLs, as the production gate does.
        func canonical(_ url: URL) -> URL { url.standardizedFileURL }
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("watched-desktop", isDirectory: true)
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "pegged")
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        let first = try png("Watched 1.png", in: Inbox.folder)
        let second = try png("Watched 2.png", in: Inbox.folder)
        let bytes = try [first, second].map { try Data(contentsOf: $0) }
        let ids = [line.hang(first, quietly: true)!, line.hang(second, quietly: true)!]
        var reports: [URL] = []
        var changes = 0
        let watchers = (0..<2).map { _ in
            ScreenshotWatcher(folder: desktop, anyImage: true, onNew: { url in
                reports.append(url)
                // The same gate used by AppDelegate.hangCapture, before
                // either hanging the photo or starting its flight.
                guard !line.isDesktopSave(url) else { return }
                _ = line.hang(url, quietly: true)
            }, onChange: { changes += 1; line.prune() })
        }
        defer { watchers.forEach { $0.stop() } }
        watchers.forEach { $0.start() }
        try await Task.sleep(nanoseconds: 800_000_000)
        line.saveToDesktop(ids)
        let targets = [first, second].map { desktop.appendingPathComponent($0.lastPathComponent) }
        let deadline = Date().addingTimeInterval(5)
        while reports.count < 4 && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(targets.allSatisfy { target in reports.filter { canonical($0) == canonical(target) }.count >= 2 },
                  "Both live folder watchers observe both exported screenshots")
        try check(line.liveCount == 0 && targets.allSatisfy(line.isDesktopSave),
                  "Saved screenshots stay off the line after asynchronous and overlapping watcher callbacks")
        try check(try targets.map { try Data(contentsOf: $0) } == bytes,
                  "Suppressing re-hang preserves both saved files byte for byte")

        let newCapture = try png("New capture.png", in: desktop)
        let newDeadline = Date().addingTimeInterval(5)
        while line.liveCount == 0 && Date() < newDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.map { canonical($0.url) } == [canonical(newCapture)],
                  "A genuine new image is still picked up exactly once by overlapping watchers")
        line.putBack()
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(try [first, second].map { try Data(contentsOf: $0) } == bytes,
                  "Undo after watcher callbacks restores the exported files byte for byte")
        try check(line.items.map { canonical($0.url) } == [first, second, newCapture].map(canonical)
                  && targets.allSatisfy { !line.isDesktopSave($0) },
                  "Undo clears export suppression and restores the original order beside new arrivals")

        let firstID = line.items.first { canonical($0.url) == canonical(first) }!.id
        line.saveToDesktop(firstID)
        try await Task.sleep(nanoseconds: 800_000_000)
        let changeCount = changes
        let parked = root.appendingPathComponent("Previously exported.png")
        try fm.moveItem(at: targets[0], to: parked)
        let removedDeadline = Date().addingTimeInterval(5)
        while changes == changeCount && Date() < removedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        let replacement = try png(first.lastPathComponent, in: desktop, red: 0.9)
        let replacedDeadline = Date().addingTimeInterval(5)
        while !line.items.contains(where: { canonical($0.url) == canonical(replacement) }) && Date() < replacedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.contains { canonical($0.url) == canonical(replacement) } && !line.isDesktopSave(replacement),
                  "A different file reusing an exported filename is accepted as a new image")
        try check(try Data(contentsOf: parked) == bytes[0],
                  "A later namesake never changes the earlier exported file")

        let secondID = line.items.first { canonical($0.url) == canonical(second) }!.id
        line.saveToDesktop(secondID)
        let newID = line.items.first { canonical($0.url) == canonical(newCapture) }!.id
        for _ in 0..<11 { line.pin(newID); line.unpin(newID) }
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(line.isDesktopSave(targets[1]) && !line.items.contains { canonical($0.url) == canonical(targets[1]) },
                  "Saved files remain suppressed after their bounded undo history expires")

        let originalBytes = try Data(contentsOf: newCapture)
        let desktopCopy = desktop.appendingPathComponent("New capture 2.png")
        line.saveToDesktop(newID)
        let copiedDeadline = Date().addingTimeInterval(5)
        while reports.filter({ canonical($0) == canonical(desktopCopy) }).count < 2 && Date() < copiedDeadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try check(reports.filter { canonical($0) == canonical(desktopCopy) }.count >= 2
                  && !line.items.contains { canonical($0.url) == canonical(desktopCopy) }
                  && line.isDesktopSave(desktopCopy),
                  "Both watchers observe a numbered Desktop copy without hanging it again")
        line.putBack()
        try await Task.sleep(nanoseconds: 600_000_000)
        try check(try Data(contentsOf: newCapture) == originalBytes && !fm.fileExists(atPath: desktopCopy.path)
                  && line.items.filter { canonical($0.url) == canonical(newCapture) }.count == 1,
                  "Undo after copy watcher callbacks preserves the original and restores exactly one card")
    }

    /// Arrows from the newest through every photo, pinned ones included;
    /// Command and a number counts only the loose ones, from the newest.
    /// A HEIC photo goes on the clipboard as a JPEG file, or a PNG one when
    /// it has see-through parts, with its own name; any other photo as itself.
    func checkHEICCopies() throws {
        func heic(_ name: String, clear: Bool) throws -> URL {
            let url = root.appendingPathComponent("heic", isDirectory: true).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let context = CGContext(data: nil, width: 240, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
            context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: clear ? 120 : 240, height: 140))
            let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(output, context.makeImage()!, nil)
            guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write HEIC fixture") }
            return url
        }
        let line = line()
        let photo = try heic("IMG_0001.heic", clear: false), cutOut = try heic("Sticker.heic", clear: true)
        let plain = try png("Plain.png")
        let photoID = line.hang(photo, quietly: true)!, cutOutID = line.hang(cutOut, quietly: true)!
        let plainID = line.hang(plain, quietly: true)!
        let copies = Line.clipboardCopies.standardizedFileURL.path

        let beforePhotoCopy = pasteboard.changeCount
        line.copy(photoID)
        let immediatePhotoTypes = pasteboard.pasteboardItems?.first?.types ?? []
        try check(pasteboard.changeCount == beforePhotoCopy + 1
                  && line.copiedIDs == [photoID]
                  && immediatePhotoTypes.contains(.png)
                  && immediatePhotoTypes.contains(.fileURL),
                  "HEIC copy updates copiedIDs, changeCount, and lazy pasteboard types synchronously")
        let jpeg = copiedURLs.first
        try check(jpeg?.lastPathComponent == "IMG_0001.jpg" && jpeg?.standardizedFileURL.path.hasPrefix(copies) == true
                  && UTType(filenameExtension: jpeg!.pathExtension) == .jpeg
                  && CGImageSourceCreateWithURL(jpeg! as CFURL, nil).flatMap { CGImageSourceGetType($0) } as String? == UTType.jpeg.identifier
                  && pasteboard.pasteboardItems?.first?.data(forType: .png) != nil,
                  "A HEIC photo is copied as a JPEG file with its own name, with its picture as PNG")
        try check(FileManager.default.fileExists(atPath: photo.path), "The HEIC photo itself stays as it is")

        line.copy(cutOutID)
        let png = copiedURLs.first
        let props = png.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        try check(png?.lastPathComponent == "Sticker.png" && props?[kCGImagePropertyHasAlpha] as? Bool == true,
                  "A HEIC with see-through parts is copied as a PNG file that keeps them")
        let cleanupDeadline = Date().addingTimeInterval(1.5)
        while let jpeg, FileManager.default.fileExists(atPath: jpeg.path), Date() < cleanupDeadline {
            pump(0.01)
        }
        try check(jpeg.map { !FileManager.default.fileExists(atPath: $0.path) } == true,
                  "The last copy makes way for the new one asynchronously")

        line.copy([photoID, cutOutID, plainID])
        try check(copiedURLs.map(\.lastPathComponent) == ["IMG_0001.jpg", "Sticker.png", "Plain.png"]
                  && copiedURLs.last?.standardizedFileURL == plain.standardizedFileURL,
                  "Several photos copy together, and a PNG goes as itself")
        try? FileManager.default.removeItem(at: Line.clipboardCopies)
    }

    func checkLargeAndLazyClipboardCopies() throws {
        func makeLargeImage(_ name: String, in folder: URL, type: UTType, width: Int = 3840, height: Int = 2160, red: CGFloat = 0.25) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(CGColor(red: red, green: 0.55, blue: 0.75, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let output = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(output, context.makeImage()!, nil)
            guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write large image fixture \(name)") }
            return url
        }

        let largeDir = root.appendingPathComponent("large", isDirectory: true)
        let jpgURL = try makeLargeImage("Large4K.jpg", in: largeDir, type: .jpeg, red: 0.85)
        let pngURL = try makeLargeImage("Large4K.png", in: largeDir, type: .png, red: 0.15)
        let inboxJPG = try makeLargeImage("Inbox4K.jpg", in: Inbox.folder, type: .jpeg, red: 0.45)

        let line = self.line()
        let jpgID = line.hang(jpgURL, quietly: true)!
        let pngID = line.hang(pngURL, quietly: true)!
        let inboxJPGID = line.hang(inboxJPG, quietly: true)!

        let beforeJPG = pasteboard.changeCount
        line.copy(jpgID)
        let jpgTypes = pasteboard.pasteboardItems?.first?.types ?? []
        try check(line.copiedIDs == [jpgID]
                  && pasteboard.changeCount == beforeJPG + 1
                  && jpgTypes.contains(.fileURL) && jpgTypes.contains(.png),
                  "Copying a 4K JPG marks copiedIDs and registers fileURL/png types synchronously")
        let immediateJPGFile = copiedURLs.first
        let immediatePNGData = pasteboard.pasteboardItems?.first?.data(forType: .png)
        let immediateDimensions = immediatePNGData
            .flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        try check(immediateJPGFile?.standardizedFileURL == jpgURL.standardizedFileURL
                  && immediatePNGData?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true
                  && (immediateDimensions?[kCGImagePropertyPixelWidth] as? Int) == 3840
                  && (immediateDimensions?[kCGImagePropertyPixelHeight] as? Int) == 2160,
                  "Immediate pasteboard readback after 4K JPG copy yields valid 3840x2160 PNG and fileURL")

        // Overwrite with 4K PNG and verify immediate readback reflects the new image rather than stale provider data.
        line.copy(pngID)
        let readbackPNG = pasteboard.pasteboardItems?.first?.data(forType: .png)
        try check(copiedURLs.first?.standardizedFileURL == pngURL.standardizedFileURL
                  && readbackPNG == (try Data(contentsOf: pngURL)),
                  "Copying a 4K PNG overwrites previous provider and yields exact PNG bytes")

        // Verify TTL memory eviction still falls back to on-demand PNG generation from disk.
        let savedTTL = ClipboardPhotoBatch.memoryCacheTTL
        ClipboardPhotoBatch.memoryCacheTTL = 0.08
        defer { ClipboardPhotoBatch.memoryCacheTTL = savedTTL }
        line.copy(jpgID)
        pump(0.25)
        let postTTLPNG = pasteboard.pasteboardItems?.first?.data(forType: .png)
        try check(postTTLPNG?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true,
                  "Reading PNG after memory-cache TTL eviction regenerates valid PNG data on demand")

        // Verify clipboardFollows keeps working with lazy providers when moving an inbox JPG to Desktop.
        line.copy(inboxJPGID)
        line.saveToDesktop(inboxJPGID)
        let expectedMoved = root.appendingPathComponent("desktop", isDirectory: true).appendingPathComponent("Inbox4K.jpg")
        try check(copiedURLs == [expectedMoved]
                  && pasteboard.pasteboardItems?.first?.data(forType: .png)?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true,
                  "clipboardFollows updates lazy clipboard providers when an inbox photo moves to Desktop")
        try? FileManager.default.removeItem(at: Line.clipboardCopies)
    }

    func checkKeyboard() throws {
        let line = line()
        Line.keepOnLine = 100
        var ids: [UUID] = []
        for i in 0..<12 { ids.append(line.hang(try png("Key-\(i).png"), quietly: true)!) }
        line.pin(ids[0], quietly: true)
        line.pin(ids[1], quietly: true)
        let order = line.items.map(\.id)
        try check(line.highlighted == nil && line.numbered(1) == ids[11] && line.numbered(9) == ids[3] && line.numbered(10) == nil,
                  "Command and a number counts the loose photos from the newest, up to nine")
        try check(line.number(of: ids[11]) == 1 && line.number(of: ids[0]) == nil && line.number(of: ids[2]) == nil,
                  "Pinned photos and those past the ninth carry no number")
        line.moveHighlight(by: -1)
        try check(line.highlighted == ids[11], "The first arrow lands on the newest photo")
        for _ in 0..<9 { line.moveHighlight(by: -1) }
        try check(line.highlighted == order[2] && line.scroll > 0, "The arrows reach older photos and scroll them into view")
        let width: CGFloat = 1600, visible = line.visibleCount
        let newest = width / 2 + CGFloat(visible - 1) * Layout.spacing / 2
        let firstLoose = newest - CGFloat(visible - 1 - line.pinnedLead) * Layout.spacing
        let x = Layout.x(index: 2, count: line.shown.count, width: width, visible: visible,
                         scroll: line.scroll, pinned: line.pinnedLead)
        try check(abs(x - firstLoose) < 0.5, "Scrolling stops once the highlighted photo hangs whole past the pinned ones")
        line.moveHighlight(by: -1)
        line.moveHighlight(by: -1)
        try check(line.highlighted == order[0], "The arrows stop at the first pinned photo")
        for _ in 0..<20 { line.moveHighlight(by: 1) }
        try check(line.highlighted == ids[11], "Moving right stops at the newest")
        line.discard(ids[11])
        try check(line.highlighted == nil, "A photo taken down is no longer highlighted")
        line.moveHighlight(by: -1)
        try check(line.highlighted == ids[10], "The next arrow starts again from the newest")
        Line.keepOnLine = nil
    }

    /// A replacement Space window attaches the hosting view before restoring
    /// its width. A pinned knot may then sit beyond the temporary right edge.
    func checkWindowReattachment() throws {
        let line = line()
        Line.keepOnLine = 100
        for i in 0..<9 {
            let id = line.hang(try png("Reattach-\(i).png"), quietly: true)!
            if i < 6 { line.pin(id, quietly: true) }
        }
        show(line)
        // Only cards on screen take clicks; those scrolled out of view have no
        // hit region, before or after.
        let onScreen = line.hitRects.count
        let content = window.contentView!
        window.contentView = NSView()
        let replacement = LinePanel(content: content)
        replacement.setFrame(window.frame, display: false)
        replacement.orderFrontRegardless()
        pump(0.3)
        try check(line.items.count == 9 && line.pinnedLead == 6,
                  "Reattaching a scrolling line preserves all photos and pins without crashing")
        try check(onScreen > 0 && onScreen < 9 && line.hitRects.count == onScreen,
                  "Cards on screen regain hit regions after the window width is restored")
        replacement.orderOut(nil)
    }

    func checkRTFNoteImmediateLazyCopy() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: NoteFolder.url, withIntermediateDirectories: true)
        let rtfURL = NoteFolder.url.appendingPathComponent("selection-check-\(UUID().uuidString).rtf")
        defer { try? fm.removeItem(at: rtfURL) }

        let styled = NSMutableAttributedString(string: "Instant RTF Note")
        let fullRange = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.backgroundColor, value: NSColor(deviceRed: 0.05, green: 0.05, blue: 0.05, alpha: 1), range: fullRange)
        styled.addAttribute(.foregroundColor, value: NSColor.white, range: fullRange)
        let rawRTF = try styled.data(from: fullRange, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try rawRTF.write(to: rtfURL)

        let line = self.line()
        let rtfID = line.hang(rtfURL, quietly: true)!
        pasteboard.clearContents()
        pasteboard.setString("before-rtf-copy", forType: .string)
        let beforePB = pasteboard.changeCount

        line.copy(rtfID)
        let immediateTypes = pasteboard.pasteboardItems?.first?.types ?? []
        try check(line.copiedIDs == [rtfID]
                  && pasteboard.changeCount == beforePB + 1
                  && immediateTypes.contains(.rtf)
                  && immediateTypes.contains(.string),
                  "RTF note copy marks copiedIDs and registers lazy .rtf/.string types synchronously")

        let immediatePlain = pasteboard.string(forType: .string)
        let immediateRTF = pasteboard.data(forType: .rtf)
        let parsedRTF = immediateRTF.flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) }
        let bg = parsedRTF?.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
        let fg = parsedRTF?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        try check(immediatePlain == "Instant RTF Note"
                  && parsedRTF?.string == "Instant RTF Note"
                  && bg == nil && fg == nil,
                  "Immediate pasteboard readback after RTF copy yields plain text and light-cleaned RTF synchronously")

        // Editing the RTF file on disk invalidates the cached payload via mtime/size check.
        let updated = NSMutableAttributedString(string: "Updated RTF Note Content")
        let updatedData = try updated.data(from: NSRange(location: 0, length: updated.length),
                                           documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try updatedData.write(to: rtfURL)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: rtfURL.path)

        line.copy(rtfID)
        try check(pasteboard.string(forType: .string) == "Updated RTF Note Content",
                  "Editing an RTF note on disk invalidates the cached copy payload")
    }

    func checkImmediateRevealPassThroughAndSlideCorridor() throws {
        let testLine = self.line()
        let p1 = try png("Reveal-1.png"), p2 = try png("Reveal-2.png", red: 0.75)
        let p1ID = testLine.hang(p1, quietly: true)!
        let p2ID = testLine.hang(p2, quietly: true)!

        let delegate = AppDelegate(line: testLine)
        let host = NSHostingView(rootView: LineView(line: testLine, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: testLine, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()
        let screen = NSScreen.main ?? NSScreen.screens[0]
        delegate.panel.placeOnScreen(screen)
        delegate.updateCapacity()
        delegate.isPresent = true
        delegate.wanted = true
        defer {
            delegate.setRevealed(false)
            delegate.panel.orderOut(nil)
        }

        // Simulate stale tucked-away negative hitRects before SwiftUI reports post-reveal coordinates.
        testLine.hitRects = [p1ID: CGRect(x: 100, y: -220, width: 140, height: 100)]
        try check(delegate.panel.ignoresMouseEvents, "Panel starts mouse-transparent while tucked away")

        delegate.setRevealed(true)
        let fallback = Layout.fallbackHitRects(for: testLine, width: delegate.panel.frame.width)
        guard let r1 = fallback[p1ID], let r2 = fallback[p2ID] else {
            throw CheckFailed(message: "Missing deterministic fallback hitRects for revealed cards")
        }
        func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: delegate.panel.frame.minX + flippedX,
                    y: delegate.panel.frame.maxY - flippedY)
        }
        func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: flippedX, y: delegate.panel.frame.height - flippedY)
        }
        func sendPanelClick(flippedX: CGFloat, flippedY: CGFloat, shift: Bool = false, count: Int = 1) {
            let pt = windowPoint(flippedX: flippedX, flippedY: flippedY)
            let flags: NSEvent.ModifierFlags = shift ? [.shift] : []
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: flags,
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: delegate.panel.windowNumber,
                                              context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
                delegate.panel.sendEvent(event)
            }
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
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let effectiveWidth = panelWidth ?? screen.visibleFrame.width
        let neededCards = max(10, Int(ceil(max(screen.visibleFrame.width, effectiveWidth) / Layout.spacing)) + 4)
        let widthTag = panelWidth.map { "\(Int($0))" } ?? "screen"
        var ids: [UUID] = []
        var urls: [URL] = []
        for i in 0..<neededCards {
            let url = try png("GapScroll-\(widthTag)-\(i).png", red: CGFloat(i % 10) * 0.1)
            urls.append(url)
            ids.append(testLine.hang(url, quietly: true)!)
        }

        let delegate = AppDelegate(line: testLine)
        let host = NSHostingView(rootView: LineView(line: testLine, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: testLine, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()
        delegate.panel.placeOnScreen(screen)
        if let panelWidth {
            delegate.panel.setFrame(NSRect(x: screen.visibleFrame.minX,
                                           y: screen.visibleFrame.maxY - Layout.panelHeight,
                                           width: panelWidth,
                                           height: Layout.panelHeight),
                                    display: true)
        }
        testLine.visibleCount = 4
        delegate.isPresent = true
        delegate.wanted = true
        delegate.setRevealed(true)
        pump(0.45)
        delegate.mouseTimer?.invalidate()
        delegate.mouseTimer = nil
        defer {
            delegate.setRevealed(false)
            delegate.panel.orderOut(nil)
        }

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

        let edgeShift = max(0, 24 - union.minX)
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

        // 2. Scroll wheel in gap updates line.scroll
        delegate.updateMousePassThrough(screenPoint(flippedX: gapX, flippedY: midY))
        let wheelCG = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 90, wheel3: 0)!
        let wheelEvent = NSEvent(cgEvent: wheelCG)!
        delegate.panel.sendEvent(wheelEvent)
        try check(abs(testLine.scroll - 90) < 0.5,
                  "Scroll wheel delivered to gap updates line.scroll (scroll=\(testLine.scroll))")

        let wheelBackCG = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -90, wheel3: 0)!
        delegate.panel.sendEvent(NSEvent(cgEvent: wheelBackCG)!)
        try check(abs(testLine.scroll) < 0.5, "Scroll wheel back returns scroll to 0")

        // 3. Gap click (<= 4pt) neither scrolls nor copies; gap drag (> 4pt) pans 1:1
        pasteboard.clearContents()
        let beforeGapCopy = pasteboard.changeCount
        let gapWinPt = windowPoint(flippedX: gapX, flippedY: midY)
        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x + 3, y: gapWinPt.y))
        sendMouse(.leftMouseUp, windowPt: NSPoint(x: gapWinPt.x + 3, y: gapWinPt.y))
        try check(testLine.scroll == 0 && !testLine.isDragScrolling && pasteboard.changeCount == beforeGapCopy,
                  "Gap micro-click (<= 4pt) does not scroll or copy")

        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x + 60, y: gapWinPt.y))
        try check(testLine.isDragScrolling && abs(testLine.scroll - 60) < 0.5,
                  "Gap left-drag (> 4pt) enters drag-scroll and pans line 1:1 right (scroll=\(testLine.scroll))")
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x + 110, y: gapWinPt.y))
        try check(abs(testLine.scroll - 110) < 0.5,
                  "Continued gap left-drag keeps 1:1 panning (scroll=\(testLine.scroll))")
        sendMouse(.leftMouseUp, windowPt: NSPoint(x: gapWinPt.x + 110, y: gapWinPt.y))
        try check(!testLine.isDragScrolling && abs(testLine.scroll - 110) < 0.5 && pasteboard.changeCount == beforeGapCopy,
                  "Gap drag release stops drag-scroll cleanly without copying")

        // Right-click during gap drag cancels drag-scroll
        sendMouse(.leftMouseDown, windowPt: gapWinPt)
        sendMouse(.leftMouseDragged, windowPt: NSPoint(x: gapWinPt.x + 25, y: gapWinPt.y))
        try check(testLine.isDragScrolling, "Second gap drag enters active drag-scroll")
        sendMouse(.rightMouseDown, windowPt: gapWinPt)
        try check(!testLine.isDragScrolling, "Right-click mid-drag cancels active drag-scroll")
        testLine.scroll = 0
        pump(0.1)

        // 4. Card left-drag: horizontal pans even when card scrolls off-screen; downward starts external drag
        func allGrabs(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabs)
        }
        let newestURL = urls.last!
        guard let cardGrab = allGrabs(dropView).first(where: { $0.url == newestURL }) else {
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
                                           location: NSPoint(x: cardWinStart.x + 80, y: cardWinStart.y),
                                           modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: delegate.panel.windowNumber,
                                           context: nil, eventNumber: 11, clickCount: 1, pressure: 1)!
        cardGrab.mouseDragged(with: cardDrag1)
        pump(0.5) // Exceeds 0.45s holdDuration to verify long press was cancelled
        try check(testLine.isDragScrolling && testLine.dragScrollID == ids.last
                  && abs(testLine.scroll - 80) < 0.5 && externalStarts == 0 && longPresses == 0,
                  "Horizontal drag on card (> 7pt) cancels long press and pans line 1:1 without starting external drag")

        // Drag far enough right that the starting card scrolls completely past the right edge,
        // disabling its hit testing while drag-scroll event delivery stays unbroken.
        let offscreenDragX = ceil(delegate.panel.frame.width / 2) + 200
        let cardDragFar = NSEvent.mouseEvent(with: .leftMouseDragged,
                                             location: NSPoint(x: cardWinStart.x + offscreenDragX, y: cardWinStart.y),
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
                                                 location: NSPoint(x: cardWinStart.x + offscreenDragX + 40, y: cardWinStart.y),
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
                                        location: NSPoint(x: cardWinStart.x + offscreenDragX + 40, y: cardWinStart.y),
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
                                                       location: NSPoint(x: cardCenterWin.x + 20, y: cardCenterWin.y),
                                                       modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: delegate.panel.windowNumber,
                                                       context: nil, eventNumber: 17, clickCount: 1, pressure: 1)!)
        try check(visibleHoverLog == [true, false] && testLine.isDragScrolling,
                  "Starting drag-scroll clears any prior card hover state immediately (hoverLog=\(visibleHoverLog))")
        cardGrab.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp,
                                                  location: NSPoint(x: cardCenterWin.x + 20, y: cardCenterWin.y),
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

    func checkActiveSwayAndTiltHitTestingAndInteractions() throws {
        func allGrabViews(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabViews)
        }
        func grabView(in rootView: NSView, for url: URL) throws -> GrabView {
            guard let view = allGrabViews(rootView).first(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) else {
                throw CheckFailed(message: "Missing GrabView for \(url.lastPathComponent)")
            }
            return view
        }

        let testLine = self.line()
        let p1 = try png("MotionClick-1.png", red: 0.2)
        let p2 = try png("MotionClick-2.png", red: 0.5)
        let p3 = try png("MotionClick-3.png", red: 0.85)
        let p1ID = testLine.hang(p1, quietly: true)!
        let p2ID = testLine.hang(p2, quietly: true)!
        let p3ID = testLine.hang(p3, quietly: true)!
        for item in testLine.items { testLine.markArrived(item.id) }

        let delegate = AppDelegate(line: testLine)
        let host = NSHostingView(rootView: LineView(line: testLine, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: testLine, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()
        let screen = NSScreen.main ?? NSScreen.screens[0]
        delegate.panel.placeOnScreen(screen)
        delegate.updateCapacity()
        delegate.isPresent = true
        delegate.wanted = true
        delegate.setRevealed(true)
        defer {
            GrabView.isDragging = false
            delegate.setRevealed(false)
            delegate.panel.orderOut(nil)
        }

        // Wait past the 0.35s reveal slide corridor so clicks must hit GrabView directly via NSHostingView.hitTest.
        pump(0.5)
        // Stop background 30Hz mouseTimer so real cursor position doesn't race with deterministic motionState.step.
        delegate.mouseTimer?.invalidate()
        delegate.mouseTimer = nil
        // CI runners may enable macOS Reduce Motion; explicitly enable motionState for deterministic stepping.
        delegate.motionState.setDisabled(false)
        delegate.motionState.reset()
        try check(!delegate.isInRevealTransition() && testLine.hitRects.count == 3,
                  "Line settles past reveal transition with live hitRects for all cards")

        func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: delegate.panel.frame.minX + flippedX,
                    y: delegate.panel.frame.maxY - flippedY)
        }
        func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
            NSPoint(x: flippedX, y: delegate.panel.frame.height - flippedY)
        }
        func sendPanelMouse(_ type: NSEvent.EventType, flippedX: CGFloat, flippedY: CGFloat,
                            shift: Bool = false, count: Int = 1) {
            let pt = windowPoint(flippedX: flippedX, flippedY: flippedY)
            let event = NSEvent.mouseEvent(with: type, location: pt,
                                           modifierFlags: shift ? [.shift] : [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: delegate.panel.windowNumber,
                                           context: nil, eventNumber: 10, clickCount: count,
                                           pressure: type == .leftMouseUp ? 0 : 1)!
            delegate.panel.sendEvent(event)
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
        sendPanelMouse(.leftMouseDragged, flippedX: r3BeforeDrag.midX - 12, flippedY: r3BeforeDrag.midY)
        sendPanelMouse(.leftMouseDragged, flippedX: targetSlotX, flippedY: r3BeforeDrag.midY)
        try check(!testLine.canScroll && p3ExternalDrags == 1 && GrabView.isDragging && testLine.draggingID == p3ID
                  && testLine.items.map(\.id) == [p1ID, p2ID, p3ID],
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
                  && testLine.items.map(\.id) == [p1ID, p2ID]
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

        let delegate = AppDelegate(line: e2eLine)
        let host = NSHostingView(rootView: LineView(line: e2eLine, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: e2eLine, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()
        let screen = NSScreen.main ?? NSScreen.screens[0]
        delegate.panel.placeOnScreen(screen)
        delegate.updateCapacity()
        delegate.isPresent = true
        delegate.wanted = true
        delegate.setRevealed(true)
        defer {
            delegate.setRevealed(false)
            delegate.panel.orderOut(nil)
        }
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

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let widthTag = panelWidth.map { "\(Int($0))-" } ?? ""
        func placePanel(_ panel: LinePanel) {
            panel.placeOnScreen(screen)
            if let panelWidth {
                panel.setFrame(NSRect(x: screen.visibleFrame.minX,
                                      y: screen.visibleFrame.maxY - Layout.panelHeight,
                                      width: panelWidth,
                                      height: Layout.panelHeight),
                               display: true)
            }
        }
        func allGrabs(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(allGrabs)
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

        let delegate = AppDelegate(line: line1)
        let host = NSHostingView(rootView: LineView(line: line1, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: line1, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()

        var fallRecords: [(id: UUID, frame: CGRect?, cg: CGImage?)] = []
        line1.onFall = { item in
            let frame = delegate.cardFrame(for: item.id)
            let cg = line1.resolvedThumb(for: item).cgImage(forProposedRect: nil, context: nil, hints: nil)
            fallRecords.append((item.id, frame, cg))
            delegate.fall(item)
        }

        placePanel(delegate.panel)
        delegate.updateCapacity()
        delegate.isPresent = true
        delegate.wanted = true
        delegate.setRevealed(true)
        pump(0.25)
        delegate.mouseTimer?.invalidate()
        delegate.mouseTimer = nil
        delegate.wanted = false
        let section1Cleanup = {
            delegate.setRevealed(false)
            delegate.wanted = false
            delegate.stopMouseTracking()
            delegate.panel.orderOut(nil)
        }
        defer { section1Cleanup() }

        let preRectB = line1.hitRects[bID]!
        let preScreenMidXB = delegate.panel.frame.minX + preRectB.midX
        let insidePt = NSPoint(x: delegate.panel.frame.minX + preRectB.midX,
                               y: delegate.panel.frame.maxY - preRectB.midY)
        delegate.tick(at: insidePt)
        try check(delegate.photoKeysFor == bID, "Stationary pointer inside revealed line targets card B before delete")

        let prevShownVersion = line1.shownVersion
        line1.pressCorner(bID)
        try check(line1.items.map(\.id) == [aID, cID]
                  && line1.shown.map(\.id) == [aID, cID]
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
        let expectedAX = Layout.x(index: 0, count: 2, width: width, visible: line1.visibleCount, scroll: 0)
        let expectedCX = Layout.x(index: 1, count: 2, width: width, visible: line1.visibleCount, scroll: 0)
        pumpUntil(timeout: 0.8) {
            guard let postRectA = line1.hitRects[aID], let postRectC = line1.hitRects[cID] else { return false }
            return abs(postRectA.midX - expectedAX) < 1.0 && abs(postRectC.midX - expectedCX) < 1.0
        }
        let postRectA = line1.hitRects[aID]
        let postRectC = line1.hitRects[cID]
        try check(postRectA != nil && postRectC != nil
                  && abs(postRectA!.midX - expectedAX) < 1.0
                  && abs(postRectC!.midX - expectedCX) < 1.0,
                  "Remaining cards A and C immediately reflow to 2-card positions while revealed")

        // Put back restores card B to its exact middle index.
        line1.putBack()
        try check(line1.items.map(\.url) == [aURL, bURL, cURL],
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
        try check(batchLine.items.map(\.id) == [batchAID, batchCID, eID] && batchLine.liveCount == 3,
                  "Batch discard immediately removes all selected items and reflows")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, bURL, cURL, dURL, eURL] && batchLine.keptCount == 1,
                  "putBack restores batch-deleted items in exact original relative order with pin state")

        let curDID = batchLine.items.first { $0.url == dURL }!.id
        batchLine.takeDown(curDID, toTheLeft: true)
        pumpUntil(timeout: 1.5) { batchLine.items.map(\.url) == [aURL, dURL, eURL] }
        try check(batchLine.items.map(\.url) == [aURL, dURL, eURL],
                  "takeDown(toTheLeft:) removes left loose items immediately while keeping pinned and right items")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, bURL, cURL, dURL, eURL],
                  "putBack restores staggered takeDown items in original order")

        batchLine.clear()
        pumpUntil(timeout: 1.5) { batchLine.items.map(\.url) == [aURL] }
        try check(batchLine.items.map(\.url) == [aURL],
                  "clear() immediately removes all unpinned items leaving only pinned item")
        batchLine.putBack()
        try check(batchLine.items.map(\.url) == [aURL, bURL, cURL, dURL, eURL],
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
        try check(mixLine.items.map(\.url) == [mixHand, mixInbox, mixExt]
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
        expLine.items[0].hungAt = Date().addingTimeInterval(-120)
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
        let searchDelegate = AppDelegate(line: searchLine)
        let searchHost = NSHostingView(rootView: LineView(line: searchLine, motion: searchDelegate.motionState))
        searchHost.sizingOptions = []
        let searchDropView = LineDropView(line: searchLine, content: searchHost)
        searchDelegate.dropView = searchDropView
        searchDelegate.panel = LinePanel(content: searchDropView)
        searchDelegate.configurePanel(searchDelegate.panel)
        searchDelegate.wireLineCallbacks()
        placePanel(searchDelegate.panel)
        searchDelegate.isPresent = true
        searchDelegate.wanted = true
        searchDelegate.setRevealed(true)
        searchLine.scroll(by: 2 * Layout.spacing)
        searchLine.query = "ReflowMatch"
        pump(0.2)
        searchDelegate.mouseTimer?.invalidate()
        searchDelegate.mouseTimer = nil
        searchDelegate.wanted = false
        let searchCleanup = {
            searchDelegate.setRevealed(false)
            searchDelegate.wanted = false
            searchDelegate.stopMouseTracking()
            searchDelegate.panel.orderOut(nil)
        }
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
        // With visibleCount = 4, 5 items, scroll = 0: visible cards on screen are indices 1,2,3,4 at slots 0,1,2,3.
        let hoverDelegate = AppDelegate(line: hoverLine)
        let hoverHost = NSHostingView(rootView: LineView(line: hoverLine, motion: hoverDelegate.motionState))
        hoverHost.sizingOptions = []
        let hoverDropView = LineDropView(line: hoverLine, content: hoverHost)
        hoverDelegate.dropView = hoverDropView
        hoverDelegate.panel = LinePanel(content: hoverDropView)
        hoverDelegate.configurePanel(hoverDelegate.panel)
        hoverDelegate.wireLineCallbacks()
        placePanel(hoverDelegate.panel)
        hoverDelegate.isPresent = true
        hoverDelegate.wanted = true
        hoverDelegate.setRevealed(true)
        pump(0.25)
        hoverDelegate.mouseTimer?.invalidate()
        hoverDelegate.mouseTimer = nil
        hoverDelegate.wanted = false
        defer {
            hoverDelegate.zoom.hide()
            hoverDelegate.setRevealed(false)
            hoverDelegate.wanted = false
            hoverDelegate.stopMouseTracking()
            hoverDelegate.panel.orderOut(nil)
        }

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

        // Delete card 2 WITHOUT moving the mouse: card 2 clears immediately, and card 1 slides into slot 1 under stationaryCornerScreen.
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
        // Once the spring finishes sliding card 1 into slot 1 and Zoom's 0.35s delay elapses,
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
        let crossDelegate = AppDelegate(line: crossLine)
        let crossHost = NSHostingView(rootView: LineView(line: crossLine, motion: crossDelegate.motionState))
        crossHost.sizingOptions = []
        let crossDropView = LineDropView(line: crossLine, content: crossHost)
        crossDelegate.dropView = crossDropView
        crossDelegate.panel = LinePanel(content: crossDropView)
        crossDelegate.configurePanel(crossDelegate.panel)
        crossDelegate.wireLineCallbacks()
        placePanel(crossDelegate.panel)
        crossDelegate.isPresent = true
        crossDelegate.wanted = true
        crossDelegate.setRevealed(true)
        pump(0.25)
        crossDelegate.mouseTimer?.invalidate()
        crossDelegate.mouseTimer = nil
        crossDelegate.wanted = false
        defer {
            crossDelegate.zoom.hide()
            crossDelegate.setRevealed(false)
            crossDelegate.wanted = false
            crossDelegate.stopMouseTracking()
            crossDelegate.panel.orderOut(nil)
        }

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

        // 5. Hiding non-activating LinePanel clears card hover and pointingHand cursor.
        let panelLine = self.line()
        let panelPhoto = try png("PanelHideHover.png")
        _ = panelLine.hang(panelPhoto, quietly: true)
        for item in panelLine.items { panelLine.markArrived(item.id) }
        let delegate = AppDelegate(line: panelLine)
        let host = NSHostingView(rootView: LineView(line: panelLine, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: panelLine, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()
        delegate.panel.placeOnScreen(NSScreen.main ?? NSScreen.screens[0])
        delegate.updateCapacity()
        delegate.isPresent = true
        delegate.wanted = true
        delegate.setRevealed(true)
        defer {
            delegate.setRevealed(false)
            delegate.wanted = false
            delegate.stopMouseTracking()
            delegate.panel.orderOut(nil)
        }
        pump(0.5)
        delegate.mouseTimer?.invalidate()
        delegate.mouseTimer = nil
        delegate.wanted = false
        delegate.stopMouseTracking()
        GrabView.resetHoverCursorStateForTesting()
        delegate.panel.ignoresMouseEvents = false

        func findGrabViews(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(findGrabViews)
        }
        guard let panelGrab = findGrabViews(dropView).first(where: { $0.url?.standardizedFileURL == panelPhoto.standardizedFileURL }) else {
            throw CheckFailed(message: "Missing GrabView inside LinePanel")
        }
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

    func cleanUp() {
        window?.orderOut(nil)
        pasteboard.releaseGlobally()
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }
}

@main struct RunSelectionChecks {
    @MainActor static func main() {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        guard Bundle.main.bundleIdentifier == "local.tendedero.selection-checks", CommandLine.arguments.count == 2 else {
            fatalError("Run with scripts/test-selection.sh")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let checks = SelectionChecks(root: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        defer { checks.cleanUp() }
        do { try checks.run() }
        catch {
            print("FAIL: \(error)")
            checks.cleanUp()
            exit(1)
        }
        // Watcher callbacks arrive on DispatchQueue.main. Yield between
        // checks inside the application loop so delivery does not depend
        // on reentrant RunLoop draining in a synchronous main-actor call.
        Task { @MainActor in
            do {
                try await checks.checkDesktopWatchers()
                print("\(checks.passed) selection checks passed")
                checks.cleanUp()
                exit(0)
            } catch {
                print("FAIL: \(error)")
                checks.cleanUp()
                exit(1)
            }
        }
        NSApp.run()
    }
}
