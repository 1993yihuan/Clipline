import AppKit
import ImageIO
import os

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
