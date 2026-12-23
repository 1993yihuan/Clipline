import AppKit
import os

/// Thread-safe in-memory cache for a UserDefaults-backed setting, automatically
/// invalidated whenever UserDefaults.standard notifies of a change.
final class CachedDefault<Value>: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<Value?>(initialState: nil)
    private let loader: () -> Value
    private var observer: NSObjectProtocol?

    init(_ loader: @escaping () -> Value) {
        self.loader = loader
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: nil
        ) { [weak self] _ in
            self?.lock.withLock { $0 = nil }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var value: Value {
        if let cached = lock.withLock({ $0 }) { return cached }
        let fresh = loader()
        return lock.withLock { state in
            if let existing = state { return existing }
            state = fresh
            return fresh
        }
    }

    func set(_ newValue: Value, persist: () -> Void) {
        persist()
        lock.withLock { $0 = newValue }
    }
}

/// One screenshot hanging on the line.
struct Pegged: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var thumb: NSImage
    /// Every photo hangs a little crooked, like on a real line.
    let tilt = Double.random(in: -2.5...2.5)
    /// Still flying in from where it was captured; the card waits hidden.
    var flying = false
    /// Pinned, left of the knot: it stays until you take it down.
    var kept = false
    /// Taken off the line to hold in front of you. Its clip waits empty
    /// until it comes back.
    var held = false
    /// Hung from another app with Hang on Clipline, rather than pinned
    /// from the photos that came and went. Always pinned.
    var byHand = false
    /// When it came onto the line, for Keep on line's For how long.
    var hungAt = Date()
    /// A password a password manager copied, hung hidden. It lives only in
    /// memory: its card shows dots, it has no file, and it can only be
    /// copied again or taken down.
    var secret: String? {
        didSet {
            if secret != nil {
                inInbox = false
                inCustomFolder = false
            }
        }
    }
    var isSecret: Bool { secret != nil }
    /// When the file was last written, as the card shows it. A newer date
    /// means it was edited in another app and the card is out of date.
    var modified: Date?
    /// Whether this item still needs its decoded bitmap loaded asynchronously (images/videos during restore).
    var needsAsyncThumb: Bool = false
    /// Authoritative kind of item on the line.
    let kind: PeggedKind
    /// Whether `thumb` for a generic file is a real QuickLook content preview rather than a system icon fallback.
    var hasContentThumbnail: Bool = false
    /// Hung by dragging from outside the app into the line.
    var droppedManually: Bool = false
    /// Precomputed standardized path for fast O(1) duplicate checks.
    let standardizedPath: String

    /// A screen recording rather than a screenshot.
    var isRecording: Bool { kind == .recording }
    /// A text note in NoteFolder rather than an image, recording, or generic file.
    var isText: Bool { kind == .text }
    /// Any non-note, non-recording, non-image file or folder.
    var isGenericFile: Bool { !isSecret && kind == .file }
    /// A regular image item.
    var isImage: Bool { !isSecret && kind == .image }
    /// Precomputed path ownership so corner/trash checks avoid repeated syscalls.
    var inInbox: Bool
    var inCustomFolder: Bool

    init(
        url: URL,
        thumb: NSImage,
        kind: PeggedKind? = nil,
        needsAsyncThumb: Bool = false,
        hasContentThumbnail: Bool = false,
        droppedManually: Bool = false,
        standardizedPath: String? = nil,
        modified: Date? = nil
    ) {
        let resolvedKind = kind ?? classify(url)
        self.url = url
        self.thumb = thumb
        self.kind = resolvedKind
        self.needsAsyncThumb = needsAsyncThumb
        self.hasContentThumbnail = hasContentThumbnail
        self.droppedManually = droppedManually
        self.standardizedPath = standardizedPath ?? fastStandardizedPath(url)
        self.inInbox = Inbox.isTemporaryFile(url) || NoteFolder.contains(url)
        self.inCustomFolder = Inbox.isInCustomFolder(url)
        self.modified = modified ?? Note.modificationDate(url)
    }

    mutating func refreshPathFlags() {
        if isSecret {
            inInbox = false
            inCustomFolder = false
        } else {
            inInbox = Inbox.isTemporaryFile(url) || NoteFolder.contains(url)
            inCustomFolder = Inbox.isInCustomFolder(url)
        }
    }

    var corner: Line.Corner? {
        if kept { return byHand ? .hide : nil }
        if !isSecret && (inInbox || (!byHand && !droppedManually && kind != .file && inCustomFolder)) {
            return .trash
        }
        return .hide
    }

    var pinAction: Line.PinAction? {
        guard !isSecret && !byHand else { return nil }
        return kept ? .unpin : .pin
    }

    static func == (a: Pegged, b: Pegged) -> Bool {
        a.id == b.id && a.flying == b.flying && a.kept == b.kept
            && a.byHand == b.byHand && a.droppedManually == b.droppedManually
            && a.held == b.held && a.thumb === b.thumb
            && a.hasContentThumbnail == b.hasContentThumbnail && a.kind == b.kind
            && a.inInbox == b.inInbox && a.inCustomFolder == b.inCustomFolder
    }
}
