import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct CheckFailed: Error {
    let message: String
}

@MainActor
final class MockDraggingInfo: NSObject, @preconcurrency NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggingLocation: NSPoint
    var draggedImageLocation: NSPoint = .zero
    var draggedImage: NSImage? = nil
    var draggingPasteboard: NSPasteboard
    var draggingSource: Any?
    var draggingSequenceNumber: Int = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination: Bool = false
    var numberOfValidItemsForDrop: Int = 1
    var springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(
        pasteboard: NSPasteboard,
        locationInWindow: NSPoint,
        window: NSWindow?,
        draggingSource: Any? = nil
    ) {
        self.draggingPasteboard = pasteboard
        self.draggingLocation = locationInWindow
        self.draggingDestinationWindow = window
        self.draggingSource = draggingSource
        super.init()
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions,
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}

@MainActor
final class DropChecks {
    let root: URL
    let linePB = NSPasteboard.withUniqueName()
    let dragPB = NSPasteboard.withUniqueName()
    let noteFolder: URL
    let imageFolder: URL
    var passed = 0

    init(root: URL) {
        self.root = root
        self.noteFolder = root.appendingPathComponent("notes", isDirectory: true)
        self.imageFolder = root.appendingPathComponent("images", isDirectory: true)
    }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func pngBytes(width: Int = 100, height: Int = 70, red: CGFloat = 0.3) throws -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: red, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CheckFailed(message: "Could not encode PNG bytes")
        }
        CGImageDestinationAddImage(dest, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(dest) else { throw CheckFailed(message: "Could not finalize PNG bytes") }
        return data as Data
    }

    func writePNGFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngBytes().write(to: url, options: .atomic)
        return url
    }

    func writeTextFile(_ name: String, content: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
        return url
    }

    func runAll() throws {
        _ = NSApplication.shared
        let domain = Bundle.main.bundleIdentifier!
        UserDefaults.standard.removePersistentDomain(forName: domain)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        Inbox.useIsolatedFoldersForTesting(folder: inbox)
        defer {
            Inbox.resetTestingOverrides()
            UserDefaults.standard.removePersistentDomain(forName: domain)
            linePB.releaseGlobally()
            dragPB.releaseGlobally()
        }

        try testZoneDetermination()
        try testRejectedTypesAndSelfDrag()
        try testFileMultiFileAndFolderMaterialization()
        try testImageDataMaterialization()
        try testLinkPlainAndRichTextMaterialization()
        try testIdempotentDuplicateAndPinUpgrade()
        try testLineDropViewDraggingDestination()
        try testEmptyLineWakeupAndCancellationCleanup()
    }

    func testZoneDetermination() throws {
        try check(DropPayload.zone(locationX: 120, knotX: 250, optionPressed: false) == .pinned,
                  "Drop left of knot targets .pinned zone")
        try check(DropPayload.zone(locationX: 260, knotX: 250, optionPressed: true) == .loose,
                  "Drop right of knot targets .loose zone even with Option held")
        try check(DropPayload.zone(locationX: 120, knotX: nil, optionPressed: false) == .loose,
                  "Drop without knot defaults to .loose")
        try check(DropPayload.zone(locationX: 120, knotX: nil, optionPressed: true) == .pinned,
                  "Drop without knot with Option held targets .pinned")
    }

    func testRejectedTypesAndSelfDrag() throws {
        dragPB.clearContents()
        try check(!DropPayload.canAccept(dragPB), "Empty pasteboard is rejected")

        let selfItem = NSPasteboardItem()
        selfItem.setString("internal text", forType: .string)
        selfItem.setData(Data(), forType: selfCopyType)
        dragPB.clearContents()
        dragPB.writeObjects([selfItem])
        try check(!DropPayload.canAccept(dragPB), "selfCopyType pasteboard is rejected")

        let concealed = NSPasteboardItem()
        concealed.setString("secret", forType: .string)
        concealed.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        dragPB.clearContents()
        dragPB.writeObjects([concealed])
        try check(!DropPayload.canAccept(dragPB), "ConcealedType pasteboard is rejected")

        let autoGen = NSPasteboardItem()
        autoGen.setString("dictation", forType: .string)
        autoGen.setData(Data(), forType: .init("org.nspasteboard.AutoGeneratedType"))
        dragPB.clearContents()
        dragPB.writeObjects([autoGen])
        try check(!DropPayload.canAccept(dragPB), "AutoGeneratedType pasteboard is rejected")
    }

    func freshLine() -> Line {
        let domain = Bundle.main.bundleIdentifier!
        UserDefaults.standard.removePersistentDomain(forName: domain)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let line = Line(pasteboard: linePB, desktop: root)
        line.maxItems = 20
        return line
    }

    func testFileMultiFileAndFolderMaterialization() throws {
        let doc = try writeTextFile("ExternalReadme.txt", content: "Keep original path")
        let img = try writePNGFile("DroppedPhoto.png")
        let folder = root.appendingPathComponent("DroppedDir", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let missing = root.appendingPathComponent("DoesNotExist.pdf")

        // Include a duplicate (via non-standardized path) and a missing file.
        let nonStandardDoc = root.appendingPathComponent("sub/../ExternalReadme.txt")
        let pbItems: [NSPasteboardItem] = [doc, nonStandardDoc, img, folder, missing].map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            return item
        }
        dragPB.clearContents()
        dragPB.writeObjects(pbItems)

        let materialized = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(materialized == [doc.standardizedFileURL, img.standardizedFileURL, folder.standardizedFileURL],
                  "Multi-file + folder drop deduplicates and filters non-existent paths")

        let line = freshLine()
        let hungIDs = line.hangDropped(materialized, zone: .loose, quietly: true)
        try check(hungIDs.count == 3 && line.liveCount == 3, "All 3 valid external items hang onto the line")

        let txtItem = line.items.first { $0.url.standardizedFileURL == doc.standardizedFileURL }
        try check(txtItem?.kind == .file && !NoteFolder.contains(doc),
                  "External text file keeps original path as .file without copying into NoteFolder")
        let imgItem = line.items.first { $0.url.standardizedFileURL == img.standardizedFileURL }
        try check(imgItem?.kind == .image && imgItem?.droppedManually == true,
                  "External PNG classifies as .image with droppedManually flag")
        let dirItem = line.items.first { $0.url.standardizedFileURL == folder.standardizedFileURL }
        try check(dirItem?.kind == .file && dirItem?.droppedManually == true,
                  "External folder classifies as .file with droppedManually flag")
    }

    func testImageDataMaterialization() throws {
        let rawPNG = try pngBytes(width: 90, height: 60, red: 0.8)
        let pngItem = NSPasteboardItem()
        pngItem.setData(rawPNG, forType: .png)
        dragPB.clearContents()
        dragPB.writeObjects([pngItem])

        let pngURLs = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(pngURLs.count == 1, "Raw PNG drag data materializes to one file")
        let savedPNG = pngURLs[0]
        try check(savedPNG.lastPathComponent.hasPrefix("Dropped ") && savedPNG.pathExtension == "png",
                  "Materialized PNG uses Dropped prefix and .png extension")
        let attrs = try FileManager.default.attributesOfItem(atPath: savedPNG.path)
        try check((attrs[.posixPermissions] as? Int) == 0o600, "Dropped PNG file uses 0o600 permissions")

        // TIFF conversion
        let rep = NSBitmapImageRep(data: rawPNG)!
        let tiffData = rep.tiffRepresentation!
        let tiffItem = NSPasteboardItem()
        tiffItem.setData(tiffData, forType: .tiff)
        dragPB.clearContents()
        dragPB.writeObjects([tiffItem])
        let tiffURLs = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(tiffURLs.count == 1 && tiffURLs[0].pathExtension == "png",
                  "Raw TIFF drag data converts to PNG")

        // Corrupt bytes rejected
        let badItem = NSPasteboardItem()
        badItem.setData(Data("garbage".utf8), forType: .png)
        dragPB.clearContents()
        dragPB.writeObjects([badItem])
        try check(DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder).isEmpty,
                  "Corrupt PNG data is rejected safely")
    }

    func testLinkPlainAndRichTextMaterialization() throws {
        // Web link via .URL
        let urlItem = NSPasteboardItem()
        urlItem.setString("https://github.com/1993yihuan/tendedero", forType: .URL)
        dragPB.clearContents()
        dragPB.writeObjects([urlItem])
        let linkURLs = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(linkURLs.count == 1 && linkURLs[0].lastPathComponent.hasPrefix("Link "),
                  "Dragged web URL materializes as Link note")
        try check((try String(contentsOf: linkURLs[0], encoding: .utf8)) == "https://github.com/1993yihuan/tendedero",
                  "Dragged web URL content matches")

        // Plain text
        let plainItem = NSPasteboardItem()
        plainItem.setString("Quick dragged snippet", forType: .string)
        dragPB.clearContents()
        dragPB.writeObjects([plainItem])
        let plainURLs = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(plainURLs.count == 1 && plainURLs[0].lastPathComponent.hasPrefix("Text ") && plainURLs[0].pathExtension == "txt",
                  "Dragged plain text materializes as Text .txt note")

        // Dark-mode RTF cleanup
        let styled = NSMutableAttributedString(string: "Styled Drop")
        let full = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.backgroundColor, value: NSColor(deviceRed: 0.05, green: 0.05, blue: 0.05, alpha: 1), range: full)
        styled.addAttribute(.foregroundColor, value: NSColor.white, range: full)
        let rtfData = try styled.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let rtfItem = NSPasteboardItem()
        rtfItem.setString("Styled Drop", forType: .string)
        rtfItem.setData(rtfData, forType: .rtf)
        dragPB.clearContents()
        dragPB.writeObjects([rtfItem])
        let rtfURLs = DropPayload.materialize(from: dragPB, noteFolder: noteFolder, imageFolder: imageFolder)
        try check(rtfURLs.count == 1 && rtfURLs[0].pathExtension == "rtf",
                  "Dragged RTF materializes as .rtf note")
        let parsed = NSAttributedString(rtf: try Data(contentsOf: rtfURLs[0]), documentAttributes: nil)
        try check(parsed?.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil
                  && parsed?.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil,
                  "Dragged RTF strips dark background and light text")
    }

    func testIdempotentDuplicateAndPinUpgrade() throws {
        let img = try writePNGFile("Unique.png")
        let line = freshLine()

        let first = line.hangDropped([img], zone: .loose, quietly: true)
        try check(first.count == 1 && line.liveCount == 1 && line.items[0].kept == false,
                  "Initial loose drop adds 1 unpinned card")

        let second = line.hangDropped([img], zone: .loose, quietly: true)
        try check(second == first && line.liveCount == 1,
                  "Duplicate loose drop is idempotent and does not duplicate card")

        let pinnedDrop = line.hangDropped([img], zone: .pinned, quietly: true)
        try check(pinnedDrop == first && line.liveCount == 1 && line.items[0].kept == true,
                  "Dropping existing unpinned item into .pinned pins it without duplication")
    }

    func testLineDropViewDraggingDestination() throws {
        let line = freshLine()
        let existingPinned = try writePNGFile("PinnedAnchor.png")
        let existingLoose = try writePNGFile("LooseAnchor.png")
        _ = line.hang(existingPinned, quietly: true, byHand: true)
        _ = line.hang(existingLoose, quietly: true)

        let window = NSWindow(contentRect: NSRect(x: 40, y: 120, width: 900, height: 220),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: LineView(line: line))
        let dropView = LineDropView(line: line, content: host)
        window.contentView = dropView
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { window.orderOut(nil) }

        let dropped = try writeTextFile("DropTarget.txt", content: "Dropped via NSDraggingDestination")
        let item = NSPasteboardItem()
        item.setString(dropped.absoluteString, forType: .fileURL)
        dragPB.clearContents()
        dragPB.writeObjects([item])

        // Reject when draggingSource != nil (self-drag)
        let selfInfo = MockDraggingInfo(pasteboard: dragPB, locationInWindow: NSPoint(x: 100, y: 100), window: window, draggingSource: self)
        try check(dropView.draggingEntered(selfInfo) == [], "LineDropView rejects self-drag with non-nil draggingSource")

        // Reject when GrabView.isDragging is true
        GrabView.isDragging = true
        let extInfo = MockDraggingInfo(pasteboard: dragPB, locationInWindow: NSPoint(x: 100, y: 100), window: window)
        try check(dropView.draggingEntered(extInfo) == [], "LineDropView rejects drag while GrabView.isDragging is true")
        GrabView.isDragging = false

        // Reject when line.draggingID != nil
        line.draggingID = line.items[0].id
        try check(dropView.draggingEntered(extInfo) == [], "LineDropView rejects drag while line.draggingID is active")
        line.draggingID = nil

        // Valid external drag across knot
        let knot = Layout.knotX(for: line, width: dropView.bounds.width)!
        let leftInfo = MockDraggingInfo(pasteboard: dragPB, locationInWindow: NSPoint(x: max(10, knot - 40), y: 100), window: window)
        try check(dropView.draggingEntered(leftInfo) == .copy && line.dropZone == .pinned,
                  "draggingEntered left of knot sets .pinned dropZone")

        let rightInfo = MockDraggingInfo(pasteboard: dragPB, locationInWindow: NSPoint(x: knot + 40, y: 100), window: window)
        try check(dropView.draggingUpdated(rightInfo) == .copy && line.dropZone == .loose,
                  "draggingUpdated right of knot switches dropZone to .loose")

        dropView.draggingExited(rightInfo)
        try check(line.dropZone == nil, "draggingExited clears dropZone")

        // Drop left of knot -> pins item and clears dropZone
        try check(dropView.prepareForDragOperation(leftInfo), "prepareForDragOperation accepts valid external drag")
        var completedFlag: Bool?
        dropView.onDropComplete = { completedFlag = $0 }
        try check(dropView.performDragOperation(leftInfo), "performDragOperation succeeds")
        dropView.concludeDragOperation(leftInfo)
        try check(completedFlag == true && line.dropZone == nil, "performDragOperation clears dropZone and notifies completion")
        let hung = line.items.first { $0.url.standardizedFileURL == dropped.standardizedFileURL }
        try check(hung != nil && hung?.kept == true && hung?.droppedManually == true,
                  "Dropped item left of knot hangs pinned with droppedManually flag")
    }

    func testEmptyLineWakeupAndCancellationCleanup() throws {
        let domain = Bundle.main.bundleIdentifier!
        UserDefaults.standard.removePersistentDomain(forName: domain)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let delegate = AppDelegate()
        let host = NSHostingView(rootView: LineView(line: delegate.line, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: delegate.line, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.panel.placeOnScreen()
        delegate.updateCapacity()

        // Ensure line starts empty & hidden
        for item in delegate.line.items { delegate.line.drop(item.id, quietly: true) }
        try check(delegate.line.liveCount == 0 && !delegate.isRevealed, "Delegate line starts empty and tucked away")

        let screen = NSScreen.main ?? NSScreen.screens[0]
        delegate.activateExternalDrop(on: screen)
        try check(delegate.isExternalDropActive && delegate.wanted && delegate.isRevealed && !delegate.panel.ignoresMouseEvents,
                  "External drag at top edge reveals empty line and disables mouse pass-through")

        // Cancel drop while line is still empty
        delegate.line.dropZone = .loose
        delegate.endExternalDrop()
        try check(!delegate.isExternalDropActive && delegate.line.dropZone == nil
                  && !delegate.wanted && !delegate.isRevealed && delegate.panel.ignoresMouseEvents,
                  "Cancelled external drop cleans up drop state, restores pass-through, and hides empty line")

        // overFinder skips self PID as well as Clipline/Tendedero owner names
        let point = CGPoint(x: 100, y: 100)
        let bounds: [String: CGFloat] = ["X": 0, "Y": 0, "Width": 300, "Height": 300]
        let selfPID: pid_t = 4242
        let finderWin: [String: Any] = [
            kCGWindowBounds as String: bounds,
            kCGWindowAlpha as String: CGFloat(1),
            kCGWindowOwnerName as String: "Finder",
            kCGWindowOwnerPID as String: Int32(999),
        ]
        let selfCustomOwnerWin: [String: Any] = [
            kCGWindowBounds as String: bounds,
            kCGWindowAlpha as String: CGFloat(1),
            kCGWindowOwnerName as String: "AnyOtherDisplayName",
            kCGWindowOwnerPID as String: selfPID,
        ]
        let cliplineOwnerWin: [String: Any] = [
            kCGWindowBounds as String: bounds,
            kCGWindowAlpha as String: CGFloat(1),
            kCGWindowOwnerName as String: "Clipline",
            kCGWindowOwnerPID as String: Int32(888),
        ]
        let tendederoOwnerWin: [String: Any] = [
            kCGWindowBounds as String: bounds,
            kCGWindowAlpha as String: CGFloat(1),
            kCGWindowOwnerName as String: "Tendedero",
            kCGWindowOwnerPID as String: Int32(777),
        ]
        let safariOwnerWin: [String: Any] = [
            kCGWindowBounds as String: bounds,
            kCGWindowAlpha as String: CGFloat(1),
            kCGWindowOwnerName as String: "Safari",
            kCGWindowOwnerPID as String: Int32(555),
        ]
        try check(SecretDragProvider.isOverFinder(point: point, windows: [selfCustomOwnerWin, finderWin], selfPID: selfPID),
                  "overFinder ignores windows owned by the current process PID")
        try check(SecretDragProvider.isOverFinder(point: point, windows: [cliplineOwnerWin, finderWin], selfPID: selfPID),
                  "overFinder skips Clipline-named windows above Finder")
        try check(SecretDragProvider.isOverFinder(point: point, windows: [tendederoOwnerWin, finderWin], selfPID: selfPID),
                  "overFinder skips Tendedero-named windows above Finder")
        try check(!SecretDragProvider.isOverFinder(point: point, windows: [safariOwnerWin, finderWin], selfPID: selfPID),
                  "overFinder returns false when another app window is above Finder")
    }
}

let tempRoot = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory(), isDirectory: true)
do {
    let runner = await MainActor.run { DropChecks(root: tempRoot) }
    try await MainActor.run { try runner.runAll() }
    print("All \(await MainActor.run { runner.passed }) drop checks passed")
} catch let failure as CheckFailed {
    fputs("FAIL: \(failure.message)\n", stderr)
    exit(1)
} catch {
    fputs("ERROR: \(error)\n", stderr)
    exit(1)
}
