import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

extension SelectionChecks {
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
        try check(line.items.map { canonical($0.url) } == [newCapture, second, first].map(canonical)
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
        try check(copiedURLs.map(\.lastPathComponent) == ["Plain.png", "Sticker.png", "IMG_0001.jpg"]
                  && copiedURLs.first?.standardizedFileURL == plain.standardizedFileURL,
                  "Several photos copy together in line order, and a PNG goes as itself")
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
                  "Command and a number counts the loose photos from the newest (leftmost), up to nine")
        try check(line.number(of: ids[11]) == 1 && line.number(of: ids[0]) == nil && line.number(of: ids[2]) == nil,
                  "Pinned photos and those past the ninth carry no number")
        line.moveHighlight(by: 1)
        try check(line.highlighted == ids[11], "The first arrow lands on the newest loose photo right of the knot")
        for _ in 0..<9 { line.moveHighlight(by: 1) }
        try check(line.highlighted == order[11] && line.scroll > 0, "The right arrows reach older photos and scroll them into view")
        let width: CGFloat = 1600, visible = line.visibleCount
        let lastSlot = width / 2 + CGFloat(visible - 1) * Layout.spacing / 2
        let x = Layout.x(index: 11, count: line.shown.count, width: width, visible: visible,
                         scroll: line.scroll, pinned: line.pinnedLead)
        try check(abs(x - lastSlot) < 0.5, "Scrolling stops once the highlighted older photo hangs whole at the right end")
        for _ in 0..<11 { line.moveHighlight(by: -1) }
        try check(line.highlighted == order[0] && line.scroll == 0, "The left arrows return to the first pinned photo")
        line.moveHighlight(by: -1)
        try check(line.highlighted == order[0], "Moving left stops at the first pinned photo")
        for _ in 0..<20 { line.moveHighlight(by: 1) }
        try check(line.highlighted == order.last, "Moving right stops at the oldest photo")
        for _ in 0..<9 { line.moveHighlight(by: -1) }
        try check(line.highlighted == ids[11] && line.scroll == 0, "Moving left returns to the newest loose photo")
        line.discard(ids[11])
        try check(line.highlighted == nil, "A photo taken down is no longer highlighted")
        line.moveHighlight(by: -1)
        try check(line.highlighted == ids[10], "The next arrow starts again from the newest loose photo")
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
}
