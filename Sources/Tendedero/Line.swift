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
    /// A screen recording rather than a screenshot.
    let isRecording: Bool
    /// A text note in NoteFolder rather than an image or recording.
    let isText: Bool
    /// Precomputed path ownership so corner/trash checks avoid repeated syscalls.
    var inInbox: Bool
    var inCustomFolder: Bool
    /// Whether this item still needs its decoded bitmap loaded asynchronously (images/videos during restore).
    var needsAsyncThumb: Bool = false

    init(url: URL, thumb: NSImage, needsAsyncThumb: Bool = false) {
        self.url = url
        self.thumb = thumb
        self.needsAsyncThumb = needsAsyncThumb
        self.isRecording = Tendedero.isRecording(url)
        self.isText = Tendedero.isText(url)
        self.inInbox = Inbox.isTemporaryFile(url) || NoteFolder.contains(url)
        self.inCustomFolder = Inbox.isInCustomFolder(url)
        modified = Note.modificationDate(url)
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

    var corner: Line.Corner {
        if kept { return byHand ? .hide : .unpin }
        if !isSecret && (inInbox || (!byHand && inCustomFolder)) { return .trash }
        return .hide
    }

    static func == (a: Pegged, b: Pegged) -> Bool {
        a.id == b.id && a.falling == b.falling && a.flying == b.flying && a.kept == b.kept
            && a.byHand == b.byHand && a.held == b.held && a.thumb === b.thumb
            && a.inInbox == b.inInbox && a.inCustomFolder == b.inCustomFolder
    }
}

/// The line itself: what hangs on it and what you can do with each item.
/// The files never move. The line is only a view onto them.
@MainActor
final class Line: ObservableObject {
    @Published private(set) var items: [Pegged] = [] {
        didSet { rebuildItemCaches() }
    }
    @Published private(set) var gust = 0
    @Published private(set) var copiedIDs: Set<UUID> = []
    @Published private(set) var selectedIDs: Set<UUID> = []
    private var copyGeneration = 0
    @Published var draggingID: UUID?
    @Published var pressedID: UUID?
    @Published private(set) var reorder: ReorderState?
    /// Incremented per item when an in-line reorder finishes so the card
    /// settles with a gentle clothespin sway.
    @Published private(set) var settleTokens: [UUID: UInt64] = [:]
    /// Whether the line has slid down into view.
    @Published var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            gustWork?.cancel()
            gustWork = nil
            if revealed { revealedAt = Date(); scheduleGust(); refreshEdited() }
        }
    }
    /// When the line last came down. The breeze blows for a minute after;
    /// a line kept down then hangs still, so it costs nothing while you work.
    private var revealedAt = Date.distantPast

    /// Card frames in window coordinates, reported by the views. The panel
    /// uses them to only catch clicks over photos and let the rest through.
    var hitRects: [UUID: CGRect] = [:] {
        didSet {
            if hitRects != oldValue {
                hitRectsVersion &+= 1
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

    /// A short time in the app's language: "30 seconds", "90 seconds",
    /// "5 minutes".
    nonisolated static func duration(seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds > 90 && seconds % 60 == 0 ? [.minute] : [.second]
        formatter.unitsStyle = .full
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(seconds)) ?? "\(seconds) s"
    }

    /// Minutes as days, hours and minutes, in the app's language: "1 day,
    /// 6 hours, 30 minutes".
    nonisolated static func duration(minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .full
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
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
    private var itemIndexByID: [UUID: Int] = [:]
    private var numberByID: [UUID: Int] = [:]
    private(set) var shownVersion: UInt64 = 0
    private(set) var keptVersion: UInt64 = 0
    private var lastShownIDs: [UUID] = []
    private var lastKeptStates: [Bool] = []
    /// Tracks cards that have already played (or skipped) their initial drop-in animation
    /// so viewport windowing never replays arrival animations when scrolling.
    private var arrivedIDs: Set<UUID> = []
    private var thumbnailTask: Task<Void, Never>?
    private var thumbnailContinuations: [CheckedContinuation<Void, Never>] = []
    private(set) var isLoadingThumbnails = false

    func waitForThumbnailsReady() async {
        guard isLoadingThumbnails else { return }
        await withCheckedContinuation { continuation in
            thumbnailContinuations.append(continuation)
        }
    }

    private func finishThumbnailLoading() {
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
        var hasFalling = false
        var countingLead = true
        var keptStates: [Bool] = []
        keptStates.reserveCapacity(items.count)
        for (i, item) in items.enumerated() {
            idxMap[item.id] = i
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
        if !arrivedIDs.isEmpty {
            arrivedIDs = arrivedIDs.filter { idxMap[$0] != nil }
        }
        if !settleTokens.isEmpty {
            settleTokens = settleTokens.filter { idxMap[$0.key] != nil }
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
        if isSearching { cancelReorder() }
        rebuildShown()
    }

    private func rebuildShown() {
        let filtered: [Pegged]
        if searchWords.isEmpty {
            filtered = items
        } else {
            let words = searchWords
            filtered = items.filter { $0.falling || search.matches($0.url, words) }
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

    private let storeKey = "pegged"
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
        search.update(items.filter { !$0.falling && !$0.isSecret }.map(\.url))
    }

    // MARK: Hanging and dropping

    @discardableResult
    func hang(_ url: URL, quietly: Bool = false, flying: Bool = false, byHand: Bool = false) -> UUID? {
        guard !items.contains(where: { $0.url == url && !$0.falling }) else { return nil }
        let thumb: NSImage
        if Tendedero.isText(url) {
            let maxPixels = Int(320 * Layout.size.scale)
            guard let size = noteCardSize(url, maxPixels: maxPixels) else { return nil }
            thumb = NSImage(size: size)
        } else {
            guard let loaded = makeThumbnail(url) else { return nil }
            thumb = loaded
        }
        var item = Pegged(url: url, thumb: thumb)
        item.flying = flying
        // Hung by hand, it is pinned from the start, among the pinned ones.
        item.kept = byHand
        item.byHand = byHand
        if flying { arrivedIDs.insert(item.id) }
        // The line moves anyway for a new photo, so the gaps close with it.
        sweepFallen()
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
        if !quietly { play("Tink", volume: 0.35) }
        return item.id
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
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].falling else { return }
        if reorder?.draggedID == id { cancelReorder() }
        guard let idx = items.firstIndex(where: { $0.id == id }), !items[idx].falling else { return }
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
    private func sweepFallen() {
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
                if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url) {
                    let data = lightPageRTF(data)
                    entry.setData(data, forType: .rtf)
                    if let plain = NSAttributedString(rtf: data, documentAttributes: nil)?.string {
                        entry.setString(plain, forType: .string)
                    }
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
    private func clipboardFollows(_ url: URL, to moved: URL) {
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
        return item.inInbox || (!item.byHand && item.inCustomFolder)
    }

    func isOnDesktop(_ id: UUID) -> Bool {
        guard let idx = itemIndexByID[id] else { return false }
        return items[idx].url.deletingLastPathComponent().standardizedFileURL == desktop.standardizedFileURL
    }

    /// What the button in a photo's corner does.
    enum Corner {
        /// A file in Tendedero's folder, or a screenshot in the one you chose: to the Trash.
        case trash
        /// A file anywhere else, or hung by hand: off the line, file untouched.
        case hide
        /// Pinned from the photos that come and go: back among them.
        case unpin
    }

    func corner(of id: UUID) -> Corner {
        guard let idx = itemIndexByID[id] else { return .hide }
        return items[idx].corner
    }

    /// The button in the corner.
    func pressCorner(_ id: UUID) {
        if corner(of: id) == .unpin { unpin(id) } else { discard(id) }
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
            remember(TakenDown(url: item.url, index: index, trashed: nil, kept: item.kept, byHand: item.byHand), in: step)
        }
    }

    /// Moves along a line that holds more than fit, from a scroll gesture.
    func scroll(by delta: CGFloat) {
        let most = CGFloat(max(0, items.count - visibleCount)) * Layout.spacing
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
    private func letGo(_ id: UUID) {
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
    private struct DesktopSave: Equatable {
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

    private var desktopSaves: [URL: DesktopSave] = [:]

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

    private func uniqueURL(in folder: URL, for name: String) -> URL {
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
        } else {
            Markup.shared.edit(item.url)
        }
    }

    /// After editing, the photo on the line shows the new version.
    func reloadThumbnail(for url: URL) {
        guard let i = items.firstIndex(where: { $0.url == url && !$0.falling }),
              let thumb = makeThumbnail(url) else { return }
        items[i].thumb = thumb
        items[i].modified = Note.modificationDate(url)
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

    /// Lazily resolves a real rasterized NSImage for notes or pending async items
    /// when needed for drag previews, falling cards, or fallback zoom.
    func resolvedThumb(for id: UUID) -> NSImage? {
        guard let idx = itemIndexByID[id] else { return nil }
        return resolvedThumb(for: items[idx])
    }

    func resolvedThumb(for item: Pegged) -> NSImage {
        if !item.thumb.representations.isEmpty { return item.thumb }
        let maxPixels = Int(320 * Layout.size.scale)
        if item.isText, let rendered = noteCard(item.url, maxPixels: maxPixels) {
            if let idx = itemIndexByID[item.id] {
                items[idx].thumb = rendered
            }
            return rendered
        }
        if !item.isSecret, let decoded = makeThumbnail(item.url, maxPixels: maxPixels) {
            if let idx = itemIndexByID[item.id] {
                items[idx].thumb = decoded
                items[idx].needsAsyncThumb = false
            }
            return decoded
        }
        return item.thumb
    }

    /// After a change of size, every photo is redrawn sharp at the new one.
    func reloadThumbnails() {
        let maxPixels = Int(320 * Layout.size.scale)
        for i in items.indices where !items[i].falling {
            if items[i].isSecret {
                if let thumb = secretCard() { items[i].thumb = thumb }
            } else if items[i].isText {
                if let size = noteCardSize(items[i].url, maxPixels: maxPixels) {
                    items[i].thumb = NSImage(size: size)
                }
            } else {
                items[i].needsAsyncThumb = true
            }
        }
        startThumbnailPipeline(maxPixels: maxPixels)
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

    // MARK: Reordering

    struct ReorderState: Equatable {
        let draggedID: UUID
        let originIndex: Int
        var currentIndex: Int
        let zoneKept: Bool
        let pointerOffsetX: CGFloat
        var windowX: CGFloat
        var windowY: CGFloat
        let startWindowY: CGFloat
        let panelWidth: CGFloat
        let snapshotOrder: [UUID]
    }

    func canReorder(_ id: UUID) -> Bool {
        guard !isSearching,
              !(selectedIDs.contains(id) && selectedIDs.count > 1),
              let idx = itemIndexByID[id] else { return false }
        let item = items[idx]
        return !item.falling && !item.held && !item.flying
    }

    func settleToken(for id: UUID) -> UInt64 {
        settleTokens[id] ?? 0
    }

    func reorderVisualX(fallback: CGFloat, width: CGFloat) -> CGFloat {
        guard let state = reorder else { return fallback }
        return clampedVisualX(windowX: state.windowX, pointerOffsetX: state.pointerOffsetX, width: width)
    }

    func reorderOffsetY(ropeY: CGFloat) -> CGFloat {
        guard let state = reorder else { return 0 }
        let deltaDown = state.startWindowY - state.windowY
        let minOffset = -min(8, max(0, ropeY - Layout.pinAbove))
        return min(24, max(minOffset, deltaDown * 0.35))
    }

    @discardableResult
    func beginReorder(
        _ id: UUID,
        atWindowX windowX: CGFloat,
        windowY: CGFloat,
        startWindowX: CGFloat? = nil,
        startWindowY: CGFloat? = nil,
        panelWidth: CGFloat
    ) -> Bool {
        guard canReorder(id) else { return false }
        if hasFallingItems { sweepFallen() }
        guard let originIndex = itemIndexByID[id] else { return false }
        let item = items[originIndex]
        let anchorX = startWindowX ?? windowX
        let anchorY = startWindowY ?? windowY
        let slotX = panelWidth > 0
            ? Layout.x(index: originIndex, count: items.count, width: panelWidth,
                       visible: visibleCount, scroll: scroll, pinned: pinnedLead)
            : anchorX
        let maxOffset = Layout.cardWidth
        let pointerOffsetX = min(maxOffset, max(-maxOffset, anchorX - slotX))
        reorder = ReorderState(
            draggedID: id,
            originIndex: originIndex,
            currentIndex: originIndex,
            zoneKept: item.kept,
            pointerOffsetX: pointerOffsetX,
            windowX: windowX,
            windowY: windowY,
            startWindowY: anchorY,
            panelWidth: panelWidth,
            snapshotOrder: items.map(\.id)
        )
        updateReorder(windowX: windowX, windowY: windowY, panelWidth: panelWidth)
        return true
    }

    @discardableResult
    func updateReorder(windowX: CGFloat, windowY: CGFloat, panelWidth: CGFloat) -> Bool {
        guard var state = reorder else { return false }
        guard !isSearching,
              let actualIndex = itemIndexByID[state.draggedID],
              !items[actualIndex].falling,
              !items[actualIndex].held,
              !items[actualIndex].flying,
              !(selectedIDs.contains(state.draggedID) && selectedIDs.count > 1) else {
            cancelReorder()
            return false
        }
        state.currentIndex = actualIndex
        state.windowX = windowX
        state.windowY = windowY
        reorder = state

        guard panelWidth > 0,
              let range = visibleZoneRange(kept: state.zoneKept, currentIndex: actualIndex, panelWidth: panelWidth),
              range.count > 1 else {
            return true
        }

        let count = items.count
        let pinned = pinnedLead
        let visualX = clampedVisualX(windowX: windowX, pointerOffsetX: state.pointerOffsetX, width: panelWidth)
        var target = actualIndex

        while target > range.lowerBound {
            let leftX = Layout.x(index: target - 1, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let currX = Layout.x(index: target, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let step = currX - leftX
            guard step > 1 else { break }
            let hysteresis = min(14, step * 0.14)
            let midpoint = (leftX + currX) / 2
            if visualX < midpoint - hysteresis {
                target -= 1
            } else {
                break
            }
        }

        while target < range.upperBound {
            let currX = Layout.x(index: target, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let rightX = Layout.x(index: target + 1, count: count, width: panelWidth,
                                  visible: visibleCount, scroll: scroll, pinned: pinned)
            let step = rightX - currX
            guard step > 1 else { break }
            let hysteresis = min(14, step * 0.14)
            let midpoint = (currX + rightX) / 2
            if visualX > midpoint + hysteresis {
                target += 1
            } else {
                break
            }
        }

        if target != actualIndex {
            let moved = items.remove(at: actualIndex)
            items.insert(moved, at: target)
            state.currentIndex = target
            reorder = state
        }
        return true
    }

    func commitReorder() {
        guard let state = reorder else { return }
        reorder = nil
        settleTokens[state.draggedID, default: 0] &+= 1
        guard let item = items.first(where: { $0.id == state.draggedID && !$0.falling }) else { return }
        let zoneLive = items.filter { !$0.falling && $0.kept == state.zoneKept }
        let liveZoneIDs = Set(zoneLive.map(\.id))
        let zoneSnapshot = state.snapshotOrder.filter { liveZoneIDs.contains($0) }
        guard let originInZone = zoneSnapshot.firstIndex(of: state.draggedID),
              let currentInZone = zoneLive.firstIndex(where: { $0.id == state.draggedID }),
              originInZone != currentInZone else { return }
        let keptCount = items.filter { !$0.falling && $0.kept }.count
        let undoIndex = item.kept ? originInZone : keptCount + originInZone
        remember(TakenDown(url: item.url, index: undoIndex, trashed: nil,
                           kept: item.kept, byHand: item.byHand,
                           itemID: item.id, reorderChange: true), in: UUID())
        if !item.isSecret { save() }
    }

    func cancelReorder() {
        guard let state = reorder else { return }
        reorder = nil
        let liveByID = Dictionary(uniqueKeysWithValues: items.filter { !$0.falling }.map { ($0.id, $0) })
        let snapshotSet = Set(state.snapshotOrder)
        var restored: [Pegged] = []
        restored.reserveCapacity(items.count)
        for id in state.snapshotOrder {
            if let item = liveByID[id] { restored.append(item) }
        }
        for item in items where !item.falling && !snapshotSet.contains(item.id) {
            restored.append(item)
        }
        let kept = restored.filter(\.kept)
        let loose = restored.filter { !$0.kept }
        let fallen = items.filter(\.falling)
        let finalItems = kept + loose + fallen
        if finalItems.map(\.id) != items.map(\.id) {
            items = finalItems
        }
    }

    private func clampedVisualX(windowX: CGFloat, pointerOffsetX: CGFloat, width: CGFloat) -> CGFloat {
        let raw = windowX - pointerOffsetX
        guard width > 0 else { return raw }
        let margin = min(Layout.cardWidth * 0.35, width * 0.25)
        return min(max(margin, width - margin), max(margin, raw))
    }

    private func visibleZoneRange(kept: Bool, currentIndex: Int, panelWidth: CGFloat) -> ClosedRange<Int>? {
        guard items.indices.contains(currentIndex) else { return nil }
        let zoneIndices = items.indices.filter { !items[$0].falling && items[$0].kept == kept }
        guard let low = zoneIndices.first, let high = zoneIndices.last else { return nil }
        let fullRange = low...high
        guard panelWidth > 0, Line.keepOnLine != nil, items.count > visibleCount else {
            return fullRange
        }
        let count = items.count
        let pinned = pinnedLead
        let pinnedStay = Layout.pinnedEdge(count: count, width: panelWidth, visible: visibleCount, pinned: pinned) != nil
        if kept && pinnedStay {
            return fullRange
        }
        let knotX: CGFloat? = {
            guard let last = items.lastIndex(where: { $0.kept && !$0.falling }) else { return nil }
            let xAt = { (i: Int) in
                Layout.x(index: i, count: count, width: panelWidth, visible: self.visibleCount, scroll: self.scroll, pinned: pinned)
            }
            if pinnedStay {
                return xAt(last) + Layout.spacing / 2
            }
            let next = last + 1 < count ? xAt(last + 1) : xAt(last) + Layout.spacing
            return (xAt(last) + next) / 2
        }()
        let lowerBound = (!kept && pinnedStay) ? (knotX ?? 0) : 0
        let halfCard = Layout.cardWidth / 2
        let visible = zoneIndices.filter { i in
            if i == currentIndex { return true }
            let x = Layout.x(index: i, count: count, width: panelWidth, visible: visibleCount, scroll: scroll, pinned: pinned)
            return x - halfCard >= lowerBound - 1 && x + halfCard <= panelWidth + 1
        }
        guard let vLow = visible.min(), let vHigh = visible.max() else {
            return currentIndex...currentIndex
        }
        return min(vLow, currentIndex)...max(vHigh, currentIndex)
    }

    // MARK: Putting back

    /// A photo before an undoable action: its file, position, pin state,
    /// and where the file went if it was moved.
    private struct TakenDown {
        var url: URL
        let index: Int
        let trashed: URL?
        var kept = false
        var byHand = false
        var moved: URL?
        var copied: URL?
        var copyIdentity: DesktopSave?
        var pinChange = false
        var itemID: UUID? = nil
        var reorderChange = false
    }

    /// What was taken down, the latest last. A step holds everything one
    /// action took down. Only kept while the app runs.
    private var steps: [(id: UUID, photos: [TakenDown])] = []
    private static let maxSteps = 20

    var canPutBack: Bool { !steps.isEmpty }
    /// Keeps undo reachable where a menu action just finished, even below
    /// the photo band or after the last photo has been taken down.
    var onUndoableAction: (() -> Void)?

    private func remember(_ photo: TakenDown, in step: UUID) {
        if let i = steps.lastIndex(where: { $0.id == step }) {
            steps[i].photos.append(photo)
        } else {
            steps.append((step, [photo]))
            if steps.count > Self.maxSteps { steps.removeFirst() }
            onUndoableAction?()
        }
    }

    /// Put back, or ⌘Z: restore the previous positions and pin states, and
    /// bring files back from the Trash or Desktop if they were moved.
    func putBack() {
        guard let step = steps.popLast() else { return }
        var back: Set<UUID> = []
        // The last one taken down goes back first, so each finds its place.
        for photo in step.photos.reversed() {
            if photo.reorderChange {
                let index = photo.itemID.flatMap { id in items.firstIndex(where: { $0.id == id && !$0.falling }) }
                    ?? items.firstIndex(where: { $0.url == photo.url && !$0.falling })
                guard let index else { continue }
                let item = items.remove(at: index)
                let live = items.filter { !$0.falling }
                let keptEnd = live.filter(\.kept).count
                let bounds = item.kept ? 0...keptEnd : keptEnd...live.count
                let targetIndex = min(bounds.upperBound, max(bounds.lowerBound, photo.index))
                insert(item, atLiveIndex: targetIndex)
                back.insert(item.id)
                continue
            }
            if photo.pinChange {
                guard let index = items.firstIndex(where: { $0.url == photo.url && !$0.falling }) else { continue }
                var item = items.remove(at: index)
                item.kept = photo.kept
                insert(item, atLiveIndex: photo.index)
                back.insert(item.id)
                continue
            }
            guard let url = restore(photo) else { continue }
            // A saved file may have been hung manually meanwhile. Remove
            // its card only if undo actually moved that file away.
            if let saved = photo.moved ?? photo.copied, !FileManager.default.fileExists(atPath: saved.path) {
                for item in items where item.url.standardizedFileURL == saved.standardizedFileURL && !item.falling {
                    drop(item.id, quietly: true)
                }
            }
            if let existing = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL && !$0.falling }) {
                back.insert(existing.id)
                continue
            }
            guard let thumb = makeThumbnail(url) else { continue }
            var item = Pegged(url: url, thumb: thumb)
            item.kept = photo.kept
            item.byHand = photo.byHand
            if let gap = items.firstIndex(where: { $0.falling && $0.url == photo.url }) {
                // Its empty place is still on the line: it hangs back there.
                items[gap] = item
            } else {
                insert(item, atLiveIndex: photo.index)
            }
            back.insert(item.id)
        }
        guard !back.isEmpty else {
            NSSound.beep()
            return
        }
        // As when something new hangs, a full line lets its oldest photo go,
        // never one that just came back or one you are holding.
        while liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && !back.contains($0.id) }) {
            letGo(oldest.id)
        }
        keepKeptFirst()
        if back.contains(where: { !isSecret($0) }) || !step.photos.allSatisfy(\.reorderChange) {
            save()
        }
        play("Tink", volume: 0.35)
    }

    private func insert(_ item: Pegged, atLiveIndex index: Int) {
        let live = items.filter { !$0.falling }
        if index < live.count, let i = items.firstIndex(where: { $0.id == live[index].id }) {
            items.insert(item, at: i)
        } else {
            items.append(item)
        }
    }

    /// The photo's file, where it was before. Nil when it is gone: the Trash
    /// was emptied, or the file was moved or deleted since.
    private func restore(_ photo: TakenDown) -> URL? {
        if let copied = photo.copied {
            // The original never moved. Undo removes only the copy we
            // created, not a different file later using that destination.
            if let identity = photo.copyIdentity, DesktopSave(copied) == identity {
                do {
                    var trashed: NSURL?
                    try FileManager.default.trashItem(at: copied, resultingItemURL: &trashed)
                    if let trashed { clipboardFollows(copied, to: trashed as URL) }
                    desktopSaves[copied.standardizedFileURL] = nil
                } catch {
                    log.error("Could not undo Desktop copy: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
            return FileManager.default.fileExists(atPath: photo.url.path) ? photo.url : nil
        }
        guard let moved = photo.moved ?? photo.trashed else {
            return FileManager.default.fileExists(atPath: photo.url.path) ? photo.url : nil
        }
        let url = uniqueURL(in: photo.url.deletingLastPathComponent(), for: photo.url.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: moved, to: url)
            desktopSaves[moved.standardizedFileURL] = nil
            clipboardFollows(moved, to: url)
            // A newer namesake may force a different filename. Earlier
            // actions, such as pinning this photo, must follow that name.
            if url != photo.url {
                for step in steps.indices {
                    for i in steps[step].photos.indices where steps[step].photos[i].url == photo.url {
                        steps[step].photos[i].url = url
                    }
                }
            }
            log.notice("Put back \(url.lastPathComponent, privacy: .public)")
            return url
        } catch {
            log.error("Could not put back \(moved.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Where a photo hangs, counting only the photos still on the line.
    private func liveIndex(of id: UUID) -> Int? {
        items.filter { !$0.falling }.firstIndex { $0.id == id }
    }

    // MARK: Hanging by hand

    /// Kept photos hang left of the knot, the rest after it, each side in
    /// its own order.
    private func keepKeptFirst() {
        let kept = items.filter { $0.kept && !$0.falling }
        if items.prefix(kept.count).map(\.id) != kept.map(\.id) {
            items = kept + items.filter { !($0.kept && !$0.falling) }
        }
    }

    /// Pin: the photo joins the kept ones at the left end of the line.
    func pin(_ id: UUID, quietly: Bool = false, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && !$0.kept && !$0.isSecret }),
              let index = liveIndex(of: id) else { return }
        var item = items.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = true
        items.insert(item, at: keptCount)
        save()
        remember(before, in: step)
        if !quietly { play("Tink", volume: 0.35) }
    }

    /// Unpin: it hangs loose again, first past the kept ones, so it is the
    /// next to fall from a full line.
    func unpin(_ id: UUID, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && $0.kept && !$0.byHand }),
              let index = liveIndex(of: id) else { return }
        var item = items.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = false
        items.insert(item, at: keptCount)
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
            if !self.items.isEmpty && self.draggingID == nil && self.reorder == nil { self.gust += 1 }
            self.scheduleGust()
        }
        gustWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 7...16), execute: work)
    }

    // MARK: Persistence

    private let keptKey = "kept"
    private let byHandKey = "byHand"
    /// When each photo came onto the line, by path, for For how long.
    private let hungAtKey = "hungAt"

    private func save() {
        // A password is never written anywhere.
        let live = items.filter { !$0.falling && !$0.isSecret }
        search.update(live.map(\.url))
        UserDefaults.standard.set(live.map(\.url.path), forKey: storeKey)
        UserDefaults.standard.set(live.filter(\.kept).map(\.url.path), forKey: keptKey)
        UserDefaults.standard.set(live.filter(\.byHand).map(\.url.path), forKey: byHandKey)
        UserDefaults.standard.set(Dictionary(live.map { ($0.url.path, $0.hungAt) }, uniquingKeysWith: { a, _ in a }),
                                  forKey: hungAtKey)
    }

    /// Everything comes back as it was. This runs before the line knows its
    /// screen, so the capacity is still the default one: hanging through
    /// `hang` would let photos fall off a wide screen's line at every launch.
    private func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: storeKey) ?? []
        let kept = Set(UserDefaults.standard.stringArray(forKey: keptKey) ?? [])
        let byHand = Set(UserDefaults.standard.stringArray(forKey: byHandKey) ?? [])
        // A photo from before For how long existed counts from now, so no
        // line empties all at once on updating.
        let hungAt = UserDefaults.standard.dictionary(forKey: hungAtKey) as? [String: Date] ?? [:]
        let maxPixels = Int(320 * Layout.size.scale)
        var restored: [Pegged] = []
        var seenURLs: Set<URL> = []
        restored.reserveCapacity(paths.count)
        for path in paths where access(path, F_OK) == 0 {
            let url = URL(fileURLWithPath: path)
            guard seenURLs.insert(url).inserted else { continue }
            let thumb: NSImage
            let needsAsync: Bool
            if Tendedero.isText(url) {
                guard let size = noteCardSize(url, maxPixels: maxPixels) else { continue }
                thumb = NSImage(size: size)
                needsAsync = false
            } else if Tendedero.isRecording(url) {
                let size = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels)
                    ?? CGSize(width: CGFloat(maxPixels), height: max(1, (CGFloat(maxPixels) * 9.0 / 16.0).rounded()))
                thumb = NSImage(size: size)
                needsAsync = true
            } else {
                guard let size = ThumbnailCache.imagePixelSize(url, maxPixels: maxPixels) else { continue }
                thumb = NSImage(size: size)
                needsAsync = true
            }
            var item = Pegged(url: url, thumb: thumb, needsAsyncThumb: needsAsync)
            item.byHand = byHand.contains(path)
            item.kept = kept.contains(path) || item.byHand
            if let date = hungAt[path] { item.hungAt = date }
            arrivedIDs.insert(item.id)
            restored.append(item)
        }
        let keptItems = restored.filter { $0.kept && !$0.falling }
        if restored.prefix(keptItems.count).map(\.id) != keptItems.map(\.id) {
            restored = keptItems + restored.filter { !($0.kept && !$0.falling) }
        }
        items = restored
        startThumbnailPipeline(maxPixels: maxPixels)
    }

    private func startThumbnailPipeline(maxPixels: Int) {
        thumbnailTask?.cancel()
        var priorityWork: [(UUID, URL)] = []
        var backgroundWork: [(UUID, URL)] = []
        let count = items.count
        let tailStart = max(0, count - visibleCount)
        for (idx, item) in items.enumerated() where item.needsAsyncThumb && !item.falling && !item.isSecret {
            if item.kept || idx >= tailStart {
                priorityWork.append((item.id, item.url))
            } else {
                backgroundWork.append((item.id, item.url))
            }
        }
        guard !priorityWork.isEmpty || !backgroundWork.isEmpty else {
            finishThumbnailLoading()
            return
        }
        isLoadingThumbnails = true
        thumbnailTask = Task { [weak self] in
            if !priorityWork.isEmpty {
                let decoded = await Self.decodeBatch(priorityWork, maxPixels: maxPixels)
                guard !Task.isCancelled, let self else { return }
                self.applyDecodedThumbnails(decoded)
            }
            if !backgroundWork.isEmpty {
                let decoded = await Self.decodeBatch(backgroundWork, maxPixels: maxPixels)
                guard !Task.isCancelled, let self else { return }
                self.applyDecodedThumbnails(decoded)
            }
            guard !Task.isCancelled, let self else { return }
            self.finishThumbnailLoading()
        }
    }

    private func applyDecodedThumbnails(_ decoded: [(UUID, NSImage)]) {
        guard !decoded.isEmpty else { return }
        for (id, image) in decoded {
            guard let idx = itemIndexByID[id] else { continue }
            items[idx].thumb = image
            items[idx].needsAsyncThumb = false
        }
    }

    nonisolated private static func decodeBatch(_ batch: [(UUID, URL)], maxPixels: Int) async -> [(UUID, NSImage)] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let results = UnsafeMutableBufferPointer<(UUID, NSImage)?>.allocate(capacity: batch.count)
                results.initialize(repeating: nil)
                DispatchQueue.concurrentPerform(iterations: batch.count) { i in
                    let (id, url) = batch[i]
                    if let image = makeThumbnail(url, maxPixels: maxPixels, syncCacheWrite: true) {
                        results[i] = (id, image)
                    }
                }
                let compacted = results.compactMap { $0 }
                results.deinitialize()
                results.deallocate()
                continuation.resume(returning: compacted)
            }
        }
    }

    // MARK: Helpers

    /// Starting a sound takes the audio system a frame or two, so it starts
    /// off the main thread, where it would hold up the photo it goes with.
    private static let sounds = DispatchQueue(label: "app.tendedero.sounds", qos: .userInitiated)

    private func play(_ name: String, volume: Float) {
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

/// Coordinates lazy pasteboard data providers, background prewarming, memory TTL,
/// and per-batch temporary HEIC directory cleanup for one clipboard write.
final class ClipboardPhotoBatch: @unchecked Sendable {
    private static let ttlLock = OSAllocatedUnfairLock<TimeInterval>(initialState: 30)
    static var memoryCacheTTL: TimeInterval {
        get { ttlLock.withLock { $0 } }
        set { ttlLock.withLock { $0 = newValue } }
    }
    private static let prewarmQueue = DispatchQueue(label: "app.tendedero.clipboard-prewarm", qos: .userInitiated)
    private static let cleanupQueue = DispatchQueue(label: "app.tendedero.clipboard-cleanup", qos: .utility)
    private static let activeLock = OSAllocatedUnfairLock<[ObjectIdentifier: ClipboardPhotoBatch]>(initialState: [:])
    private static let orphanSweepDone = OSAllocatedUnfairLock(initialState: false)

    let folder: URL
    private var providers: [ClipboardPhotoProvider] = []
    private let prewarmGroup = DispatchGroup()
    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var cancelled = false
        var cleanupScheduled = false
    }

    init(folder: URL) {
        self.folder = folder
    }

    var isEmpty: Bool { providers.isEmpty }

    func add(_ provider: ClipboardPhotoProvider) {
        providers.append(provider)
    }

    static func register(_ batch: ClipboardPhotoBatch, for pasteboard: NSPasteboard) {
        let key = ObjectIdentifier(pasteboard)
        let previous = activeLock.withLock { map -> ClipboardPhotoBatch? in
            let old = map[key]
            map[key] = batch
            return old
        }
        previous?.cancelAndCleanup()
        sweepOrphansIfNeeded()
    }

    static func retire(for pasteboard: NSPasteboard) {
        let key = ObjectIdentifier(pasteboard)
        let previous = activeLock.withLock { map in
            map.removeValue(forKey: key)
        }
        previous?.cancelAndCleanup()
    }

    func providerFinished(_ provider: ClipboardPhotoProvider, on pasteboard: NSPasteboard?) {
        // Never query pasteboard.changeCount here: AppKit may invoke this callback
        // synchronously from inside -[NSPasteboard changeCount] -> handleOwnershipChange.
        if provider.allTypesProvided {
            // This item's representations were all materialized while the batch may still
            // own the clipboard; free this provider's RAM but keep siblings & disk files.
            provider.cancel()
            return
        }
        if let pasteboard {
            let key = ObjectIdentifier(pasteboard)
            Self.activeLock.withLock { map in
                if map[key] === self {
                    map.removeValue(forKey: key)
                }
            }
        }
        cancelAndCleanup()
    }

    func startPrewarm() {
        let items = providers
        guard !items.isEmpty else { return }
        let group = prewarmGroup
        group.enter()
        Self.prewarmQueue.async { [weak self] in
            defer { group.leave() }
            for provider in items {
                guard let self, !self.isCancelled else { break }
                provider.prewarm()
            }
        }
    }

    private var isCancelled: Bool {
        stateLock.withLock { $0.cancelled }
    }

    func cancelAndCleanup() {
        let shouldSchedule = stateLock.withLock { state -> Bool in
            state.cancelled = true
            guard !state.cleanupScheduled else { return false }
            state.cleanupScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        for provider in providers {
            provider.cancel()
        }
        let targetFolder = folder
        prewarmGroup.notify(queue: Self.cleanupQueue) {
            try? FileManager.default.removeItem(at: targetFolder)
        }
    }

    private static func sweepOrphansIfNeeded() {
        let shouldRun = orphanSweepDone.withLock { done -> Bool in
            guard !done else { return false }
            done = true
            return true
        }
        guard shouldRun else { return }
        cleanupQueue.async {
            let root = Line.clipboardCopies
            let fm = FileManager.default
            guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: []) else {
                return
            }
            let activeFolders = Set(activeLock.withLock { Array($0.values).map { $0.folder.standardizedFileURL } })
            let cutoff = Date().addingTimeInterval(-600)
            for child in children {
                if activeFolders.contains(child.standardizedFileURL) { continue }
                let mtime = (try? child.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mtime < cutoff {
                    try? fm.removeItem(at: child)
                }
            }
        }
    }
}

/// Thread-safe lazy pasteboard provider for one copied photo. Coalesces in-flight
/// prewarm work with on-demand paste reads and evicts cached PNG bytes after TTL.
final class ClipboardPhotoProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let url: URL
    private let isHEIC: Bool
    private let shareableFolder: URL?
    private weak var batch: ClipboardPhotoBatch?
    private let pngWork = CachedWork<Data>()
    private let fileWork = CachedWork<URL>()
    private let providedTypesLock = OSAllocatedUnfairLock<Set<NSPasteboard.PasteboardType>>(initialState: [])

    init(url: URL, isHEIC: Bool, shareableFolder: URL?, batch: ClipboardPhotoBatch) {
        self.url = url
        self.isHEIC = isHEIC
        self.shareableFolder = shareableFolder
        self.batch = batch
    }

    var allTypesProvided: Bool {
        let expected = isHEIC ? 2 : 1
        return providedTypesLock.withLock { $0.count >= expected }
    }

    func prewarm() {
        if isHEIC, let folder = shareableFolder {
            _ = fileWork.resolve(forPrewarm: true) {
                Line.shareable(self.url, in: folder)
            }
        }
        _ = resolvePNG(forPrewarm: true)
    }

    func cancel() {
        pngWork.cancel()
        fileWork.cancel()
    }

    private func resolvePNG(forPrewarm: Bool) -> Data? {
        pngWork.resolve(forPrewarm: forPrewarm, onCache: { [weak self] token in
            self?.schedulePNGEviction(token: token)
        }) {
            Line.pngData(self.url)
        }
    }

    private func schedulePNGEviction(token: UInt64) {
        let ttl = ClipboardPhotoBatch.memoryCacheTTL
        guard ttl > 0 else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + ttl) { [weak self] in
            self?.pngWork.evict(token: token)
        }
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .png {
            providedTypesLock.withLock { _ = $0.insert(type) }
            if let data = resolvePNG(forPrewarm: false) {
                item.setData(data, forType: .png)
            }
            return
        }
        if type == .fileURL, isHEIC, let folder = shareableFolder {
            providedTypesLock.withLock { _ = $0.insert(type) }
            if let file = fileWork.resolve(forPrewarm: false, compute: {
                Line.shareable(self.url, in: folder)
            }) {
                item.setString(file.absoluteString, forType: .fileURL)
            }
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        batch?.providerFinished(self, on: pasteboard)
    }
}

/// Single-flight work cell that coalesces concurrent callers onto one computation,
/// caches its result, supports token-guarded TTL eviction, and resets cleanly on cancel.
private final class CachedWork<Value>: @unchecked Sendable {
    private enum State {
        case idle
        case inFlight(DispatchGroup)
        case ready(value: Value, token: UInt64)
    }

    private struct Storage {
        var state: State = .idle
        var nextToken: UInt64 = 0
        var cancelled = false
    }

    private enum ResolveAction {
        case returnValue(Value)
        case wait(DispatchGroup)
        case compute(DispatchGroup)
        case returnNil
    }

    private let lock = OSAllocatedUnfairLock(initialState: Storage())

    func resolve(forPrewarm: Bool, onCache: ((UInt64) -> Void)? = nil, compute: () -> Value?) -> Value? {
        while true {
            let action: ResolveAction = lock.withLock { storage in
                if storage.cancelled { return .returnNil }
                switch storage.state {
                case .ready(let value, _):
                    return .returnValue(value)
                case .inFlight(let group):
                    return forPrewarm ? .returnNil : .wait(group)
                case .idle:
                    let group = DispatchGroup()
                    group.enter()
                    storage.state = .inFlight(group)
                    return .compute(group)
                }
            }

            switch action {
            case .returnValue(let value):
                return value
            case .returnNil:
                return nil
            case .wait(let group):
                group.wait()
                continue
            case .compute(let group):
                let computed = compute()
                let result: (value: Value?, token: UInt64?) = lock.withLock { storage in
                    if storage.cancelled {
                        storage.state = .idle
                        return (nil, nil)
                    }
                    if let computed {
                        storage.nextToken &+= 1
                        let token = storage.nextToken
                        storage.state = .ready(value: computed, token: token)
                        return (computed, token)
                    } else {
                        storage.state = .idle
                        return (nil, nil)
                    }
                }
                group.leave()
                if let token = result.token {
                    onCache?(token)
                }
                return result.value
            }
        }
    }

    func evict(token: UInt64) {
        lock.withLock { storage in
            if case .ready(_, let currentToken) = storage.state, currentToken == token {
                storage.state = .idle
            }
        }
    }

    func cancel() {
        lock.withLock { storage in
            storage.cancelled = true
            if case .ready = storage.state {
                storage.state = .idle
            }
        }
    }
}

/// Pre-decoded disk thumbnail and size cache under the user's Caches directory.
/// Respects CFFIXED_USER_HOME / HOME in isolated test sandboxes.
enum ThumbnailCache {
    nonisolated private static let magic: UInt32 = 0x54484D31 // "THM1"
    nonisolated private static let maxCachedPixelEdge = 512
    nonisolated private static let maxCacheBytes: Int64 = 64 * 1024 * 1024
    nonisolated private static let targetCacheBytes: Int64 = 48 * 1024 * 1024
    nonisolated private static let maxCacheAge: TimeInterval = 30 * 24 * 60 * 60
    nonisolated private static let activeFileGrace: TimeInterval = 60
    nonisolated private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    nonisolated private static let bgraBitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    nonisolated private static let writeQueue = DispatchQueue(label: "app.tendedero.thumb-cache-write", qos: .utility)
    nonisolated private static let cleanupQueue = DispatchQueue(label: "app.tendedero.thumb-cache-cleanup", qos: .background)
    nonisolated private static let cleanupScheduled = OSAllocatedUnfairLock(initialState: false)

    nonisolated private static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Tendedero", isDirectory: true)
            .appendingPathComponent("ThumbCache", isDirectory: true)
    }

    nonisolated private static let dirReady: Bool = {
        (try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)) != nil
    }()

    nonisolated private static func fileKey(for url: URL, maxPixels: Int) -> String? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let input = "\(url.path)|\(st.st_mtimespec.tv_sec)|\(st.st_mtimespec.tv_nsec)|\(st.st_size)|\(maxPixels)"
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x84222325cbf29ce4
        for byte in input.utf8 {
            h1 ^= UInt64(byte)
            h1 &*= 0x100000001b3
            h2 &*= 0x100000001b3
            h2 ^= UInt64(byte)
        }
        return String(format: "%016llx%016llx", h1, h2)
    }

    nonisolated static func imagePixelSize(_ url: URL, maxPixels: Int) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let rawH = props[kCGImagePropertyPixelHeight] as? CGFloat,
              rawW > 0, rawH > 0 else { return nil }
        let swapped: Bool
        if let orientation = props[kCGImagePropertyOrientation] as? UInt32, (5...8).contains(orientation) {
            swapped = true
        } else {
            swapped = false
        }
        let w = swapped ? rawH : rawW
        let h = swapped ? rawW : rawH
        let scale = min(1, CGFloat(maxPixels) / max(w, h))
        return CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
    }

    nonisolated static func cachedSize(for url: URL, maxPixels: Int) -> CGSize? {
        guard let key = fileKey(for: url, maxPixels: maxPixels) else { return nil }
        let file = cacheDir.appendingPathComponent("\(key).size")
        guard let data = try? Data(contentsOf: file), data.count == MemoryLayout<Double>.size * 2 else { return nil }
        let w = data.withUnsafeBytes { $0.load(fromByteOffset: 0, as: Double.self) }
        let h = data.withUnsafeBytes { $0.load(fromByteOffset: MemoryLayout<Double>.size, as: Double.self) }
        guard w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }

    nonisolated static func saveSize(_ size: CGSize, for url: URL, maxPixels: Int) {
        guard dirReady, let key = fileKey(for: url, maxPixels: maxPixels) else { return }
        let file = cacheDir.appendingPathComponent("\(key).size")
        var values = (Double(size.width), Double(size.height))
        let data = withUnsafeBytes(of: &values) { Data($0) }
        try? data.write(to: file, options: .atomic)
    }

    nonisolated static func load(for url: URL, maxPixels: Int) -> NSImage? {
        guard maxPixels <= maxCachedPixelEdge,
              let key = fileKey(for: url, maxPixels: maxPixels) else { return nil }
        let file = cacheDir.appendingPathComponent("\(key).thumb")
        guard let data = try? Data(contentsOf: file), data.count > 16 else { return nil }
        let (magicVal, width, height, bytesPerRow) = data.withUnsafeBytes { ptr -> (UInt32, Int, Int, Int) in
            let m = ptr.load(fromByteOffset: 0, as: UInt32.self)
            let w = Int(ptr.load(fromByteOffset: 4, as: UInt32.self))
            let h = Int(ptr.load(fromByteOffset: 8, as: UInt32.self))
            let bpr = Int(ptr.load(fromByteOffset: 12, as: UInt32.self))
            return (m, w, h, bpr)
        }
        guard magicVal == magic,
              width > 0, width <= maxCachedPixelEdge,
              height > 0, height <= maxCachedPixelEdge,
              bytesPerRow == width * 4,
              data.count == 16 + height * bytesPerRow else { return nil }
        let pixelData = data.subdata(in: 16..<data.count)
        guard let provider = CGDataProvider(data: pixelData as CFData),
              let cg = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: srgbSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bgraBitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    nonisolated static func saveAsync(_ cg: CGImage, for url: URL, maxPixels: Int) {
        guard maxPixels <= maxCachedPixelEdge, dirReady else { return }
        writeQueue.async {
            _ = saveSync(cg, for: url, maxPixels: maxPixels)
        }
    }

    @discardableResult
    nonisolated static func saveSync(_ cg: CGImage, for url: URL, maxPixels: Int) -> NSImage? {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        guard maxPixels <= maxCachedPixelEdge,
              w <= maxCachedPixelEdge, h <= maxCachedPixelEdge,
              dirReady,
              let key = fileKey(for: url, maxPixels: maxPixels) else {
            return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        }
        let bpr = w * 4
        let pixelBytesCount = h * bpr
        var buffer = Data(count: 16 + pixelBytesCount)
        let ok = buffer.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let base = rawPtr.baseAddress else { return false }
            base.storeBytes(of: magic, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: UInt32(w), toByteOffset: 4, as: UInt32.self)
            base.storeBytes(of: UInt32(h), toByteOffset: 8, as: UInt32.self)
            base.storeBytes(of: UInt32(bpr), toByteOffset: 12, as: UInt32.self)
            guard let ctx = CGContext(
                data: base.advanced(by: 16),
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bpr,
                space: srgbSpace,
                bitmapInfo: bgraBitmapInfo
            ) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return NSImage(cgImage: cg, size: NSSize(width: w, height: h)) }
        let file = cacheDir.appendingPathComponent("\(key).thumb")
        try? buffer.write(to: file, options: .atomic)
        saveSize(CGSize(width: w, height: h), for: url, maxPixels: maxPixels)
        let pixelData = buffer.subdata(in: 16..<buffer.count)
        if let provider = CGDataProvider(data: pixelData as CFData),
           let decoded = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bpr,
            space: srgbSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bgraBitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
           ) {
            return NSImage(cgImage: decoded, size: NSSize(width: w, height: h))
        }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }

    nonisolated static func scheduleCleanupIfNeeded() {
        let shouldRun = cleanupScheduled.withLock { ran -> Bool in
            if ran { return false }
            ran = true
            return true
        }
        guard shouldRun else { return }
        cleanupQueue.async {
            performCleanup()
        }
    }

    nonisolated private static func performCleanup() {
        guard let dir = cacheDir.withUnsafeFileSystemRepresentation({ opendir($0) }) else { return }
        defer { closedir(dir) }
        let dirfd = Darwin.dirfd(dir)
        let now = Date().timeIntervalSince1970
        struct Entry {
            let name: String
            let size: Int64
            let mtime: TimeInterval
            let lastAccess: TimeInterval
        }
        var entries: [Entry] = []
        var totalBytes: Int64 = 0
        while let entry = readdir(dir) {
            withUnsafePointer(to: &entry.pointee.d_name) { rawPtr in
                rawPtr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { namePtr in
                    if namePtr[0] == 0x2E { return }
                    var st = stat()
                    guard fstatat(dirfd, namePtr, &st, AT_SYMLINK_NOFOLLOW) == 0,
                          (st.st_mode & S_IFMT) == S_IFREG else { return }
                    let name = String(cString: namePtr)
                    let size = Int64(st.st_size)
                    let mtime = TimeInterval(st.st_mtimespec.tv_sec)
                        + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
                    let atime = TimeInterval(st.st_atimespec.tv_sec)
                        + TimeInterval(st.st_atimespec.tv_nsec) / 1_000_000_000.0
                    totalBytes += size
                    entries.append(Entry(name: name, size: size, mtime: mtime, lastAccess: max(mtime, atime)))
                }
            }
        }
        guard !entries.isEmpty else { return }

        var remaining: [Entry] = []
        remaining.reserveCapacity(entries.count)
        for item in entries {
            let ageSinceWrite = now - item.mtime
            let ageSinceAccess = now - item.lastAccess
            if ageSinceWrite > activeFileGrace && ageSinceAccess > maxCacheAge {
                if item.name.withCString({ unlinkat(dirfd, $0, 0) }) == 0 {
                    totalBytes -= item.size
                    continue
                }
            }
            remaining.append(item)
        }

        guard totalBytes > maxCacheBytes else { return }
        remaining.sort { $0.mtime < $1.mtime }
        for item in remaining {
            guard totalBytes > targetCacheBytes else { break }
            if now - item.mtime <= activeFileGrace { continue }
            if item.name.withCString({ unlinkat(dirfd, $0, 0) }) == 0 {
                totalBytes -= item.size
            }
        }
    }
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

/// RTF bytes, cleaned as above. Bytes with nothing to clean are kept as they
/// came: reading RTF into the text system drops what it does not know, such
/// as footnotes from InDesign or Word.
func lightPageRTF(_ data: Data) -> Data {
    guard let a = NSAttributedString(rtf: data, documentAttributes: nil),
          let edits = lightPageEdits(a) else { return data }
    let clean = lightPage(a, edits)
    return (try? clean.data(from: NSRange(location: 0, length: clean.length),
                            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? data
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
