import SwiftUI

enum Layout {
    /// How big the photos hang, from Size in the menu bar. The clip, the rope
    /// and the glass frame keep their size; the photos and the room they take
    /// grow or shrink. Medium is the original size.
    enum Size: String, CaseIterable {
        case small, medium, large

        var scale: CGFloat {
            switch self {
            case .small: 0.8
            case .medium: 1
            case .large: 1.35
            }
        }
    }

    private static let sizeCache = CachedDefault<Size> {
        Size(rawValue: UserDefaults.standard.string(forKey: "lineSize") ?? "") ?? .medium
    }
    static var size: Size {
        get { sizeCache.value }
        set { sizeCache.set(newValue) { UserDefaults.standard.set(newValue.rawValue, forKey: "lineSize") } }
    }

    static var photoMaxHeight: CGFloat { (104 * size.scale).rounded() }
    static var cardWidth: CGFloat { (150 * size.scale).rounded() }
    static var spacing: CGFloat { cardWidth + 24 }
    static var panelHeight: CGFloat { photoMaxHeight + 106 + Frame.timestampFooterHeight }
    static let ropeTop: CGFloat = 10
    static let pinAbove: CGFloat = 9.5

    /// The rope hangs as a parabola from edge to edge of the screen.
    static func sag(width: CGFloat) -> CGFloat { min(30, width * 0.018) }

    static func anchorsPinned(_ pinned: Int, visible: Int) -> Bool {
        pinned > 0 && pinned < visible - 1
    }

    /// On a line that scrolls with pinned photos anchored, where the photos
    /// scrolling behind them should have faded out. Nil otherwise.
    static func pinnedEdge(count: Int, width: CGFloat, visible: Int, pinned: Int) -> CGFloat? {
        guard Line.keepOnLine != nil, count > visible, anchorsPinned(pinned, visible: visible) else { return nil }
        let first = width / 2 - CGFloat(visible - 1) * spacing / 2
        return first + CGFloat(pinned - 1) * spacing
    }

    static func ropeY(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return ropeTop }
        let f = x / width
        return ropeTop + 4 * sag(width: width) * f * (1 - f)
    }

    /// Anchor point on the main jute rope parabola for a card's hanging "Copied" tag,
    /// positioned just past the card's top-right edge to clear the Pin corner button.
    static func copiedTagAnchor(
        cardX: CGFloat,
        cardWidth: CGFloat,
        width: CGFloat,
        scale: CGFloat = size.scale
    ) -> CGPoint {
        let tagX = cardX + cardWidth / 2 + 9 * scale
        return CGPoint(x: tagX, y: ropeY(x: tagX, width: width))
    }

    /// Photos hang `spacing` apart, centred. When there are more than the
    /// `visible` that fit: with Keep on line set, they keep their spacing,
    /// the newest loose item starts at the left end (right after any pinned
    /// items), and `scroll` brings older ones in from the right. Otherwise
    /// (a line hung on a wider screen) they move closer together so none is
    /// past the edge.
    ///
    /// The first `pinned` photos are the pinned ones. On a line that
    /// scrolls they stay put at its left end, and loose ones scroll left
    /// behind them, unless they would leave almost no room for the rest.
    static func x(index: Int, count: Int, width: CGFloat, visible: Int, scroll: CGFloat,
                  pinned: Int = 0) -> CGFloat {
        if Line.keepOnLine != nil && count > visible {
            let first = width / 2 - CGFloat(visible - 1) * spacing / 2
            if anchorsPinned(pinned, visible: visible), index < pinned {
                return first + CGFloat(index) * spacing
            }
            return first + CGFloat(index) * spacing - scroll
        }
        let gaps = CGFloat(max(count - 1, 0))
        let step = gaps > 0 ? min(spacing, max(0, width - 200) / gaps) : spacing
        return width / 2 - gaps * step / 2 + CGFloat(index) * step
    }

    /// Halfway between the last pinned item and the next one, or half a step
    /// past it when nothing hangs loose.
    @MainActor
    static func knotX(for line: Line, width: CGFloat) -> CGFloat? {
        guard let last = line.lastKeptIndex else { return nil }
        let xAt = { (i: Int) in
            x(index: i, count: line.items.count, width: width,
              visible: line.visibleCount, scroll: line.scroll, pinned: line.pinnedLead)
        }
        if pinnedEdge(count: line.items.count, width: width,
                      visible: line.visibleCount, pinned: line.pinnedLead) != nil {
            return xAt(last) + spacing / 2
        }
        let next = last + 1 < line.items.count ? xAt(last + 1) : xAt(last) + spacing
        return (xAt(last) + next) / 2
    }

    /// Deterministic card hit frames in flipped panel coordinates (top-left origin),
    /// matching `LineView`'s resting layout when `hitRects` is not yet reported or still negative.
    @MainActor
    static func fallbackHitRects(for line: Line, width: CGFloat) -> [UUID: CGRect] {
        guard width > 0 else { return [:] }
        let shown = line.shown
        let count = shown.count
        guard count > 0 else { return [:] }
        let pinned = line.isSearching ? 0 : line.pinnedLead
        let scroll = line.isSearching ? 0 : line.scroll
        let visible = line.visibleCount
        let currentKnotX = line.isSearching ? nil : knotX(for: line, width: width)
        let bounds: ClosedRange<CGFloat>? = {
            guard Line.keepOnLine != nil, count > visible else { return nil }
            let pinnedStay = pinnedEdge(count: count, width: width, visible: visible, pinned: pinned) != nil
            let start = pinnedStay ? (currentKnotX ?? 0) : 0
            return min(start, width)...width
        }()

        let anchorsPinned = Layout.anchorsPinned(pinned, visible: visible)
        let minX = -spacing * 2
        let maxX = width + spacing * 2
        let draggingID = line.draggingID
        let keyboardID = line.keyboardID

        var rects: [UUID: CGRect] = [:]
        rects.reserveCapacity(min(count, visible + pinned + 6))
        for (index, item) in shown.enumerated() {
            let baseX = x(index: index, count: count, width: width, visible: visible, scroll: scroll, pinned: pinned)
            let inWindow = (anchorsPinned && index < pinned)
                || (baseX >= minX && baseX <= maxX)
                || item.flying || item.id == draggingID || item.id == keyboardID
            guard inWindow else { continue }
            let itemBounds = (index >= pinned) ? bounds : nil
            let cardLeft = baseX - cardWidth / 2
            let cardRight = baseX + cardWidth / 2
            let out = itemBounds.map { cardLeft < $0.lowerBound || cardRight > $0.upperBound } == true
            guard !out else { continue }
            let ropeY = ropeY(x: baseX, width: width)
            let cardTop = ropeY - pinAbove + PeggedView.cardOffsetBelowTop
            let size = PeggedView.cardSize(for: item)
            rects[item.id] = CGRect(x: baseX - size.width / 2, y: cardTop, width: size.width, height: size.height)
        }
        return rects
    }
}

struct LineView: View {
    @ObservedObject var line: Line
    let motion: CardMotionState?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(line: Line, motion: CardMotionState? = nil) {
        self.line = line
        self.motion = motion
    }

    private struct WindowEntry: Identifiable {
        let index: Int
        let item: Pegged
        let x: CGFloat
        var id: UUID { item.id }
    }

    private struct WindowEntryMetrics {
        let out: Bool
        let opacity: CGFloat
    }

    /// While searching, only what matches hangs, from the left as on any
    /// line: no knot, no pinned end, no scroll.
    private var shown: [Pegged] { line.shown }
    private var pinned: Int { line.isSearching ? 0 : line.pinnedLead }
    private var scroll: CGFloat { line.isSearching ? 0 : line.scroll }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let currentShown = shown
            let currentPinned = pinned
            let currentScroll = scroll
            let currentKnotX = line.isSearching ? nil : knotX(width: width)
            let bounds = scrollBounds(width: width, shownCount: currentShown.count,
                                      pinned: currentPinned, knotX: currentKnotX)
            let firstLoose = firstLooseX(width: width, pinned: currentPinned)
            let entries = windowEntries(shown: currentShown, width: width,
                                        pinned: currentPinned, scroll: currentScroll)
            ZStack(alignment: .topLeading) {
                if let zone = line.dropZone {
                    DropHighlight(width: width, knotX: currentKnotX, zone: zone)
                        .transition(.opacity)
                }

                Rope(width: width).equatable()

                if let zone = line.dropZone, line.items.isEmpty {
                    DropHint(zone: zone)
                        .position(x: width / 2, y: Layout.ropeY(x: width / 2, width: width) + 34)
                        .transition(.opacity)
                } else if line.items.isEmpty {
                    Hint()
                        .position(x: width / 2, y: Layout.ropeY(x: width / 2, width: width) + 34)
                        .transition(.opacity)
                }

                if let x = currentKnotX {
                    Knot().equatable()
                        .position(x: x, y: Layout.ropeY(x: x, width: width))
                        .transition(.opacity)
                }

                if let zone = line.dropZone, !line.items.isEmpty {
                    DropHint(zone: zone)
                        .position(
                            x: dropHintX(width: width, knotX: currentKnotX, zone: zone),
                            y: Layout.panelHeight - 24
                        )
                        .zIndex(20)
                        .transition(.opacity)
                }

                ForEach(entries) { entry in
                    let index = entry.index
                    let item = entry.item
                    let x = entry.x
                    let ropeY = Layout.ropeY(x: x, width: width)
                    let metrics = entryMetrics(
                        for: entry,
                        width: width,
                        currentPinned: currentPinned,
                        bounds: bounds,
                        firstLoose: firstLoose
                    )
                    let out = metrics.out
                    let isCopied = line.copiedIDs.contains(item.id)
                    PeggedCardSlot(
                        item: item,
                        copied: isCopied,
                        copyToken: isCopied ? line.copyGeneration : 0,
                        selected: line.selectedIDs.contains(item.id),
                        dragging: line.draggingID == item.id,
                        highlighted: line.keyboardID == item.id && !item.held,
                        pressed: line.pressedID == item.id,
                        commandNumber: line.showsNumbers ? line.number(of: item.id) : nil,
                        gust: line.gust,
                        initiallyArrived: line.hasArrived(item.id),
                        onArrived: { line.markArrived(item.id) },
                        line: line,
                        motion: motion?.card(for: item.id),
                        ropeY: ropeY,
                        hitTestingEnabled: !out && !item.flying
                    )
                        // Photos scrolled towards an edge fade out before they reach it.
                        .opacity(metrics.opacity)
                        .animation(.easeOut(duration: 0.2), value: out)
                        .allowsHitTesting(!out)
                        .transformPreference(HitRectsKey.self) { rects in
                            if out { rects[item.id] = nil }
                        }
                        .zIndex(Double(index < currentPinned ? 1 : 0))
                        // Left out of a search while still on the line, a photo rises out
                        // of sight; when deleted from the line, it disappears immediately
                        // while CaptureFlight draws its downward fall.
                        .transition(
                            .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: -40)),
                                removal: .modifier(
                                    active: CardRemovalModifier(removed: true, id: item.id, line: line),
                                    identity: CardRemovalModifier(removed: false, id: item.id, line: line)
                                )
                            )
                        )
                        .position(x: x, y: ropeY - Layout.pinAbove + (Layout.panelHeight - ropeY) / 2)
                }

                // Rope-anchored hanging tags sit in their own layer above cards (below DropHint)
                // so they stay pinned to the main jute rope parabola rather than following card transforms.
                ForEach(entries) { entry in
                    let item = entry.item
                    let metrics = entryMetrics(
                        for: entry,
                        width: width,
                        currentPinned: currentPinned,
                        bounds: bounds,
                        firstLoose: firstLoose
                    )
                    let cardWidth = PeggedView.cardSize(for: item).width
                    let anchor = Layout.copiedTagAnchor(cardX: entry.x, cardWidth: cardWidth, width: width)
                    let showTag = line.copiedIDs.contains(item.id) && !metrics.out && !item.flying
                    CopiedHangingTagSlot(
                        copied: showTag,
                        copyToken: showTag ? line.copyGeneration : 0,
                        reduceMotion: reduceMotion
                    )
                    .opacity(metrics.opacity)
                    .zIndex(12)
                    .position(x: anchor.x, y: anchor.y)
                    .allowsHitTesting(false)
                }
            }
            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: line.shownVersion)
            .animation(.easeInOut(duration: 0.3), value: line.items.isEmpty)
            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: line.keptVersion)
            .animation(.easeOut(duration: 0.16), value: line.dropZone)
            // Tucked away, the whole line waits above the top edge and slides
            // out from under the menu bar, the way an auto-hiding Dock does.
            .offset(y: line.revealed ? 0 : -(Layout.panelHeight + 12))
            .animation(line.revealed ? .spring(response: 0.24, dampingFraction: 0.88)
                                     : .easeIn(duration: 0.22), value: line.revealed)
        }
        .onPreferenceChange(HitRectsKey.self) { rects in
            line.hitRects = rects
        }
    }

    private func entryMetrics(
        for entry: WindowEntry,
        width: CGFloat,
        currentPinned: Int,
        bounds: ClosedRange<CGFloat>?,
        firstLoose: CGFloat
    ) -> WindowEntryMetrics {
        let x = entry.x
        let itemBounds = (entry.index >= currentPinned) ? bounds : nil
        let cardLeft = x - Layout.cardWidth / 2
        let cardRight = x + Layout.cardWidth / 2
        let out = itemBounds.map { cardLeft < $0.lowerBound || cardRight > $0.upperBound } == true
        let fadeIn = itemBounds.map { itemBounds -> CGFloat in
            let gone = itemBounds.lowerBound - Layout.cardWidth / 2
            let rest = firstLoose - Layout.cardWidth / 2
            return min(1, max(0, (cardLeft - gone) / max(1, rest - gone)))
        } ?? 1
        let opacity = min(1, max(0, min(x, width - x) / 90)) * fadeIn
            * (itemBounds.map { cardRight > $0.upperBound } == true ? 0.35 : 1)
        return WindowEntryMetrics(out: out, opacity: opacity)
    }

    /// Viewport windowing: keep anchored pinned cards, cards within a 2-spacing
    /// buffer on each side of the visible width, and any active flying/dragged/highlighted card.
    private func windowEntries(shown: [Pegged], width: CGFloat, pinned: Int, scroll: CGFloat) -> [WindowEntry] {
        let count = shown.count
        guard count > 0 else { return [] }
        let visible = line.visibleCount
        let anchorsPinned = Layout.anchorsPinned(pinned, visible: visible)
        let minX = -Layout.spacing * 2
        let maxX = width + Layout.spacing * 2
        let draggingID = line.draggingID
        let dragScrollID = line.dragScrollID
        let keyboardID = line.keyboardID

        var result: [WindowEntry] = []
        result.reserveCapacity(width <= 0 ? count : min(count, visible + pinned + 6))
        for (index, item) in shown.enumerated() {
            let x = Layout.x(index: index, count: count, width: width,
                             visible: visible, scroll: scroll, pinned: pinned)
            if width <= 0
                || (anchorsPinned && index < pinned)
                || (x >= minX && x <= maxX)
                || item.flying || item.id == draggingID || item.id == dragScrollID || item.id == keyboardID {
                result.append(WindowEntry(index: index, item: item, x: x))
            }
        }
        return result
    }

    /// Where the first photo past the pinned ones hangs at rest on a
    /// scrolling line: the first place, or the one just past the knot.
    private func firstLooseX(width: CGFloat, pinned: Int) -> CGFloat {
        let first = width / 2 - CGFloat(line.visibleCount - 1) * Layout.spacing / 2
        let lead = Layout.anchorsPinned(pinned, visible: line.visibleCount) ? pinned : 0
        return first + CGFloat(lead) * Layout.spacing
    }

    /// Where a photo on a scrolling line stops being whole in view: the
    /// knot when pinned photos stay put, or else the left edge of the screen,
    /// and the right edge. Nil on a line that does not scroll.
    private func scrollBounds(width: CGFloat, shownCount: Int, pinned: Int, knotX: CGFloat?) -> ClosedRange<CGFloat>? {
        guard Line.keepOnLine != nil, shownCount > line.visibleCount else { return nil }
        let pinnedStay = Layout.pinnedEdge(count: shownCount, width: width,
                                           visible: line.visibleCount, pinned: pinned) != nil
        let start = pinnedStay ? (knotX ?? 0) : 0
        // Reattaching to a Space window briefly gives the view zero width.
        // Collapse the visible range while the knot is past the right edge.
        return min(start, width)...width
    }

    /// Halfway between the last pinned photo and the next one, or half a
    /// step past it when nothing hangs loose. The empty place a pinned photo
    /// leaves still counts, so the knot stays put until the gaps close.
    private func knotX(width: CGFloat) -> CGFloat? {
        Layout.knotX(for: line, width: width)
    }

    private func dropHintX(width: CGFloat, knotX: CGFloat?, zone: DropZone) -> CGFloat {
        guard let knotX else { return width / 2 }
        switch zone {
        case .pinned:
            return max(90, knotX / 2)
        case .loose:
            return min(width - 90, knotX + (width - knotX) / 2)
        }
    }
}

/// Where the line is tied: what hangs left of it is pinned and stays.
private struct Knot: View, Equatable {
    var body: some View {
        JuteKnotView()
    }
}

private struct Hint: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        Text(L("Take a screenshot and it will hang here"))
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(palette.inkBody)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .washiCapsule()
            .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.35 : 0.14), radius: 6, y: 2)
    }
}

private struct DropHint: View {
    let zone: DropZone
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        Label(
            zone == .pinned ? L("Drop to pin") : L("Drop to hang"),
            systemImage: zone == .pinned ? "pin.fill" : "arrow.down.circle.fill"
        )
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(zone == .pinned ? palette.selectionAccent : palette.inkPrimary)
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .washiCapsule()
        .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.42 : 0.18), radius: 8, y: 3)
        .allowsHitTesting(false)
    }
}

private struct DropHighlight: View {
    let width: CGFloat
    let knotX: CGFloat?
    let zone: DropZone
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        let range: (start: CGFloat, span: CGFloat) = {
            guard let knotX else { return (0, width) }
            switch zone {
            case .pinned: return (0, max(0, knotX))
            case .loose: return (knotX, max(0, width - knotX))
            }
        }()
        let tint = zone == .pinned
            ? palette.selectionAccent.opacity(0.16)
            : Color(red: 0.96, green: 0.92, blue: 0.85).opacity(0.18)
        LinearGradient(
            colors: [tint, Color.clear],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(width: range.span, height: Layout.panelHeight * 0.72)
        .offset(x: range.start)
        .allowsHitTesting(false)
    }
}

/// Natural two-strand twisted jute twine with warm shading and edge fade.
struct Rope: View, Equatable {
    let width: CGFloat

    var body: some View {
        JuteRopeView(width: width)
    }
}

struct HitRectsKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Hosts each card's visual `CardMotionHost` separately from its AppKit `GrabArea`
/// overlay so non-zero 3D `.rotation3DEffect` transforms never skew `GrabView` hit testing.
private struct PeggedCardSlot: View {
    let item: Pegged
    let copied: Bool
    let copyToken: Int
    let selected: Bool
    let dragging: Bool
    let highlighted: Bool
    let pressed: Bool
    let commandNumber: Int?
    let gust: Int
    let initiallyArrived: Bool
    let onArrived: () -> Void
    let line: Line
    let motion: CardMotionItemState?
    let ropeY: CGFloat
    let hitTestingEnabled: Bool

    @State private var hovering = false
    @State private var hoveredCorner: GrabView.CornerButton?

    var body: some View {
        let cardView = PeggedView(
            item: item,
            copied: copied,
            copyToken: copyToken,
            selected: selected,
            dragging: dragging,
            highlighted: highlighted,
            pressed: pressed,
            hovering: hovering,
            hoveredCorner: hoveredCorner,
            commandNumber: commandNumber,
            gust: gust,
            initiallyArrived: initiallyArrived,
            onArrived: onArrived,
            line: line
        )
            .equatable()
        let hitSize = PeggedView.cardSize(for: item)

        Group {
            if let motion {
                CardMotionHost(motion: motion, content: cardView)
            } else {
                cardView
            }
        }
        .allowsHitTesting(false)
        .frame(width: Layout.cardWidth, height: Layout.panelHeight - ropeY, alignment: .top)
        .background(alignment: .top) {
            Color.clear
                .frame(width: hitSize.width, height: hitSize.height)
                .background(
                    GeometryReader { g in
                        Color.clear.preference(key: HitRectsKey.self,
                                               value: [item.id: g.frame(in: .global)])
                    }
                )
                .padding(.top, PeggedView.cardOffsetBelowTop)
        }
        .overlay(alignment: .top) {
            GrabArea(
                item: item,
                line: line,
                isSelected: selected,
                isHitTestingEnabled: hitTestingEnabled,
                onHoverChange: { hovering = $0 },
                onHoveredCornerChange: { hoveredCorner = $0 }
            )
            .frame(width: hitSize.width, height: hitSize.height)
            .padding(.top, PeggedView.cardOffsetBelowTop)
            .allowsHitTesting(hitTestingEnabled)
        }
    }
}

/// Distinguishes deletion from search-filter hiding during SwiftUI removal:
/// deleted cards vanish immediately without animating upward, while cards
/// filtered out by search rise out of sight.
struct CardRemovalModifier: ViewModifier {
    let removed: Bool
    let id: UUID
    let line: Line

    func body(content: Content) -> some View {
        let deleted = removed && line.itemIndexByID[id] == nil
        content
            .opacity(removed ? 0 : 1)
            .offset(y: (removed && !deleted) ? -40 : 0)
            .allowsHitTesting(!removed)
            .transaction { t in
                if deleted { t.animation = nil }
            }
    }
}
