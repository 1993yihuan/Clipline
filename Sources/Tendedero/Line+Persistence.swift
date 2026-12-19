import AppKit

extension Line {
    func save() {
        // A password is never written anywhere.
        let live = items.filter { !$0.falling && !$0.isSecret }
        search.update(live.map(\.url))
        UserDefaults.standard.set(live.map(\.url.path), forKey: storeKey)
        UserDefaults.standard.set(live.filter(\.kept).map(\.url.path), forKey: keptKey)
        UserDefaults.standard.set(live.filter(\.byHand).map(\.url.path), forKey: byHandKey)
        UserDefaults.standard.set(live.filter(\.droppedManually).map(\.url.path), forKey: droppedManuallyKey)
        UserDefaults.standard.set(Dictionary(live.map { ($0.url.path, $0.hungAt) }, uniquingKeysWith: { a, _ in a }),
                                  forKey: hungAtKey)
    }

    /// Everything comes back as it was. This runs before the line knows its
    /// screen, so the capacity is still the default one: hanging through
    /// `hang` would let photos fall off a wide screen's line at every launch.
    func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: storeKey) ?? []
        let kept = Set(UserDefaults.standard.stringArray(forKey: keptKey) ?? [])
        let byHand = Set(UserDefaults.standard.stringArray(forKey: byHandKey) ?? [])
        let droppedManually = Set(UserDefaults.standard.stringArray(forKey: droppedManuallyKey) ?? [])
        // A photo from before For how long existed counts from now, so no
        // line empties all at once on updating.
        let hungAt = UserDefaults.standard.dictionary(forKey: hungAtKey) as? [String: Date] ?? [:]
        let maxPixels = Int(320 * Layout.size.scale)
        var restored: [Pegged] = []
        var seenURLs: Set<URL> = []
        restored.reserveCapacity(paths.count)
        for path in paths where access(path, F_OK) == 0 {
            let url = URL(fileURLWithPath: path)
            guard seenURLs.insert(url.standardizedFileURL).inserted else { continue }
            let kind = classify(url)
            let thumb: NSImage
            let needsAsync: Bool
            var hasContent = false
            switch kind {
            case .text:
                guard let size = noteCardSize(url, maxPixels: maxPixels) else { continue }
                thumb = NSImage(size: size)
                needsAsync = false
            case .recording:
                let size = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels)
                    ?? CGSize(width: CGFloat(maxPixels), height: max(1, (CGFloat(maxPixels) * 9.0 / 16.0).rounded()))
                thumb = NSImage(size: size)
                needsAsync = true
                hasContent = true
            case .image:
                guard let size = ThumbnailCache.imagePixelSize(url, maxPixels: maxPixels) else { continue }
                thumb = NSImage(size: size)
                needsAsync = true
                hasContent = true
            case .file:
                if let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
                    thumb = cached
                    needsAsync = false
                    hasContent = true
                } else {
                    thumb = FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
                    needsAsync = true
                    hasContent = false
                }
            }
            var item = Pegged(
                url: url,
                thumb: thumb,
                kind: kind,
                needsAsyncThumb: needsAsync,
                hasContentThumbnail: hasContent,
                droppedManually: droppedManually.contains(path)
            )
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

    func startThumbnailPipeline(maxPixels: Int) {
        thumbnailTask?.cancel()
        var priorityWork: [(UUID, URL)] = []
        var backgroundWork: [(UUID, URL)] = []
        var fileWork: [(UUID, URL)] = []
        let count = items.count
        let tailStart = max(0, count - visibleCount)
        for (idx, item) in items.enumerated() where item.needsAsyncThumb && !item.falling && !item.isSecret {
            if item.isGenericFile {
                fileWork.append((item.id, item.url))
            } else if item.kept || idx >= tailStart {
                priorityWork.append((item.id, item.url))
            } else {
                backgroundWork.append((item.id, item.url))
            }
        }
        guard !priorityWork.isEmpty || !backgroundWork.isEmpty || !fileWork.isEmpty else {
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
            if !fileWork.isEmpty {
                for (id, url) in fileWork {
                    guard !Task.isCancelled else { return }
                    let result = await FileThumbnail.generateQuickLookThumbnail(for: url, maxPixels: maxPixels)
                    guard !Task.isCancelled, let self else { return }
                    self.applyFileThumbnail(id: id, result: result)
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.finishThumbnailLoading()
        }
    }

    private func applyFileThumbnail(id: UUID, result: (image: NSImage, isContentThumbnail: Bool)?) {
        guard let idx = itemIndexByID[id] else { return }
        if let result, result.isContentThumbnail {
            items[idx].thumb = result.image
            items[idx].hasContentThumbnail = true
        }
        items[idx].needsAsyncThumb = false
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
}
