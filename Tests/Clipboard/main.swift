import AppKit
import Foundation
@testable import TendederoCore

struct CheckFailed: Error {
    let message: String
}

@MainActor
final class ClipboardChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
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

    func pumpUntil(timeout: TimeInterval = 5.0, step: TimeInterval = 0.01, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(step))
        }
    }

    func pump(_ seconds: TimeInterval = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func makeWatcher(deliveries: @escaping (URL) -> Void) -> ClipboardWatcher {
        ClipboardWatcher(
            pasteboard: pasteboard,
            noteFolder: noteFolder,
            imageFolder: imageFolder,
            onImage: deliveries
        )
    }

    func runAll() throws {
        let domain = Bundle.main.bundleIdentifier!
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            pasteboard.releaseGlobally()
        }

        ClipboardWatcher.imagesEnabled = false
        ClipboardWatcher.textEnabled = true
        ClipboardWatcher.linksEnabled = true
        ClipboardWatcher.passwordSeconds = 0

        try testPlainTextAndDeduplication()
        try testLinkHandling()
        try testAsyncRTFDarkModeCleanup()
        try testAsyncHTMLNonBlockingAndDarkModeCleanup()
        try testRapidOverwriteCancelsStaleHTML()
        try testStopCancelsInFlightHTML()
        try testDisableTextCancelsInFlightHTML()
    }

    func testPlainTextAndDeduplication() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer { watcher.stop() }

        pasteboard.clearContents()
        pasteboard.setString("Hello plain clipboard", forType: .string)
        watcher.pollNow()

        try check(delivered.count == 1, "Plain text copy delivers synchronously without waiting")
        let file = delivered[0]
        try check(file.pathExtension == "txt", "Plain text is saved as .txt")
        try check((try String(contentsOf: file, encoding: .utf8)) == "Hello plain clipboard",
                  "Saved .txt content matches copied plain text")

        // Copying the exact same text again (new changeCount) is deduplicated.
        pasteboard.clearContents()
        pasteboard.setString("Hello plain clipboard", forType: .string)
        watcher.pollNow()
        pump(0.05)
        try check(delivered.count == 1, "Duplicate plain text copy is not saved again")
    }

    func testLinkHandling() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer { watcher.stop() }

        pasteboard.clearContents()
        pasteboard.setString("  https://github.com/1993yihuan/tendedero  ", forType: .string)
        watcher.pollNow()

        try check(delivered.count == 1, "Web URL copy delivers as a link")
        let file = delivered[0]
        try check(file.lastPathComponent.hasPrefix("Link "), "Web URL file uses Link prefix")
        try check(file.pathExtension == "txt", "Web URL is saved as .txt")
        try check((try String(contentsOf: file, encoding: .utf8)) == "https://github.com/1993yihuan/tendedero",
                  "Web URL content is trimmed")
    }

    func testAsyncRTFDarkModeCleanup() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer { watcher.stop() }

        let styled = NSMutableAttributedString(string: "Dark RTF Note")
        let full = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.backgroundColor, value: NSColor(deviceRed: 0.05, green: 0.05, blue: 0.05, alpha: 1), range: full)
        styled.addAttribute(.foregroundColor, value: NSColor.white, range: full)
        let rtfData = try styled.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])

        let item = NSPasteboardItem()
        item.setString("Dark RTF Note", forType: .string)
        item.setData(rtfData, forType: .rtf)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])

        watcher.pollNow()
        pumpUntil { delivered.count == 1 }

        try check(delivered.count == 1, "RTF copy resolves asynchronously and delivers")
        let file = delivered[0]
        try check(file.pathExtension == "rtf", "RTF copy saves as .rtf")
        let savedRTF = try Data(contentsOf: file)
        let parsed = NSAttributedString(rtf: savedRTF, documentAttributes: nil)
        try check(parsed?.string == "Dark RTF Note", "Saved RTF preserves plain text content")
        let bg = parsed?.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
        let fg = parsed?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        try check(bg == nil && fg == nil, "Dark background and white foreground are stripped for light page")
    }

    func testAsyncHTMLNonBlockingAndDarkModeCleanup() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer { watcher.stop() }

        let row = "<tr><td>Alpha</td><td><b>Beta</b></td><td><a href='https://example.com'>Link</a></td></tr>"
        let bigHTML = """
        <html><head><style>body{color:#ffffff;background:#101010;font-family:sans-serif}</style></head>
        <body><table>\(String(repeating: row, count: 350))</table></body></html>
        """.data(using: .utf8)!

        let item = NSPasteboardItem()
        item.setString("Alpha Beta Link \(UUID().uuidString)", forType: .string)
        item.setData(bigHTML, forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])

        let t0 = CFAbsoluteTimeGetCurrent()
        watcher.pollNow()
        let pollElapsed = CFAbsoluteTimeGetCurrent() - t0
        try check(pollElapsed < 0.05, "HTML poll returns immediately without blocking main thread (\(String(format: "%.3f", pollElapsed))s)")
        try check(delivered.isEmpty, "HTML copy parses asynchronously off the main thread")

        var maxTickGap: TimeInterval = 0
        var lastTick = CFAbsoluteTimeGetCurrent()
        pumpUntil(timeout: 8.0, step: 0.005) {
            let now = CFAbsoluteTimeGetCurrent()
            maxTickGap = max(maxTickGap, now - lastTick)
            lastTick = now
            return delivered.count == 1
        }
        try check(delivered.count == 1, "HTML copy completes async conversion and saves file")
        try check(maxTickGap < 0.25, "Main run loop stays responsive during HTML conversion (maxGap=\(String(format: "%.3f", maxTickGap))s)")

        let file = delivered[0]
        try check(file.pathExtension == "rtf", "HTML copy converts to .rtf")
        let parsed = NSAttributedString(rtf: try Data(contentsOf: file), documentAttributes: nil)
        try check(parsed?.string.contains("Alpha") == true && parsed?.string.contains("Beta") == true,
                  "Converted RTF contains parsed HTML text")
        if let parsed, parsed.length > 0 {
            let bg = parsed.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
            let fg = parsed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            let bgOK = bg == nil || (bg?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) >= 0.5
            let fgOK = fg == nil || (fg?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) <= 0.6
            try check(bgOK && fgOK, "HTML dark-mode colors are cleaned for light page")
        }
    }

    func testRapidOverwriteCancelsStaleHTML() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer { watcher.stop() }

        let row = "<p>Stale HTML payload <b>chunk</b></p>"
        let bigHTML = "<html><body>\(String(repeating: row, count: 350))</body></html>".data(using: .utf8)!
        let firstItem = NSPasteboardItem()
        firstItem.setString("Stale HTML \(UUID().uuidString)", forType: .string)
        firstItem.setData(bigHTML, forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([firstItem])
        watcher.pollNow()

        // Immediately overwrite pasteboard with a newer plain text copy.
        let newerText = "Fresh copy \(UUID().uuidString)"
        pasteboard.clearContents()
        pasteboard.setString(newerText, forType: .string)
        watcher.pollNow()

        pump(1.5)
        try check(delivered.count == 1, "Rapid overwrite discards stale in-flight HTML result (\(delivered.count))")
        let content = try String(contentsOf: delivered[0], encoding: .utf8)
        try check(content == newerText, "Only the newer clipboard copy is saved")
    }

    func testStopCancelsInFlightHTML() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()

        let row = "<p>Cancelled on stop <b>chunk</b></p>"
        let bigHTML = "<html><body>\(String(repeating: row, count: 350))</body></html>".data(using: .utf8)!
        let item = NSPasteboardItem()
        item.setString("Stop test \(UUID().uuidString)", forType: .string)
        item.setData(bigHTML, forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        watcher.pollNow()
        watcher.stop()

        pump(1.5)
        try check(delivered.isEmpty, "Stopping watcher aborts in-flight HTML save")
    }

    func testDisableTextCancelsInFlightHTML() throws {
        var delivered: [URL] = []
        let watcher = makeWatcher { delivered.append($0) }
        watcher.start()
        defer {
            ClipboardWatcher.textEnabled = true
            watcher.stop()
        }

        let row = "<p>Cancelled when disabled <b>chunk</b></p>"
        let bigHTML = "<html><body>\(String(repeating: row, count: 350))</body></html>".data(using: .utf8)!
        let item = NSPasteboardItem()
        item.setString("Disable test \(UUID().uuidString)", forType: .string)
        item.setData(bigHTML, forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        watcher.pollNow()
        ClipboardWatcher.textEnabled = false

        pump(1.5)
        try check(delivered.isEmpty, "Disabling text watching aborts in-flight HTML save")
    }
}

@main
enum RunClipboardChecks {
    @MainActor
    static func main() {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        guard Bundle.main.bundleIdentifier == "local.tendedero.clipboard-checks",
              CommandLine.arguments.count == 2 else {
            fatalError("Run with scripts/test-clipboard.sh")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let checks = ClipboardChecks(root: root)
        do {
            try checks.runAll()
            print("All \(checks.passed) clipboard checks passed.")
        } catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }
}
