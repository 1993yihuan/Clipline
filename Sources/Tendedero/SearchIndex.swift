import AppKit
import Vision

/// The words on what hangs, so the line can be searched. A screenshot's are
/// read once with the system's text recognition when it hangs, on this Mac
/// and in the background, and kept on disk with the date of the file they
/// came from. A note's or a link's are its own, read as they are.
///
/// Recognition settings follow JOHN-AMAO's search in #3.
@MainActor
final class SearchIndex {
    private struct Entry: Codable {
        var modified: Double
        var text: String
    }

    private var entries: [String: Entry] = [:]
    private var knownKinds: [String: PeggedKind] = [:]
    private var fileSearchCache: [String: String] = [:]
    private var reading: Set<String> = []
    private var saveWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "app.tendedero.read-text", qos: .utility)
    /// Called when new words arrive, so a search under way sees them.
    var onChange: () -> Void = {}

    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tendedero/SearchIndex.json")

    init() {
        let fileURL = Self.file
        queue.async { [weak self] in
            guard let data = try? Data(contentsOf: fileURL),
                  let saved = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    for (key, entry) in saved where self.entries[key] == nil {
                        self.entries[key] = entry
                    }
                    self.onChange()
                }
            }
        }
    }

    /// Keeps the words of exactly what hangs: reads what is new or changed,
    /// forgets what left. Cheap when nothing changed.
    func update(_ urls: [URL]) {
        let items: [(url: URL, kind: PeggedKind, modified: Double?)] = urls.map { url in
            let path = url.path
            if isText(url) {
                return (url, .text, nil)
            }
            let mod = Note.modificationTimestamp(url)
            if let existing = entries[path], existing.modified == (mod ?? 0) {
                let kind = knownKinds[path] ?? (isRecording(url) ? .recording : (existing.text.isEmpty ? .image : .file))
                return (url, kind, mod)
            }
            if let cachedKind = knownKinds[path] {
                return (url, cachedKind, mod)
            }
            let k = classify(url)
            knownKinds[path] = k
            return (url, k, mod)
        }
        update(items)
    }

    func update(_ items: [(url: URL, kind: PeggedKind, modified: Double?)]) {
        var live: Set<String> = []
        live.reserveCapacity(items.count)
        for item in items {
            live.insert(item.url.path)
            knownKinds[item.url.path] = item.kind
        }
        let before = entries.count
        if !entries.isEmpty {
            entries = entries.filter { live.contains($0.key) }
        }
        if knownKinds.count > live.count + 32 {
            knownKinds = knownKinds.filter { live.contains($0.key) }
        }
        if fileSearchCache.count > live.count + 32 {
            fileSearchCache = fileSearchCache.filter { live.contains($0.key) }
        }
        var changed = entries.count != before

        var ocrCandidates: [(URL, Double?)] = []
        for item in items {
            let url = item.url
            let path = url.path
            switch item.kind {
            case .text:
                continue
            case .file:
                let modified = item.modified ?? Note.modificationTimestamp(url) ?? 0
                let existing = entries[path]
                if existing?.modified != modified || existing?.text.isEmpty != false {
                    let folded = Self.fold(FileThumbnail.searchText(for: url))
                    entries[path] = Entry(modified: modified, text: folded)
                    fileSearchCache[path] = folded
                    changed = true
                }
            case .image, .recording:
                if !reading.contains(path) {
                    let knownMod = entries[path]?.modified
                    if let mod = item.modified, knownMod == mod {
                        continue
                    }
                    ocrCandidates.append((url, knownMod))
                }
            }
        }
        if changed { scheduleSave() }
        guard !ocrCandidates.isEmpty else { return }
        queue.async { [weak self] in
            var skipped: [String] = []
            for (url, beforeMod) in ocrCandidates {
                let path = url.path
                guard let modified = Note.modificationTimestamp(url),
                      beforeMod != modified else {
                    skipped.append(path)
                    continue
                }
                let text = Self.recognize(url)
                let folded = Self.fold(text ?? "")
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.reading.remove(path)
                        self.entries[path] = Entry(modified: modified, text: folded)
                        self.scheduleSave()
                        self.onChange()
                    }
                }
            }
            if !skipped.isEmpty {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        for path in skipped { self.reading.remove(path) }
                    }
                }
            }
        }
        for (url, _) in ocrCandidates { reading.insert(url.path) }
    }

    /// The text in a picture, or in a recording's first frame.
    nonisolated private static func recognize(_ url: URL) -> String? {
        guard let image = makeThumbnail(url, maxPixels: 2400)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Whether an item has every word of the search, ignoring case, accents
    /// and width: "menu" finds "Menú".
    func matches(_ url: URL, _ words: [String]) -> Bool {
        let kind: PeggedKind
        if isText(url) {
            kind = .text
        } else if let known = knownKinds[url.path] {
            kind = known
        } else if entries[url.path] != nil {
            kind = .file
        } else {
            let classified = classify(url)
            knownKinds[url.path] = classified
            kind = classified
        }
        return matches(url, kind: kind, words)
    }

    func matches(_ url: URL, kind: PeggedKind, _ words: [String]) -> Bool {
        let text: String
        switch kind {
        case .text:
            guard let note = Note.cached(url) else { return false }
            text = note.foldedSearchText
        case .image, .recording:
            guard let indexed = entries[url.path]?.text, !indexed.isEmpty else { return false }
            text = indexed
        case .file:
            let path = url.path
            if let indexed = entries[path]?.text {
                text = indexed
            } else if let cached = fileSearchCache[path] {
                text = cached
            } else {
                let computed = Self.fold(FileThumbnail.searchText(for: url))
                fileSearchCache[path] = computed
                text = computed
            }
        }
        return words.allSatisfy { Self.containsFolded(text, $0) }
    }

    @inline(__always)
    private static func containsFolded(_ text: String, _ word: String) -> Bool {
        if word.isEmpty { return true }
        var t = text
        var w = word
        return t.withUTF8 { tBuf in
            w.withUTF8 { wBuf in
                guard tBuf.count >= wBuf.count,
                      let tBase = tBuf.baseAddress,
                      let wBase = wBuf.baseAddress else { return false }
                var isASCII = true
                for i in 0..<tBuf.count where tBuf[i] >= 0x80 {
                    isASCII = false
                    break
                }
                if isASCII {
                    return memmem(tBase, tBuf.count, wBase, wBuf.count) != nil
                }
                return text.contains(word)
            }
        }
    }

    /// The words of a search, folded the same way as what is searched.
    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    nonisolated static func fold(_ text: String) -> String {
        let utf8 = text.utf8
        var isPureASCII = true
        var hasUppercase = false
        for b in utf8 {
            if b >= 0x80 { isPureASCII = false; break }
            if b >= 65 && b <= 90 { hasUppercase = true }
        }
        if isPureASCII {
            if !hasUppercase { return text }
            return String(unsafeUninitializedCapacity: utf8.count) { buf in
                var i = 0
                for b in utf8 {
                    buf[i] = (b >= 65 && b <= 90) ? (b &+ 32) : b
                    i += 1
                }
                return i
            }
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Written a moment after the last change, private to the user, like the
    /// screenshots it comes from. Encoding and disk I/O run off the main actor.
    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let snapshot = self.entries
            let fileURL = Self.file
            self.queue.async {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
