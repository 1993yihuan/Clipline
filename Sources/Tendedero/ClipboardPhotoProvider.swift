import AppKit
import os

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
