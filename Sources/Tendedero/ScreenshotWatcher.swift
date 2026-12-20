import Foundation

/// Watches the folder macOS saves screenshots to and reports new ones.
/// Tendedero never takes screenshots itself: you keep your usual shortcut
/// (or CleanShot, or anything else) and the line just picks them up.
final class ScreenshotWatcher {
    let folder: URL
    /// On the Desktop we only accept real screenshots, tagged by macOS with an
    /// extended attribute. In a dedicated folder, any image counts.
    private let onlyTaggedScreenshots: Bool
    /// Screen recordings carry no tag, so they are only picked up in
    /// the selected capture folder, including a custom destination.
    private let acceptsRecordings: Bool
    /// The names in the folder at the last listing.
    private var known: Set<String>?
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    /// A `start()` that is still waiting on the folder, off the main thread.
    private var starting = false
    /// A folder listing that is still on its way, off the main thread.
    private var listing = false
    /// A capture landed while that listing was in flight.
    private var missed = false
    /// When the last listing ended and how long it took. A folder that
    /// changes all the time, like one iCloud or a browser keeps writing to,
    /// is listed at most a tenth of the time.
    private var listedAt = Date.distantPast
    private var listingCost: TimeInterval = 0
    /// `stop()` arrived while one of the two was still pending.
    private var stopped = false
    private let onNew: (URL) -> Void
    private let onChange: () -> Void
    /// New images still being written, with their size when last checked.
    /// A watched folder like Downloads gets files that appear under their
    /// final name and fill in over seconds; hung at once, they stayed cut off.
    private var unfinished: [URL: Int] = [:]
    private var checkingUnfinished = false
    /// When each of those was first seen. One that is still not whole after
    /// ten minutes, a stalled download or a broken file, is let go.
    private var firstSeen: [URL: Date] = [:]

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "webp"]

    static let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")

    /// Watches the folder macOS saves screenshots to, or a given folder.
    /// `anyImage` takes every new image even on the Desktop, for a folder
    /// the user chose to watch.
    init(folder: URL? = nil, anyImage: Bool = false, onNew: @escaping (URL) -> Void, onChange: @escaping () -> Void) {
        self.onNew = onNew
        self.onChange = onChange
        self.folder = folder ?? Self.screenshotFolder()
        onlyTaggedScreenshots = !anyImage
            && self.folder.standardizedFileURL.path == Self.desktop.standardizedFileURL.path
        acceptsRecordings = self.folder.standardizedFileURL.path == Inbox.folder.standardizedFileURL.path
    }

    static func screenshotFolder() -> URL {
        let fm = FileManager.default
        // Read fresh through cfprefsd: inbox mode changes this value at runtime.
        CFPreferencesAppSynchronize("com.apple.screencapture" as CFString)
        // macOS 27 keeps it in "location-screenshot"; earlier versions in "location".
        let domain = "com.apple.screencapture" as CFString
        let raw = (CFPreferencesCopyAppValue("location-screenshot" as CFString, domain) as? String)
            ?? (CFPreferencesCopyAppValue("location" as CFString, domain) as? String)
        if let raw, !raw.isEmpty {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return url }
        }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    /// Anything created after the app launched counts as new, even if it
    /// landed before the watcher was ready (macOS may be asking for Desktop
    /// access at that moment).
    private let launchDate = Date()

    /// The folder is opened off the main thread, because `open()` blocks while
    /// macOS asks whether Tendedero may look inside it. On the Desktop that is
    /// the consent prompt, and it waits for an answer. Asking from
    /// `applicationDidFinishLaunching` meant the app had not finished launching
    /// while that was pending: no status item appeared, and the signal sources
    /// that put the screenshot settings back never ran.
    func start() {
        stopped = false
        guard source == nil, !starting else { return }
        starting = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fd = open(self.folder.path, O_EVTONLY)
            DispatchQueue.main.async { self.watch(fd) }
        }
    }

    /// Starts watching, then reads the folder. The watcher is live before the
    /// listing begins, so a capture that lands in between is not lost.
    private func watch(_ fd: Int32) {
        starting = false
        guard !stopped else {
            if fd >= 0 { close(fd) }
            return
        }
        guard fd >= 0 else {
            NSLog("Tendedero: cannot watch \(folder.path)")
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.scheduleScan() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        refresh()
    }

    /// Safe to call while `start()` or a listing is still pending: the file
    /// descriptor is closed as soon as it arrives, and a listing that lands
    /// afterwards is dropped.
    func stop() {
        stopped = true
        missed = false
        unfinished = [:]
        firstSeen = [:]
        pending?.cancel()
        pending = nil
        source?.cancel()
        source = nil
    }

    private func scheduleScan() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshWhenDue() }
        pending = work
        // macOS writes a hidden temp file and renames it; give it a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// After a slow listing, the next one waits nine times as long. Checked
    /// when it is due rather than when the change came in, which may have been
    /// while the previous listing was still running.
    private func refreshWhenDue() {
        // Never more than two seconds, however slow the folder.
        let wait = min(listedAt.addingTimeInterval(listingCost * 9).timeIntervalSinceNow, 2)
        guard wait > 0 else { return refresh() }
        let work = DispatchWorkItem { [weak self] in self?.refreshWhenDue() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Reads the folder off the main thread, because it can be the Desktop
    /// or a folder with thousands of files. Every change, even a hidden temp
    /// file coming and going, lists it again, so a listing is only the names;
    /// what each file is, and when it was made, is asked of the new ones alone.
    private func refresh() {
        guard !listing else {
            missed = true
            return
        }
        listing = true
        let previous = known
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let began = Date()
            let scanned = self.scanDirectory(needDates: previous == nil)
            let names = scanned.names
            let fresh: [URL]
            if let previous {
                fresh = names.subtracting(previous).map(self.url).filter(self.isCandidate)
                    .map { ($0, self.creationDate($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
            } else {
                let launch = self.launchDate
                fresh = scanned.freshCandidates(newerOrEqual: launch)
                    .compactMap { (name, created) -> (URL, Date)? in
                        let u = self.url(name)
                        return self.isCandidate(u) ? (u, created) : nil
                    }
                    .sorted { $0.1 < $1.1 }
                    .map(\.0)
            }
            // Only the listing itself counts, not the wait for the main thread.
            // The first one reads every file's date once and is left out.
            let cost = previous == nil ? 0 : Date().timeIntervalSince(began) * 2
            DispatchQueue.main.async {
                self.adopt(names, fresh, first: previous == nil)
                self.listedAt = Date()
                // Twice the listing: letting go of the previous one costs
                // about as much as making the new one.
                self.listingCost = cost
                // A change that came in meanwhile waits its turn like any other.
                if self.missed, !self.stopped {
                    self.missed = false
                    self.scheduleScan()
                }
            }
        }
    }

    /// Takes a finished listing and reports what is new.
    private func adopt(_ names: Set<String>, _ fresh: [URL], first: Bool) {
        listing = false
        guard !stopped else { return }
        if !fresh.isEmpty { report(fresh) }
        known = names
        if !first { onChange() }
    }

    /// Hangs what is complete and waits for the rest. Screenshots macOS takes
    /// arrive whole, so they hang with no delay; an image still being written
    /// is looked at again every half second until it is whole.
    private func report(_ urls: [URL], sizes: [URL: Int] = [:]) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let checked = urls.map { url -> (URL, Int?, Bool) in
                let size = Self.fileSize(url)
                let whole = size.map { Self.isWhole(url, size: $0, before: sizes[url]) } ?? false
                if whole {
                    _ = makeThumbnail(url, syncCacheWrite: true)
                }
                return (url, size, whole)
            }
            DispatchQueue.main.async {
                guard !self.stopped else { return }
                for (url, size, whole) in checked {
                    let since = self.firstSeen[url] ?? Date()
                    if whole {
                        self.unfinished[url] = nil
                        self.firstSeen[url] = nil
                        self.onNew(url)
                    } else if let size, Date().timeIntervalSince(since) < 600 {
                        self.unfinished[url] = size
                        self.firstSeen[url] = since
                    } else {
                        // Gone before it was finished, a download that was
                        // cancelled, or never finished at all.
                        self.unfinished[url] = nil
                        self.firstSeen[url] = nil
                    }
                }
                self.checkUnfinishedLater()
            }
        }
    }

    private func checkUnfinishedLater() {
        guard !unfinished.isEmpty, !checkingUnfinished else { return }
        checkingUnfinished = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.checkingUnfinished = false
            guard !self.stopped, !self.unfinished.isEmpty else { return }
            let waiting = self.unfinished
            self.report(Array(waiting.keys), sizes: waiting)
        }
    }

    /// Asked of the file system each time: a URL keeps the resource values it
    /// read once, and a file still being written would seem to stop growing.
    private static func fileSize(_ url: URL) -> Int? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return Int(st.st_size)
    }

    /// Whether an image has been written to the end. Most formats say where
    /// they end, so a cut-off file is told apart at once; ImageIO alone does
    /// not, and draws the missing part as empty. For the rest, a size that
    /// held still for half a second has to do. Recordings arrive whole: macOS
    /// moves them into the folder once they are saved.
    static func isWhole(_ url: URL, size: Int, before: Int?) -> Bool {
        if isRecording(url) { return true }
        guard size > 0 else { return false }
        let ext = url.pathExtension.lowercased()
        if ext != "png" && ext != "jpg" && ext != "jpeg" && ext != "gif" && ext != "webp" && ext != "heic" && ext != "heif" {
            return before == size
        }
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY)
        }
        guard fd >= 0 else { return false }
        defer { close(fd) }

        switch ext {
        case "png":
            guard size >= 12 else { return false }
            var tail = [UInt8](repeating: 0, count: 12)
            let readCount = tail.withUnsafeMutableBytes { buf in
                pread(fd, buf.baseAddress, 12, off_t(size - 12))
            }
            return readCount == 12 && tail == [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
        case "jpg", "jpeg":
            let tailLen = min(size, 32)
            var tail = [UInt8](repeating: 0, count: tailLen)
            let readCount = tail.withUnsafeMutableBytes { buf in
                pread(fd, buf.baseAddress, tailLen, off_t(size - tailLen))
            }
            guard readCount == tailLen else { return false }
            return zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
        case "gif":
            var lastByte: UInt8 = 0
            let readCount = pread(fd, &lastByte, 1, off_t(size - 1))
            return readCount == 1 && lastByte == 0x3B
        case "webp":
            guard size >= 8 else { return false }
            var h = [UInt8](repeating: 0, count: 8)
            let readCount = h.withUnsafeMutableBytes { buf in
                pread(fd, buf.baseAddress, 8, 0)
            }
            guard readCount == 8, h[0] == 0x52, h[1] == 0x49, h[2] == 0x46, h[3] == 0x46 else { return false }
            let declared = Int(h[4]) | Int(h[5]) << 8 | Int(h[6]) << 16 | Int(h[7]) << 24
            return size >= declared + 8
        case "heic", "heif":
            return isoBoxesEnd(fd: fd, size: size)
        default:
            return before == size
        }
    }

    /// HEIC is a chain of boxes, each starting with its length: whole when the
    /// last one ends where the file does.
    private static func isoBoxesEnd(fd: Int32, size: Int) -> Bool {
        var offset = 0
        var header = [UInt8](repeating: 0, count: 16)
        while offset < size {
            let count = header.withUnsafeMutableBytes { buf in
                pread(fd, buf.baseAddress, 16, off_t(offset))
            }
            guard count >= 8 else { return false }
            var length = header[0..<4].reduce(0) { $0 << 8 | Int($1) }
            if length == 1 {
                guard count >= 16 else { return false }
                length = header[8..<16].reduce(0) { $0 << 8 | Int($1) }
            } else if length == 0 {
                return true
            }
            guard length >= 8 else { return false }
            offset += length
        }
        return offset == size
    }

    private struct DirectoryScan {
        var names: Set<String>
        var candidates: [(String, Date)]
        func freshCandidates(newerOrEqual date: Date) -> [(String, Date)] {
            candidates.filter { $0.1 >= date }
        }
    }

    /// Uses POSIX opendir/readdir + fstatat on the open directory fd so first-scan
    /// creation-date filtering avoids 500 path lookups and Foundation URL allocations.
    private func scanDirectory(needDates: Bool) -> DirectoryScan {
        guard let dir = folder.withUnsafeFileSystemRepresentation({ opendir($0) }) else {
            return DirectoryScan(names: [], candidates: [])
        }
        defer { closedir(dir) }
        let dirfd = Darwin.dirfd(dir)
        var names = Set<String>()
        var candidates: [(String, Date)] = []
        let launchThreshold = launchDate
        while let entry = readdir(dir) {
            withUnsafePointer(to: &entry.pointee.d_name) { rawPtr in
                rawPtr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { namePtr in
                    if namePtr[0] == 0x2E { return } // skip ".", "..", and hidden dot-files
                    let name = String(cString: namePtr)
                    names.insert(name)
                    if needDates {
                        var st = stat()
                        if fstatat(dirfd, namePtr, &st, AT_SYMLINK_NOFOLLOW) == 0 {
                            let created = Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec)
                                               + TimeInterval(st.st_birthtimespec.tv_nsec) / 1_000_000_000.0)
                            if created >= launchThreshold {
                                candidates.append((name, created))
                            }
                        }
                    }
                }
            }
        }
        return DirectoryScan(names: names, candidates: candidates)
    }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    private func creationDate(_ url: URL) -> Date {
        var st = stat()
        let ok = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return stat(path, &st) == 0
        }
        guard ok else { return .distantPast }
        return Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec)
                    + TimeInterval(st.st_birthtimespec.tv_nsec) / 1_000_000_000.0)
    }

    private func isCandidate(_ url: URL) -> Bool {
        if isRecording(url) { return acceptsRecordings }
        guard Self.imageExtensions.contains(url.pathExtension.lowercased()) else { return false }
        return onlyTaggedScreenshots ? isScreenCapture(url) : true
    }

    private func isScreenCapture(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
        }
    }
}
