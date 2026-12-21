import AppKit
import os
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Authoritative item category for everything that can hang on the line.
enum PeggedKind: Equatable {
    case image
    case recording
    case text
    case file
}

/// Single authoritative classifier for any URL hung on the line.
func classify(_ url: URL) -> PeggedKind {
    FileThumbnail.classifyWithSize(url, maxPixels: 64).kind
}

/// Thumbnail, icon, metadata, and search helpers for generic files and folders.
enum FileThumbnail {
    private struct SubtitleCacheEntry {
        let mtimeSec: Int
        let mtimeNsec: Int
        let size: Int64
        let subtitle: String
    }

    private final class SafeByteCountFormatter: @unchecked Sendable {
        private let lock = NSLock()
        private let formatter: ByteCountFormatter = {
            let f = ByteCountFormatter()
            f.countStyle = .file
            return f
        }()
        func string(fromByteCount count: Int64) -> String {
            lock.lock()
            defer { lock.unlock() }
            return formatter.string(fromByteCount: count)
        }
    }

    nonisolated private static let subtitleCache = OSAllocatedUnfairLock<[String: SubtitleCacheEntry]>(initialState: [:])
    nonisolated private static let searchTextCache = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    nonisolated private static let metadataQueue = DispatchQueue(label: "app.tendedero.file-metadata", qos: .utility)
    nonisolated private static let byteFormatter = SafeByteCountFormatter()
    nonisolated private static let folderLabelDefault: String = UTType.folder.localizedDescription ?? "Folder"
    nonisolated private static let typeDescriptionCache = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    nonisolated static func classifyWithSize(_ url: URL, maxPixels: Int) -> (kind: PeggedKind, size: CGSize?) {
        if isText(url) { return (.text, nil) }
        if isRecording(url) { return (.recording, nil) }
        var st = stat()
        guard stat(url.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFDIR else {
            return (.file, nil)
        }
        let ext = url.pathExtension
        let type = (!ext.isEmpty ? UTType(filenameExtension: ext) : nil)
            ?? (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
        if type?.conforms(to: .image) == true {
            if let cached = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels) {
                return (.image, cached)
            }
            if let size = ThumbnailCache.imagePixelSize(url, maxPixels: maxPixels) {
                return (.image, size)
            }
        }
        return (.file, nil)
    }

    nonisolated static func fallbackIcon(for url: URL, maxPixels: Int = Int(320 * Layout.size.scale)) -> NSImage {
        let icon: NSImage
        if access(url.path, F_OK) == 0 {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else if !url.pathExtension.isEmpty, let type = UTType(filenameExtension: url.pathExtension) {
            icon = NSWorkspace.shared.icon(for: type)
        } else {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        }
        let copy = (icon.copy() as? NSImage) ?? icon
        let side = CGFloat(max(64, maxPixels))
        copy.size = NSSize(width: side, height: side)
        return copy
    }

    nonisolated static func generateQuickLookThumbnail(
        for url: URL,
        maxPixels: Int
    ) async -> (image: NSImage, isContentThumbnail: Bool)? {
        let target = CGFloat(max(64, maxPixels))
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: target, height: target),
            scale: 1,
            representationTypes: .all
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                guard let representation else {
                    continuation.resume(returning: nil)
                    return
                }
                let isContent: Bool
                switch representation.type {
                case .thumbnail, .lowQualityThumbnail:
                    isContent = true
                case .icon:
                    isContent = false
                @unknown default:
                    isContent = false
                }
                guard isContent else {
                    continuation.resume(returning: nil)
                    return
                }
                let cg = representation.cgImage
                let image = ThumbnailCache.saveSync(cg, for: url, maxPixels: maxPixels)
                    ?? NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                continuation.resume(returning: (image, true))
            }
        }
    }

    /// Searchable metadata text for a generic file or folder, without OCR.
    nonisolated static func searchText(for url: URL) -> String {
        let path = url.path
        if let cached = searchTextCache.withLock({ $0[path] }) {
            return cached
        }
        let name = url.lastPathComponent
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let typeDesc = cachedTypeDescription(for: url) ?? ""
        let text = [name, base, ext, typeDesc]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        searchTextCache.withLock { cache in
            if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
            cache[path] = text
        }
        return text
    }

    nonisolated static func cachedMetadataSubtitleIfReady(for url: URL) -> String? {
        subtitleCache.withLock { $0[url.path]?.subtitle }
    }

    nonisolated static func invalidateMetadataCache(for url: URL) {
        let path = url.path
        _ = subtitleCache.withLock { $0.removeValue(forKey: path) }
        _ = searchTextCache.withLock { $0.removeValue(forKey: path) }
    }

    nonisolated static func prefetchMetadataSubtitle(for url: URL, completion: (@MainActor (String) -> Void)? = nil) {
        if let cached = cachedMetadataSubtitleIfReady(for: url) {
            if let completion {
                Task { @MainActor in completion(cached) }
            }
            return
        }
        metadataQueue.async {
            let result = metadataSubtitle(for: url)
            if let completion {
                Task { @MainActor in completion(result) }
            }
        }
    }

    /// Compact subtitle for fallback file cards (localized kind + size or item count).
    nonisolated static func metadataSubtitle(for url: URL) -> String {
        let path = url.path
        var st = stat()
        guard stat(path, &st) == 0 else {
            return cachedMetadataSubtitleIfReady(for: url) ?? cachedTypeDescription(for: url) ?? ""
        }
        let sec = Int(st.st_mtimespec.tv_sec)
        let nsec = Int(st.st_mtimespec.tv_nsec)
        let size = Int64(st.st_size)
        if let cached = subtitleCache.withLock({ $0[path] }),
           cached.mtimeSec == sec, cached.mtimeNsec == nsec, cached.size == size {
            return cached.subtitle
        }

        let subtitle: String
        if (st.st_mode & S_IFMT) == S_IFDIR {
            let folderLabel = cachedTypeDescription(for: url, isDirectory: true) ?? folderLabelDefault
            if let visible = countVisibleEntries(atPath: path) {
                subtitle = "\(folderLabel) · \(visible)"
            } else {
                subtitle = folderLabel
            }
        } else {
            let ext = url.pathExtension.uppercased()
            let kindLabel = !ext.isEmpty ? ext : (cachedTypeDescription(for: url, isDirectory: false) ?? "")
            let formatted = byteFormatter.string(fromByteCount: size)
            subtitle = kindLabel.isEmpty ? formatted : "\(kindLabel) · \(formatted)"
        }

        subtitleCache.withLock { cache in
            if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
            cache[path] = SubtitleCacheEntry(mtimeSec: sec, mtimeNsec: nsec, size: size, subtitle: subtitle)
        }
        return subtitle
    }

    nonisolated private static func countVisibleEntries(atPath path: String) -> Int? {
        guard let dir = opendir(path) else { return nil }
        defer { closedir(dir) }
        var count = 0
        while let entry = readdir(dir) {
            withUnsafePointer(to: &entry.pointee.d_name) { rawPtr in
                rawPtr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { namePtr in
                    if namePtr[0] != 0x2E { // skips ".", "..", and all hidden dotfiles
                        count += 1
                    }
                }
            }
        }
        return count
    }

    nonisolated private static func cachedTypeDescription(for url: URL, isDirectory: Bool? = nil) -> String? {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty && isDirectory != true {
            if let cached = typeDescriptionCache.withLock({ $0[ext] }) {
                return cached.isEmpty ? nil : cached
            }
            let desc = UTType(filenameExtension: ext)?.localizedDescription ?? ""
            typeDescriptionCache.withLock { cache in
                if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
                cache[ext] = desc
            }
            return desc.isEmpty ? nil : desc
        }
        return contentType(for: url, isDirectory: isDirectory)?.localizedDescription
    }

    nonisolated private static func contentType(for url: URL, isDirectory: Bool? = nil) -> UTType? {
        if isDirectory == true { return .folder }
        if !url.pathExtension.isEmpty, let extType = UTType(filenameExtension: url.pathExtension) {
            return extType
        }
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey]) {
            if let type = values.contentType { return type }
            if values.isDirectory == true { return .folder }
        }
        if isDirectory == nil {
            var st = stat()
            if stat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                return .folder
            }
        }
        return nil
    }
}
