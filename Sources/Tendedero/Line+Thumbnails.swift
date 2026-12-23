import AppKit

extension Line {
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
        guard let i = items.firstIndex(where: { $0.url == url }) else { return }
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
        let live = items.filter { !$0.isSecret }
        guard let index = live.firstIndex(where: { $0.id == id }) else { return }
        QuickLook.shared.show(live.map(\.url), at: index)
    }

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
        let known: [(URL, Date?, Bool)] = items.map { item in
            (item.url, item.isText ? Note.peek(item.url)?.modified : item.modified, item.isText)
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
    func prepareThumbForRemoval(_ id: UUID) {
        guard onFall != nil,
              let idx = itemIndexByID[id], idx < items.count,
              !items[idx].flying else { return }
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
        if item.isSecret, let rendered = secretCard(timestampText: item.timestampText) {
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
                scale: Layout.size.scale * 2, timestampText: underlying.hasContent ? nil : item.timestampText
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
        for i in updated.indices {
            if updated[i].isSecret {
                if let thumb = secretCard(timestampText: updated[i].timestampText) { updated[i].thumb = thumb }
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
                  let idx = self.itemIndexByID[id] else { return }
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
                      self.items[idx].standardizedPath == fastStandardizedPath(url) else { return }
                self.items[idx].thumb = result.image
                self.items[idx].hasContentThumbnail = true
                self.items[idx].needsAsyncThumb = false
            }
        }
    }
}
