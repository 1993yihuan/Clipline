import AppKit

private enum RestoredMetaCodec {
    private static let magic: UInt32 = 0x544D4531

    struct Entry {
        let kind: PeggedKind
        let width: Double
        let height: Double
        let modTime: Double
        let maxPixels: Int32
    }

    private static func code(for kind: PeggedKind) -> UInt8 {
        switch kind {
        case .image: return 0
        case .recording: return 1
        case .text: return 2
        case .file: return 3
        }
    }

    private static func kind(from code: UInt8) -> PeggedKind? {
        switch code {
        case 0: return .image
        case 1: return .recording
        case 2: return .text
        case 3: return .file
        default: return nil
        }
    }

    static func encode(_ items: [Pegged], maxPixels: Int) -> Data {
        var data = Data(capacity: 8 + items.count * 96)
        var hdrMagic = magic.littleEndian
        var hdrCount = UInt32(items.count).littleEndian
        data.append(Data(bytes: &hdrMagic, count: 4))
        data.append(Data(bytes: &hdrCount, count: 4))
        let mp = Int32(maxPixels).littleEndian
        for item in items {
            let pathBytes = Array(item.url.path.utf8)
            var pathLen = UInt32(pathBytes.count).littleEndian
            var kindByte = code(for: item.kind)
            var w = Float64(item.thumb.size.width).bitPattern.littleEndian
            var h = Float64(item.thumb.size.height).bitPattern.littleEndian
            var mod = Float64(item.modified?.timeIntervalSince1970 ?? -1).bitPattern.littleEndian
            var mpCopy = mp
            data.append(Data(bytes: &pathLen, count: 4))
            data.append(contentsOf: pathBytes)
            data.append(Data(bytes: &kindByte, count: 1))
            data.append(Data(bytes: &w, count: 8))
            data.append(Data(bytes: &h, count: 8))
            data.append(Data(bytes: &mod, count: 8))
            data.append(Data(bytes: &mpCopy, count: 4))
        }
        return data
    }

    static func decode(_ data: Data) -> [String: Entry] {
        guard data.count >= 8 else { return [:] }
        return data.withUnsafeBytes { raw -> [String: Entry] in
            guard let base = raw.baseAddress else { return [:] }
            var offset = 0
            func readUInt32() -> UInt32? {
                guard offset + 4 <= raw.count else { return nil }
                var val: UInt32 = 0
                memcpy(&val, base.advanced(by: offset), 4)
                offset += 4
                return UInt32(littleEndian: val)
            }
            func readUInt64() -> UInt64? {
                guard offset + 8 <= raw.count else { return nil }
                var val: UInt64 = 0
                memcpy(&val, base.advanced(by: offset), 8)
                offset += 8
                return UInt64(littleEndian: val)
            }
            guard readUInt32() == magic, let count = readUInt32() else { return [:] }
            var result: [String: Entry] = [:]
            result.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let len = readUInt32() else { break }
                let byteCount = Int(len)
                guard offset + byteCount + 29 <= raw.count else { break }
                let pathPtr = base.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
                let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: byteCount), as: UTF8.self)
                offset += byteCount
                let kindByte = raw[offset]
                offset += 1
                guard let wBits = readUInt64(),
                      let hBits = readUInt64(),
                      let modBits = readUInt64(),
                      let mpBits = readUInt32(),
                      let kind = kind(from: kindByte) else { break }
                result[path] = Entry(
                    kind: kind,
                    width: Double(bitPattern: wBits),
                    height: Double(bitPattern: hBits),
                    modTime: Double(bitPattern: modBits),
                    maxPixels: Int32(bitPattern: mpBits)
                )
            }
            return result
        }
    }
}

extension Line {
    private var metaKey: String { "\(storeKey)_meta" }

    func save() {
        // A password is never written anywhere.
        var searchItems: [(url: URL, kind: PeggedKind, modified: Double?)] = []
        var liveItems: [Pegged] = []
        var paths: [String] = []
        var keptPaths: [String] = []
        var byHandPaths: [String] = []
        var droppedManuallyPaths: [String] = []
        var hungAtMap: [String: Date] = [:]
        searchItems.reserveCapacity(items.count)
        liveItems.reserveCapacity(items.count)
        paths.reserveCapacity(items.count)
        hungAtMap.reserveCapacity(items.count)

        for item in items where !item.isSecret {
            let path = item.url.path
            searchItems.append((item.url, item.kind, item.modified?.timeIntervalSince1970))
            liveItems.append(item)
            paths.append(path)
            if item.kept { keptPaths.append(path) }
            if item.byHand { byHandPaths.append(path) }
            if item.droppedManually { droppedManuallyPaths.append(path) }
            if hungAtMap[path] == nil { hungAtMap[path] = item.hungAt }
        }

        let maxPixels = Int(320 * Layout.size.scale)
        search.update(searchItems)
        UserDefaults.standard.set(paths, forKey: storeKey)
        UserDefaults.standard.set(keptPaths, forKey: keptKey)
        UserDefaults.standard.set(byHandPaths, forKey: byHandKey)
        UserDefaults.standard.set(droppedManuallyPaths, forKey: droppedManuallyKey)
        UserDefaults.standard.set(hungAtMap, forKey: hungAtKey)
        UserDefaults.standard.set(RestoredMetaCodec.encode(liveItems, maxPixels: maxPixels), forKey: metaKey)
        UserDefaults.standard.set(Self.currentOrderVersion, forKey: orderVersionKey)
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
        let cachedMeta = (UserDefaults.standard.data(forKey: metaKey)).map(RestoredMetaCodec.decode) ?? [:]
        let maxPixels = Int(320 * Layout.size.scale)
        let targetMP = Int32(maxPixels)
        var restored: [Pegged] = []
        var seenPaths: Set<String> = []
        seenPaths.reserveCapacity(paths.count)
        restored.reserveCapacity(paths.count)
        for path in paths {
            var st = stat()
            guard stat(path, &st) == 0 else { continue }
            let url = URL(fileURLWithPath: path)
            let stdPath = fastStandardizedPath(url)
            guard seenPaths.insert(stdPath).inserted else { continue }
            let modTime = TimeInterval(st.st_mtimespec.tv_sec)
                        + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
            let modDate = Date(timeIntervalSince1970: modTime)

            let kind: PeggedKind
            let imageSize: CGSize?
            if let meta = cachedMeta[path], meta.modTime >= 0, abs(meta.modTime - modTime) < 1e-6 {
                kind = meta.kind
                if meta.maxPixels == targetMP, meta.width > 0, meta.height > 0 {
                    imageSize = CGSize(width: meta.width, height: meta.height)
                } else if kind == .image {
                    imageSize = FileThumbnail.classifyWithSize(url, maxPixels: maxPixels).size
                } else {
                    imageSize = nil
                }
            } else {
                (kind, imageSize) = FileThumbnail.classifyWithSize(url, maxPixels: maxPixels)
            }

            let thumb: NSImage
            let needsAsync: Bool
            var hasContent = false
            switch kind {
            case .text:
                guard let size = imageSize ?? noteCardSize(url, maxPixels: maxPixels) else { continue }
                thumb = NSImage(size: size)
                needsAsync = false
            case .recording:
                let size = imageSize
                    ?? ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels)
                    ?? CGSize(width: CGFloat(maxPixels), height: max(1, (CGFloat(maxPixels) * 9.0 / 16.0).rounded()))
                thumb = NSImage(size: size)
                needsAsync = true
                hasContent = true
            case .image:
                guard let size = imageSize else { continue }
                thumb = NSImage(size: size)
                needsAsync = true
                hasContent = true
            case .file:
                if let cachedSize = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels) {
                    thumb = NSImage(size: cachedSize)
                    needsAsync = true
                    hasContent = true
                } else {
                    thumb = NSImage(size: FileCardView.fallbackInnerSize)
                    needsAsync = true
                    hasContent = false
                    FileThumbnail.prefetchMetadataSubtitle(for: url)
                }
            }
            var item = Pegged(
                url: url,
                thumb: thumb,
                kind: kind,
                needsAsyncThumb: needsAsync,
                hasContentThumbnail: hasContent,
                droppedManually: droppedManually.contains(path),
                standardizedPath: stdPath,
                modified: modDate
            )
            item.byHand = byHand.contains(path)
            item.kept = kept.contains(path) || item.byHand
            if let date = hungAt[path] { item.hungAt = date }
            arrivedIDs.insert(item.id)
            restored.append(item)
        }
        let keptItems = restored.filter(\.kept)
        var looseItems = restored.filter { !$0.kept }
        let storedOrderVersion = UserDefaults.standard.integer(forKey: orderVersionKey)
        let needsOrderMigration = storedOrderVersion < Self.currentOrderVersion && !paths.isEmpty
        if needsOrderMigration {
            looseItems.reverse()
        }
        restored = keptItems + looseItems
        items = restored
        if needsOrderMigration {
            save()
        }
        startThumbnailPipeline(maxPixels: maxPixels)
    }

    func startThumbnailPipeline(maxPixels: Int) {
        thumbnailTask?.cancel()
        var priorityWork: [(UUID, URL)] = []
        var backgroundWork: [(UUID, URL)] = []
        var fileWork: [(UUID, URL)] = []
        for (idx, item) in items.enumerated() where item.needsAsyncThumb && !item.isSecret {
            if item.isGenericFile && !item.hasContentThumbnail {
                fileWork.append((item.id, item.url))
            } else if item.kept || idx < visibleCount {
                priorityWork.append((item.id, item.url))
            } else {
                backgroundWork.append((item.id, item.url))
            }
        }
        guard !priorityWork.isEmpty || !backgroundWork.isEmpty || !fileWork.isEmpty else {
            finishThumbnailLoading()
            return
        }
        let bgWork = backgroundWork
        let flWork = fileWork
        isLoadingThumbnails = true
        thumbnailTask = Task { [weak self] in
            async let qlTask: [(UUID, NSImage?, Bool)] = flWork.isEmpty
                ? []
                : Self.generateQuickLookBatch(flWork, maxPixels: maxPixels)
            if !priorityWork.isEmpty {
                let decoded = await Self.decodeBatch(priorityWork, maxPixels: maxPixels)
                guard !Task.isCancelled, let self else { return }
                self.applyDecodedThumbnails(decoded)
            }
            let bgDecoded: [(UUID, NSImage)] = bgWork.isEmpty
                ? []
                : await Self.decodeBatch(bgWork, maxPixels: maxPixels)
            let qlDecoded = await qlTask
            guard !Task.isCancelled, let self else { return }
            self.applyDecodedThumbnails(bgDecoded, fileResults: qlDecoded)
            self.finishThumbnailLoading()
        }
    }

    func runAsyncThumbnailBatch(media: [(UUID, URL)], files: [(UUID, URL)], maxPixels: Int) {
        Task { [weak self] in
            async let mediaTask: [(UUID, NSImage)] = media.isEmpty
                ? []
                : Self.decodeBatch(media, maxPixels: maxPixels)
            async let fileTask: [(UUID, NSImage?, Bool)] = files.isEmpty
                ? []
                : Self.generateQuickLookBatch(files, maxPixels: maxPixels)
            let (mediaDecoded, fileDecoded) = await (mediaTask, fileTask)
            guard let self else { return }
            self.applyDecodedThumbnails(mediaDecoded, fileResults: fileDecoded)
        }
    }

    private func applyDecodedThumbnails(
        _ decoded: [(UUID, NSImage)],
        fileResults: [(UUID, NSImage?, Bool)] = []
    ) {
        guard !decoded.isEmpty || !fileResults.isEmpty else { return }
        var updated = items
        var changed = false
        for (id, image) in decoded {
            guard let idx = itemIndexByID[id], idx < updated.count else { continue }
            updated[idx].thumb = image
            updated[idx].needsAsyncThumb = false
            changed = true
        }
        for (id, image, isContent) in fileResults {
            guard let idx = itemIndexByID[id], idx < updated.count else { continue }
            if isContent, let image {
                updated[idx].thumb = image
                updated[idx].hasContentThumbnail = true
            } else if !isContent, let image {
                updated[idx].thumb = image
            }
            updated[idx].needsAsyncThumb = false
            changed = true
        }
        if changed {
            items = updated
        }
    }

    nonisolated private static func generateQuickLookBatch(
        _ batch: [(UUID, URL)],
        maxPixels: Int
    ) async -> [(UUID, NSImage?, Bool)] {
        let maxConcurrent = 6
        var results: [(UUID, NSImage?, Bool)] = []
        results.reserveCapacity(batch.count)
        await withTaskGroup(of: (UUID, NSImage?, Bool).self) { group in
            var next = 0
            while next < min(maxConcurrent, batch.count) {
                let (id, url) = batch[next]
                next += 1
                group.addTask {
                    if let res = await FileThumbnail.generateQuickLookThumbnail(for: url, maxPixels: maxPixels),
                       res.isContentThumbnail {
                        return (id, res.image, true)
                    }
                    FileThumbnail.prefetchMetadataSubtitle(for: url)
                    let icon = FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
                    return (id, icon, false)
                }
            }
            while let item = await group.next() {
                results.append(item)
                if next < batch.count, !Task.isCancelled {
                    let (id, url) = batch[next]
                    next += 1
                    group.addTask {
                        if let res = await FileThumbnail.generateQuickLookThumbnail(for: url, maxPixels: maxPixels),
                           res.isContentThumbnail {
                            return (id, res.image, true)
                        }
                        FileThumbnail.prefetchMetadataSubtitle(for: url)
                        let icon = FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
                        return (id, icon, false)
                    }
                }
            }
        }
        return results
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
