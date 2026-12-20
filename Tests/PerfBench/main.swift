import AppKit
import Combine
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import TendederoCore

struct BenchError: Error {
    let message: String
}

private func nowNs() -> UInt64 {
    DispatchTime.now().uptimeNanoseconds
}

private func ms(_ ns: UInt64) -> Double {
    Double(ns) / 1_000_000.0
}

private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    let mid = sorted.count / 2
    if sorted.count % 2 == 0 {
        return (sorted[mid - 1] + sorted[mid]) / 2.0
    }
    return sorted[mid]
}

private func formatStats(_ samples: [Double]) -> String {
    let p50 = median(samples)
    let lo = samples.min() ?? 0
    let hi = samples.max() ?? 0
    return String(format: "p50=%.3f ms (min=%.3f, max=%.3f)", p50, lo, hi)
}

private func writePNG(at url: URL, width: Int, height: Int, seed: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let bpr = width * 4
    var pixels = [UInt8](repeating: 0, count: height * bpr)
    // Deterministic textured pattern so PNG/HEIC compression is realistic, not solid-color.
    let baseR = UInt8((seed * 53 + 40) % 200)
    let baseG = UInt8((seed * 97 + 70) % 200)
    let baseB = UInt8((seed * 131 + 90) % 200)
    for y in 0..<height {
        let rowOffset = y * bpr
        let yMod = UInt8((y / 8) % 40)
        for x in 0..<width {
            let idx = rowOffset + x * 4
            let xMod = UInt8((x / 8) % 40)
            pixels[idx] = baseR &+ xMod
            pixels[idx + 1] = baseG &+ yMod
            pixels[idx + 2] = baseB &+ ((xMod ^ yMod) & 0x1F)
            pixels[idx + 3] = 255
        }
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = pixels.withUnsafeMutableBytes({ ptr -> CGContext? in
        CGContext(
            data: ptr.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }), let cg = ctx.makeImage() else {
        throw BenchError(message: "Failed to make CGImage for \(url.lastPathComponent)")
    }
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw BenchError(message: "Failed to create PNG dest for \(url.lastPathComponent)")
    }
    CGImageDestinationAddImage(dest, cg, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw BenchError(message: "Failed to finalize PNG \(url.lastPathComponent)")
    }
}

private func writeHEICOrJPEG(at url: URL, width: Int, height: Int, seed: Int) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let bpr = width * 4
    var pixels = [UInt8](repeating: 0, count: height * bpr)
    for y in 0..<height {
        let rowOffset = y * bpr
        let band = UInt8((y * 3 + seed * 17) & 0xFF)
        for x in 0..<width {
            let idx = rowOffset + x * 4
            pixels[idx] = band
            pixels[idx + 1] = UInt8((x &+ seed * 29) & 0xFF)
            pixels[idx + 2] = UInt8(((x ^ y) &+ 80) & 0xFF)
            pixels[idx + 3] = 255
        }
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = pixels.withUnsafeMutableBytes({ ptr -> CGContext? in
        CGContext(
            data: ptr.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }), let cg = ctx.makeImage() else {
        throw BenchError(message: "Failed to make CGImage for HEIC")
    }
    if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(dest) {
            return url
        }
    }
    let fallback = url.deletingPathExtension().appendingPathExtension("jpg")
    guard let dest = CGImageDestinationCreateWithURL(fallback as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw BenchError(message: "Failed to create JPEG dest")
    }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw BenchError(message: "Failed to finalize JPEG")
    }
    return fallback
}

private func writeSamplePDF(at url: URL, seed: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var box = CGRect(x: 0, y: 0, width: 320, height: 420)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
        throw BenchError(message: "Failed PDF context")
    }
    ctx.beginPDFPage(nil)
    ctx.setFillColor(CGColor(red: 0.94, green: 0.96, blue: 1.0, alpha: 1))
    ctx.fill(box)
    ctx.setFillColor(CGColor(red: CGFloat((seed * 37) % 100) / 120.0, green: 0.35, blue: 0.75, alpha: 1))
    ctx.fill(CGRect(x: 32, y: 280, width: 256, height: 80))
    ctx.endPDFPage()
    ctx.closePDF()
}

private func writeArchiveAndCode(at url: URL, seed: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if url.pathExtension == "zip" {
        var bytes = [UInt8]([0x50, 0x4B, 0x05, 0x06])
        bytes.append(contentsOf: repeatElement(UInt8(seed & 0xFF), count: 4096))
        try Data(bytes).write(to: url, options: .atomic)
    } else {
        let code = (0..<40).map { "let metric_\(seed)_\($0) = \($0 * 7 + seed)\n" }.joined()
        try Data(code.utf8).write(to: url, options: .atomic)
    }
}

private func writeMultiFileDir(at url: URL, fileCount: Int, seed: Int) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    for i in 0..<fileCount {
        let f = url.appendingPathComponent("item_\(seed)_\(i).txt")
        if !FileManager.default.fileExists(atPath: f.path) {
            FileManager.default.createFile(atPath: f.path, contents: Data("x".utf8))
        }
    }
}

private func writeNote(at url: URL, kind: String, seed: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    switch kind {
    case "md":
        let md = """
        # Release Report \(seed)
        - Latency target: **10x** faster
        - See https://example.com/report/\(seed) for benchmark traces
        - Checked `SearchIndex` and `ThumbnailCache`
        """
        try Data(md.utf8).write(to: url, options: .atomic)
    case "rtf":
        let attr = NSAttributedString(
            string: "Styled Note \(seed)\nReviewed performance hotspot #\(seed) with https://tendedero.app/docs/\(seed)",
            attributes: [.font: NSFont.systemFont(ofSize: 13)]
        )
        let data = try attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: url, options: .atomic)
    default:
        let txt = """
        Performance Note \(seed)
        Investigating frame drops and cold start restore path for item \(seed).
        Reference: https://example.org/issue/\(seed)
        """
        try Data(txt.utf8).write(to: url, options: .atomic)
    }
}

private func thumbCacheDir() -> URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Tendedero", isDirectory: true)
        .appendingPathComponent("ThumbCache", isDirectory: true)
}

@MainActor
final class PerfHarness {
    let workRoot: URL
    let fixturesDir: URL
    let dropFixturesDir: URL
    let zoomFixturesDir: URL
    let inboxDir: URL
    let customDir: URL
    let desktopDir: URL
    let pasteboard = NSPasteboard.withUniqueName()

    var checksum: UInt64 = 0

    init(workRoot: URL) {
        self.workRoot = workRoot
        self.fixturesDir = workRoot.appendingPathComponent("fixtures", isDirectory: true)
        self.dropFixturesDir = workRoot.appendingPathComponent("drop-fixtures", isDirectory: true)
        self.zoomFixturesDir = workRoot.appendingPathComponent("zoom-fixtures", isDirectory: true)
        self.inboxDir = workRoot.appendingPathComponent("inbox", isDirectory: true)
        self.customDir = workRoot.appendingPathComponent("custom", isDirectory: true)
        self.desktopDir = workRoot.appendingPathComponent("desktop", isDirectory: true)
    }

    func configureEnv() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)
        Inbox.useIsolatedFoldersForTesting(folder: inboxDir, customFolder: customDir)
        UserDefaults.standard.set(true, forKey: "soundOff")
        Line.keepOnLine = 100
        Layout.size = .medium
    }

    func resetDefaultsForSuite() {
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        UserDefaults.standard.set(true, forKey: "soundOff")
        Line.keepOnLine = 100
        Layout.size = .medium
    }

    func loadManifestURLs(from file: URL) throws -> [URL] {
        let content = try String(contentsOf: file, encoding: .utf8)
        return content.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
    }

    func setupDataset() async throws {
        resetDefaultsForSuite()
        try configureEnv()
        try? FileManager.default.removeItem(at: fixturesDir)
        try? FileManager.default.removeItem(at: dropFixturesDir)
        try? FileManager.default.removeItem(at: zoomFixturesDir)
        try FileManager.default.createDirectory(at: fixturesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dropFixturesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: zoomFixturesDir, withIntermediateDirectories: true)

        var mainURLs: [URL] = []
        // 35 large PNGs (1600x1000)
        for i in 0..<35 {
            let folder = i < 20 ? inboxDir : fixturesDir
            let u = folder.appendingPathComponent("shot_\(String(format: "%02d", i)).png")
            try writePNG(at: u, width: 1600, height: 1000, seed: i)
            mainURLs.append(u)
        }
        // 10 HEICs (1800x1200)
        for i in 0..<10 {
            let u = fixturesDir.appendingPathComponent("photo_\(String(format: "%02d", i)).heic")
            let actual = try writeHEICOrJPEG(at: u, width: 1800, height: 1200, seed: i + 100)
            mainURLs.append(actual)
        }
        // 15 Notes (txt, md, rtf) inside NoteFolder
        for i in 0..<15 {
            let ext = i % 3 == 0 ? "md" : (i % 3 == 1 ? "rtf" : "txt")
            let u = NoteFolder.url.appendingPathComponent("perf_note_\(String(format: "%02d", i)).\(ext)")
            try writeNote(at: u, kind: ext, seed: i)
            mainURLs.append(u)
        }
        // 20 generic files (PDF, ZIP, Swift)
        for i in 0..<20 {
            let u: URL
            if i < 8 {
                u = fixturesDir.appendingPathComponent("report_\(i).pdf")
                try writeSamplePDF(at: u, seed: i)
            } else if i < 14 {
                u = fixturesDir.appendingPathComponent("archive_\(i).zip")
                try writeArchiveAndCode(at: u, seed: i)
            } else {
                u = fixturesDir.appendingPathComponent("source_\(i).swift")
                try writeArchiveAndCode(at: u, seed: i)
            }
            mainURLs.append(u)
        }
        // 10 multi-file directories (250 files each = 2500 nested entries)
        for i in 0..<10 {
            let dir = fixturesDir.appendingPathComponent("BundleDir_\(i)", isDirectory: true)
            try writeMultiFileDir(at: dir, fileCount: 250, seed: i)
            mainURLs.append(dir)
        }

        // 20 drop items (for hangDropped batch test)
        var dropURLs: [URL] = []
        for i in 0..<8 {
            let u = dropFixturesDir.appendingPathComponent("drop_img_\(i).png")
            try writePNG(at: u, width: 1400, height: 900, seed: i + 500)
            dropURLs.append(u)
        }
        for i in 0..<4 {
            let u = dropFixturesDir.appendingPathComponent("drop_heic_\(i).heic")
            dropURLs.append(try writeHEICOrJPEG(at: u, width: 1600, height: 1000, seed: i + 600))
        }
        for i in 0..<4 {
            let u = dropFixturesDir.appendingPathComponent("drop_doc_\(i).pdf")
            try writeSamplePDF(at: u, seed: i + 700)
            dropURLs.append(u)
        }
        for i in 0..<2 {
            let u = NoteFolder.url.appendingPathComponent("drop_note_\(i).md")
            try writeNote(at: u, kind: "md", seed: i + 800)
            dropURLs.append(u)
        }
        for i in 0..<2 {
            let dir = dropFixturesDir.appendingPathComponent("DropDir_\(i)", isDirectory: true)
            try writeMultiFileDir(at: dir, fileCount: 200, seed: i + 900)
            dropURLs.append(dir)
        }

        // 4 x 4K images for Zoom & CaptureFlight
        var zoomURLs: [URL] = []
        for i in 0..<4 {
            let u = zoomFixturesDir.appendingPathComponent("ultra_\(i).png")
            try writePNG(at: u, width: 3840, height: 2160, seed: i + 1000)
            zoomURLs.append(u)
        }

        let mainManifest = workRoot.appendingPathComponent("main_urls.txt")
        let dropManifest = workRoot.appendingPathComponent("drop_urls.txt")
        let zoomManifest = workRoot.appendingPathComponent("zoom_urls.txt")
        try mainURLs.map(\.path).joined(separator: "\n").write(to: mainManifest, atomically: true, encoding: .utf8)
        try dropURLs.map(\.path).joined(separator: "\n").write(to: dropManifest, atomically: true, encoding: .utf8)
        try zoomURLs.map(\.path).joined(separator: "\n").write(to: zoomManifest, atomically: true, encoding: .utf8)

        // Seed UserDefaults for restore() benchmarks and build warm cache
        UserDefaults.standard.set(mainURLs.map(\.path), forKey: "pegged")
        UserDefaults.standard.set(Array(mainURLs.prefix(10).map(\.path)), forKey: "kept")
        UserDefaults.standard.set(Array(mainURLs.prefix(3).map(\.path)), forKey: "byHand")
        UserDefaults.standard.set(Array(mainURLs.suffix(15).map(\.path)), forKey: "droppedManually")
        UserDefaults.standard.synchronize()

        // Warm ThumbnailCache & SearchIndex by running one restore + wait + save
        try? FileManager.default.removeItem(at: thumbCacheDir())
        let line = Line(pasteboard: pasteboard, desktop: desktopDir)
        line.maxItems = 100
        line.visibleCount = 8
        await line.waitForThumbnailsReady()
        line.save()
        // Wait briefly for SearchIndex background save/OCR or at least file entries
        try await Task.sleep(nanoseconds: 1_200_000_000)
        print("SETUP_OK items=\(line.liveCount) drop=\(dropURLs.count) zoom=\(zoomURLs.count) screens=\(NSScreen.screens.count)")
    }

    func runColdProcessRestore(warmCache: Bool) async throws {
        try configureEnv()
        if !warmCache {
            try? FileManager.default.removeItem(at: thumbCacheDir())
        }
        // Line.init calls restore(), so we measure Line() creation + waitForThumbnailsReady()
        // Note: To isolate restore() cleanly on an already-constructed Line vs Line.init,
        // wait: Line.init calls restore() directly! We can also measure a fresh Line() init sync time
        // and pipeline wait time, and count items changes via a subclass/observer or line.items check.
        let t0 = nowNs()
        let line = Line(pasteboard: pasteboard, desktop: desktopDir)
        let tSync = nowNs()
        var itemsChangeCount = 0
        let cancellable = line.$items.dropFirst().sink { _ in
            itemsChangeCount += 1
        }
        line.maxItems = 100
        line.visibleCount = 8
        await line.waitForThumbnailsReady()
        let tAll = nowNs()
        cancellable.cancel()

        guard line.liveCount == 90 else {
            throw BenchError(message: "Restore count mismatch: expected 90, got \(line.liveCount)")
        }
        var validThumbs = 0
        var pixelSum: UInt64 = 0
        for item in line.items {
            if item.thumb.size.width > 0 && item.thumb.size.height > 0 {
                validThumbs += 1
                pixelSum &+= UInt64(item.thumb.size.width.rounded()) &* 31 &+ UInt64(item.thumb.size.height.rounded())
            }
        }
        guard validThumbs == 90 else {
            throw BenchError(message: "Invalid thumbs on restore: \(validThumbs)/90")
        }
        print(String(
            format: "RESTORE_%@ sync_ms=%.3f total_ms=%.3f live=%d items_changes=%d checksum=%llu",
            warmCache ? "WARM" : "COLD",
            ms(tSync - t0),
            ms(tAll - t0),
            line.liveCount,
            itemsChangeCount,
            pixelSum
        ))
    }

    func runSuite(rounds: Int) async throws {
        try configureEnv()
        let mainURLs = try loadManifestURLs(from: workRoot.appendingPathComponent("main_urls.txt"))
        let dropURLs = try loadManifestURLs(from: workRoot.appendingPathComponent("drop_urls.txt"))
        let zoomURLs = try loadManifestURLs(from: workRoot.appendingPathComponent("zoom_urls.txt"))
        guard mainURLs.count == 90, dropURLs.count == 20, zoomURLs.count == 4 else {
            throw BenchError(message: "Manifest mismatch")
        }

        // Ensure warm baseline state
        UserDefaults.standard.set(mainURLs.map(\.path), forKey: "pegged")
        UserDefaults.standard.set(Array(mainURLs.prefix(10).map(\.path)), forKey: "kept")
        UserDefaults.standard.set(Array(mainURLs.prefix(3).map(\.path)), forKey: "byHand")
        UserDefaults.standard.set(Array(mainURLs.suffix(15).map(\.path)), forKey: "droppedManually")
        UserDefaults.standard.synchronize()

        let baseLine = Line(pasteboard: pasteboard, desktop: desktopDir)
        baseLine.maxItems = 100
        baseLine.visibleCount = 8
        await baseLine.waitForThumbnailsReady()
        baseLine.save()
        try await Task.sleep(nanoseconds: 400_000_000)

        // 1. Batch hangDropped (20 mixed items onto 80-item line -> 100 items)
        var batchDropSamples: [Double] = []
        var batchItemsChanges = 0
        for r in 0..<rounds {
            UserDefaults.standard.set(Array(mainURLs.prefix(80)).map(\.path), forKey: "pegged")
            let line = Line(pasteboard: pasteboard, desktop: desktopDir)
            line.maxItems = 100
            line.visibleCount = 8
            await line.waitForThumbnailsReady()
            var changes = 0
            let c = line.$items.dropFirst().sink { _ in changes += 1 }
            let t0 = nowNs()
            let ids = line.hangDropped(dropURLs, zone: .loose, quietly: true)
            let t1 = nowNs()
            c.cancel()
            guard ids.count == 20, line.liveCount == 100 else {
                throw BenchError(message: "hangDropped round \(r) failed: ids=\(ids.count) live=\(line.liveCount)")
            }
            batchDropSamples.append(ms(t1 - t0))
            batchItemsChanges = changes
            checksum &+= UInt64(line.liveCount)
        }

        // 2. Single hang + save on 90-item line
        var singleHangSamples: [Double] = []
        for r in 0..<rounds {
            UserDefaults.standard.set(mainURLs.map(\.path), forKey: "pegged")
            let line = Line(pasteboard: pasteboard, desktop: desktopDir)
            line.maxItems = 100
            line.visibleCount = 8
            await line.waitForThumbnailsReady()
            let extraURL = zoomURLs[r % zoomURLs.count]
            let t0 = nowNs()
            let id = line.hang(extraURL, quietly: true)
            let t1 = nowNs()
            guard id != nil, line.liveCount == 91 else {
                throw BenchError(message: "single hang failed")
            }
            singleHangSamples.append(ms(t1 - t0))
            checksum &+= UInt64(line.liveCount)
        }

        // Restore defaults to 90 items
        UserDefaults.standard.set(mainURLs.map(\.path), forKey: "pegged")

        // 3. Line.save() on 90-item line
        var lineSaveSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            baseLine.save()
            let t1 = nowNs()
            lineSaveSamples.append(ms(t1 - t0))
            checksum &+= UInt64(UserDefaults.standard.stringArray(forKey: "pegged")?.count ?? 0)
        }

        // 4. SearchIndex.update() on 90 URLs
        var searchUpdateSamples: [Double] = []
        let searchIndex = SearchIndex()
        searchIndex.update(mainURLs)
        for _ in 0..<rounds {
            let t0 = nowNs()
            searchIndex.update(mainURLs)
            let t1 = nowNs()
            searchUpdateSamples.append(ms(t1 - t0))
            checksum &+= UInt64(mainURLs.count)
        }

        // 5. ThumbnailCache.saveSync (40 images) & ThumbnailCache.load (40 images)
        var sampleCGs: [(URL, CGImage)] = []
        for i in 0..<40 {
            let u = mainURLs[i]
            if let img = makeThumbnail(u, maxPixels: 320, full: true)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                sampleCGs.append((u, img))
            }
        }
        guard sampleCGs.count == 40 else {
            throw BenchError(message: "Expected 40 CGImages, got \(sampleCGs.count)")
        }

        var thumbSaveSamples: [Double] = []
        var thumbLoadSamples: [Double] = []
        var thumbLoadDiskSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            for (u, cg) in sampleCGs {
                if let saved = ThumbnailCache.saveSync(cg, for: u, maxPixels: 320),
                   let outCG = saved.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    checksum &+= UInt64(outCG.width &+ outCG.height)
                }
            }
            let t1 = nowNs()
            thumbSaveSamples.append(ms(t1 - t0))

            let t2 = nowNs()
            for (u, _) in sampleCGs {
                guard let loaded = ThumbnailCache.load(for: u, maxPixels: 320),
                      let cg = loaded.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      let dp = cg.dataProvider?.data else {
                    throw BenchError(message: "ThumbnailCache.load failed for \(u.lastPathComponent)")
                }
                let ptr = CFDataGetBytePtr(dp)
                checksum &+= UInt64(ptr?[0] ?? 0) &+ UInt64(cg.width)
            }
            let t3 = nowNs()
            thumbLoadSamples.append(ms(t3 - t2))

            ThumbnailCache.evictMemoryCache()
            let t4 = nowNs()
            for (u, _) in sampleCGs {
                guard let loaded = ThumbnailCache.load(for: u, maxPixels: 320),
                      let cg = loaded.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      let dp = cg.dataProvider?.data else {
                    throw BenchError(message: "ThumbnailCache.load (disk) failed for \(u.lastPathComponent)")
                }
                let ptr = CFDataGetBytePtr(dp)
                checksum &+= UInt64(ptr?[0] ?? 0) &+ UInt64(cg.width)
            }
            let t5 = nowNs()
            thumbLoadDiskSamples.append(ms(t5 - t4))
        }

        // 6. reloadThumbnails (90 items, warm cache) - sync & total
        var reloadSyncSamples: [Double] = []
        var reloadTotalSamples: [Double] = []
        var reloadItemsChanges = 0
        for _ in 0..<rounds {
            var changes = 0
            let c = baseLine.$items.dropFirst().sink { _ in changes += 1 }
            let t0 = nowNs()
            baseLine.reloadThumbnails()
            let t1 = nowNs()
            await baseLine.waitForThumbnailsReady()
            let t2 = nowNs()
            c.cancel()
            reloadSyncSamples.append(ms(t1 - t0))
            reloadTotalSamples.append(ms(t2 - t0))
            reloadItemsChanges = changes
            checksum &+= UInt64(baseLine.liveCount)
        }

        // 7. CardMotionState 100 cards x 120 frames (60 swipe/active + 60 stationary)
        var motionSamples: [Double] = []
        var motionPubCount = 0
        var cardIDs: [UUID] = []
        var motionInputs: [CardMotionInput] = []
        for i in 0..<100 {
            let id = UUID()
            cardIDs.append(id)
            motionInputs.append(CardMotionInput(
                id: id,
                rect: CGRect(x: CGFloat(i) * 174 + 20, y: 30, width: 144, height: 100),
                isSuppressed: false
            ))
        }
        for _ in 0..<rounds {
            let mState = CardMotionState()
            var pubEvents = 0
            var subs: [AnyCancellable] = []
            for id in cardIDs {
                subs.append(mState.card(for: id).objectWillChange.sink { _ in pubEvents += 1 })
            }
            let t0 = nowNs()
            var simTime: TimeInterval = 100.0
            for f in 0..<120 {
                let mouseX: CGFloat = f < 60 ? CGFloat(f) * 35.0 : 500.0
                let mouseY: CGFloat = f < 60 ? 75.0 : 80.0
                mState.step(mouseInPanel: CGPoint(x: mouseX, y: mouseY), cards: motionInputs, now: simTime)
                simTime += 1.0 / 30.0
            }
            let t1 = nowNs()
            subs.removeAll()
            motionSamples.append(ms(t1 - t0))
            motionPubCount = pubEvents
            checksum &+= UInt64(abs(mState.card(for: cardIDs[2]).yaw * 1000))
        }

        // 8. FileCardView metadata & rendering (15 generic files + 10 dirs)
        let genericURLs = Array(mainURLs.suffix(30).prefix(15))
        let fallbackIcon = FileThumbnail.fallbackIcon(for: genericURLs[0], maxPixels: 320)
        var fileCardRenderSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            for u in genericURLs {
                if let img = fileCardImage(url: u, thumb: fallbackIcon, hasContentThumbnail: false, size: CGSize(width: 118, height: 104), scale: 2),
                   let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    checksum &+= UInt64(cg.width &+ cg.height)
                } else {
                    throw BenchError(message: "fileCardImage failed for \(u.lastPathComponent)")
                }
            }
            let t1 = nowNs()
            fileCardRenderSamples.append(ms(t1 - t0))
        }

        // 9. LineView 90 items layout + 30 scroll frames
        var lineViewScrollSamples: [Double] = []
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 1440, height: 220),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        let lineMotion = CardMotionState()
        let hostView = NSHostingView(rootView: LineView(line: baseLine, motion: lineMotion))
        hostView.frame = NSRect(x: 0, y: 0, width: 1440, height: 210)
        hostWindow.contentView = hostView
        hostWindow.orderFront(nil)
        baseLine.revealed = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        for _ in 0..<rounds {
            baseLine.scroll = 0
            hostView.layoutSubtreeIfNeeded()
            let t0 = nowNs()
            for step in 0..<30 {
                baseLine.scroll(by: 45)
                let motionCards = baseLine.shown.prefix(12).enumerated().map { idx, item in
                    CardMotionInput(id: item.id, rect: CGRect(x: CGFloat(idx) * 170 + 30, y: 30, width: 144, height: 100), isSuppressed: false)
                }
                lineMotion.step(mouseInPanel: CGPoint(x: CGFloat(step * 40 + 80), y: 70), cards: motionCards, now: TimeInterval(step) * (1.0 / 30.0))
                hostView.layoutSubtreeIfNeeded()
            }
            let t1 = nowNs()
            lineViewScrollSamples.append(ms(t1 - t0))
            checksum &+= UInt64(baseLine.hitRects.count)
        }
        baseLine.revealed = false
        hostWindow.orderOut(nil)

        // 10. Live search (20 incremental queries on 90 items)
        let queries = ["r", "re", "rep", "repo", "repor", "report", "report ", "report 1", "",
                       "p", "pe", "per", "perf", "m", "md", "b", "bu", "bun", "bundle", ""]
        var searchQuerySamples: [Double] = []
        for _ in 0..<rounds {
            var totalHits = 0
            let t0 = nowNs()
            for q in queries {
                baseLine.query = q
                totalHits += baseLine.shownCount
            }
            let t1 = nowNs()
            guard totalHits > 0 else { throw BenchError(message: "Search produced 0 hits") }
            searchQuerySamples.append(ms(t1 - t0))
            checksum &+= UInt64(totalHits)
        }

        // 11. classify() + metadataSubtitle() + searchText() on all 90 items
        var classifyMetaSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            for u in mainURLs {
                let k = classify(u)
                let st = FileThumbnail.searchText(for: u)
                let sub = k == .file ? FileThumbnail.metadataSubtitle(for: u) : ""
                checksum &+= UInt64(st.utf8.count &+ sub.utf8.count)
            }
            let t1 = nowNs()
            classifyMetaSamples.append(ms(t1 - t0))
        }

        // 12. Zoom on 4K images & generic files + CaptureFlight setup
        var zoom4KSamples: [Double] = []
        var flightSetupSamples: [Double] = []
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let screen {
            var zoomItems: [Pegged] = []
            for u in zoomURLs {
                if let t = makeThumbnail(u, maxPixels: 320) {
                    zoomItems.append(Pegged(url: u, thumb: t, kind: .image))
                }
            }
            for u in genericURLs.prefix(4) {
                let icon = FileThumbnail.fallbackIcon(for: u, maxPixels: 320)
                zoomItems.append(Pegged(url: u, thumb: icon, kind: .file))
            }
            let cardRect = CGRect(x: screen.frame.midX - 70, y: screen.frame.maxY - 140, width: 140, height: 100)
            var zoomShowSamples: [Double] = []
            for _ in 0..<rounds {
                let zoom = Zoom()
                var showNs: UInt64 = 0
                for item in zoomItems {
                    zoom.update(item, card: cardRect, on: screen)
                    try await Task.sleep(nanoseconds: 360_000_000)
                    let t0 = nowNs()
                    zoom.update(item, card: cardRect, on: screen)
                    let t1 = nowNs()
                    showNs += (t1 - t0)
                    zoom.hide()
                }
                zoomShowSamples.append(ms(showNs))
            }
            zoom4KSamples = zoomShowSamples

            // CaptureFlight fly trigger cost
            let sampleCG = makeThumbnail(zoomURLs[0], maxPixels: 1500)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            let fromRect = CGRect(x: screen.frame.midX - 200, y: screen.frame.midY - 150, width: 400, height: 300)
            for _ in 0..<rounds {
                let t0 = nowNs()
                var completed = false
                CaptureFlight.fly(image: sampleCG, from: fromRect, to: cardRect, tilt: 1.5, on: screen) {
                    completed = true
                }
                let t1 = nowNs()
                flightSetupSamples.append(ms(t1 - t0))
                while !completed {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
        }

        // 13. refreshEdited on 90 items (both dispatch and E2E scan + callback)
        var refreshEditedSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            baseLine.refreshEdited()
            let t1 = nowNs()
            refreshEditedSamples.append(ms(t1 - t0))
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        // 14. Reveal geometry + DropPayload.canAccept + micro hotpaths
        let emptyPB = NSPasteboard.withUniqueName()
        defer { emptyPB.releaseGlobally() }
        let filePBItem = NSPasteboardItem()
        filePBItem.setString(mainURLs[0].absoluteString, forType: .fileURL)
        emptyPB.writeObjects([filePBItem])

        var revealDropSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            if let scr = screen {
                for _ in 0..<1000 {
                    let bar = AppDelegate.menuBarBand(of: scr)
                    let notch = AppDelegate.notch(of: scr)
                    let rects = RevealArea.current.rects(bar: bar, notch: notch, icon: nil)
                    checksum &+= UInt64(rects.count)
                    if DropPayload.canAccept(emptyPB) { checksum &+= 1 }
                }
            }
            let t1 = nowNs()
            revealDropSamples.append(ms(t1 - t0))
        }

        var microSamples: [Double] = []
        for _ in 0..<rounds {
            let t0 = nowNs()
            for s in 1...100 {
                checksum &+= UInt64(Line.duration(seconds: s).utf8.count)
                checksum &+= UInt64(Line.duration(minutes: s * 5).utf8.count)
            }
            for i in 0..<1000 {
                let u = mainURLs[i % mainURLs.count]
                if Inbox.isTemporaryFile(u) { checksum &+= 1 }
                if Inbox.isInCustomFolder(u) { checksum &+= 2 }
                if let d = Note.modificationDate(u) { checksum &+= UInt64(d.timeIntervalSince1970) }
            }
            let t1 = nowNs()
            microSamples.append(ms(t1 - t0))
        }

        print("BENCH_SUITE rounds=\(rounds) checksum=\(checksum)")
        print("METRIC hang_dropped_20: \(formatStats(batchDropSamples)) items_changes=\(batchItemsChanges)")
        print("METRIC hang_single_90: \(formatStats(singleHangSamples))")
        print("METRIC line_save_90: \(formatStats(lineSaveSamples))")
        print("METRIC search_index_update_90: \(formatStats(searchUpdateSamples))")
        print("METRIC thumb_cache_save_sync_40: \(formatStats(thumbSaveSamples))")
        print("METRIC thumb_cache_load_40: \(formatStats(thumbLoadSamples))")
        print("METRIC thumb_cache_load_disk_40: \(formatStats(thumbLoadDiskSamples))")
        print("METRIC reload_thumbnails_90_sync: \(formatStats(reloadSyncSamples)) items_changes=\(reloadItemsChanges)")
        print("METRIC reload_thumbnails_90_total: \(formatStats(reloadTotalSamples))")
        print("METRIC motion_step_100cards_120f: \(formatStats(motionSamples)) obj_will_change=\(motionPubCount)")
        print("METRIC file_card_render_15: \(formatStats(fileCardRenderSamples))")
        print("METRIC line_view_scroll_30f: \(formatStats(lineViewScrollSamples))")
        print("METRIC live_search_20q_90: \(formatStats(searchQuerySamples))")
        print("METRIC classify_and_meta_90: \(formatStats(classifyMetaSamples))")
        print("METRIC zoom_show_8items_4k: \(formatStats(zoom4KSamples))")
        print("METRIC capture_flight_trigger: \(formatStats(flightSetupSamples))")
        print("METRIC refresh_edited_90: \(formatStats(refreshEditedSamples))")
        print("METRIC reveal_drop_1000: \(formatStats(revealDropSamples))")
        print("METRIC micro_hotpaths: \(formatStats(microSamples))")
    }

    func runInvariantVerification() async throws {
        try configureEnv()
        let verifyDir = workRoot.appendingPathComponent("verify_tmp", isDirectory: true)
        try? FileManager.default.removeItem(at: verifyDir)
        try FileManager.default.createDirectory(at: verifyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: verifyDir) }

        func assertCheck(_ condition: @autoclosure () -> Bool, _ label: String) throws {
            if !condition() { throw BenchError(message: "Invariant failed: \(label)") }
            print("VERIFY PASS: \(label)")
        }

        // 1. ThumbnailCache zero-copy pixel byte-for-byte equivalence & mtime invalidation
        let pxURL = verifyDir.appendingPathComponent("pixel_verify.png")
        try writePNG(at: pxURL, width: 640, height: 480, seed: 77)
        guard let srcCG = makeThumbnail(pxURL, maxPixels: 320)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let savedImg = ThumbnailCache.saveSync(srcCG, for: pxURL, maxPixels: 320),
              let savedCG = savedImg.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let savedData = savedCG.dataProvider?.data else {
            throw BenchError(message: "Unable to create saved CGImage for pixel verify")
        }
        ThumbnailCache.evictMemoryCache()
        guard let diskImg = ThumbnailCache.load(for: pxURL, maxPixels: 320),
              let diskCG = diskImg.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let diskData = diskCG.dataProvider?.data else {
            throw BenchError(message: "ThumbnailCache.load failed after evictMemoryCache")
        }
        try assertCheck(
            savedCG.width == diskCG.width && savedCG.height == diskCG.height
                && savedCG.bytesPerRow == diskCG.bytesPerRow
                && CFDataGetLength(savedData) == CFDataGetLength(diskData)
                && memcmp(CFDataGetBytePtr(savedData), CFDataGetBytePtr(diskData), CFDataGetLength(savedData)) == 0,
            "ThumbnailCache zero-copy load matches saveSync byte-for-byte RGBA"
        )
        try await Task.sleep(nanoseconds: 20_000_000)
        try writePNG(at: pxURL, width: 640, height: 480, seed: 99)
        ThumbnailCache.evictMemoryCache()
        try assertCheck(ThumbnailCache.load(for: pxURL, maxPixels: 320) == nil,
                        "ThumbnailCache invalidates disk cache when source mtime changes")

        // 2. FileThumbnail metadataSubtitle directory accuracy + cache invalidation
        let subDir = verifyDir.appendingPathComponent("DynDir", isDirectory: true)
        try writeMultiFileDir(at: subDir, fileCount: 3, seed: 1)
        FileThumbnail.invalidateMetadataCache(for: subDir)
        try assertCheck(FileThumbnail.cachedMetadataSubtitleIfReady(for: subDir) == nil,
                        "invalidateMetadataCache clears subtitle cache entry")
        let sub1 = FileThumbnail.metadataSubtitle(for: subDir)
        try assertCheck(FileThumbnail.cachedMetadataSubtitleIfReady(for: subDir) == sub1,
                        "metadataSubtitle populates in-memory subtitle cache")
        try await Task.sleep(nanoseconds: 20_000_000)
        try Data("extra".utf8).write(to: subDir.appendingPathComponent("added.txt"))
        let sub2 = FileThumbnail.metadataSubtitle(for: subDir)
        try assertCheck(sub1 != sub2 && sub2.contains("4"),
                        "metadataSubtitle automatically detects directory child count change via mtime")

        // 3. SearchIndex incremental update & ASCII/Unicode folding parity
        let si = SearchIndex()
        let cafeURL = verifyDir.appendingPathComponent("Menú_发票_Report.pdf")
        try writeSamplePDF(at: cafeURL, seed: 3)
        si.update([(url: cafeURL, kind: .file, modified: 1234.0)])
        try assertCheck(SearchIndex.fold("Menú Café 2026") == "menu cafe 2026",
                        "SearchIndex.fold matches ASCII fast-path and diacritic-stripping path")
        try assertCheck(si.matches(cafeURL, kind: .file, ["menu", "发票", "pdf"]),
                        "SearchIndex incremental update + matches handles diacritics, CJK, and extension")

        // 4. Line.hangDropped batching & RestoredMetaCodec invalidation
        let batchURLs = try (0..<5).map { idx -> URL in
            let u = verifyDir.appendingPathComponent("drop_check_\(idx).png")
            try writePNG(at: u, width: 500, height: 300, seed: 10 + idx)
            return u
        }
        UserDefaults.standard.set([String](), forKey: "pegged")
        UserDefaults.standard.removeObject(forKey: "pegged_meta")
        let line = Line(pasteboard: pasteboard, desktop: desktopDir)
        line.maxItems = 50
        var batchChanges = 0
        let batchSub = line.$items.dropFirst().sink { _ in batchChanges += 1 }
        let addedIDs = line.hangDropped(batchURLs + [batchURLs[0]], zone: .loose, quietly: true)
        let dupUpgradeIDs = line.hangDropped([batchURLs[0]], zone: .pinned, quietly: true)
        batchSub.cancel()
        try assertCheck(addedIDs.count == 5 && line.liveCount == 5 && batchChanges == 2,
                        "hangDropped batches unique inserts into 1 items emit + single-emit pin zone upgrade")
        try assertCheck(dupUpgradeIDs.count == 1 && line.items.first(where: { $0.url.lastPathComponent == "drop_check_0.png" })?.kept == true,
                        "hangDropped duplicate onto pinned upgrades existing item to kept")
        line.save()
        // Modify drop_check_1 size and dimensions on disk -> restore must detect mtime mismatch and update size
        try await Task.sleep(nanoseconds: 20_000_000)
        try writePNG(at: batchURLs[1], width: 300, height: 600, seed: 222)
        let line2 = Line(pasteboard: pasteboard, desktop: desktopDir)
        let restoredItem = line2.items.first(where: { $0.url.lastPathComponent == "drop_check_1.png" })
        try assertCheck(restoredItem != nil && restoredItem!.thumb.size.height > restoredItem!.thumb.size.width,
                        "restore detects mtime change and recomputes dimensions despite RestoredMeta cache")

        // 5. fastStandardizedPath & Inbox path equivalence with double slashes
        let dblURL = URL(fileURLWithPath: verifyDir.path + "//nested//x.png")
        let stdURL = dblURL.standardizedFileURL
        try assertCheck(fastStandardizedPath(dblURL) == stdURL.path,
                        "fastStandardizedPath matches URL.standardizedFileURL.path across double slashes")
        let tempDbl = URL(fileURLWithPath: inboxDir.path + "//shot.png")
        try assertCheck(Inbox.isTemporaryFile(tempDbl) && !Inbox.isTemporaryFile(pxURL),
                        "Inbox.isTemporaryFile handles double-slash paths accurately")
        try assertCheck(Line.duration(seconds: 65) == Line.duration(seconds: 65) && !Line.duration(minutes: 90).isEmpty,
                        "Line.duration memoization returns consistent non-empty formatting")

        // 6. CardMotionState single objectWillChange emission & engine equivalence
        let cardID = UUID()
        let cards = [CardMotionInput(id: cardID, rect: CGRect(x: 100, y: 20, width: 144, height: 100), isSuppressed: false)]
        let stateA = CardMotionState()
        var engineB = CardMotionEngine()
        var pubCount = 0
        let motionSub = stateA.card(for: cardID).objectWillChange.sink { _ in pubCount += 1 }
        stateA.step(mouseInPanel: CGPoint(x: 160, y: 60), cards: cards, now: 10.0)
        stateA.step(mouseInPanel: CGPoint(x: 260, y: 60), cards: cards, now: 10.033)
        _ = engineB.step(mouseInPanel: CGPoint(x: 160, y: 60), cards: cards, globalSuppressed: false, now: 10.0)
        let outB = engineB.step(mouseInPanel: CGPoint(x: 260, y: 60), cards: cards, globalSuppressed: false, now: 10.033)[cardID]
        motionSub.cancel()
        let cardA = stateA.card(for: cardID)
        try assertCheck(
            pubCount <= 2 && outB != nil
                && abs(cardA.pitch - outB!.pitch) < 1e-9
                && abs(cardA.yaw - outB!.yaw) < 1e-9
                && abs(cardA.breezeAngle - outB!.breezeAngle) < 1e-9,
            "CardMotionState publishes once per frame and matches CardMotionEngine physics identically"
        )

        // 7. Text note Zoom hi-res re-rendering + appearance & mtime cache invalidation
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let zoomNoteURL = NoteFolder.url.appendingPathComponent("verify_zoom_\(UUID().uuidString).md")
            defer { try? FileManager.default.removeItem(at: zoomNoteURL) }
            try writeNote(at: zoomNoteURL, kind: "md", seed: 123)
            let prevAppearance = NSApp.appearance
            defer { NSApp.appearance = prevAppearance }

            NSApp.appearance = NSAppearance(named: .aqua)
            guard let cardThumb = makeThumbnail(zoomNoteURL, maxPixels: 320) else {
                throw BenchError(message: "Failed to build initial note card thumbnail")
            }
            let noteItem = Pegged(url: zoomNoteURL, thumb: cardThumb, kind: .text)
            let cardRect = CGRect(x: screen.frame.midX - 70, y: screen.frame.maxY - 140, width: 140, height: 100)
            let zoom = Zoom()
            defer { zoom.hide() }

            func triggerZoomAndWaitUpgrade(from initial: NSImage) async throws -> NSImage {
                zoom.update(noteItem, card: cardRect, on: screen)
                try await Task.sleep(nanoseconds: 370_000_000)
                zoom.update(noteItem, card: cardRect, on: screen)
                for _ in 0..<50 {
                    if let cur = zoom.currentShownImage, cur !== initial {
                        return cur
                    }
                    try await Task.sleep(nanoseconds: 15_000_000)
                }
                return zoom.currentShownImage ?? initial
            }

            let lightHi = try await triggerZoomAndWaitUpgrade(from: cardThumb)
            let lightCG = lightHi.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let thumbCG = cardThumb.cgImage(forProposedRect: nil, context: nil, hints: nil)
            try assertCheck(
                lightHi !== cardThumb && lightCG != nil && thumbCG != nil
                    && max(lightCG!.width, lightCG!.height) > max(thumbCG!.width, thumbCG!.height),
                "Text note Zoom asynchronously upgrades from 320px card thumb to hi-res render"
            )

            // Switching to dark appearance must not reuse light-mode hiResCache entry
            zoom.hide()
            NSApp.appearance = NSAppearance(named: .darkAqua)
            let darkHi = try await triggerZoomAndWaitUpgrade(from: cardThumb)
            let darkData = darkHi.cgImage(forProposedRect: nil, context: nil, hints: nil)?.dataProvider?.data
            let lightData = lightCG?.dataProvider?.data
            try assertCheck(
                darkHi !== lightHi && darkData != nil && lightData != nil
                    && (CFDataGetLength(darkData) != CFDataGetLength(lightData)
                        || memcmp(CFDataGetBytePtr(darkData), CFDataGetBytePtr(lightData), CFDataGetLength(darkData)) != 0),
                "Text note Zoom invalidates hiResCache across appearance change (light -> dark)"
            )

            // Modifying file mtime on disk must not hit stale hiResCache entry even with same Pegged instance
            zoom.hide()
            try await Task.sleep(nanoseconds: 20_000_000)
            try writeNote(at: zoomNoteURL, kind: "md", seed: 9876)
            let editedHi = try await triggerZoomAndWaitUpgrade(from: cardThumb)
            let editedData = editedHi.cgImage(forProposedRect: nil, context: nil, hints: nil)?.dataProvider?.data
            try assertCheck(
                editedHi !== darkHi && editedData != nil && darkData != nil
                    && (CFDataGetLength(editedData) != CFDataGetLength(darkData)
                        || memcmp(CFDataGetBytePtr(editedData), CFDataGetBytePtr(darkData), CFDataGetLength(editedData)) != 0),
                "Text note Zoom invalidates hiResCache when file mtime changes on disk"
            )
            zoom.hide()

            // 8. CaptureFlight pool reuse & generational token guard
            func makeSolidCG(r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
                let bytes = [UInt8](repeating: 0, count: 16 * 16 * 4).enumerated().map { i, _ -> UInt8 in
                    switch i % 4 {
                    case 0: return r
                    case 1: return g
                    case 2: return b
                    default: return 255
                    }
                }
                let cs = CGColorSpaceCreateDeviceRGB()
                guard let dp = CGDataProvider(data: Data(bytes) as CFData),
                      let img = CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32,
                                        bytesPerRow: 16 * 4, space: cs,
                                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                        provider: dp, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
                    throw BenchError(message: "Failed to create solid test CGImage")
                }
                return img
            }
            let cgA = try makeSolidCG(r: 200, g: 10, b: 10)
            let cgB = try makeSolidCG(r: 10, g: 200, b: 10)
            let cgC = try makeSolidCG(r: 10, g: 10, b: 200)
            let fromRect = CGRect(x: screen.frame.midX - 120, y: screen.frame.midY - 80, width: 240, height: 160)

            let flight1 = CaptureFlight.fly(image: cgA, from: fromRect, to: cardRect, tilt: 1.0, on: screen) {}
            let token1 = flight1.flightToken
            flight1.updateImage(cgB, token: token1 &- 1)
            let afterStale = (flight1.photoContents as AnyObject) === cgA
            flight1.updateImage(cgB, token: token1)
            let afterMatch = (flight1.photoContents as AnyObject) === cgB
            flight1.recycle()
            let afterRecycleCleared = !flight1.isActive && flight1.photoContents == nil
            flight1.updateImage(cgC, token: token1)
            let ignoredAfterRecycle = flight1.photoContents == nil
            // Verify idempotent recycle() does not push the same instance into the pool twice
            flight1.recycle()

            let flight2 = CaptureFlight.fly(image: cgA, from: fromRect, to: cardRect, tilt: 1.0, on: screen) {}
            let flight2b = CaptureFlight.fly(image: cgB, from: fromRect, to: cardRect, tilt: 1.0, on: screen) {}
            let reusedSamePanel = flight2 === flight1
            let noDuplicatePoolEntry = flight2b !== flight1 && flight2b !== flight2
            let token2 = flight2.flightToken
            flight2.updateImage(cgC, token: token1)
            let oldTokenRejectedOnReuse = (flight2.photoContents as AnyObject) === cgA && token2 != token1
            flight2.updateImage(cgC, token: token2)
            let newTokenAcceptedOnReuse = (flight2.photoContents as AnyObject) === cgC
            flight2.recycle()
            flight2b.recycle()

            try assertCheck(
                afterStale && afterMatch && afterRecycleCleared && ignoredAfterRecycle
                    && reusedSamePanel && noDuplicatePoolEntry && oldTokenRejectedOnReuse && newTokenAcceptedOnReuse,
                "CaptureFlight pool reuse, idempotent recycle & generational token guard accept matching token and reject stale/recycled writes"
            )
        }

        print("ALL INVARIANT VERIFICATIONS PASSED")
    }
}

setbuf(stdout, nil)
let args = Array(CommandLine.arguments.dropFirst())
let mode = args.first ?? "--help"
let workPath = args.dropFirst().first ?? NSTemporaryDirectory()
let workURL = URL(fileURLWithPath: workPath, isDirectory: true)
let rounds = args.dropFirst(2).first.flatMap(Int.init) ?? 7

do {
    let harness = await MainActor.run { PerfHarness(workRoot: workURL) }
    switch mode {
    case "--setup":
        try await harness.setupDataset()
    case "--restore-cold":
        try await harness.runColdProcessRestore(warmCache: false)
    case "--restore-warm":
        try await harness.runColdProcessRestore(warmCache: true)
    case "--suite":
        try await harness.runSuite(rounds: rounds)
    case "--verify":
        try await harness.runInvariantVerification()
    default:
        fputs("Usage: PerfBench [--setup|--restore-cold|--restore-warm|--suite|--verify] <work_dir> [rounds]\n", stderr)
        exit(2)
    }
} catch let err as BenchError {
    fputs("BENCH FAIL: \(err.message)\n", stderr)
    exit(1)
} catch {
    fputs("BENCH ERROR: \(error)\n", stderr)
    exit(1)
}
