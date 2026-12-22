import AppKit
import os
import SwiftUI
import UniformTypeIdentifiers

/// Where copied text and links are kept: next to the screenshots folder, not
/// in it, so a note is known by where it lives and never mixed with captures.
enum NoteFolder {
    /// Fixed, so it stays put even if screenshots ever go somewhere else.
    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tendedero/Notes", isDirectory: true)
    private static let standardizedPath = url.standardizedFileURL.path

    static func contains(_ url: URL) -> Bool {
        let p = url.path
        if !p.contains("//") && !p.contains("/./") && !p.contains("/../") {
            let trimmed = (p.count > 1 && p.hasSuffix("/")) ? String(p.dropLast()) : p
            if let slash = trimmed.lastIndex(of: "/") {
                let parent = slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
                if parent == standardizedPath { return true }
            }
        }
        let parent = url.deletingLastPathComponent()
        if parent.path == standardizedPath { return true }
        return parent.standardizedFileURL.path == standardizedPath
    }

    /// Whether a file from elsewhere, such as Finder, can hang as a note.
    static func isTextFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .plainText) || type.conforms(to: .rtf)
    }

    /// A text file hung from Finder is copied in, so it becomes a note and
    /// the original stays untouched. Plain text of any kind (Markdown,
    /// source code) is kept as .txt. Huge files are left alone.
    static func adopt(_ source: URL) -> URL? {
        if contains(source) { return source }
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path))?[.size] as? Int ?? 0
        guard isTextFile(source), size <= 1_000_000 else { return nil }
        // Styled text stays RTF and Markdown stays Markdown; any other plain
        // text becomes .txt.
        let kind = source.pathExtension.lowercased()
        let ext = kind == "rtf" ? "rtf" : ["md", "markdown"].contains(kind) ? "md" : "txt"
        let base = source.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        var target = url.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = url.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return target
        } catch {
            return nil
        }
    }
}

/// What a copied text shows on the line: its first line as a title, the
/// rest as the body, or the whole of it as code, and when it was copied.
struct Note: Equatable {
    var title: String
    var body: String
    var code: Bool
    var date: Date
    /// When its file last changed, to notice an edit made in another app.
    var modified: Date? = nil
    /// A copy that is just a web address hangs as a link: its site and path.
    var link: URL? = nil
    /// Written in Markdown: shown formatted, copied back as written.
    var markdown = false
    /// Pre-folded search string so incremental keystroke filtering does not re-fold.
    let foldedSearchText: String

    init(title: String, body: String, code: Bool, date: Date,
         modified: Date? = nil, link: URL? = nil, markdown: Bool = false) {
        self.title = title
        self.body = body
        self.code = code
        self.date = date
        self.modified = modified
        self.link = link
        self.markdown = markdown
        var parts = [title, body]
        if let link { parts += [link.host ?? "", link.path] }
        self.foldedSearchText = SearchIndex.fold(parts.joined(separator: "\n"))
    }

    /// Read once per thumbnail and kept, so drawing the line never touches
    /// the disk.
    @MainActor private static var cache: [URL: Note] = [:]

    @MainActor static func cached(_ url: URL) -> Note? {
        if let note = cache[url] { return note }
        return reload(url)
    }

    /// What is cached, without reading the file.
    @MainActor static func peek(_ url: URL) -> Note? { cache[url] }

    /// Read from the file system each time: URL resource values are cached.
    nonisolated static func modificationTimestamp(_ url: URL) -> Double? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
    }

    nonisolated static func modificationDate(_ url: URL) -> Date? {
        modificationTimestamp(url).map { Date(timeIntervalSince1970: $0) }
    }

    @MainActor @discardableResult static func reload(_ url: URL) -> Note? {
        guard var note = read(url) else { return nil }
        note.modified = modificationDate(url)
        if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
        cache[url] = note
        return note
    }

    private static func read(_ url: URL) -> Note? {
        var text: String
        var monospaced = false
        if url.pathExtension.lowercased() == "rtf" {
            guard let data = try? Data(contentsOf: url),
                  let rich = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
            text = rich.string
            if rich.length > 0, let font = rich.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
                monospaced = font.isFixedPitch
            }
        } else {
            // Decoded whole, then cut: cutting the bytes first could split a
            // character in two and fail the whole note.
            guard let data = try? Data(contentsOf: url) else { return nil }
            text = String(decoding: data, as: UTF8.self)
        }
        text = String(text.prefix(4000))
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = webAddress(trimmed), let host = link.host {
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return Note(title: site, body: trimmed, code: false, date: date, link: link)
        }
        // Markdown before code: a list can look like code at a glance.
        let kind = url.pathExtension.lowercased()
        if kind == "md" || (kind != "rtf" && !monospaced && Markdown.looks(trimmed)) {
            let lines = trimmed.components(separatedBy: .newlines)
            let first = lines.first ?? ""
            let rest = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            // "# Shopping" is the title; a note that starts with a list, a
            // quote or code has none, and neither does a long first line.
            if let heading = Markdown.heading(first) {
                return Note(title: heading, body: rest, code: false, date: date, markdown: true)
            }
            if Markdown.startsBlock(first) || first.count > titleLimit {
                return Note(title: "", body: trimmed, code: false, date: date, markdown: true)
            }
            return Note(title: first, body: rest, code: false, date: date, markdown: true)
        }
        if monospaced || looksLikeCode(trimmed) {
            return Note(title: "", body: trimmed, code: true, date: date)
        }
        let lines = trimmed.components(separatedBy: .newlines)
        let title = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
        // A title is short. A long first line is the start of a paragraph,
        // as most copied text is: then it all reads as body.
        if title.count > titleLimit {
            return Note(title: "", body: trimmed, code: false, date: date)
        }
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Note(title: title, body: body, code: false, date: date)
    }

    /// About two lines of a card in bold.
    private static let titleLimit = 60

    private static let linkDetectorLock = OSAllocatedUnfairLock<NSDataDetector?>(
        initialState: try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    )

    static func detectLinkMatches(in text: String) -> [(range: NSRange, url: URL?)] {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return linkDetectorLock.withLock { detector in
            (detector?.matches(in: text, range: range) ?? []).map { ($0.range, $0.url) }
        }
    }

    /// The whole copy is one web address, and nothing else.
    static func webAddress(_ text: String) -> URL? {
        guard !text.isEmpty,
              !text.contains(where: \.isWhitespace),
              text.contains(".") || text.contains("://") else { return nil }
        let length = (text as NSString).length
        let match: (Int, URL?)? = linkDetectorLock.withLock { detector in
            guard let first = detector?.firstMatch(in: text, range: NSRange(location: 0, length: length)) else {
                return nil
            }
            return (first.range.length, first.url)
        }
        guard let match,
              match.0 == length,
              let url = match.1, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    /// What follows the site, for the line under it: "/reel/DfhgD7X". The
    /// query is left out: it is mostly tracking. Copying and opening keep it.
    var linkPath: String {
        guard let path = link?.path, path != "/" else { return "" }
        return path
    }

    /// Several lines that are indented, end like code or are full of the
    /// symbols prose rarely uses.
    private static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return false }
        let codeLike = lines.filter { line in
            line.hasPrefix("  ") || line.hasPrefix("\t")
                || ["{", "}", ";", "\\", ")", "=>", "->"].contains { line.hasSuffix($0) }
        }
        let symbols = text.filter { "{}[]();=<>$#|\\".contains($0) }.count
        return codeLike.count * 2 >= lines.count || symbols * 12 >= text.count
    }

    private static let dateFormatterLock = OSAllocatedUnfairLock<(localeID: String, formatter: DateFormatter)?>(initialState: nil)

    /// Formats any card timestamp using the thread-safe cached relative formatter.
    static func formatDate(_ date: Date) -> String {
        let localeID = Bundle.main.preferredLocalizations.first ?? "en"
        return dateFormatterLock.withLock { cached in
            let formatter: DateFormatter
            if let cached, cached.localeID == localeID {
                formatter = cached.formatter
            } else {
                let f = DateFormatter()
                f.locale = Locale(identifier: localeID)
                f.dateStyle = .short
                f.timeStyle = .short
                f.doesRelativeDateFormatting = true
                cached = (localeID, f)
                formatter = f
            }
            return formatter.string(from: date)
        }
    }

    /// "Today, 16:02", in the language the menus speak.
    var dateText: String {
        Self.formatDate(date)
    }
}

/// A hand-written journal note sheet with warm ink, dashed title divider,
/// terracotta links, and cream acid-free paper tones in light and dark mode.
struct NoteSheet: View, Equatable {
    let note: Note
    let width: CGFloat
    /// The height the line gives it; none to take what the text needs.
    var height: CGFloat? = nil
    /// Set false when hosted inside `PeggedView`'s outer paper frame.
    var opaquePaper: Bool = true

    static func == (lhs: NoteSheet, rhs: NoteSheet) -> Bool {
        lhs.note == rhs.note
            && lhs.width == rhs.width
            && lhs.height == rhs.height
            && lhs.opaquePaper == rhs.opaquePaper
    }

    @Environment(\.colorScheme) private var scheme

    /// Everything is drawn for a card 136 points wide and scaled from there.
    private var u: CGFloat { width / 136 }
    private var dark: Bool { scheme == .dark }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        Group {
            if note.link != nil {
                VStack(spacing: 0) {
                    Spacer(minLength: 10 * u)
                    VStack(spacing: 3.2 * u) {
                        Image(systemName: "link")
                            .font(.system(size: 14.5 * u, weight: .medium))
                            .foregroundStyle(palette.inkBody)
                            .padding(.bottom, 0.5 * u)
                        Text(note.title)
                            .font(.system(size: 11.5 * u, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !note.linkPath.isEmpty {
                            Text(note.linkPath)
                                .font(.system(size: 8.8 * u, weight: .medium))
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 6 * u)
                    Text(note.dateText)
                        .font(.system(size: 7.5 * u))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .layoutPriority(2)
                }
                .padding(.top, 8 * u)
                .padding(.horizontal, 9 * u)
                .padding(.bottom, 4.5 * u)
                .frame(width: width, height: height, alignment: .center)
            } else {
                VStack(alignment: .leading, spacing: 3 * u) {
                    if note.code {
                        Text(note.body)
                            .font(.system(size: 7.5 * u, design: .monospaced))
                            .foregroundStyle(palette.inkPrimary)
                            .lineSpacing(1.2 * u)
                            // Code keeps its lines whole and is cut at the edge.
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(width: width - 28 * u, alignment: .leading)
                            .clipped()
                            .padding(5 * u)
                            .background(
                                RoundedRectangle(cornerRadius: 5 * u, style: .continuous)
                                    .fill(palette.codeFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5 * u, style: .continuous)
                                    .strokeBorder(palette.codeBorder, lineWidth: 0.6)
                            )
                            .layoutPriority(0)
                    } else {
                        if !note.title.isEmpty {
                            Text(note.markdown ? Markdown.inline(note.title) : AttributedString(note.title))
                                .font(.system(size: (note.body.isEmpty ? 12.5 : 11) * u, weight: .semibold, design: .rounded))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(2)
                                .layoutPriority(1)
                            if !note.body.isEmpty {
                                Line()
                                    .stroke(palette.dashedDivider,
                                            style: StrokeStyle(lineWidth: 1.15 * u, lineCap: .round, dash: [0, 3.0 * u]))
                                    .frame(height: 1.2 * u)
                                    .padding(.vertical, 1 * u)
                            }
                        }
                        if !note.body.isEmpty, note.markdown {
                            Text(Markdown.swiftUI(note.body, size: (note.title.isEmpty ? 9.5 : 8.5) * u,
                                                  ink: palette.inkPrimary,
                                                  soft: palette.inkBody,
                                                  link: palette.linkAccent))
                                .lineSpacing(0.6 * u)
                                .layoutPriority(0)
                        } else if !note.body.isEmpty {
                            Text(linked(note.body, palette: palette))
                                // Without a title, the words are the note: a little bigger.
                                .font(.system(size: (note.title.isEmpty ? 9.5 : 8.5) * u))
                                .foregroundStyle(palette.inkBody)
                                .lineSpacing(0.6 * u)
                                .layoutPriority(0)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(note.dateText)
                        .font(.system(size: 7.5 * u))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .layoutPriority(2)
                }
                .padding(.top, 14.5 * u)
                .padding(.horizontal, 9 * u)
                .padding(.bottom, 4.5 * u)
                .frame(width: width, height: height, alignment: .topLeading)
            }
        }
        .background {
            if opaquePaper {
                LinearGradient(
                    colors: palette.paperGradientColors(.note),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private struct LinkedKey: Hashable {
        let text: String
        let dark: Bool
    }
    @MainActor private static var linkedCache: [LinkedKey: AttributedString] = [:]

    /// Links in the warm terracotta ink used across the journal cards.
    private func linked(_ text: String, palette: WashiPalette) -> AttributedString {
        let key = LinkedKey(text: text, dark: dark)
        if let cached = Self.linkedCache[key] { return cached }
        var result = AttributedString(text)
        for match in Note.detectLinkMatches(in: text) {
            guard let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].foregroundColor = palette.linkAccent
            result[lower..<upper].underlineStyle = .single
        }
        if Self.linkedCache.count >= 256 { Self.linkedCache.removeAll(keepingCapacity: true) }
        Self.linkedCache[key] = result
        return result
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// Reusable offscreen hosting view used purely for measuring natural NoteSheet height
/// without allocating/rasterizing a bitmap via ImageRenderer.
@MainActor
private let noteMeasuringHost: NSHostingView<AnyView> = {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    host.sizingOptions = []
    return host
}()

/// Computes the exact Note card pixel dimensions without bitmap rasterization,
/// hitting ThumbnailCache when available.
@MainActor func noteCardSize(_ url: URL, maxPixels: Int) -> CGSize? {
    let width: CGFloat = Layout.cardWidth - 14
    let cap: CGFloat = Layout.photoMaxHeight
    let scale = max(1, CGFloat(maxPixels) / width)
    if let cached = ThumbnailCache.cachedSize(for: url, maxPixels: maxPixels) {
        return cached
    }
    guard let note = Note.cached(url) else { return nil }
    noteMeasuringHost.rootView = AnyView(NoteSheet(note: note, width: width).environment(\.colorScheme, .light))
    noteMeasuringHost.frame = NSRect(x: 0, y: 0, width: width, height: 1000)
    let measured = noteMeasuringHost.fittingSize.height
    let height = min(cap, max(width * 0.42, measured > 0 ? measured : cap))
    let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    ThumbnailCache.saveSize(size, for: url, maxPixels: maxPixels)
    return size
}

/// The note as a picture, measured in pixels like a photo's thumbnail. For
/// the line and the flight it has the card's shape; held in front of you it
/// is a bigger sheet with the whole text.
@MainActor func noteCard(_ url: URL, maxPixels: Int, full: Bool = false) -> NSImage? {
    let note: Note?
    if !full, let cached = Note.peek(url) {
        let diskModified = Note.modificationDate(url)
        if diskModified == cached.modified || diskModified == nil {
            note = cached
        } else {
            note = Note.reload(url)
        }
    } else {
        note = Note.reload(url)
    }
    guard let note else { return nil }
    let width: CGFloat = full ? 260 : Layout.cardWidth - 14
    let cap: CGFloat = full ? 700 : Layout.photoMaxHeight
    let dark = (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let scheme: ColorScheme = dark ? .dark : .light
    noteMeasuringHost.rootView = AnyView(NoteSheet(note: note, width: width).environment(\.colorScheme, scheme))
    noteMeasuringHost.frame = NSRect(x: 0, y: 0, width: width, height: 1000)
    let measured = noteMeasuringHost.fittingSize.height
    let height = min(cap, max(width * 0.42, measured > 0 ? measured : cap))
    let renderer = ImageRenderer(content: NoteSheet(note: note, width: width, height: height).environment(\.colorScheme, scheme))
    renderer.scale = full ? 2 : max(1, CGFloat(maxPixels) / width)
    guard let cg = renderer.cgImage else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

/// A hidden password's face: a keyring of three translucent keys, in the
/// spirit of the Passwords app's icon, over the dots of a secure field. Not
/// shaped like a screenshot: a small square, as a widget is, all glass on
/// the line, with no background of its own. Drawn here, never from a file.
struct SecretFace: View {
    /// The square's side on a line of the size in use.
    static var side: CGFloat { (80 * Layout.size.scale).rounded() }
    var side: CGFloat = SecretFace.side
    var timestampText: String? = nil
    @Environment(\.colorScheme) private var scheme
    private static let keys = [Color(red: 0.784, green: 0.569, blue: 0.286),
                               Color(red: 0.451, green: 0.592, blue: 0.443),
                               Color(red: 0.761, green: 0.431, blue: 0.263)]

    /// Drawn for a square 80 points wide and scaled from there.
    private var u: CGFloat { side / 80 }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        VStack(spacing: 0) {
            Spacer(minLength: 12 * u)
            ZStack {
                ForEach(0..<3) { i in
                    Image(systemName: "key.fill")
                        .font(.system(size: 20 * u, weight: .medium))
                        .foregroundStyle(Self.keys[i].opacity(0.88))
                        .offset(x: CGFloat(i - 1) * 9.5 * u)
                }
            }
            Spacer(minLength: 6 * u)
            HStack(spacing: 2.5 * u) {
                ForEach(0..<8, id: \.self) { _ in
                    Circle().frame(width: 4.3 * u, height: 4.3 * u)
                }
            }
            .foregroundStyle(palette.inkPrimary)
            if let timestampText, !timestampText.isEmpty {
                Spacer(minLength: 5 * u)
                Text(timestampText)
                    .font(.system(size: 7.5 * max(0.85, u)))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 4 * u)
            } else {
                Spacer(minLength: 10 * u)
            }
        }
        .padding(.bottom, 4.5 * u)
        .frame(width: side, height: side)
        .accessibilityLabel(L("Passwords"))
    }
}

/// The same face as a picture, for what needs one: the fall, a drag image.
@MainActor func secretCard(timestampText: String? = nil) -> NSImage? {
    let dark = (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let palette = WashiPalette(dark: dark)
    let face = SecretFace(timestampText: timestampText)
        .background(
            LinearGradient(
                colors: palette.paperGradientColors(.note),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .environment(\.colorScheme, dark ? .dark : .light)
    let renderer = ImageRenderer(content: face)
    renderer.scale = 2
    guard let cg = renderer.cgImage else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

// MARK: Held in front of you

/// How big a held note's words are. Stretching the window reflows the
/// text at this size; zooming changes it.
final class NoteScale: ObservableObject {
    /// The sheet is drawn for 260 points wide when held.
    static let natural: CGFloat = 260 / 136
    @Published var u: CGFloat = NoteScale.natural
}

/// A note held in front of you: the same sheet, with real text you can
/// select, copy and scroll, and links you can click. Stretch it to any
/// shape and the text reflows; zoom it and everything grows.
struct HeldNote: View {
    let note: Note
    @ObservedObject var scale: NoteScale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let u = scale.u
            let dark = scheme == .dark
            let palette = WashiPalette(dark: dark)
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if note.code {
                        NoteText(note: note, u: u, dark: dark)
                            .padding(5 * u)
                            .background(
                                RoundedRectangle(cornerRadius: 5 * u, style: .continuous)
                                    .fill(palette.codeFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5 * u, style: .continuous)
                                    .strokeBorder(palette.codeBorder, lineWidth: 0.6)
                            )
                    } else {
                        NoteText(note: note, u: u, dark: dark)
                    }
                }
                .padding(.top, 9 * u)
                .padding(.horizontal, 9 * u)
                Text(note.dateText)
                    .font(.system(size: 7.5 * u))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 9 * u)
                    .padding(.vertical, 5 * u)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .background(
                LinearGradient(
                    colors: palette.paperGradientColors(.note),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }
}

/// The note's words in a read-only text view: selectable, scrollable when
/// long, code kept on whole lines and scrolled sideways.
private struct NoteText: NSViewRepresentable {
    let note: Note
    let u: CGFloat
    let dark: Bool

    final class Coordinator {
        var drawn: (CGFloat, Bool, String)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        if note.code {
            scroll.hasHorizontalScroller = true
            text.isHorizontallyResizable = true
            text.textContainer?.widthTracksTextView = false
            text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        let words = note.title + "\n" + note.body
        if let drawn = context.coordinator.drawn, abs(drawn.0 - u) < 0.01, drawn.1 == dark, drawn.2 == words { return }
        context.coordinator.drawn = (u, dark, words)
        let palette = WashiPalette(dark: dark)
        let link = palette.linkAccentNS
        text.linkTextAttributes = [.foregroundColor: link, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                   .cursor: NSCursor.pointingHand]
        text.textStorage?.setAttributedString(attributed(palette: palette))
    }

    private func attributed(palette: WashiPalette) -> NSAttributedString {
        let ink = palette.inkPrimaryNS
        let soft = palette.inkBodyNS
        let link = palette.linkAccentNS
        if note.code {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 1.2 * u
            return NSAttributedString(string: note.body, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 7.5 * u, weight: .regular),
                .foregroundColor: ink, .paragraphStyle: style])
        }
        let title = note.markdown ? String(Markdown.inline(note.title).characters) : note.title
        let result = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: (note.body.isEmpty ? 12.5 : 11) * u, weight: .semibold),
            .foregroundColor: ink])
        guard !note.body.isEmpty else { return result }
        if note.markdown {
            if !title.isEmpty { result.append(NSAttributedString(string: "\n")) }
            result.append(Markdown.appKit(note.body, size: (title.isEmpty ? 9.5 : 8.5) * u, ink: ink,
                                          soft: soft,
                                          link: link, lineSpacing: 1 * u))
            return result
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 1 * u
        style.paragraphSpacingBefore = note.title.isEmpty ? 0 : 3 * u
        let lead = note.title.isEmpty ? "" : "\n"
        let start = result.length + lead.utf16.count
        result.append(NSAttributedString(string: lead + note.body, attributes: [
            .font: NSFont.systemFont(ofSize: (note.title.isEmpty ? 9.5 : 8.5) * u),
            .foregroundColor: soft,
            .paragraphStyle: style]))
        for match in Note.detectLinkMatches(in: note.body) {
            guard let url = match.url else { continue }
            result.addAttribute(.link, value: url, range: NSRange(location: start + match.range.location, length: match.range.length))
        }
        return result
    }
}

// MARK: Edited elsewhere

/// Notices when a note's file is saved by another app, such as TextEdit
/// after a double click. Editors that save by replacing the file change the
/// folder, which is what this watches; the line also checks when it comes
/// down, for editors that write in place.
@MainActor final class NoteWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    func start() {
        guard source == nil else { return }
        try? FileManager.default.createDirectory(at: NoteFolder.url, withIntermediateDirectories: true)
        let fd = open(NoteFolder.url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.onChange() }
                self.pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }
}
