import AppKit

extension Line {
    func remember(_ photo: TakenDown, in step: UUID) {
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
        let reversedPhotos = Array(step.photos.reversed())
        var restoredURLs: [URL?] = Array(repeating: nil, count: reversedPhotos.count)
        // Restore moved/trashed files and drop stale duplicate cards before
        // reinserting at recorded indices so stale cards cannot shift offsets.
        for (i, photo) in reversedPhotos.enumerated() where !photo.pinChange {
            guard let url = restore(photo) else { continue }
            restoredURLs[i] = url
            if let saved = photo.moved ?? photo.copied, !FileManager.default.fileExists(atPath: saved.path) {
                for item in items where item.url.standardizedFileURL == saved.standardizedFileURL {
                    drop(item.id, quietly: true)
                }
            }
        }
        // The last one taken down goes back first, so each finds its place.
        for (i, photo) in reversedPhotos.enumerated() {
            if photo.pinChange {
                guard let index = items.firstIndex(where: { $0.url == photo.url }) else { continue }
                var item = items.remove(at: index)
                item.kept = photo.kept
                insert(item, atLiveIndex: photo.index)
                back.insert(item.id)
                continue
            }
            guard let url = restoredURLs[i] else { continue }
            if let existing = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
                back.insert(existing.id)
                continue
            }
            let maxPixels = Int(320 * Layout.size.scale)
            let kind = classify(url)
            let thumb: NSImage
            var hasContentThumb = false
            if kind == .file {
                if let cached = ThumbnailCache.load(for: url, maxPixels: maxPixels) {
                    thumb = cached
                    hasContentThumb = true
                } else {
                    thumb = FileThumbnail.fallbackIcon(for: url, maxPixels: maxPixels)
                }
            } else {
                guard let loaded = makeThumbnail(url) else { continue }
                thumb = loaded
                hasContentThumb = kind != .text
            }
            var item = Pegged(
                url: url,
                thumb: thumb,
                kind: kind,
                hasContentThumbnail: hasContentThumb,
                droppedManually: photo.droppedManually
            )
            item.kept = photo.kept
            item.byHand = photo.byHand
            insert(item, atLiveIndex: photo.index)
            if kind == .file && !hasContentThumb {
                scheduleFileThumbnail(for: item.id, url: url, maxPixels: maxPixels)
            }
            back.insert(item.id)
        }
        guard !back.isEmpty else {
            NSSound.beep()
            return
        }
        // As when something new hangs, a full line lets its oldest (rightmost)
        // photo go, never one that just came back or one you are holding.
        while liveCount > maxItems, let oldest = items.last(where: { !$0.kept && !$0.held && !back.contains($0.id) }) {
            letGo(oldest.id)
        }
        keepKeptFirst()
        if back.contains(where: { !isSecret($0) }) {
            save()
        }
        play("Tink", volume: 0.35)
    }

    private func insert(_ item: Pegged, atLiveIndex trailingOffset: Int) {
        let kept = keptCount
        let target: Int
        if item.kept {
            target = max(0, kept - trailingOffset)
        } else {
            let loose = max(0, items.count - kept)
            target = kept + max(0, loose - trailingOffset)
        }
        items.insert(item, at: min(target, items.count))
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

    /// Trailing offset within the photo's zone (pinned or loose), so items
    /// arriving later at the left edge never shift earlier undo positions.
    func liveIndex(of id: UUID) -> Int? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        let kept = items[i].kept
        return items[(i + 1)...].reduce(0) { $0 + ($1.kept == kept ? 1 : 0) }
    }
}
