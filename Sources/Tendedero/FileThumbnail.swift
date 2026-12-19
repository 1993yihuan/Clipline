import AppKit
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
    if isText(url) { return .text }
    if isRecording(url) { return .recording }
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
        let type = UTType(filenameExtension: url.pathExtension)
            ?? (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
        if type?.conforms(to: .image) == true,
           ThumbnailCache.imagePixelSize(url, maxPixels: 64) != nil {
            return .image
        }
    }
    return .file
}

/// Thumbnail, icon, metadata, and search helpers for generic files and folders.
enum FileThumbnail {
    nonisolated static func fallbackIcon(for url: URL, maxPixels: Int = Int(320 * Layout.size.scale)) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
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
        let name = url.lastPathComponent
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let type = contentType(for: url)
        let typeDesc = type?.localizedDescription ?? ""
        return [name, base, ext, typeDesc]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Compact subtitle for fallback file cards (localized kind + size or item count).
    nonisolated static func metadataSubtitle(for url: URL) -> String {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let typeDesc = contentType(for: url)?.localizedDescription
        guard exists else { return typeDesc ?? "" }

        if isDir.boolValue {
            let folderLabel = typeDesc ?? UTType.folder.localizedDescription ?? "Folder"
            if let children = try? FileManager.default.contentsOfDirectory(atPath: url.path) {
                let visible = children.filter { !$0.hasPrefix(".") }.count
                return "\(folderLabel) · \(visible)"
            }
            return folderLabel
        }

        let ext = url.pathExtension.uppercased()
        let kindLabel = !ext.isEmpty ? ext : (typeDesc ?? "")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            let formatted = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            return kindLabel.isEmpty ? formatted : "\(kindLabel) · \(formatted)"
        }
        return kindLabel
    }

    nonisolated private static func contentType(for url: URL) -> UTType? {
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey]) {
            if let type = values.contentType { return type }
            if values.isDirectory == true { return .folder }
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return .folder
        }
        if !url.pathExtension.isEmpty {
            return UTType(filenameExtension: url.pathExtension)
        }
        return nil
    }
}
