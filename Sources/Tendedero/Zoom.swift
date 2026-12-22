import AppKit
import SwiftUI

/// A closer look without clicking: resting the pointer on a photo opens a
/// larger copy of it just below the line. Moving along the line, it follows
/// the pointer from one card to the next at once; leaving the line closes
/// it. It is drawn in its own window, because the line's strip is only as
/// tall as the cards, and it never takes a click.
///
/// Ported from upstream PR #65 by Denis Mennesson, without the sticky notes
/// it was built on.
@MainActor
final class Zoom {
    /// Zoom on hover, from the menu bar. Off until chosen.
    private static let isEnabledCache = CachedDefault { UserDefaults.standard.bool(forKey: "zoomOn") }
    static var isEnabled: Bool {
        get { isEnabledCache.value }
        set { isEnabledCache.set(newValue) { UserDefaults.standard.set(newValue, forKey: "zoomOn") } }
    }

    /// How long the pointer rests on a card before it opens. Long enough
    /// that sweeping across the line does not set it off.
    private static let delay: TimeInterval = 0.35
    /// Crossing the gap between two cards does not close it.
    private static let grace: TimeInterval = 0.15
    /// Room around the card for its shadow.
    private static let margin: CGFloat = 40
    /// Below the card, clear of the Copied label.
    private static let gap: CGFloat = 34
    private static let maxSize = CGSize(width: 560, height: 420)

    private let window: NSPanel
    private let host = NSHostingView(rootView: ZoomView(image: nil, size: .zero))
    var currentShownImage: NSImage? { host.rootView.image }
    private let hiResCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 16
        return c
    }()
    private var decodeTask: Task<Void, Never>?

    private(set) var shownID: UUID?
    private var shownThumb: NSImage?
    private var shownFileKey: String?
    private(set) var candidate: UUID?
    private var candidateSince = Date.distantPast
    private var lostSince: Date?
    /// Changes each time it opens, so it grows in again then, and only then.
    private var generation = 0

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        host.sizingOptions = []
        window.contentView = host
    }

    /// Called many times a second with the card under the pointer, if any,
    /// and its frame in screen coordinates.
    func update(_ item: Pegged?, card: CGRect?, on screen: NSScreen?) {
        let now = Date()
        guard let item, let card, let screen else {
            candidate = nil
            guard shownID != nil else { return }
            let since = lostSince ?? now
            lostSince = since
            if now.timeIntervalSince(since) >= Self.grace { hide() }
            return
        }
        lostSince = nil
        if let shown = shownID {
            // Still the same card: follow it if the line scrolls.
            if shown == item.id {
                show(item, card: card, on: screen)
                return
            }
            // Another card: close this one and wait again, as for the first.
            hide()
        }
        if candidate != item.id {
            candidate = item.id
            candidateSince = now
        } else if now.timeIntervalSince(candidateSince) >= Self.delay {
            show(item, card: card, on: screen)
        }
    }

    var needsTick: Bool { candidate != nil || lostSince != nil }

    func hide() {
        candidate = nil
        lostSince = nil
        decodeTask?.cancel()
        decodeTask = nil
        guard shownID != nil else { return }
        shownID = nil
        shownThumb = nil
        shownFileKey = nil
        window.orderOut(nil)
    }

    private func show(_ item: Pegged, card: CGRect, on screen: NSScreen) {
        let visible = screen.visibleFrame
        // The free space under the line, the same whichever card it is.
        let top = screen.frame.maxY - Layout.panelHeight - Self.gap
        let room = CGSize(width: min(Self.maxSize.width, visible.width - 32),
                          height: min(Self.maxSize.height, top - visible.minY - 32))
        guard room.width > 120, room.height > 120 else { return hide() }

        // A photo in its glass frame, as on the line, never past its own size.
        let photo = item.isGenericFile ? PeggedView.photoSize(for: item) : item.thumb.size
        guard photo.width > 0, photo.height > 0 else { return hide() }
        let inner = CGSize(width: room.width - Frame.inset * 2, height: room.height - Frame.inset * 2)
        let scale = min(inner.width / photo.width, inner.height / photo.height)
        let innerSize = CGSize(width: photo.width * scale, height: photo.height * scale)
        let size = CGSize(width: innerSize.width + Frame.inset * 2, height: innerSize.height + Frame.inset * 2)

        // Always in the middle of the screen, so it does not move from card
        // to card. Lower only on a screen so small it would cover the line.
        let content = CGRect(x: visible.midX - size.width / 2,
                             y: min(visible.midY - size.height / 2, top - size.height),
                             width: size.width, height: size.height)
        let frame = content.insetBy(dx: -Self.margin, dy: -Self.margin).integral

        let appearanceTag = item.isText
            ? (((NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) ? "dark" : "light")
            : ""
        let pixels = Int(max(size.width, size.height) * screen.backingScaleFactor)
        let fileKey = item.isGenericFile
            ? "\(item.url.path)|\(item.hasContentThumbnail)|\(Int(innerSize.width.rounded()))x\(Int(innerSize.height.rounded()))"
            : (item.isText ? "\(item.url.path)|\(appearanceTag)|\(pixels)" : "")
        if item.id != shownID || item.thumb !== shownThumb || ((item.isGenericFile || item.isText) && shownFileKey != fileKey) {
            if shownID == nil { generation += 1 }
            decodeTask?.cancel()
            decodeTask = nil
            shownID = item.id
            shownThumb = item.thumb
            shownFileKey = fileKey

            let tapeTone: WashiPalette.TapeTone? = item.isText
                ? (Note.cached(item.url)?.link != nil ? .sage : .peach)
                : nil
            let cardRadius = Frame.radius(for: item)

            if item.isGenericFile {
                let payload = ZoomFileCard(
                    url: item.url,
                    thumb: item.thumb,
                    hasContentThumbnail: item.hasContentThumbnail,
                    innerSize: innerSize
                )
                host.rootView = ZoomView(image: nil, size: size, generation: generation,
                                         paperRadius: cardRadius, fileCard: payload)
            } else {
                let mtime = Note.modificationTimestamp(item.url) ?? item.modified?.timeIntervalSince1970 ?? 0
                let cacheKey = "\(item.url.path)|\(mtime)|\(pixels)|\(appearanceTag)" as NSString
                if let cachedHiRes = hiResCache.object(forKey: cacheKey) {
                    host.rootView = ZoomView(image: cachedHiRes, size: size, generation: generation,
                                             paperRadius: cardRadius, tapeTone: tapeTone)
                } else {
                    // Show ready thumbnail immediately, then upgrade asynchronously with zero first-frame hitch.
                    host.rootView = ZoomView(image: item.thumb, size: size, generation: generation,
                                             paperRadius: cardRadius, tapeTone: tapeTone)
                    let targetID = item.id
                    let targetGen = generation
                    let url = item.url
                    if item.isText {
                        decodeTask = Task { @MainActor [weak self] in
                            await Task.yield()
                            guard !Task.isCancelled, let self,
                                  self.shownID == targetID, self.generation == targetGen else { return }
                            guard let decoded = noteCard(url, maxPixels: pixels) else { return }
                            guard !Task.isCancelled,
                                  self.shownID == targetID, self.generation == targetGen else { return }
                            self.hiResCache.setObject(decoded, forKey: cacheKey)
                            self.host.rootView = ZoomView(image: decoded, size: size, generation: self.generation,
                                                     paperRadius: cardRadius, tapeTone: tapeTone)
                        }
                    } else {
                        decodeTask = Task { [weak self] in
                            let decoded = await Task.detached(priority: .userInitiated) {
                                makeThumbnail(url, maxPixels: pixels)
                            }.value
                            guard !Task.isCancelled, let self, let decoded,
                                  self.shownID == targetID, self.generation == targetGen else { return }
                            self.hiResCache.setObject(decoded, forKey: cacheKey)
                            self.host.rootView = ZoomView(image: decoded, size: size, generation: self.generation,
                                                     paperRadius: cardRadius, tapeTone: tapeTone)
                        }
                    }
                }
            }
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}

struct ZoomFileCard {
    let url: URL
    let thumb: NSImage
    let hasContentThumbnail: Bool
    let innerSize: CGSize
}

struct ZoomView: View {
    let image: NSImage?
    let size: CGSize
    var generation = 0
    var paperRadius: CGFloat = Frame.photoRadius
    var tapeTone: WashiPalette.TapeTone? = nil
    var fileCard: ZoomFileCard? = nil

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        let innerW = size.width - Frame.inset * 2
        let innerH = size.height - Frame.inset * 2
        if let fileCard {
            let isPaperCard = !fileCard.hasContentThumbnail
            let innerRadius = max(isPaperCard ? 1.5 : 0.5, paperRadius - Frame.inset)
            let paper: WashiPalette.PaperKind = fileCard.hasContentThumbnail ? .photo : .kraft
            Grown(generation: generation) {
                FileCardView(
                    url: fileCard.url,
                    thumb: fileCard.thumb,
                    hasContentThumbnail: fileCard.hasContentThumbnail,
                    size: fileCard.innerSize,
                    opaquePaper: false
                )
                .frame(width: innerW, height: innerH)
                .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                .overlay {
                    if fileCard.hasContentThumbnail {
                        RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                            .strokeBorder(palette.photoInnerBorder, lineWidth: 0.5)
                    }
                }
                .padding(Frame.inset)
                .washiCardFrame(paper: paper, cornerRadius: paperRadius)
                .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.55 : 0.28), radius: 16, y: 9)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let image {
            let isPaperCard = tapeTone != nil || paperRadius > Frame.photoRadius
            let innerRadius = max(isPaperCard ? 1.5 : 0.5, paperRadius - Frame.inset)
            let paper: WashiPalette.PaperKind = tapeTone != nil ? .note : .photo
            Grown(generation: generation) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: innerW, height: innerH)
                    .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                    .overlay {
                        if tapeTone == nil {
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .strokeBorder(palette.photoInnerBorder, lineWidth: 0.5)
                        }
                    }
                    .padding(Frame.inset)
                    .washiCardFrame(paper: paper, cornerRadius: paperRadius)
                    .overlay(alignment: .top) {
                        if let tapeTone {
                            let scale = max(1.0, innerW / 136)
                            WashiTapeView(tone: tapeTone, scale: scale)
                                .offset(y: -4.5 * scale)
                        }
                    }
                    .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.55 : 0.28), radius: 16, y: 9)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Grows in from the card above it when it opens.
private struct Grown<Content: View>: View {
    let generation: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        Inner(content: content).id(generation)
    }

    private struct Inner: View {
        let content: () -> Content
        @State private var shown = false

        var body: some View {
            content()
                .scaleEffect(shown ? 1 : 0.9, anchor: .top)
                .opacity(shown ? 1 : 0)
                .onAppear {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { shown = true }
                }
        }
    }
}
