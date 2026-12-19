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
    private var reading: Set<String> = []
    private var saveWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "app.tendedero.read-text", qos: .utility)
    /// Called when new words arrive, so a search under way sees them.
    var onChange: () -> Void = {}

    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tendedero/SearchIndex.json")

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    /// Keeps the words of exactly what hangs: reads what is new or changed,
    /// forgets what left. Cheap when nothing changed.
    func update(_ urls: [URL]) {
        let live = Set(urls.map(\.path))
        let before = entries.count
        entries = entries.filter { live.contains($0.key) }
        var changed = entries.count != before

        var ocrCandidates: [URL] = []
        for url in urls {
            switch classify(url) {
            case .text:
                continue
            case .file:
                let modified = Note.modificationDate(url)?.timeIntervalSince1970 ?? 0
                let existing = entries[url.path]
                if existing?.modified != modified || existing?.text.isEmpty != false {
                    let folded = Self.fold(FileThumbnail.searchText(for: url))
                    entries[url.path] = Entry(modified: modified, text: folded)
                    changed = true
                }
            case .image, .recording:
                if !reading.contains(url.path) {
                    ocrCandidates.append(url)
                }
            }
        }
        if changed { scheduleSave() }
        guard !ocrCandidates.isEmpty else { return }
        let knownModified = ocrCandidates.map { ($0, entries[$0.path]?.modified) }
        queue.async { [weak self] in
            var skipped: [String] = []
            for (url, beforeMod) in knownModified {
                let path = url.path
                guard let modified = Note.modificationDate(url)?.timeIntervalSince1970,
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
        for url in ocrCandidates { reading.insert(url.path) }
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
        let text: String
        if isText(url) {
            guard let note = Note.cached(url) else { return false }
            text = note.foldedSearchText
        } else if let indexed = entries[url.path]?.text {
            text = indexed
        } else if classify(url) == .file {
            text = Self.fold(FileThumbnail.searchText(for: url))
        } else {
            text = ""
        }
        return words.allSatisfy { text.contains($0) }
    }

    /// The words of a search, folded the same way as what is searched.
    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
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
