import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct CheckFailed: Error {
    let message: String
}

@MainActor
final class FileChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var passed = 0

    init(root: URL) {
        self.root = root
    }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func writePNG(_ name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = CGContext(
            data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Failed to write PNG") }
        return url
    }

    func writeData(_ data: Data, name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    func writeSamplePDF(_ name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var box = CGRect(x: 0, y: 0, width: 200, height: 280)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw CheckFailed(message: "Failed to create PDF context")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1))
        ctx.fill(box)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    func runAll() throws {
        _ = NSApplication.shared
        let domain = Bundle.main.bundleIdentifier!
        UserDefaults.standard.removePersistentDomain(forName: domain)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        let custom = root.appendingPathComponent("custom-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        Inbox.useIsolatedFoldersForTesting(folder: inbox, customFolder: custom)
        defer {
            Inbox.resetTestingOverrides()
            UserDefaults.standard.removePersistentDomain(forName: domain)
            pasteboard.releaseGlobally()
        }

        let pdf = try writeSamplePDF("Report.pdf")
        let zip = try writeData(Data([0x50, 0x4B, 0x05, 0x06] + Array(repeating: 0, count: 18)), name: "Archive.zip")
        let swiftFile = try writeData(Data("let answer = 42\n".utf8), name: "SampleCode.swift")
        let folder = root.appendingPathComponent("ProjectFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = try writePNG("Photo.png")
        let mov = try writeData(Data([0x00, 0x00, 0x00, 0x18]), name: "Clip.mov")
        let bogusPNG = try writeData(Data("not an image".utf8), name: "Broken.png")
        let noteURL = try writeData(Data("Note content".utf8), name: "CheckNote.txt", in: NoteFolder.url)
        defer { try? FileManager.default.removeItem(at: noteURL) }

        try check(classify(pdf) == .file, "PDF classifies as .file")
        try check(classify(zip) == .file, "ZIP classifies as .file")
        try check(classify(swiftFile) == .file, "Swift code file outside NoteFolder classifies as .file")
        try check(classify(folder) == .file, "Directory classifies as .file")
        try check(classify(png) == .image, "Valid PNG classifies as .image")
        try check(classify(mov) == .recording, "MOV classifies as .recording")
        try check(classify(bogusPNG) == .file, "Corrupted PNG without pixel size falls back to .file")
        try check(classify(noteURL) == .text, "Text file inside NoteFolder classifies as .text")

        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 20

        let pdfID = line.hang(pdf, quietly: true)!
        let zipID = line.hang(zip, quietly: true)!
        let swiftID = line.hang(swiftFile, quietly: true, byHand: true, droppedManually: true)!
        let folderID = line.hang(folder, quietly: true, droppedManually: true)!
        try check(line.liveCount == 4, "All 4 generic file/folder items hang successfully")

        let swiftItem = line.items.first { $0.id == swiftID }!
        try check(swiftItem.isGenericFile && !swiftItem.isImage && !swiftItem.isText && !swiftItem.isRecording,
                  "Pegged exposes consistent kind helper properties for generic files")
        try check(swiftItem.droppedManually && swiftItem.byHand && swiftItem.kept,
                  "Generic file preserves droppedManually and byHand flags")

        let folderItem = line.items.first { $0.id == folderID }!
        let cardSize = PeggedView.cardSize(for: folderItem)
        try check(cardSize.width > 0 && cardSize.height > 0, "PeggedView.cardSize produces valid dimensions for generic files")
        let resolved = line.resolvedThumb(for: folderItem)
        try check(!resolved.representations.isEmpty, "Line.resolvedThumb produces rasterized image for generic file")

        // Verify unified timestamp source and footer policy across all card types
        let linkNoteURL = try writeData(Data("https://clipline.app/docs".utf8), name: "LinkNote.txt", in: NoteFolder.url)
        defer { try? FileManager.default.removeItem(at: linkNoteURL) }
        let tsImageID = line.hang(png, quietly: true)!
        let tsNoteID = line.hang(noteURL, quietly: true)!
        let tsLinkID = line.hang(linkNoteURL, quietly: true)!
        let tsSecretID = line.hangSecret("secret-ts-check", for: 30)!
        let tsMovItem = Pegged(url: mov, thumb: NSImage(size: NSSize(width: 160, height: 90)),
                               kind: .recording, hasContentThumbnail: true, modified: Date())
        let tsContentFileItem = Pegged(url: pdf, thumb: NSImage(size: NSSize(width: 140, height: 180)),
                                       kind: .file, hasContentThumbnail: true, modified: Date())
        let tsImage = line.items.first { $0.id == tsImageID }!
        let tsNote = line.items.first { $0.id == tsNoteID }!
        let tsLink = line.items.first { $0.id == tsLinkID }!
        let tsSecret = line.items.first { $0.id == tsSecretID }!
        let tsItems = [tsImage, tsMovItem, tsNote, tsLink, folderItem, tsContentFileItem, tsSecret]
        try check(tsItems.allSatisfy { !$0.timestampText.isEmpty },
                  "All card types produce non-empty formatted timestamps")
        try check(Frame.hasExternalTimestampFooter(for: tsImage)
                  && Frame.hasExternalTimestampFooter(for: tsMovItem)
                  && Frame.hasExternalTimestampFooter(for: tsContentFileItem)
                  && !Frame.hasExternalTimestampFooter(for: tsNote)
                  && !Frame.hasExternalTimestampFooter(for: tsLink)
                  && !Frame.hasExternalTimestampFooter(for: folderItem)
                  && !Frame.hasExternalTimestampFooter(for: tsSecret),
                  "External timestamp footer applies only to non-paper cards")
        try check(swiftItem.displayDate == swiftItem.hungAt && tsSecret.displayDate == tsSecret.hungAt,
                  "Manual drop and secret cards use hungAt as their displayDate")
        if let mod = tsImage.modified {
            try check(tsImage.displayDate == mod, "Non-manual image uses modified date when available")
        }
        let secretThumb = line.resolvedThumb(for: tsSecret)
        try check(!secretThumb.representations.isEmpty, "Secret card renders valid rasterized image with timestamp")
        for id in [tsImageID, tsNoteID, tsLinkID, tsSecretID] {
            line.drop(id, quietly: true)
        }

        // Verify generic file menu excludes Hold and Markup while keeping Copy/Copy Path/Quick Look/Show in Finder/Move to Trash
        let hostWindow = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 800, height: 220),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = NSHostingView(rootView: LineView(line: line))
        hostWindow.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        func findGrabViews(_ v: NSView) -> [GrabView] {
            (v as? GrabView).map { [$0] } ?? v.subviews.flatMap(findGrabViews)
        }
        let grabViews = findGrabViews(hostWindow.contentView!)
        if let pdfGrab = grabViews.first(where: { $0.url?.standardizedFileURL == pdf.standardizedFileURL }) {
            let menu = pdfGrab.menuProvider()
            let titles = menu.items.map(\.title)
            try check(titles.contains("Copy") && titles.contains("Copy Path") && titles.contains("Quick Look")
                      && titles.contains("Show in Finder") && titles.contains("Take down") && titles.contains("Move to Trash"),
                      "Generic file context menu provides core file actions")
            try check(!titles.contains("Hold") && !titles.contains("Markup"),
                      "Generic file context menu hides Hold and Markup")
        } else {
            throw CheckFailed(message: "Failed to locate GrabView for generic PDF card")
        }
        hostWindow.orderOut(nil)

        // Persistence & restore
        let restoredLine = Line(pasteboard: pasteboard, desktop: desktop)
        restoredLine.maxItems = 20
        try check(restoredLine.liveCount == 4, "Restore preserves generic files and folders instead of dropping nil imagePixelSize")
        let restoredFolder = restoredLine.items.first { $0.url.standardizedFileURL == folder.standardizedFileURL }
        try check(restoredFolder?.droppedManually == true, "Restore preserves droppedManually flag")
        let restoredSwift = restoredLine.items.first { $0.url.standardizedFileURL == swiftFile.standardizedFileURL }
        try check(restoredSwift?.byHand == true && restoredSwift?.kept == true, "Restore preserves byHand and kept flags")

        // Undo (putBack)
        line.discard(zipID, quietly: true)
        try check(!line.items.contains { $0.id == zipID }, "Discard removes generic file immediately")
        line.putBack()
        try check(line.items.contains { $0.url.standardizedFileURL == zip.standardizedFileURL },
                  "putBack restores discarded generic file card")

        // Clipboard putOnClipboard for .file
        line.copy(pdfID)
        let items = pasteboard.pasteboardItems ?? []
        try check(items.count == 1, "Copying a generic file writes one pasteboard item")
        let pbItem = items[0]
        try check(pbItem.string(forType: .fileURL) == pdf.absoluteString, "Copied generic file writes .fileURL")
        try check(pbItem.types.contains(selfCopyType), "Copied generic file includes selfCopyType")
        try check(!pbItem.types.contains(.png), "Copied generic file never invokes image/PNG provider")

        // Mixed multi-selection clipboard copy
        let pngID = line.hang(png, quietly: true)!
        let noteID = line.hang(noteURL, quietly: true)!
        line.copy([pdfID, pngID, noteID])
        let mixedItems = pasteboard.pasteboardItems ?? []
        try check(mixedItems.count == 3, "Mixed multi-selection copy writes all 3 items")
        try check(mixedItems[0].string(forType: .fileURL) == pdf.absoluteString && mixedItems[0].types.contains(selfCopyType),
                  "Mixed selection keeps .fileURL + selfCopyType for generic file")
        try check(mixedItems[1].string(forType: .fileURL) == png.absoluteString && mixedItems[1].types.contains(.png),
                  "Mixed selection keeps lazy PNG provider for image")
        try check(mixedItems[2].string(forType: .string) == "Note content" && mixedItems[2].types.contains(selfCopyType),
                  "Mixed selection keeps plain string + selfCopyType for note")

        // SearchIndex synchronous indexing for generic files
        line.query = "SampleCode"
        try check(line.shown.contains { $0.url.standardizedFileURL == swiftFile.standardizedFileURL },
                  "Search matches generic file by filename immediately")
        line.query = "zip"
        try check(line.shown.contains { $0.url.standardizedFileURL == zip.standardizedFileURL },
                  "Search matches generic file by extension immediately")
        line.query = ""

        // Custom screenshot folder protection for external generic files & manually dropped items
        let customPDF = try writeSamplePDF("ManualInCustom.pdf", in: custom)
        let customShot = try writePNG("ShotInCustom.png", in: custom)
        let customDroppedShot = try writePNG("DroppedShotInCustom.png", in: custom)

        let customPDFID = line.hang(customPDF, quietly: true)!
        let customShotID = line.hang(customShot, quietly: true)!
        let customDroppedShotID = line.hang(customDroppedShot, quietly: true, droppedManually: true)!

        try check(line.corner(of: customPDFID) == .hide && !line.trashesWhenTakenDown(customPDFID),
                  "Generic file in custom screenshot folder uses .hide and never trashes on take-down")
        try check(line.corner(of: customDroppedShotID) == .hide && !line.trashesWhenTakenDown(customDroppedShotID),
                  "Manually dropped image in custom screenshot folder uses .hide and never trashes on take-down")
        try check(line.corner(of: customShotID) == .trash && line.trashesWhenTakenDown(customShotID),
                  "Normal screenshot in custom screenshot folder keeps .trash behavior")

        line.discard(customPDFID, quietly: true)
        line.discard(customDroppedShotID, quietly: true)
        try check(FileManager.default.fileExists(atPath: customPDF.path),
                  "Discarding generic file in custom folder leaves file untouched on disk")
        try check(FileManager.default.fileExists(atPath: customDroppedShot.path),
                  "Discarding manually dropped image in custom folder leaves file untouched on disk")
    }
}

let tempRoot = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory(), isDirectory: true)
do {
    let runner = await MainActor.run { FileChecks(root: tempRoot) }
    try await MainActor.run { try runner.runAll() }
    print("All \(await MainActor.run { runner.passed }) file checks passed")
} catch let failure as CheckFailed {
    fputs("FAIL: \(failure.message)\n", stderr)
    exit(1)
} catch {
    fputs("ERROR: \(error)\n", stderr)
    exit(1)
}
