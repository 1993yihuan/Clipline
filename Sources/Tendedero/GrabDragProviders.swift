import AppKit

/// A HEIC photo drags as the copy any app can open, as it copies, decided
/// only when it is dropped. Dropped on Finder or the Desktop it is the photo
/// itself, which moves there to be kept, as any other; on the Trash it is
/// Tendedero that trashes the photo.
final class ShareableDragProvider: NSObject, NSPasteboardItemDataProvider {
    private static var live: [ShareableDragProvider] = []
    private let url: URL
    private let place: URL

    private init(_ url: URL, place: URL) {
        self.url = url
        self.place = place
    }

    /// A new drag: the last one's copies go.
    @MainActor static func begin() {
        live = []
        try? FileManager.default.removeItem(at: Line.shareableCopies("Dragged"))
    }

    @MainActor static func writer(for url: URL) -> NSPasteboardWriting {
        guard isHEIC(url) else { return url as NSURL }
        let place = Line.shareableCopies("Dragged").appendingPathComponent("\(live.count)", isDirectory: true)
        let provider = ShareableDragProvider(url, place: place)
        live.append(provider)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.fileURL])
        return item
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .fileURL else { return }
        let file = SecretDragProvider.overFinder() ? url : Line.shareable(url, in: place)
        item.setString(file.absoluteString, forType: .fileURL)
    }
}

/// Hands a dragged password over when it is dropped, unless it is dropped
/// on Finder or the Desktop, where it would end up in a text clipping file.
final class SecretDragProvider: NSObject, NSPasteboardItemDataProvider {
    nonisolated(unsafe) static var key = 0
    private let text: String
    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .string, !Self.overFinder() else { return }
        item.setString(text, forType: .string)
    }

    /// Whether the topmost window under the pointer is Finder's: a folder's
    /// window or the Desktop. Owner names need no permission to read.
    static func overFinder() -> Bool {
        let mouse = NSEvent.mouseLocation
        let top = NSScreen.screens.map(\.frame.maxY).max() ?? 0
        let point = CGPoint(x: mouse.x, y: top - mouse.y)
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return isOverFinder(point: point, windows: windows, selfPID: ProcessInfo.processInfo.processIdentifier)
    }

    static func isOverFinder(point: CGPoint, windows: [[String: Any]], selfPID: pid_t) -> Bool {
        for window in windows {
            if let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
               ownerPID == selfPID {
                continue
            }
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0).contains(point),
                  (window[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0,
                  let owner = window[kCGWindowOwnerName as String] as? String,
                  owner != "Clipline", owner != "Tendedero" else { continue }
            // The drag image and the menu bar sit above everything; skip them.
            if owner == "Window Server" || owner == "Dock" && (window[kCGWindowLayer as String] as? Int ?? 0) > 0 { continue }
            return owner == "Finder"
        }
        return false
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}
