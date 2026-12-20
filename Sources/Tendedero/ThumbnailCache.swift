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

    nonisolated private static let cacheDirURL: URL = {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Tendedero", isDirectory: true)
            .appendingPathComponent("ThumbCache", isDirectory: true)
    }()

    nonisolated private static let cacheDirPath: String = cacheDirURL.path

    nonisolated private static var cacheDir: URL { cacheDirURL }

    nonisolated private static let dirReady: Bool = {
        (try? FileManager.default.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)) != nil
    }()

    private final class CachedImageEntry: NSObject {
        let image: NSImage
        init(_ image: NSImage) { self.image = image }
    }

    private final class SafeMemoryCache: @unchecked Sendable {
        private let cache: NSCache<NSString, CachedImageEntry> = {
            let c = NSCache<NSString, CachedImageEntry>()
            c.countLimit = 160
            c.totalCostLimit = 64 * 1024 * 1024
            return c
        }()
        func object(forKey key: NSString) -> CachedImageEntry? { cache.object(forKey: key) }
        func setObject(_ obj: CachedImageEntry, forKey key: NSString, cost: Int) { cache.setObject(obj, forKey: key, cost: cost) }
        func removeAllObjects() { cache.removeAllObjects() }
    }

    nonisolated private static let memoryCache = SafeMemoryCache()

    nonisolated private static let sizeMemoryCache = OSAllocatedUnfairLock<[String: CGSize]>(initialState: [:])
    nonisolated private static let writeCounter = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    nonisolated static func evictMemoryCache() {
        memoryCache.removeAllObjects()
        sizeMemoryCache.withLock { $0.removeAll(keepingCapacity: true) }
    }

    @inline(__always)
    nonisolated private static func feedInt64(_ value: Int64, h1: inout UInt64, h2: inout UInt64) {
        var buf: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                  UInt8, UInt8, UInt8, UInt8, UInt8) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
        withUnsafeMutableBytes(of: &buf) { raw in
            let p = raw.bindMemory(to: UInt8.self)
            var idx = 21
            let negative = value < 0
            var uv: UInt64 = negative ? UInt64(bitPattern: ~value) &+ 1 : UInt64(value)
            repeat {
                idx -= 1
                p[idx] = 48 &+ UInt8(uv % 10)
                uv /= 10
            } while uv > 0
            if negative {
                idx -= 1
                p[idx] = 45
            }
            for i in idx..<21 {
                let b = UInt64(p[i])
                h1 ^= b
                h1 &*= 0x100000001b3
                h2 &*= 0x100000001b3
                h2 ^= b
            }
        }
    }

    @inline(__always)
    nonisolated private static func feedByte(_ byte: UInt8, h1: inout UInt64, h2: inout UInt64) {
        let b = UInt64(byte)
        h1 ^= b
        h1 &*= 0x100000001b3
        h2 &*= 0x100000001b3
        h2 ^= b
    }

    nonisolated private static func hexString(_ h1: UInt64, _ h2: UInt64) -> String {
        let hex: StaticString = "0123456789abcdef"
        return hex.withUTF8Buffer { digits in
            var out = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                       UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                       UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                       UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0))
            return withUnsafeMutableBytes(of: &out) { raw in
                let p = raw.bindMemory(to: UInt8.self)
                var v1 = h1
                for i in stride(from: 15, through: 0, by: -1) {
                    p[i] = digits[Int(v1 & 0xF)]
                    v1 >>= 4
                }
                var v2 = h2
                for i in stride(from: 31, through: 16, by: -1) {
                    p[i] = digits[Int(v2 & 0xF)]
                    v2 >>= 4
                }
                return String(decoding: p, as: UTF8.self)
            }
        }
    }

    nonisolated private static func fileKey(for url: URL, maxPixels: Int) -> String? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x84222325cbf29ce4
        for byte in url.path.utf8 {
            feedByte(byte, h1: &h1, h2: &h2)
        }
        feedByte(0x7c, h1: &h1, h2: &h2) // '|'
        feedInt64(Int64(st.st_mtimespec.tv_sec), h1: &h1, h2: &h2)
        feedByte(0x7c, h1: &h1, h2: &h2)
        feedInt64(Int64(st.st_mtimespec.tv_nsec), h1: &h1, h2: &h2)
        feedByte(0x7c, h1: &h1, h2: &h2)
        feedInt64(Int64(st.st_size), h1: &h1, h2: &h2)
        feedByte(0x7c, h1: &h1, h2: &h2)
        feedInt64(Int64(maxPixels), h1: &h1, h2: &h2)
        return hexString(h1, h2)
    }

    nonisolated private static func cacheSizeInMemory(_ key: String, _ size: CGSize) {
        sizeMemoryCache.withLock { cache in
            if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
            cache[key] = size
        }
    }

    nonisolated private static func writeAtomicPOSIX(bytes: UnsafeRawPointer, count: Int, toPath path: String) -> Bool {
        let seq = writeCounter.withLock { n -> UInt64 in n &+= 1; return n }
        let tmpPath = "\(path).tmp.\(seq)"
        var fd = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        if fd < 0 && errno == ENOENT {
            _ = try? FileManager.default.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)
            fd = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        }
        guard fd >= 0 else { return false }
        var written = 0
        var ok = true
        while written < count {
            let n = Darwin.write(fd, bytes.advanced(by: written), count - written)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                ok = false
                break
            }
            written += n
        }
        close(fd)
        guard ok, rename(tmpPath, path) == 0 else {
            unlink(tmpPath)
            return false
        }
        return true
    }

    nonisolated private static func readExactPOSIX(path: String, into buffer: UnsafeMutableRawPointer, count: Int) -> Int {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return -1 }
        defer { close(fd) }
        var total = 0
        while total < count {
            let n = Darwin.read(fd, buffer.advanced(by: total), count - total)
            if n < 0 {
                if errno == EINTR { continue }
                return -1
            }
            if n == 0 { break }
            total += n
        }
        return total
    }

    nonisolated private static func makeZeroCopyCGImage(nsData: NSData, width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
        let pixelCount = height * bytesPerRow
        guard nsData.length >= 16 + pixelCount else { return nil }
        let retained = Unmanaged.passRetained(nsData)
        guard let provider = CGDataProvider(
            dataInfo: retained.toOpaque(),
            data: nsData.bytes.advanced(by: 16),
            size: pixelCount,
            releaseData: { info, _, _ in
                guard let info else { return }
                Unmanaged<NSData>.fromOpaque(info).release()
            }
        ) else {
            retained.release()
            return nil
        }
        return CGImage(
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
        )
    }

    nonisolated static func imagePixelSize(_ url: URL, maxPixels: Int) -> CGSize? {
        let key = fileKey(for: url, maxPixels: maxPixels)
        if let key, let cached = sizeMemoryCache.withLock({ $0[key] }) {
            return cached
        }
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
        let result = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        if let key { cacheSizeInMemory(key, result) }
        return result
    }

    nonisolated static func cachedSize(for url: URL, maxPixels: Int) -> CGSize? {
        guard let key = fileKey(for: url, maxPixels: maxPixels) else { return nil }
        if let mem = sizeMemoryCache.withLock({ $0[key] }) {
            return mem
        }
        let sizePath = "\(cacheDirPath)/\(key).size"
        var values: (Double, Double) = (0, 0)
        let readSize = withUnsafeMutableBytes(of: &values) { raw in
            readExactPOSIX(path: sizePath, into: raw.baseAddress!, count: MemoryLayout<(Double, Double)>.size)
        }
        if readSize == MemoryLayout<(Double, Double)>.size, values.0 > 0, values.1 > 0 {
            let sz = CGSize(width: values.0, height: values.1)
            cacheSizeInMemory(key, sz)
            return sz
        }
        if maxPixels <= maxCachedPixelEdge {
            let thumbPath = "\(cacheDirPath)/\(key).thumb"
            var header = (UInt32(0), UInt32(0), UInt32(0), UInt32(0))
            let readHeader = withUnsafeMutableBytes(of: &header) { raw in
                readExactPOSIX(path: thumbPath, into: raw.baseAddress!, count: 16)
            }
            if readHeader == 16,
               header.0 == magic,
               header.1 > 0, Int(header.1) <= maxCachedPixelEdge,
               header.2 > 0, Int(header.2) <= maxCachedPixelEdge,
               header.3 == header.1 * 4 {
                let sz = CGSize(width: Int(header.1), height: Int(header.2))
                cacheSizeInMemory(key, sz)
                return sz
            }
        }
        return nil
    }

    nonisolated static func saveSize(_ size: CGSize, for url: URL, maxPixels: Int) {
        guard dirReady, let key = fileKey(for: url, maxPixels: maxPixels) else { return }
        cacheSizeInMemory(key, size)
        let path = "\(cacheDirPath)/\(key).size"
        var values = (Double(size.width), Double(size.height))
        withUnsafeBytes(of: &values) { raw in
            _ = writeAtomicPOSIX(bytes: raw.baseAddress!, count: MemoryLayout<(Double, Double)>.size, toPath: path)
        }
    }

    nonisolated static func load(for url: URL, maxPixels: Int) -> NSImage? {
        guard maxPixels <= maxCachedPixelEdge,
              let key = fileKey(for: url, maxPixels: maxPixels) else { return nil }
        if let entry = memoryCache.object(forKey: key as NSString) {
            return entry.image
        }
        return loadFromDisk(key: key)
    }

    nonisolated static func loadFromDisk(for url: URL, maxPixels: Int) -> NSImage? {
        guard maxPixels <= maxCachedPixelEdge,
              let key = fileKey(for: url, maxPixels: maxPixels) else { return nil }
        return loadFromDisk(key: key)
    }

    nonisolated private static func loadFromDisk(key: String) -> NSImage? {
        let path = "\(cacheDirPath)/\(key).thumb"
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 16 else { return nil }
        let fileBytes = Int(st.st_size)
        guard let mutable = NSMutableData(length: fileBytes) else { return nil }
        let base = mutable.mutableBytes
        var total = 0
        while total < fileBytes {
            let n = Darwin.read(fd, base.advanced(by: total), fileBytes - total)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            total += n
        }
        guard total == fileBytes else { return nil }
        let magicVal = base.load(fromByteOffset: 0, as: UInt32.self)
        let width = Int(base.load(fromByteOffset: 4, as: UInt32.self))
        let height = Int(base.load(fromByteOffset: 8, as: UInt32.self))
        let bytesPerRow = Int(base.load(fromByteOffset: 12, as: UInt32.self))
        guard magicVal == magic,
              width > 0, width <= maxCachedPixelEdge,
              height > 0, height <= maxCachedPixelEdge,
              bytesPerRow == width * 4,
              fileBytes == 16 + height * bytesPerRow else { return nil }
        guard let cg = makeZeroCopyCGImage(nsData: mutable, width: width, height: height, bytesPerRow: bytesPerRow) else {
            return nil
        }
        let image = NSImage(cgImage: cg, size: NSSize(width: width, height: height))
        cacheSizeInMemory(key, NSSize(width: width, height: height))
        memoryCache.setObject(CachedImageEntry(image), forKey: key as NSString, cost: fileBytes)
        return image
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
        let totalBytes = 16 + pixelBytesCount
        guard let mutable = NSMutableData(length: totalBytes) else {
            return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        }
        let base = mutable.mutableBytes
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
        ) else {
            return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let thumbPath = "\(cacheDirPath)/\(key).thumb"
        _ = writeAtomicPOSIX(bytes: base, count: totalBytes, toPath: thumbPath)
        let sz = CGSize(width: w, height: h)
        cacheSizeInMemory(key, sz)
        if let decoded = makeZeroCopyCGImage(nsData: mutable, width: w, height: h, bytesPerRow: bpr) {
            let image = NSImage(cgImage: decoded, size: sz)
            memoryCache.setObject(CachedImageEntry(image), forKey: key as NSString, cost: totalBytes)
            return image
        }
        return NSImage(cgImage: cg, size: sz)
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
