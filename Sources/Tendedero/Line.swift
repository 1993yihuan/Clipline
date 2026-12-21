import AppKit
import AVFoundation
import Combine
import ImageIO
import os
import UniformTypeIdentifiers

let log = Logger(subsystem: "app.tendedero.Tendedero", category: "line")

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
    var falling = false
    /// Still flying in from where it was captured; the card waits hidden.
    var flying = false
    /// Pinned, left of the knot: it stays until you take it down.
    var kept = false
    /// Taken off the line to hold in front of you. Its clip waits empty
    /// until it comes back.
    var held = false
    /// Hung from another app with Hang on Tendedero, rather than pinned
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
        a.id == b.id && a.falling == b.falling && a.flying == b.flying && a.kept == b.kept
            && a.byHand == b.byHand && a.droppedManually == b.droppedManually
            && a.held == b.held && a.thumb === b.thumb
            && a.hasContentThumbnail == b.hasContentThumbnail && a.kind == b.kind
            && a.inInbox == b.inInbox && a.inCustomFolder == b.inCustomFolder
    }
}

/// The line itself: what hangs on it and what you can do with each item.
/// The files never move. The line is only a view onto them.
@MainActor
final class Line: ObservableObject {
    @Published var items: [Pegged] = [] {
        didSet { rebuildItemCaches() }
    }
    @Published private(set) var gust = 0
    @Published private(set) var copiedIDs: Set<UUID> = []
    @Published private(set) var selectedIDs: Set<UUID> = []
    private var copyGeneration = 0
    struct DragScrollState: Equatable {
        let sourceID: UUID?
    }

    @Published var draggingID: UUID?
    @Published var pressedID: UUID?
    @Published var dragScroll: DragScrollState? {
        didSet {
            guard (dragScroll != nil) != (oldValue != nil) else { return }
            onDragScrollChanged?(dragScroll != nil)
        }
    }
    @Published var dropZone: DropZone?
    var onDragScrollChanged: ((Bool) -> Void)?
    var isDragScrolling: Bool { dragScroll != nil }
    var dragScrollID: UUID? { dragScroll?.sourceID }
    /// Whether the line has slid down into view.
    @Published var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            gustWork?.cancel()
            gustWork = nil
            if revealed {
                revealedAt = Date()
                scheduleGust()
                refreshEdited()
            } else {
                revealedAt = .distantPast
            }
        }
    }
    /// When the line last came down. The breeze blows for a minute after;
    /// a line kept down then hangs still, so it costs nothing while you work.
    private(set) var revealedAt = Date.distantPast

    func isInRevealTransition(now: Date = Date(), duration: TimeInterval) -> Bool {
        revealed && now.timeIntervalSince(revealedAt) < duration
    }

    var onHitRectsChanged: (() -> Void)?

    /// Card frames in window coordinates, reported by the views. The panel
    /// uses them to only catch clicks over photos and let the rest through.
    var hitRects: [UUID: CGRect] = [:] {
        didSet {
            if hitRects != oldValue {
                hitRectsVersion &+= 1
                onHitRectsChanged?()
            }
        }
    }
    private(set) var hitRectsVersion: UInt64 = 0

    var maxItems = 8
    /// How many photos fit across the screen. With Keep on line set, the
    /// line can hold more, and the rest are reached by scrolling.
    var visibleCount = 8
    /// How far the line is scrolled towards older photos, in points; 0 shows
    /// the newest.
    @Published var scroll: CGFloat = 0

    /// Keep on line, from the menu bar: how many photos the line keeps, from
    /// 1 to 100, or nil for as many as fit across the screen. Earlier versions
    /// offered only 25, 50 and 100, which read the same.
    nonisolated static let keepRange = 1...100
    nonisolated private static let keepOnLineCache = CachedDefault<Int?> {
        let n = UserDefaults.standard.integer(forKey: "keepOnLine")
        return keepRange.contains(n) ? n : nil
    }
    nonisolated static var keepOnLine: Int? {
        get { keepOnLineCache.value }
        set {
            let normalized = newValue.flatMap { keepRange.contains($0) ? $0 : nil }
            keepOnLineCache.set(normalized) {
                UserDefaults.standard.set(newValue ?? 0, forKey: "keepOnLine")
            }
        }
    }

    /// What a full line does with its oldest photo, from Keep on line. Out of
    /// the box it only leaves the line and the file stays in its folder, so
    /// taking screenshot after screenshot never sends the first ones to the
    /// Trash behind your back. On, a file from Tendedero's own folders goes
    /// to the Trash, as before.
    /// Keep on line, For how long: a photo leaves the line this many
    /// minutes after it came, as the oldest leaves a full one. Nil, the
    /// default, for always. Up to 30 days.
    nonisolated static let keepMinutesRange = 1...(30 * 24 * 60)
    nonisolated private static let keepMinutesCache = CachedDefault<Int?> {
        let n = UserDefaults.standard.integer(forKey: "keepMinutes")
        return keepMinutesRange.contains(n) ? n : nil
    }
    nonisolated static var keepMinutes: Int? {
        get { keepMinutesCache.value }
        set {
            let normalized = newValue.flatMap { keepMinutesRange.contains($0) ? $0 : nil }
            keepMinutesCache.set(normalized) {
                UserDefaults.standard.set(newValue ?? 0, forKey: "keepMinutes")
            }
        }
    }

    private enum DurationUnitKind: Hashable { case seconds, minutes, dayHourMinute }
    private struct DurationFormatterKey: Hashable {
        let localeID: String
        let unit: DurationUnitKind
    }
    private struct DurationStringKey: Hashable {
        let localeID: String
        let unit: DurationUnitKind
        let value: Int
    }
    nonisolated private static let durationFormatters = OSAllocatedUnfairLock<[DurationFormatterKey: DateComponentsFormatter]>(initialState: [:])
    nonisolated private static let durationStrings = OSAllocatedUnfairLock<[DurationStringKey: String]>(initialState: [:])

    nonisolated private static func formatDuration(_ value: Int, interval: TimeInterval, unit: DurationUnitKind, fallback: String) -> String {
        let localeID = Bundle.main.preferredLocalizations.first ?? "en"
        let strKey = DurationStringKey(localeID: localeID, unit: unit, value: value)
        if let cached = durationStrings.withLock({ $0[strKey] }) {
            return cached
        }
        let fmtKey = DurationFormatterKey(localeID: localeID, unit: unit)
        let formatted = durationFormatters.withLock { cache in
            let formatter: DateComponentsFormatter
            if let existing = cache[fmtKey] {
                formatter = existing
            } else {
                let f = DateComponentsFormatter()
                switch unit {
                case .seconds: f.allowedUnits = [.second]
                case .minutes: f.allowedUnits = [.minute]
                case .dayHourMinute: f.allowedUnits = [.day, .hour, .minute]
                }
                f.unitsStyle = .full
                var calendar = Calendar.current
                calendar.locale = Locale(identifier: localeID)
                f.calendar = calendar
                cache[fmtKey] = f
                formatter = f
            }
            return formatter.string(from: interval) ?? fallback
        }
        durationStrings.withLock { cache in
            if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
            cache[strKey] = formatted
        }
        return formatted
    }

    /// A short time in the app's language: "30 seconds", "90 seconds",
    /// "5 minutes".
    nonisolated static func duration(seconds: Int) -> String {
        let unit: DurationUnitKind = (seconds > 90 && seconds % 60 == 0) ? .minutes : .seconds
        return formatDuration(seconds, interval: TimeInterval(seconds), unit: unit, fallback: "\(seconds) s")
    }

    /// Minutes as days, hours and minutes, in the app's language: "1 day,
    /// 6 hours, 30 minutes".
    nonisolated static func duration(minutes: Int) -> String {
        formatDuration(minutes, interval: TimeInterval(minutes * 60), unit: .dayHourMinute, fallback: "\(minutes) min")
    }

    nonisolated private static let trashesOverflowCache = CachedDefault { UserDefaults.standard.bool(forKey: "overflowToTrash") }
    nonisolated static var trashesOverflow: Bool {
        get { trashesOverflowCache.value }
        set { trashesOverflowCache.set(newValue) { UserDefaults.standard.set(newValue, forKey: "overflowToTrash") } }
    }

    private static let soundOnCache = CachedDefault { !UserDefaults.standard.bool(forKey: "soundOff") }
    var soundOn: Bool {
        get { Self.soundOnCache.value }
        set { Self.soundOnCache.set(newValue) { UserDefaults.standard.set(!newValue, forKey: "soundOff") } }
    }

    private(set) var liveCount: Int = 0
    private(set) var hasFallingItems: Bool = false

    // MARK: Searching

    /// The words of what hangs, read once per item.
    let search = SearchIndex()
    /// What is typed in the search field under the line.
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            rebuildSearchCaches()
        }
    }
    private var searchWords: [String] = []
    private(set) var isSearching: Bool = false

    /// What hangs, narrowed by the search. A photo that is falling stays,
    /// so its fall is not cut short.
    private(set) var shown: [Pegged] = []
    private(set) var shownCount: Int = 0
    private(set) var keptCount: Int = 0
    private(set) var pinnedLead: Int = 0
    private(set) var heldCount: Int = 0
    private(set) var lastKeptIndex: Int? = nil
    var itemIndexByID: [UUID: Int] = [:]
    private var numberByID: [UUID: Int] = [:]
    private(set) var shownVersion: UInt64 = 0
    private(set) var keptVersion: UInt64 = 0
    private var lastShownIDs: [UUID] = []
    private var lastKeptStates: [Bool] = []
    /// Tracks cards that have already played (or skipped) their initial drop-in animation
    /// so viewport windowing never replays arrival animations when scrolling.
    var arrivedIDs: Set<UUID> = []
    var thumbnailTask: Task<Void, Never>?
    private var thumbnailContinuations: [CheckedContinuation<Void, Never>] = []
    var isLoadingThumbnails = false

    func waitForThumbnailsReady() async {
        guard isLoadingThumbnails else { return }
        await withCheckedContinuation { continuation in
            thumbnailContinuations.append(continuation)
        }
    }

    func finishThumbnailLoading() {
        isLoadingThumbnails = false
        let continuations = thumbnailContinuations
        thumbnailContinuations.removeAll()
        for c in continuations { c.resume() }
        ThumbnailCache.scheduleCleanupIfNeeded()
    }

    func hasArrived(_ id: UUID) -> Bool {
        arrivedIDs.contains(id)
    }

    func markArrived(_ id: UUID) {
        arrivedIDs.insert(id)
    }

    private func rebuildItemCaches() {
        var idxMap: [UUID: Int] = [:]
        idxMap.reserveCapacity(items.count)
        var live = 0
        var kept = 0
        var lead = 0
        var held = 0
        var lastKept: Int? = nil
        var hasFalling = false
        var countingLead = true
        var keptStates: [Bool] = []
        keptStates.reserveCapacity(items.count)
        for (i, item) in items.enumerated() {
            idxMap[item.id] = i
            if item.kept { lastKept = i }
            if item.held { held += 1 }
            if item.falling {
                hasFalling = true
            } else {
                live += 1
                if item.kept { kept += 1 }
            }
            if countingLead {
                if item.kept { lead += 1 } else { countingLead = false }
            }
            keptStates.append(item.kept)
        }
        itemIndexByID = idxMap
        liveCount = live
        hasFallingItems = hasFalling
        keptCount = kept
        pinnedLead = lead
        heldCount = held
        lastKeptIndex = lastKept
        if !arrivedIDs.isEmpty {
            arrivedIDs = arrivedIDs.filter { idxMap[$0] != nil }
        }
        if keptStates != lastKeptStates {
            lastKeptStates = keptStates
            keptVersion &+= 1
        }
        rebuildShown()
    }

    private func rebuildSearchCaches() {
        searchWords = SearchIndex.words(query)
        isSearching = !searchWords.isEmpty
        if isSearching { endDragScroll() }
        rebuildShown()
    }

    private func rebuildShown() {
        let filtered: [Pegged]
        if searchWords.isEmpty {
            filtered = items
        } else {
            let words = searchWords
            filtered = items.filter { $0.falling || search.matches($0.url, kind: $0.kind, words) }
        }
        shown = filtered
        var count = 0
        var numbers: [UUID: Int] = [:]
        for item in filtered where !item.falling {
            count += 1
        }
        var rank = 1
        for item in filtered.reversed() where !item.falling && !item.held && !item.kept {
            numbers[item.id] = rank
            rank += 1
            if rank > 9 { break }
        }
        shownCount = count
        numberByID = numbers
        let ids = filtered.map(\.id)
        if ids != lastShownIDs {
            lastShownIDs = ids
            shownVersion &+= 1
        }
    }

    /// Refreshes precomputed inbox/custom folder flags when folder preferences change.
    func refreshPathFlags() {
        for i in items.indices {
            items[i].refreshPathFlags()
        }
    }

    /// The oldest photo that can fall: the first one past the knot.
    private var oldestLoose: Pegged? { items.first { !$0.falling && !$0.kept && !$0.held } }

    let storeKey = "pegged"
    private let pasteboard: NSPasteboard
    private let desktop: URL

    init(pasteboard: NSPasteboard = .general,
         desktop: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")) {
        self.pasteboard = pasteboard
        self.desktop = desktop
        restore()
        search.onChange = { [weak self] in
            self?.rebuildShown()
            self?.objectWillChange.send()
        }
        // What already hangs is read once, a moment after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.indexForSearch() }
    }

    private func indexForSearch() {
        let targets: [(url: URL, kind: PeggedKind, modified: Double?)] = items.compactMap { item in
            guard !item.falling && !item.isSecret else { return nil }
            return (item.url, item.kind, item.modified?.timeIntervalSince1970)
        }
        search.update(targets)
    }

    // MARK: Hanging and dropping

    private func preparePegged(
        for url: URL,
        standardizedPath: String,
        byHand: Bool,
        flying: Bool,
        droppedManually: Bool,
        maxPixels: Int,
        deferMediaDecode: Bool
    ) -> (item: Pegged, needsAsync: Bool)? {
        let (kind, imageSize) = FileThumbnail.classifyWithSize(url, maxPixels: maxPixels)
        let thumb: NSImage
        var hasContentThumb = false
        var needsAsync = false
        switch kind {
        case .text:
            guard let size = noteCardSize(url, maxPixels: maxPixels) else { return nil }
            thumb = NSImage(size: size)
        case .image:
            if let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
                thumb = cached
                hasContentThumb = true
            } else if deferMediaDecode, let size = imageSize {
                thumb = NSImage(size: size)
                hasContentThumb = true
                needsAsync = true
            } else if let loaded = makeThumbnail(url, maxPixels: maxPixels) {
                thumb = loaded
                hasContentThumb = true
            } else {
                return nil
            }
        case .recording:
            if let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
                thumb = cached
                hasContentThumb = true
            } else if deferMediaDecode {
                let size = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels)
                    ?? CGSize(width: CGFloat(maxPixels), height: max(1, (CGFloat(maxPixels) * 9.0 / 16.0).rounded()))
                thumb = NSImage(size: size)
                hasContentThumb = true
                needsAsync = true
            } else if let loaded = makeThumbnail(url, maxPixels: maxPixels) {
                thumb = loaded
                hasContentThumb = true
            } else {
                return nil
            }
        case .file:
            guard access(url.path, F_OK) == 0 else { return nil }
            if let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
                thumb = cached
                hasContentThumb = true
            } else {
                thumb = FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
                needsAsync = true
            }
        }
        var item = Pegged(
            url: url,
            thumb: thumb,
            kind: kind,
            needsAsyncThumb: needsAsync,
            hasContentThumbnail: hasContentThumb,
            droppedManually: droppedManually,
            standardizedPath: standardizedPath
        )
        item.flying = flying
        item.kept = byHand
        item.byHand = byHand
        if flying { arrivedIDs.insert(item.id) }
        return (item, needsAsync)
    }

    @discardableResult
    func hang(_ url: URL, quietly: Bool = false, flying: Bool = false, byHand: Bool = false,
              droppedManually: Bool = false) -> UUID? {
        let stdPath = fastStandardizedPath(url)
        guard !items.contains(where: { $0.standardizedPath == stdPath && !$0.falling }) else { return nil }
        let maxPixels = Int(320 * Layout.size.scale)
        guard let prepared = preparePegged(
            for: url,
            standardizedPath: stdPath,
            byHand: byHand,
            flying: flying,
            droppedManually: droppedManually,
            maxPixels: maxPixels,
            deferMediaDecode: flying
        ) else { return nil }
        let item = prepared.item
        // The line moves anyway for a new photo, so the gaps close with it.
        if hasFallingItems { sweepFallen() }
        if byHand { items.insert(item, at: keptCount) } else { items.append(item) }
        scroll = 0
        // A full line lets the oldest photo fall off the far end. Only one: a
        // line hung on a wider screen keeps its length here instead of losing
        // several photos to a single capture. Never the one that just came:
        // with as many pinned or held as the line keeps, it simply grows.
        if liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && $0.id != item.id }) {
            letGo(oldest.id)
        }
        save()
        if prepared.needsAsync {
            scheduleAsyncThumbnail(for: item.id, url: url, kind: item.kind, maxPixels: maxPixels)
        } else if item.isGenericFile && !item.hasContentThumbnail {
            FileThumbnail.prefetchMetadataSubtitle(for: url)
        }
        if !quietly { play("Tink", volume: 0.35) }
        return item.id
    }

    /// Hangs one or more external items dropped onto the line in the requested zone.
    /// Existing items are never duplicated; dropping an unpinned item into `.pinned` pins it.
    @discardableResult
    func hangDropped(_ urls: [URL], zone: DropZone, quietly: Bool = false) -> [UUID] {
        guard !urls.isEmpty else { return [] }
        let maxPixels = Int(320 * Layout.size.scale)
        var existingByPath: [String: UUID] = [:]
        existingByPath.reserveCapacity(items.count)
        for item in items where !item.falling {
            existingByPath[item.standardizedPath] = item.id
        }

        var affected: [UUID] = []
        affected.reserveCapacity(urls.count)
        var pinIDs: [UUID] = []
        var newPinned: [Pegged] = []
        var newLoose: [Pegged] = []
        var asyncMedia: [(UUID, URL)] = []
        var asyncFiles: [(UUID, URL)] = []
        var seenNew: Set<String> = []
        let byHand = zone == .pinned

        for url in urls {
            let std = url.standardizedFileURL
            let stdPath = fastStandardizedPath(std)
            if let existingID = existingByPath[stdPath] {
                if byHand {
                    pinIDs.append(existingID)
                }
                affected.append(existingID)
                continue
            }
            guard seenNew.insert(stdPath).inserted,
                  let prepared = preparePegged(
                    for: std,
                    standardizedPath: stdPath,
                    byHand: byHand,
                    flying: false,
                    droppedManually: true,
                    maxPixels: maxPixels,
                    deferMediaDecode: true
                  ) else { continue }
            let item = prepared.item
            affected.append(item.id)
            if byHand {
                newPinned.append(item)
            } else {
                newLoose.append(item)
            }
            if prepared.needsAsync {
                if item.isGenericFile {
                    asyncFiles.append((item.id, std))
                } else {
                    asyncMedia.append((item.id, std))
                }
            }
        }

        var anyChanged = false
        for id in pinIDs {
            if let idx = itemIndexByID[id], !items[idx].kept {
                pin(id, quietly: true)
                anyChanged = true
            }
        }

        if !newPinned.isEmpty || !newLoose.isEmpty {
            var updated = items
            if hasFallingItems {
                updated.removeAll { $0.falling }
            }
            let currentKept = updated.prefix(while: \.kept).count
            if !newPinned.isEmpty {
                updated.insert(contentsOf: newPinned, at: currentKept)
            }
            if !newLoose.isEmpty {
                updated.append(contentsOf: newLoose)
            }
            let newIDs = Set(newPinned.map(\.id) + newLoose.map(\.id))
            var liveTotal = updated.reduce(0) { $0 + ($1.falling ? 0 : 1) }
            if liveTotal > maxItems {
                for item in updated where !item.falling && !item.kept && !item.held && !newIDs.contains(item.id) {
                    guard liveTotal > maxItems else { break }
                    // Overflow one item per newly dropped item beyond maxItems, preserving letGo semantics.
                    let copy = isCopy(item.url)
                    if (Self.trashesOverflow || copy), item.inInbox,
                       updated.contains(where: { $0.id == item.id }) {
                        // Commit current batch first so trash() operates on live items cleanly.
                        items = updated
                        letGo(item.id)
                        updated = items
                        liveTotal = liveCount
                        continue
                    }
                    if let idx = updated.firstIndex(where: { $0.id == item.id }) {
                        updated.remove(at: idx)
                        liveTotal -= 1
                    }
                }
            }
            items = updated
            scroll = 0
            anyChanged = true
            save()
        }

        if !asyncMedia.isEmpty || !asyncFiles.isEmpty {
            runAsyncThumbnailBatch(media: asyncMedia, files: asyncFiles, maxPixels: maxPixels)
        }
        if anyChanged && !quietly {
            play("Tink", volume: 0.35)
        }
        return affected
    }

    /// A password copied from a password manager hangs hidden for a while,
    /// then leaves the line by itself. One already hanging stays as it is,
    /// with its own time: copying it again does not keep it longer.
    @discardableResult
    func hangSecret(_ text: String, for seconds: TimeInterval) -> UUID? {
        if let hanging = items.first(where: { $0.secret == text && !$0.falling }) { return hanging.id }
        guard let thumb = secretCard() else { return nil }
        var item = Pegged(url: URL(fileURLWithPath: "/dev/null/password-\(UUID().uuidString)"), thumb: thumb)
        item.secret = text
        sweepFallen()
        items.append(item)
        scroll = 0
        if liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && $0.id != item.id }) {
            letGo(oldest.id)
        }
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.drop(id, quietly: true)
        }
        play("Tink", volume: 0.35)
        return id
    }

    /// Whether this is a hidden password, which only copies or leaves.
    func isSecret(_ id: UUID) -> Bool { items.first { $0.id == id }?.isSecret == true }

    /// The capture has reached the line: the real card takes over.
    func land(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].flying = false
    }

    /// Called just before a photo starts falling, so the fall can be drawn
    /// over the whole screen.
    var onFall: ((Pegged) -> Void)?

    /// Hold, from a photo's menu: the app takes it off the line.
    var onHold: ((UUID) -> Void)?
    /// A click on a held photo's faded trace: it comes back.
    var onHangBack: ((UUID) -> Void)?

    func drop(_ id: UUID, quietly: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == id }), !items[idx].falling else { return }
        if dragScroll?.sourceID == id { endDragScroll() }
        selectedIDs.remove(id)
        onFall?(items[idx])
        items[idx].falling = true
        hitRects[id] = nil
        save()
        if !quietly { play("Pop", volume: 0.25) }
        lastFall = Date()
    }

    /// When the last photo started falling. A fallen photo keeps its empty
    /// place while the pointer stays on the line, so the next cross stays
    /// under it while discarding several in a row.
    private var lastFall = Date.distantPast

    /// The pointer left the line: the gaps close, once the last photo has
    /// finished falling.
    func closeGaps() {
        guard items.contains(where: { $0.falling }),
              Date().timeIntervalSince(lastFall) >= 0.6 else { return }
        sweepFallen()
    }

    /// The fallen photos leave their places and the rest close up.
    func sweepFallen() {
        items.removeAll { $0.falling }
    }

    /// "Take everything down": every photo past the knot goes the way of its
    /// corner cross. What you hung by hand stays.
    func clear() {
        takeDown(items.filter { !$0.falling && !$0.kept && !$0.held })
    }

    /// The photos hung before (left) or after (right) this one.
    func neighbours(of id: UUID, toTheLeft: Bool) -> [Pegged] {
        let live = items.filter { !$0.falling }
        guard let i = live.firstIndex(where: { $0.id == id }) else { return [] }
        return (toTheLeft ? Array(live[..<i]) : Array(live[(i + 1)...])).filter { !$0.kept && !$0.held }
    }

    /// Takes down everything on one side of a photo. Each one goes the way
    /// of its own corner button: to the Trash from Tendedero's folder, and
    /// only off the line from anywhere else.
    func takeDown(_ id: UUID, toTheLeft: Bool) {
        takeDown(neighbours(of: id, toTheLeft: toTheLeft))
    }

    /// One after another, and only the first makes a sound. They are one
    /// step, so Put back brings them all back at once.
    private func takeDown(_ live: [Pegged]) {
        let step = UUID()
        for (n, item) in live.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(n)) { [weak self] in
                self?.discard(item.id, quietly: n > 0, step: step)
            }
        }
    }

    private var isPruning = false
    private var prunePending = false

    /// Photos whose file was deleted or moved away fall off by themselves.
    /// File-existence checks run off the main thread; only confirmed missing items drop on MainActor.
    func prune() {
        if isPruning {
            prunePending = true
            return
        }
        let candidates: [(UUID, String)] = items.compactMap { item in
            guard !item.falling && !item.isSecret else { return nil }
            return (item.id, item.url.path)
        }
        guard !candidates.isEmpty else { return }
        isPruning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let missing = candidates.compactMap { id, path in
                access(path, F_OK) != 0 ? id : nil
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isPruning = false
                    for id in missing {
                        if let idx = self.itemIndexByID[id], !self.items[idx].falling,
                           access(self.items[idx].url.path, F_OK) != 0 {
                            self.drop(id, quietly: true)
                        }
                    }
                    if self.prunePending {
                        self.prunePending = false
                        self.prune()
                    }
                }
            }
        }
    }

    // MARK: Choosing with the keyboard

    /// The photo the arrow keys rest on, while the line is down because you
    /// asked for it. Return copies it.
    @Published private(set) var keyboardID: UUID?
    /// Command is held while the keyboard has the line: each of the newest
    /// photos shows the number that copies it.
    @Published var showsNumbers = false

    /// What the arrows move through: everything on the line as it hangs,
    /// pinned photos included, left to right.
    private var keyboardOrder: [Pegged] { shown.filter { !$0.falling && !$0.held } }

    /// The highlighted photo, if it is still there to choose.
    var highlighted: UUID? {
        keyboardID.flatMap { id in keyboardOrder.contains { $0.id == id } ? id : nil }
    }

    /// The first press lands on the newest photo; the next ones move along,
    /// bringing older ones into view on a line that scrolls.
    func moveHighlight(by step: Int) {
        let order = keyboardOrder
        guard !order.isEmpty else { keyboardID = nil; NSSound.beep(); return }
        let next: Int
        if let id = highlighted, let i = order.firstIndex(where: { $0.id == id }) {
            next = i + step
            guard order.indices.contains(next) else { NSSound.beep(); return }
        } else {
            next = order.count - 1
        }
        keyboardID = order[next].id
        bringIntoView(order[next].id)
    }

    func clearHighlight() {
        keyboardID = nil
        showsNumbers = false
    }

    /// The photo Command and a number copies: 1 is the newest of the photos
    /// that come and go, 2 the one before, up to 9. Pinned ones always hang
    /// in the same place, at the left end, and are left to the arrows.
    func numbered(_ n: Int) -> UUID? {
        let loose = keyboardOrder.filter { !$0.kept }
        guard (1...9).contains(n), n <= loose.count else { return nil }
        return loose[loose.count - n].id
    }

    func number(of id: UUID) -> Int? {
        numberByID[id]
    }

    /// Scrolls just enough for a photo to hang whole in view.
    private func bringIntoView(_ id: UUID) {
        guard !isSearching, Line.keepOnLine != nil else { return }
        let all = shown
        guard all.count > visibleCount, let i = all.firstIndex(where: { $0.id == id }) else { return }
        let lead = Layout.anchorsPinned(pinnedLead, visible: visibleCount) ? pinnedLead : 0
        guard i >= lead else { return }
        // Measured from where the newest hangs: in view between there and
        // the first place past the pinned ones.
        let fromNewest = CGFloat(all.count - 1 - i) * Layout.spacing
        let room = CGFloat(visibleCount - 1 - lead) * Layout.spacing
        let most = CGFloat(max(0, items.count - visibleCount)) * Layout.spacing
        let next = min(most, max(0, fromNewest - room, min(scroll, fromNewest)))
        if next != scroll { scroll = next }
    }

    // MARK: Selecting photos

    /// A selection follows the line's order, not the order of the clicks.
    var selectedItems: [Pegged] { actionItems(Array(selectedIDs)) }

    private func actionItems(_ ids: [UUID]) -> [Pegged] {
        let ids = Set(ids)
        return items.filter { ids.contains($0.id) && !$0.falling && !$0.held && !$0.isSecret }
    }

    func toggleSelection(_ id: UUID) {
        guard !actionItems([id]).isEmpty else { return }
        if !selectedIDs.insert(id).inserted { selectedIDs.remove(id) }
    }

    func clearSelection() { selectedIDs.removeAll() }

    // MARK: Actions on photos

    func copy(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id && !$0.falling }) else { return }
        copyPhotos([item])
    }

    func copy(_ ids: [UUID]) {
        copyPhotos(actionItems(ids))
    }

    private func copyPhotos(_ photos: [Pegged]) {
        guard !photos.isEmpty else { return }
        if photos.count == 1, let secret = photos[0].secret {
            copySecret(secret)
            flashCopied(photos)
            return
        }
        putOnClipboard(photos.map(\.url))
        flashCopied(photos)
    }

    /// Back on the clipboard marked private again, as the password manager
    /// put it there, so no clipboard history keeps it, and as Tendedero's
    /// own, so it does not hang a second time.
    private func copySecret(_ text: String) {
        let pb = pasteboard
        ClipboardPhotoBatch.retire(for: pb)
        let entry = NSPasteboardItem()
        entry.setString(text, forType: .string)
        entry.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        entry.setData(Data(), forType: selfCopyType)
        pb.clearContents()
        pb.writeObjects([entry])
    }

    /// Clears the transient "Copied" badge immediately, e.g. when a double click opens the card.
    func clearCopiedFeedback() {
        copyGeneration += 1
        if !copiedIDs.isEmpty { copiedIDs = [] }
    }

    private func flashCopied(_ photos: [Pegged]) {
        copiedIDs = Set(photos.map(\.id))
        copyGeneration += 1
        let generation = copyGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copyGeneration == generation { self?.copiedIDs = [] }
        }
    }

    /// The path, written as a terminal writes a file dropped on it, so it
    /// pastes whole into a shell or a coding agent. Several go one after
    /// another, a space apart.
    func copyPath(_ ids: [UUID]) {
        let photos = actionItems(ids)
        guard !photos.isEmpty else { return }
        let pb = pasteboard
        ClipboardPhotoBatch.retire(for: pb)
        let entry = NSPasteboardItem()
        entry.setString(photos.map { shellEscaped($0.url.path) }.joined(separator: " "), forType: .string)
        // Tendedero's own, so the text is not hung as a note.
        entry.setData(Data(), forType: selfCopyType)
        pb.clearContents()
        pb.writeObjects([entry])
        flashCopied(photos)
    }

    private func shellEscaped(_ path: String) -> String {
        let special = Set(" \t\n\\'\"`$&|;<>()[]{}*?!#~")
        return path.reduce(into: "") { out, c in
            if special.contains(c) { out.append("\\") }
            out.append(c)
        }
    }

    /// The files last put on the clipboard, and the clipboard's change count
    /// right after. While the count is the same, nothing else has been copied.
    private var onClipboard: (urls: [URL], change: Int)?

    private func putOnClipboard(_ urls: [URL]) {
        let pb = pasteboard
        ClipboardPhotoBatch.retire(for: pb)

        // Several notes paste as one text, a blank line apart: most apps
        // paste only the first item of a copy.
        if urls.count > 1, urls.allSatisfy(isText) {
            let entry = NSPasteboardItem()
            let words = urls.compactMap { Note.cached($0).map { [$0.title, $0.body].filter { !$0.isEmpty }.joined(separator: "\n") } }
            entry.setString(words.joined(separator: "\n\n"), forType: .string)
            entry.setData(Data(), forType: selfCopyType)
            pb.clearContents()
            pb.writeObjects([entry])
            onClipboard = (urls, pb.changeCount)
            return
        }

        let batch = ClipboardPhotoBatch(folder: Self.clipboardCopies.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let entries = urls.enumerated().map { index, url in
            let entry = NSPasteboardItem()
            // A note is its words, styled and plain, marked as Tendedero's
            // own so it is not hung again.
            if isText(url) {
                if url.pathExtension.lowercased() == "rtf" {
                    let provider = ClipboardRTFProvider(url: url, batch: batch)
                    batch.add(provider)
                    entry.setDataProvider(provider, forTypes: [.rtf, .string])
                } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                    entry.setString(text, forType: .string)
                }
                entry.setData(Data(), forType: selfCopyType)
                return entry
            }
            if isRecording(url) {
                entry.setString(url.absoluteString, forType: .fileURL)
                return entry
            }
            if classify(url) == .file {
                entry.setString(url.absoluteString, forType: .fileURL)
                entry.setData(Data(), forType: selfCopyType)
                return entry
            }
            // Each photo registers lazy data providers so copying large PNG/JPG/HEIC
            // files never blocks the main thread on disk I/O or ImageIO encoding.
            let heic = isHEIC(url)
            let shareableFolder = heic ? batch.folder.appendingPathComponent("\(index)", isDirectory: true) : nil
            let provider = ClipboardPhotoProvider(url: url, isHEIC: heic, shareableFolder: shareableFolder, batch: batch)
            batch.add(provider)
            if heic {
                entry.setDataProvider(provider, forTypes: [.png, .fileURL])
            } else {
                entry.setString(url.absoluteString, forType: .fileURL)
                entry.setDataProvider(provider, forTypes: [.png])
            }
            return entry
        }

        if !batch.isEmpty {
            ClipboardPhotoBatch.register(batch, for: pb)
        }
        pb.clearContents()
        pb.writeObjects(entries)
        onClipboard = (urls, pb.changeCount)
        if !batch.isEmpty {
            batch.startPrewarm()
        }
    }

    /// Apps like Finder or a chat window paste the copied file rather than the
    /// picture. When the file moves after a copy, to the Trash or the Desktop,
    /// the clipboard follows it, or those apps would find nothing to paste.
    func clipboardFollows(_ url: URL, to moved: URL) {
        // A copied note is its words, which do not depend on the file: once
        // moved out of the notes folder it would go back as a bare file.
        guard !isText(url), let onClipboard, onClipboard.urls.contains(url),
              onClipboard.change == pasteboard.changeCount else { return }
        putOnClipboard(onClipboard.urls.map { $0 == url ? moved : $0 })
    }

    /// A double click: a copied link opens in the browser, anything else in
    /// its app. Clears any immediate single-click copy badge right away.
    func open(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        clearCopiedFeedback()
        if isText(item.url), let link = Note.cached(item.url)?.link {
            NSWorkspace.shared.open(link)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    /// The file itself, in its app. This is how a note is edited, a link
    /// included, so one turned into a link by an edit can be edited back.
    func openFile(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open(item.url)
    }

    /// Open With: in the app chosen from a photo's menu, this once.
    func open(_ id: UUID, with app: URL) {
        guard !isSecret(id), let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open([item.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func openLink(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), isText(item.url),
              let link = Note.cached(item.url)?.link else { return }
        NSWorkspace.shared.open(link)
    }

    func open(_ ids: [UUID]) {
        for item in actionItems(ids) { open(item.id) }
    }

    /// Pinned screenshots must be unpinned first, just as in their own menu.
    func canDiscard(_ ids: [UUID]) -> Bool {
        let photos = actionItems(ids)
        return !photos.isEmpty && photos.allSatisfy { !$0.kept || $0.byHand }
    }

    /// Several dropped on the Dock's Trash together: one step puts them all
    /// back.
    func trash(_ ids: [UUID]) {
        let step = UUID()
        for (n, id) in ids.enumerated() { trash(id, quietly: n > 0, step: step) }
    }

    func discard(_ ids: [UUID]) {
        guard canDiscard(ids) else { NSSound.beep(); return }
        let photos = actionItems(ids)
        let step = UUID()
        // Finish the whole action before an undo can run. New arrivals are
        // not part of this snapshot, and failed removals stay selected.
        for (n, item) in photos.enumerated() {
            discard(item.id, quietly: n > 0, step: step)
        }
    }

    func pin(_ ids: [UUID]) {
        let step = UUID()
        for (n, item) in actionItems(ids).filter({ !$0.kept }).enumerated() {
            pin(item.id, quietly: n > 0, step: step)
        }
    }

    func unpin(_ ids: [UUID]) {
        let step = UUID()
        // Each photo joins the front of the loose ones, so work backwards.
        for item in actionItems(ids).reversed() { unpin(item.id, step: step) }
    }

    func canSaveToDesktop(_ ids: [UUID]) -> Bool {
        actionItems(ids).contains { canSaveToDesktop($0.id) }
    }

    func canSaveToDesktop(_ id: UUID) -> Bool {
        isInInbox(id) || isOnDesktop(id)
    }

    func saveToDesktop(_ ids: [UUID]) {
        // Inbox files move; files already on the Desktop get another copy.
        let photos = actionItems(ids).filter { canSaveToDesktop($0.id) }
        guard !photos.isEmpty else { return }
        let step = UUID()
        for item in photos { saveToDesktop(item.id, step: step) }
    }

    /// Moves the file to the Trash and takes the photo off the line. When a
    /// drag ends on the Dock's Trash, macOS only reports it: deleting the file
    /// is the source app's job, as Finder does.
    ///
    /// `step` is what Put back brings it back with. Nil when the line lets
    /// a photo go by itself, which is not undone.
    @discardableResult
    func trash(_ id: UUID, quietly: Bool = false, step: UUID? = UUID()) -> Bool {
        guard !isSecret(id) else { return false }
        guard let item = items.first(where: { $0.id == id }) else { return false }
        let index = liveIndex(of: id)
        prepareThumbForRemoval(id)
        do {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashed)
            if let trashed { clipboardFollows(item.url, to: trashed as URL) }
            log.notice("Trashed \(item.url.lastPathComponent, privacy: .public)")
            if soundOn && !quietly { Line.trashSound?.play() }
            drop(id, quietly: true)
            if let step, let index {
                remember(TakenDown(url: item.url, index: index, trashed: trashed as URL?, kept: item.kept, byHand: item.byHand), in: step)
            }
            return true
        } catch {
            log.error("Could not trash \(item.url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            if !quietly { NSSound.beep() }
            return false
        }
    }

    private static let trashSound = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/drag to trash.aif",
        byReference: true)

    /// Whether the file lives in Tendedero's own folder. Those are discarded
    /// to the Trash, or the folder would fill up with forgotten screenshots.
    /// Files anywhere else, like the Desktop, stay where they are.
    func isInInbox(_ id: UUID) -> Bool {
        guard let idx = itemIndexByID[id] else { return false }
        return items[idx].inInbox
    }

    /// Whether taking the photo down sends its file to the Trash: one in
    /// Tendedero's folder, or a screenshot that came by itself into the folder
    /// you chose for screenshots. That folder holds files of your own too, so
    /// there it is only ever your hand that does it: the cross, Take down,
    /// Take everything down. A full line or a photo's time running out leaves
    /// the file where it is, and so does anything hung by hand.
    func trashesWhenTakenDown(_ id: UUID) -> Bool {
        guard let idx = itemIndexByID[id] else { return false }
        let item = items[idx]
        guard !item.isSecret else { return false }
        return item.inInbox || (!item.byHand && !item.droppedManually && item.kind != .file && item.inCustomFolder)
    }

    func isOnDesktop(_ id: UUID) -> Bool {
        guard let idx = itemIndexByID[id] else { return false }
        return items[idx].url.deletingLastPathComponent().standardizedFileURL == desktop.standardizedFileURL
    }

    /// What the button in a photo's top-left corner does.
    enum Corner {
        /// A file in Tendedero's folder, or a screenshot in the one you chose: to the Trash.
        case trash
        /// A file anywhere else, or hung by hand: off the line, file untouched.
        case hide
    }

    /// What the button in a photo's top-right corner does.
    enum PinAction {
        /// Pin to the kept section on the left.
        case pin
        /// Unpin back to the loose section.
        case unpin
    }

    func corner(of id: UUID) -> Corner? {
        guard let idx = itemIndexByID[id] else { return nil }
        return items[idx].corner
    }

    func pinAction(of id: UUID) -> PinAction? {
        guard let idx = itemIndexByID[id] else { return nil }
        return items[idx].pinAction
    }

    /// The button in the top-left corner.
    func pressCorner(_ id: UUID) {
        guard corner(of: id) != nil else { return }
        discard(id)
    }

    /// The button in the top-right corner.
    func pressPinCorner(_ id: UUID) {
        switch pinAction(of: id) {
        case .pin: pin(id)
        case .unpin: unpin(id)
        case nil: break
        }
    }

    /// The corner cross and "Take down" both end up here. A pinned photo is
    /// never sent to the Trash: it only leaves the line.
    func discard(_ id: UUID, quietly: Bool = false, step: UUID = UUID()) {
        if items.first(where: { $0.id == id })?.isSecret == true {
            drop(id, quietly: quietly)
        } else if trashesWhenTakenDown(id), items.first(where: { $0.id == id })?.kept == false {
            trash(id, quietly: quietly, step: step)
        } else if let item = items.first(where: { $0.id == id && !$0.falling }), let index = liveIndex(of: id) {
            drop(id, quietly: quietly)
            remember(TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, droppedManually: item.droppedManually), in: step)
        }
    }

    /// Whether the line holds more photos than fit and can scroll horizontally.
    var canScroll: Bool {
        Line.keepOnLine != nil && !isSearching && shown.count > visibleCount
    }

    /// Whether a left-drag starting on `id` can pan the line horizontally.
    func canDragScroll(_ id: UUID) -> Bool {
        guard canScroll,
              !(selectedIDs.contains(id) && selectedIDs.count > 1),
              let idx = itemIndexByID[id] else { return false }
        let item = items[idx]
        return !item.falling && !item.held && !item.flying
    }

    @discardableResult
    func beginDragScroll(sourceID: UUID? = nil) -> Bool {
        if let sourceID {
            guard canDragScroll(sourceID) else { return false }
        } else {
            guard canScroll else { return false }
        }
        dragScroll = DragScrollState(sourceID: sourceID)
        return true
    }

    func updateDragScroll(by delta: CGFloat) {
        guard isDragScrolling else { return }
        scroll(by: delta)
    }

    func endDragScroll() {
        guard dragScroll != nil else { return }
        dragScroll = nil
    }

    /// Moves along a line that holds more than fit, from a scroll gesture.
    func scroll(by delta: CGFloat) {
        guard canScroll else { return }
        let most = CGFloat(max(0, shown.count - visibleCount)) * Layout.spacing
        let next = min(most, max(0, scroll + delta))
        if next != scroll { scroll = next }
    }

    /// After Keep on line is lowered, the oldest photos past it go the way
    /// of a full line.
    func trim() {
        while liveCount > maxItems, let oldest = oldestLoose {
            letGo(oldest.id)
        }
        scroll = 0
    }

    /// Keep on line, For how long: photos that have been on the line longer
    /// leave it, as the oldest leaves a full line. Pinned and held ones stay.
    func expire(now: Date = Date()) {
        guard let minutes = Self.keepMinutes else { return }
        let limit = TimeInterval(minutes) * 60
        let old = items.filter { !$0.falling && !$0.kept && !$0.held && now.timeIntervalSince($0.hungAt) >= limit }
        guard !old.isEmpty else { return }
        old.forEach { letGo($0.id) }
        scroll = 0
    }

    /// The oldest photo falling off a full line. A screenshot leaves the line
    /// and its file stays where it is, unless the line is set to send
    /// Tendedero's own files to the Trash. A copied image or note always goes
    /// to the Trash, as before: what you copy can be private, and it would
    /// otherwise pile up in a folder you never see. If the Trash refuses one,
    /// it still leaves the line.
    func letGo(_ id: UUID) {
        let copy = items.first { $0.id == id }.map { isCopy($0.url) } ?? false
        if Self.trashesOverflow || copy, isInInbox(id), trash(id, quietly: true, step: nil) { return }
        drop(id, quietly: true)
    }

    /// Something Tendedero saved from the clipboard: a note, or a copied image
    /// in its own folder.
    private func isCopy(_ url: URL) -> Bool {
        NoteFolder.contains(url) || (url.lastPathComponent.hasPrefix("Clipboard ") && Inbox.isTemporaryFile(url))
    }

    /// An exported screenshot keeps its macOS tag. Desktop watchers must
    /// not mistake that saved file for a new capture, even after its undo expires.
    /// Identify the file too, so a later namesake is still picked up.
    struct DesktopSave: Equatable {
        let volume: UInt64
        let file: UInt64
        let created: Date?

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let volume = attributes[.systemNumber] as? NSNumber,
                  let file = attributes[.systemFileNumber] as? NSNumber else { return nil }
            self.volume = volume.uint64Value
            self.file = file.uint64Value
            created = attributes[.creationDate] as? Date
        }
    }

    var desktopSaves: [URL: DesktopSave] = [:]

    func isDesktopSave(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        guard let saved = desktopSaves[url] else { return false }
        guard DesktopSave(url) == saved else {
            desktopSaves[url] = nil
            return false
        }
        return true
    }

    /// Move an inbox screenshot to the Desktop, or save another copy of a
    /// file already there. Every destination gets a name that is still free.
    func saveToDesktop(_ id: UUID, step: UUID = UUID()) {
        guard !isSecret(id) else { return }
        guard canSaveToDesktop(id),
              let item = items.first(where: { $0.id == id && !$0.falling }),
              let index = liveIndex(of: id) else { return }
        let copying = !isInInbox(id)
        if !copying {
            prepareThumbForRemoval(id)
        }
        let target = uniqueURL(in: desktop, for: item.url.lastPathComponent)
        do {
            if copying {
                try FileManager.default.copyItem(at: item.url, to: target)
            } else {
                try FileManager.default.moveItem(at: item.url, to: target)
                clipboardFollows(item.url, to: target)
            }
            let identity = DesktopSave(target)
            desktopSaves[target.standardizedFileURL] = identity
            drop(id, quietly: true)
            remember(TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand,
                               moved: copying ? nil : target, copied: copying ? target : nil,
                               copyIdentity: copying ? identity : nil), in: step)
        } catch {
            log.error("Could not save to Desktop: \(error.localizedDescription, privacy: .public)")
            NSSound.beep()
        }
    }

    func uniqueURL(in folder: URL, for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// Long press: open the photo in the system Markup editor. Markup does
    /// not edit video, so a recording opens in the trimming editor instead.
    func markup(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if isText(item.url) {
            // Holding a note opens it to edit, as holding a photo marks it up.
            NSWorkspace.shared.open(item.url)
        } else if item.isRecording {
            Trim.shared.edit(item.url, size: item.thumb.size)
        } else if item.isGenericFile {
            NSWorkspace.shared.open(item.url)
        } else {
            Markup.shared.edit(item.url)
        }
    }

    /// After editing, the photo on the line shows the new version.
    func reloadThumbnail(for url: URL) {
        guard let i = items.firstIndex(where: { $0.url == url && !$0.falling }) else { return }
        FileThumbnail.invalidateMetadataCache(for: url)
        if items[i].isText {
            _ = Note.reload(url)
        }
        if items[i].isGenericFile {
            let maxPixels = Int(320 * Layout.size.scale)
            let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels)
            items[i].thumb = cached ?? FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
            items[i].hasContentThumbnail = cached != nil
            items[i].modified = Note.modificationDate(url)
            if !items[i].hasContentThumbnail {
                scheduleFileThumbnail(for: items[i].id, url: url, maxPixels: maxPixels)
                FileThumbnail.prefetchMetadataSubtitle(for: url)
            }
        } else if let thumb = makeThumbnail(url) {
            items[i].thumb = thumb
            items[i].modified = Note.modificationDate(url)
        } else {
            return
        }
        indexForSearch()
        rebuildShown()
    }

    /// Quick Look on this photo, with the rest of the line a key press away.
    func quickLook(_ id: UUID) {
        let live = items.filter { !$0.falling && !$0.isSecret }
        guard let index = live.firstIndex(where: { $0.id == id }) else { return }
        QuickLook.shared.show(live.map(\.url), at: index)
    }

    private var isRefreshingEdited = false
    private var refreshEditedPending = false

    /// A file edited in another app shows the new version, on the line and
    /// held in front of you: a note its new words, a screenshot saved over
    /// in Preview its new picture.
    /// The dates are read off the main thread: a photo may live on a network
    /// drive that is slow to answer. Only what changed is redrawn.
    func refreshEdited() {
        if isRefreshingEdited {
            refreshEditedPending = true
            return
        }
        // A note is compared with the words last read, a photo with its card.
        let known: [(URL, Date?, Bool)] = items.compactMap { item in
            guard !item.falling else { return nil }
            return (item.url, item.isText ? Note.peek(item.url)?.modified : item.modified, item.isText)
        }
        guard !known.isEmpty else { return }
        isRefreshingEdited = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let changed = known.compactMap { url, before, text -> URL? in
                guard let modified = Note.modificationDate(url) else { return nil }
                // A note not read yet has nothing to compare with.
                if text && before == nil { return nil }
                return modified != before ? url : nil
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isRefreshingEdited = false
                    for url in changed {
                        self.reloadThumbnail(for: url)
                        Held.reload(url)
                    }
                    if self.refreshEditedPending {
                        self.refreshEditedPending = false
                        self.refreshEdited()
                    }
                }
            }
        }
    }

    /// Resolves and caches the underlying bitmap/icon thumbnail before a file
    /// is moved or trashed so `onFall` can still render its falling card.
    private func prepareThumbForRemoval(_ id: UUID) {
        guard onFall != nil,
              let idx = itemIndexByID[id], idx < items.count,
              !items[idx].falling, !items[idx].flying else { return }
        let maxPixels = Int(320 * Layout.size.scale)
        let resolved = cacheUnderlyingThumb(at: idx, maxPixels: maxPixels)
        if items[idx].isGenericFile && !resolved.hasContent {
            _ = FileThumbnail.metadataSubtitle(for: items[idx].url)
        }
    }

    private func resolveUnderlyingThumb(for item: Pegged, maxPixels: Int) -> (thumb: NSImage, hasContent: Bool) {
        if item.isGenericFile {
            guard item.thumb.representations.isEmpty else {
                return (item.thumb, item.hasContentThumbnail)
            }
            if item.hasContentThumbnail, let cached = ThumbnailCache.load(for: item.url, maxPixels: maxPixels) {
                return (cached, true)
            }
            return (FileThumbnail.fallbackIcon(for: item.url, maxPixels: maxPixels), false)
        }
        if !item.thumb.representations.isEmpty {
            return (item.thumb, item.hasContentThumbnail)
        }
        if item.isText, let rendered = noteCard(item.url, maxPixels: maxPixels) {
            return (rendered, false)
        }
        if item.isSecret, let rendered = secretCard() {
            return (rendered, false)
        }
        if !item.isSecret,
           let decoded = ThumbnailCache.load(for: item.url, maxPixels: maxPixels)
            ?? makeThumbnail(item.url, maxPixels: maxPixels, syncCacheWrite: true) {
            return (decoded, true)
        }
        return (item.thumb, item.hasContentThumbnail)
    }

    @discardableResult
    private func cacheUnderlyingThumb(at idx: Int, maxPixels: Int) -> (thumb: NSImage, hasContent: Bool) {
        let current = items[idx]
        let resolved = resolveUnderlyingThumb(for: current, maxPixels: maxPixels)
        if current.thumb !== resolved.thumb || current.hasContentThumbnail != resolved.hasContent {
            items[idx].thumb = resolved.thumb
            items[idx].hasContentThumbnail = resolved.hasContent
            if !resolved.thumb.representations.isEmpty && (!current.isGenericFile || resolved.hasContent) {
                items[idx].needsAsyncThumb = false
            }
        }
        return resolved
    }

    /// Lazily resolves a real rasterized NSImage for notes or pending async items
    /// when needed for drag previews, falling cards, or fallback zoom.
    func resolvedThumb(for id: UUID) -> NSImage? {
        guard let idx = itemIndexByID[id] else { return nil }
        return resolvedThumb(for: items[idx])
    }

    func resolvedThumb(for item: Pegged) -> NSImage {
        let maxPixels = Int(320 * Layout.size.scale)
        let underlying: (thumb: NSImage, hasContent: Bool)
        if let idx = itemIndexByID[item.id], idx < items.count {
            underlying = cacheUnderlyingThumb(at: idx, maxPixels: maxPixels)
        } else {
            underlying = resolveUnderlyingThumb(for: item, maxPixels: maxPixels)
        }
        if item.isGenericFile {
            let targetSize = underlying.hasContent
                ? PeggedView.photoSize(for: underlying.thumb.size)
                : FileCardView.fallbackInnerSize
            if let rendered = fileCardImage(
                url: item.url,
                thumb: underlying.thumb,
                hasContentThumbnail: underlying.hasContent,
                size: targetSize,
                scale: Layout.size.scale * 2
            ) {
                return rendered
            }
        }
        return underlying.thumb
    }

    /// After a change of size, every photo is redrawn sharp at the new one.
    func reloadThumbnails() {
        let maxPixels = Int(320 * Layout.size.scale)
        var updated = items
        for i in updated.indices where !updated[i].falling {
            if updated[i].isSecret {
                if let thumb = secretCard() { updated[i].thumb = thumb }
            } else if updated[i].isText {
                if let size = noteCardSize(updated[i].url, maxPixels: maxPixels) {
                    updated[i].thumb = NSImage(size: size)
                }
            } else if updated[i].isGenericFile {
                if let cached = ThumbnailCache.load(for: updated[i].url, maxPixels: maxPixels) {
                    updated[i].thumb = cached
                    updated[i].hasContentThumbnail = true
                    updated[i].needsAsyncThumb = false
                } else {
                    updated[i].thumb = FileThumbnail.fallbackIcon(for: updated[i].url, maxPixels: maxPixels)
                    updated[i].hasContentThumbnail = false
                    updated[i].needsAsyncThumb = true
                }
            } else {
                updated[i].needsAsyncThumb = true
            }
        }
        items = updated
        startThumbnailPipeline(maxPixels: maxPixels)
    }

    func scheduleAsyncThumbnail(for id: UUID, url: URL, kind: PeggedKind, maxPixels: Int) {
        if kind == .file {
            scheduleFileThumbnail(for: id, url: url, maxPixels: maxPixels)
            FileThumbnail.prefetchMetadataSubtitle(for: url)
            return
        }
        Task { [weak self] in
            let image: NSImage? = await Task.detached(priority: .userInitiated) {
                makeThumbnail(url, maxPixels: maxPixels, syncCacheWrite: true)
            }.value
            guard let self, let image,
                  let idx = self.itemIndexByID[id],
                  !self.items[idx].falling else { return }
            self.items[idx].thumb = image
            self.items[idx].needsAsyncThumb = false
        }
    }

    func scheduleFileThumbnail(for id: UUID, url: URL, maxPixels: Int) {
        Task { [weak self] in
            guard let result = await FileThumbnail.generateQuickLookThumbnail(for: url, maxPixels: maxPixels),
                  result.isContentThumbnail else { return }
            await MainActor.run {
                guard let self,
                      let idx = self.itemIndexByID[id],
                      !self.items[idx].falling,
                      self.items[idx].standardizedPath == fastStandardizedPath(url) else { return }
                self.items[idx].thumb = result.image
                self.items[idx].hasContentThumbnail = true
                self.items[idx].needsAsyncThumb = false
            }
        }
    }

    func reveal(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func reveal(_ ids: [UUID]) {
        let urls = actionItems(ids).map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: Putting back

    /// A photo before an undoable action: its file, position, pin state,
    /// and where the file went if it was moved.
    struct TakenDown {
        var url: URL
        let index: Int
        let trashed: URL?
        var kept = false
        var byHand = false
        var droppedManually = false
        var moved: URL?
        var copied: URL?
        var copyIdentity: DesktopSave?
        var pinChange = false
    }

    /// What was taken down, the latest last. A step holds everything one
    /// action took down. Only kept while the app runs.
    var steps: [(id: UUID, photos: [TakenDown])] = []
    static let maxSteps = 20

    var canPutBack: Bool { !steps.isEmpty }
    /// Keeps undo reachable where a menu action just finished, even below
    /// the photo band or after the last photo has been taken down.
    var onUndoableAction: (() -> Void)?

    // MARK: Hanging by hand

    /// Kept photos hang left of the knot, the rest after it, each side in
    /// its own order.
    func keepKeptFirst() {
        let kept = items.filter { $0.kept && !$0.falling }
        if items.prefix(kept.count).map(\.id) != kept.map(\.id) {
            items = kept + items.filter { !($0.kept && !$0.falling) }
        }
    }

    /// Pin: the photo joins the kept ones at the left end of the line.
    func pin(_ id: UUID, quietly: Bool = false, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && !$0.kept && !$0.isSecret }),
              let index = liveIndex(of: id) else { return }
        var updated = items
        var item = updated.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = true
        let insertAt = updated.reduce(0) { $0 + (!$1.falling && $1.kept ? 1 : 0) }
        updated.insert(item, at: insertAt)
        items = updated
        save()
        remember(before, in: step)
        if !quietly { play("Tink", volume: 0.35) }
    }

    /// Unpin: it hangs loose again, first past the kept ones, so it is the
    /// next to fall from a full line.
    func unpin(_ id: UUID, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && $0.kept && !$0.byHand }),
              let index = liveIndex(of: id) else { return }
        var updated = items
        var item = updated.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = false
        let insertAt = updated.reduce(0) { $0 + (!$1.falling && $1.kept ? 1 : 0) }
        updated.insert(item, at: insertAt)
        items = updated
        save()
        remember(before, in: step)
    }

    /// An image hung from another app, with Hang on Tendedero. Like a
    /// photo from a watched folder, the line only shows the file where it
    /// is: taking it down leaves the file alone. What you hang yourself is
    /// pinned.
    @discardableResult
    func hangKept(_ url: URL) -> Bool {
        // Already on the line: it is pinned where it is.
        if let hanging = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL && !$0.falling }) {
            pin(hanging.id)
            return true
        }
        return hang(url, byHand: true) != nil
    }

    // MARK: Holding

    /// Off the line and into your hand, or back onto its clip.
    func setHeld(_ id: UUID, _ held: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling }) else { return }
        if held { selectedIDs.remove(id) }
        items[i].held = held
        if !held { items[i].flying = true }
    }

    // MARK: Breeze

    private var gustWork: DispatchWorkItem?

    /// Every so often a little wind moves the line. It is the detail that
    /// makes it feel like an object and not a widget. Tucked away, it rests:
    /// ordering the panel out does not stop SwiftUI's animation work.
    private func scheduleGust() {
        guard revealed, Date().timeIntervalSince(revealedAt) < 60 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revealed else { return }
            self.gustWork = nil
            if !self.items.isEmpty && self.draggingID == nil && !self.isDragScrolling { self.gust += 1 }
            self.scheduleGust()
        }
        gustWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 7...16), execute: work)
    }

    // MARK: Persistence

    let keptKey = "kept"
    let byHandKey = "byHand"
    let droppedManuallyKey = "droppedManually"
    /// When each photo came onto the line, by path, for For how long.
    let hungAtKey = "hungAt"

    // MARK: Helpers

    /// Starting a sound takes the audio system a frame or two, so it starts
    /// off the main thread, where it would hold up the photo it goes with.
    private static let sounds = DispatchQueue(label: "app.tendedero.sounds", qos: .userInitiated)

    func play(_ name: String, volume: Float) {
        guard soundOn, let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = volume
        Self.sounds.async { sound.play() }
    }

    /// Where the copies of HEIC photos wait, while they are on the
    /// clipboard or being dragged.
    nonisolated static func shareableCopies(_ kind: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Tendedero", isDirectory: true)
            .appendingPathComponent(kind, isDirectory: true)
    }
    nonisolated static var clipboardCopies: URL { shareableCopies("Copied") }

    /// The file a photo is handed to other apps as. Chrome, and the apps and
    /// web pages built on it, take the file over the picture and cannot show
    /// a HEIC, as the iPhone saves photos. So a HEIC photo goes as a JPEG
    /// with its own name, or as a PNG when it has see-through parts, as the
    /// iPhone itself shares one with what cannot open it. Any other photo
    /// goes as itself, and the photo on the line stays as it is.
    nonisolated static func shareable(_ url: URL, in place: URL) -> URL {
        guard isHEIC(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return url }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let clear = properties?[kCGImagePropertyHasAlpha] as? Bool == true
        let copy = place.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(clear ? "png" : "jpg")
        guard (try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)) != nil,
              let target = CGImageDestinationCreateWithURL(copy as CFURL, (clear ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil)
        else { return url }
        // From the source, so its orientation and the rest of what it says
        // about itself come along.
        CGImageDestinationAddImageFromSource(target, source, 0,
                                             clear ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? copy : url
    }

    nonisolated static func pngData(_ url: URL) -> Data? {
        if url.pathExtension.lowercased() == "png" { return try? Data(contentsOf: url) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(dest, source, 0, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

@inline(__always)
nonisolated func fastStandardizedPath(_ url: URL) -> String {
    let p = url.path
    if !p.contains("/./"), !p.contains("/../"), !p.contains("//"), (p.count <= 1 || !p.hasSuffix("/")),
       !p.hasSuffix("/."), !p.hasSuffix("/..") {
        return p
    }
    return url.standardizedFileURL.path
}

/// Screen recordings, as macOS saves them.
func isRecording(_ url: URL) -> Bool {
    ["mov", "mp4"].contains(url.pathExtension.lowercased())
}

/// High-efficiency images that must be exported as JPEG or PNG for clipboard
/// compatibility with apps that do not accept HEIC/HEIF directly.
func isHEIC(_ url: URL) -> Bool {
    ["heic", "heif"].contains(url.pathExtension.lowercased())
}

/// Copied text: plain text is saved as .txt, styled text as .rtf.
func isText(_ url: URL) -> Bool {
    ["txt", "rtf", "md"].contains(url.pathExtension.lowercased()) && NoteFolder.contains(url)
}

/// Text copied in dark mode carries dark backgrounds and light ink, which look
/// wrong on a white page. Dark backgrounds are dropped, light grey or white ink
/// goes back to the default, and light coloured ink is darkened to stay
/// readable. Bold, italic, fonts, links and light highlights are kept.
func lightPageStyled(_ source: NSAttributedString) -> NSAttributedString {
    lightPageEdits(source).map { lightPage(source, $0) } ?? source
}

private typealias LightPageEdit = (NSRange, NSAttributedString.Key, NSColor?)

/// The colours to change for a white page, or nil when there are none.
private func lightPageEdits(_ m: NSAttributedString) -> [LightPageEdit]? {
    let full = NSRange(location: 0, length: m.length)
    var edits: [LightPageEdit] = []
    m.enumerateAttribute(.backgroundColor, in: full) { v, r, _ in
        guard let c = v as? NSColor else { return }
        if let rgb = c.usingColorSpace(.deviceRGB), rgb.alphaComponent > 0.05, rgb.brightnessComponent >= 0.5 { return }
        edits.append((r, .backgroundColor, nil))
    }
    m.enumerateAttribute(.foregroundColor, in: full) { v, r, _ in
        guard let c = v as? NSColor else { return }
        guard let rgb = c.usingColorSpace(.deviceRGB) else { edits.append((r, .foregroundColor, nil)); return }
        if rgb.brightnessComponent <= 0.6 { return }
        if rgb.saturationComponent < 0.25 {
            edits.append((r, .foregroundColor, nil))
        } else {
            edits.append((r, .foregroundColor, NSColor(deviceHue: rgb.hueComponent, saturation: min(1, rgb.saturationComponent + 0.2),
                                                       brightness: 0.55, alpha: 1)))
        }
    }
    return edits.isEmpty ? nil : edits
}

private func lightPage(_ source: NSAttributedString, _ edits: [LightPageEdit]) -> NSAttributedString {
    let m = NSMutableAttributedString(attributedString: source)
    for (r, key, color) in edits {
        if let color { m.addAttribute(key, value: color, range: r) } else { m.removeAttribute(key, range: r) }
    }
    return m
}

/// RTF bytes cleaned for a white page together with the plain text extracted
/// in the same single `NSAttributedString` parse.
func prepareLightPageRTF(_ data: Data) -> (rtf: Data, plain: String?) {
    guard let a = NSAttributedString(rtf: data, documentAttributes: nil) else {
        return (data, nil)
    }
    let plain = a.string
    guard let edits = lightPageEdits(a) else {
        return (data, plain)
    }
    let clean = lightPage(a, edits)
    let cleanedData = (try? clean.data(from: NSRange(location: 0, length: clean.length),
                                       documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? data
    return (cleanedData, plain)
}

/// RTF bytes, cleaned as above. Bytes with nothing to clean are kept as they
/// came: reading RTF into the text system drops what it does not know, such
/// as footnotes from InDesign or Word.
func lightPageRTF(_ data: Data) -> Data {
    prepareLightPageRTF(data).rtf
}

/// Marks a pasteboard written by the line itself, so copying a note off the
/// line does not hang it again.
let selfCopyType = NSPasteboard.PasteboardType("app.tendedero.SelfCopy")

/// The default size covers a card at twice its size in points, as on a
/// Retina screen, and no more: every photo on the line keeps one in memory.
func makeThumbnail(_ url: URL, maxPixels: Int = Int(320 * Layout.size.scale), full: Bool = false, syncCacheWrite: Bool = false) -> NSImage? {
    if isText(url) { return MainActor.assumeIsolated { noteCard(url, maxPixels: maxPixels, full: full) } }
    if !full, let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
        return cached
    }
    if isRecording(url) {
        guard let cg = firstFrameCG(url, maxPixels: maxPixels) else { return nil }
        if !full, maxPixels <= 512 {
            if syncCacheWrite {
                return ThumbnailCache.saveSync(cg, for: url, maxPixels: maxPixels)
            }
            ThumbnailCache.saveAsync(cg, for: url, maxPixels: maxPixels)
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    if classify(url) == .file {
        guard access(url.path, F_OK) == 0 else { return nil }
        if let cached = ThumbnailCache.load(for: url, maxPixels: min(maxPixels, Int(320 * Layout.size.scale))) {
            return cached
        }
        return FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    if !full, maxPixels <= 512 {
        if syncCacheWrite {
            return ThumbnailCache.saveSync(cg, for: url, maxPixels: maxPixels)
        }
        ThumbnailCache.saveAsync(cg, for: url, maxPixels: maxPixels)
    }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

/// A recording shows its first frame.
private func firstFrameCG(_ url: URL, maxPixels: Int) -> CGImage? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
    return try? generator.copyCGImage(at: .zero, actualTime: nil)
}
