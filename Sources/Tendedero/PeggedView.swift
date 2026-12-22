import SwiftUI

/// One photo with its clothespin. All the charm lives here: it drops onto
/// the line, swings, sways with the breeze and falls when you pull it off.
struct PeggedView: View, Equatable {
    let item: Pegged
    let copied: Bool
    let copyToken: Int
    let selected: Bool
    let dragging: Bool
    let highlighted: Bool
    let pressed: Bool
    let hovering: Bool
    let hoveredCorner: GrabView.CornerButton?
    let commandNumber: Int?
    let gust: Int
    let initiallyArrived: Bool
    let onArrived: () -> Void
    let line: Line

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swing: Double = 0
    @State private var arrived: Bool

    init(
        item: Pegged,
        copied: Bool,
        copyToken: Int = 0,
        selected: Bool,
        dragging: Bool,
        highlighted: Bool,
        pressed: Bool,
        hovering: Bool = false,
        hoveredCorner: GrabView.CornerButton? = nil,
        commandNumber: Int?,
        gust: Int,
        initiallyArrived: Bool,
        onArrived: @escaping () -> Void,
        line: Line
    ) {
        self.item = item
        self.copied = copied
        self.copyToken = copyToken
        self.selected = selected
        self.dragging = dragging
        self.highlighted = highlighted
        self.pressed = pressed
        self.hovering = hovering
        self.hoveredCorner = hoveredCorner
        self.commandNumber = commandNumber
        self.gust = gust
        self.initiallyArrived = initiallyArrived
        self.onArrived = onArrived
        self.line = line
        _arrived = State(initialValue: initiallyArrived)
    }

    static func == (lhs: PeggedView, rhs: PeggedView) -> Bool {
        lhs.item == rhs.item
            && lhs.copied == rhs.copied
            && lhs.copyToken == rhs.copyToken
            && lhs.selected == rhs.selected
            && lhs.dragging == rhs.dragging
            && lhs.highlighted == rhs.highlighted
            && lhs.pressed == rhs.pressed
            && lhs.hovering == rhs.hovering
            && lhs.hoveredCorner == rhs.hoveredCorner
            && lhs.commandNumber == rhs.commandNumber
            && lhs.gust == rhs.gust
            && lhs.line === rhs.line
    }

    private var lifted: Bool { hovering || highlighted }
    private var activeCopyKey: Int { copied ? max(copyToken, 1) : 0 }

    private struct CornerIconSpec {
        let symbol: String
        let size: CGFloat
        let weight: Font.Weight
    }

    /// Visual weight varies by glyph complexity so every symbol reads at the
    /// same optical size inside the 20×20pt button.
    private var leadingCornerSpec: CornerIconSpec? {
        switch item.corner {
        case .trash: CornerIconSpec(symbol: "xmark", size: 8, weight: .bold)
        case .hide: CornerIconSpec(symbol: "eye.slash", size: 10, weight: .semibold)
        case nil: nil
        }
    }

    private var trailingCornerSpec: CornerIconSpec? {
        switch item.pinAction {
        case .pin: CornerIconSpec(symbol: "pin", size: 9.5, weight: .semibold)
        case .unpin: CornerIconSpec(symbol: "pin.slash", size: 9.5, weight: .semibold)
        case nil: nil
        }
    }

    @ViewBuilder
    private func cornerButton(_ spec: CornerIconSpec, visible: Bool, highlighted: Bool) -> some View {
        let palette = WashiPalette(scheme: scheme)
        Image(systemName: spec.symbol)
            .font(.system(size: spec.size, weight: spec.weight))
            .foregroundStyle(palette.inkPrimary)
            .frame(width: 20, height: 20)
            .washiCircle()
            .overlay {
                Circle()
                    .strokeBorder(palette.selectionAccent.opacity(0.88), lineWidth: 1.5)
                    .opacity(visible && highlighted ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: highlighted)
            }
            .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.35 : 0.14), radius: 2, y: 1)
            .padding(3)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible ? 1 : 0.6)
            .allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: -14) {
            Clothespin(pinned: item.kept)
                .zIndex(1)
            // Held in your hand: a faded trace of it waits on its clip.
            card
                .saturation(item.held ? 0 : 1)
                .opacity(item.held ? 0.3 : 1)
                .animation(.easeOut(duration: 0.25), value: item.held)
        }
        .rotationEffect(.degrees(swing + item.tilt), anchor: .top)
        .offset(y: arrived ? 0 : -46)
        // The fall itself is drawn over the whole screen by CaptureFlight, so
        // the card here steps aside immediately on removal.
        .opacity(item.flying ? 0 : (arrived ? 1 : 0))
        .animation(.easeOut(duration: 0.16), value: item.flying)
        .onAppear(perform: arrive)
        .onChange(of: item.flying) { was, now in if was && !now { land() } }
        .onChange(of: gust) { _, _ in breeze() }
        .onChange(of: activeCopyKey) { _, key in
            if key > 0, !reduceMotion {
                nudge(3)
            }
        }
    }

    /// The photo fits inside the card area keeping its proportions, so the
    /// white border hugs it whether the screenshot is wide or tall.
    static func photoSize(for size: CGSize) -> CGSize {
        let maxW = Layout.cardWidth - 14, maxH = Layout.photoMaxHeight
        guard size.width > 0, size.height > 0 else { return CGSize(width: maxW, height: maxH) }
        let scale = min(maxW / size.width, maxH / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    static func photoSize(for item: Pegged) -> CGSize {
        if item.isSecret {
            return CGSize(width: SecretFace.side, height: SecretFace.side)
        }
        if item.isGenericFile && !item.hasContentThumbnail {
            return FileCardView.fallbackInnerSize
        }
        return photoSize(for: item.thumb.size)
    }

    /// The card around the photo: the photo plus the glass inset.
    static func cardSize(for size: CGSize) -> CGSize {
        let p = photoSize(for: size)
        return CGSize(width: p.width + Frame.inset * 2, height: p.height + Frame.inset * 2)
    }

    /// Distance from the top of the hanging view (the clip) to the card.
    static let cardOffsetBelowTop: CGFloat = WashiClothespinRenderer.size.height - 14

    /// A hidden password is a small square of its own, not a picture.
    private var photoSize: CGSize {
        Self.photoSize(for: item)
    }

    static func cardSize(for item: Pegged) -> CGSize {
        let p = photoSize(for: item)
        return CGSize(width: p.width + Frame.inset * 2, height: p.height + Frame.inset * 2 + Frame.timestampFooterHeight(for: item))
    }

    /// A photo shows its picture. Copied text is drawn live as a sheet from
    /// Notes, so it follows the light or dark appearance.
    @ViewBuilder private var content: some View {
        if item.isSecret {
            // Drawn live over the frame's glass, with no picture behind it.
            // Not the system's Liquid Glass: it does not turn with a card
            // swinging on its clip, and draws over its whole bounding box.
            SecretFace(timestampText: item.timestampText)
        } else if item.isText, let note = Note.cached(item.url) {
            NoteSheet(note: note, width: photoSize.width, height: photoSize.height, opaquePaper: false)
        } else if item.isGenericFile {
            FileCardView(
                url: item.url,
                thumb: item.thumb,
                hasContentThumbnail: item.hasContentThumbnail,
                size: photoSize,
                timestampText: item.hasContentThumbnail ? nil : item.timestampText
            )
        } else if item.thumb.representations.isEmpty {
            Color.clear
        } else {
            Image(nsImage: item.thumb)
                .resizable()
                .interpolation(.high)
        }
    }

    private var card: some View {
        let palette = WashiPalette(scheme: scheme)
        let cornerRadius = Frame.radius(for: item)
        let isPaperCard = Frame.isPaperCard(for: item)
        let hasExternalFooter = Frame.hasExternalTimestampFooter(for: item)
        let innerRadius = max(isPaperCard ? 1.5 : 0.5, cornerRadius - Frame.inset)
        let paper: WashiPalette.PaperKind = (item.isGenericFile && !item.hasContentThumbnail)
            ? .kraft
            : (isPaperCard ? .note : .photo)

        return VStack(spacing: 0) {
            content
                .frame(width: photoSize.width, height: photoSize.height)
                // Concentric corners: the photo's radius is the frame's minus the
                // inset, the way macOS rounds nested shapes.
                .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                .overlay {
                    if !isPaperCard {
                        CopiedPhotoShimmerOverlay(
                            trigger: activeCopyKey,
                            cornerRadius: innerRadius,
                            reduceMotion: reduceMotion
                        )
                    }
                }
                .overlay {
                    if !isPaperCard {
                        RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                            .strokeBorder(palette.photoInnerBorder, lineWidth: 0.5)
                    }
                }
                .overlay {
                    // A recording says so with a play button over its first frame.
                    if item.isRecording {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 28, height: 28)
                            .washiCircle()
                            .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.42 : 0.20), radius: 3, y: 1)
                            .allowsHitTesting(false)
                    }
                }
            if hasExternalFooter {
                Text(item.timestampText)
                    .font(.system(size: 7.5 * Layout.size.scale))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 2.5 * Layout.size.scale)
                    .frame(width: photoSize.width, height: Frame.timestampFooterHeight, alignment: .center)
            }
        }
        .padding(Frame.inset)
        .washiCardFrame(paper: paper, cornerRadius: cornerRadius)
            .overlay {
                if isPaperCard {
                    CopiedPhotoShimmerOverlay(
                        trigger: activeCopyKey,
                        cornerRadius: cornerRadius,
                        reduceMotion: reduceMotion
                    )
                }
            }
            .overlay {
                CopiedRimGlowOverlay(
                    trigger: activeCopyKey,
                    cornerRadius: cornerRadius,
                    reduceMotion: reduceMotion
                )
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(palette.selectionAccent, lineWidth: 3)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                // Outside the frame and softer than a selection, like the
                // ring macOS draws around whatever the keyboard is on.
                if highlighted {
                    RoundedRectangle(cornerRadius: cornerRadius + 3.5, style: .continuous)
                        .strokeBorder(palette.selectionAccent.opacity(0.6), lineWidth: 3.5)
                        .padding(-3.5)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, palette.selectionAccent)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: palette.paperShadow.opacity(lifted ? (scheme == .dark ? 0.55 : 0.28) : (scheme == .dark ? 0.42 : 0.20)),
                    radius: lifted ? 13 : 9,
                    y: lifted ? 7 : 4)
            // Holding presses the photo in slowly, so a long press feels like
            // it is building up to something.
            .scaleEffect(pressed ? 0.95 : (lifted ? 1.035 : 1), anchor: .top)
            .animation(pressed ? .easeInOut(duration: 0.45) : .spring(response: 0.3, dampingFraction: 0.6), value: pressed)
            .opacity(dragging ? 0.45 : 1)
            .overlay(alignment: .topLeading) {
                // Drawn here, clicked through GrabView, which sits on top. A
                // cross sends a screenshot to the Trash, from Tendedero's folder
                // or the one you chose; for a file anywhere else, or one hung
                // by hand, it only hides it from the line. Pinned cards hide
                // this button to prevent accidental removal before unpinning.
                if let spec = leadingCornerSpec {
                    cornerButton(
                        spec,
                        visible: hovering && !dragging && !item.held,
                        highlighted: hoveredCorner == .leading
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if !selected, let spec = trailingCornerSpec {
                    cornerButton(
                        spec,
                        visible: hovering && !dragging && !item.held,
                        highlighted: hoveredCorner == .trailing
                    )
                }
            }
            .overlay(alignment: .bottom) {
                if copied {
                    CopiedTagBadge(copyTrigger: activeCopyKey, reduceMotion: reduceMotion)
                        .offset(y: 16)
                        .transition(copiedBadgeTransition)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Holding Command shows which number copies each of the newest.
                if let n = commandNumber {
                    Text("\u{2318}\(n)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .washiCapsule()
                        .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.40 : 0.18), radius: 5, y: 2)
                        .offset(y: 14)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.15), value: commandNumber != nil)
            .animation(.easeOut(duration: 0.18), value: lifted)
            .animation(
                copied
                    ? (reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.22, dampingFraction: 0.78))
                    : .easeOut(duration: 0.18),
                value: copied
            )
    }

    private var copiedBadgeTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .offset(y: -14))
                .combined(with: .scale(scale: 0.88, anchor: .top)),
            removal: .opacity
                .combined(with: .offset(y: -4))
        )
    }

    private func arrive() {
        // A capture that flew in is already in place; the flight did the arriving.
        // Restored or scrolled-back cards also mount already arrived without replaying drop-in.
        if initiallyArrived || item.flying {
            arrived = true
            onArrived()
            return
        }
        onArrived()
        swing = 16
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { arrived = true }
        withAnimation(.interpolatingSpring(stiffness: 46, damping: 2.6)) { swing = 0 }
    }

    /// Landing after the flight: no jump, just a small sway from rest.
    private func land() {
        nudge(2.2)
    }

    private func breeze() {
        let delay = Double.random(in: 0...0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard line.revealed else { return }
            nudge(Double.random(in: 1.6...3.4))
        }
    }

    private func nudge(_ degrees: Double) {
        guard line.revealed else { return }
        withAnimation(.easeOut(duration: 0.3)) { swing = degrees }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.interpolatingSpring(stiffness: 38, damping: 2.4)) { swing = 0 }
        }
    }
}

enum Frame {
    static let photoRadius: CGFloat = 2.5
    static let paperRadius: CGFloat = 10
    static let inset: CGFloat = 5.5
    static var timestampFooterHeight: CGFloat { (15 * Layout.size.scale).rounded() }

    static func isPaperCard(for item: Pegged) -> Bool {
        item.isText || item.isSecret || (item.isGenericFile && !item.hasContentThumbnail)
    }

    static func hasExternalTimestampFooter(for item: Pegged) -> Bool {
        !isPaperCard(for: item)
    }

    static func timestampFooterHeight(for item: Pegged) -> CGFloat {
        hasExternalTimestampFooter(for: item) ? timestampFooterHeight : 0
    }

    static func radius(for item: Pegged) -> CGFloat {
        isPaperCard(for: item) ? paperRadius : photoRadius
    }
}

extension Pegged {
    /// Timestamp shown at the bottom of the card without issuing extra disk syscalls.
    @MainActor var displayDate: Date {
        if isText {
            return Note.cached(url)?.date ?? modified ?? hungAt
        }
        if isSecret {
            return hungAt
        }
        if droppedManually || byHand {
            return hungAt
        }
        return modified ?? hungAt
    }

    @MainActor var timestampText: String {
        Note.formatDate(displayDate)
    }
}

/// Hand-crafted wooden clothespin with a wire spring and center coil ring.
struct Clothespin: View {
    /// Dark walnut for pinned items, light birch for loose items.
    var pinned = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let dark = scheme == .dark
        let palette = WashiPalette(dark: dark)
        Group {
            if let image = WashiClothespinRenderer.nsImage(pinned: pinned, dark: dark, scale: displayScale) {
                Image(nsImage: image)
                    .interpolation(.high)
                    .frame(width: WashiClothespinRenderer.size.width, height: WashiClothespinRenderer.size.height)
            } else {
                Color.clear
                    .frame(width: WashiClothespinRenderer.size.width, height: WashiClothespinRenderer.size.height)
            }
        }
        .shadow(color: palette.paperShadow.opacity(dark ? 0.45 : 0.28), radius: 2.2, y: 1.5)
        .allowsHitTesting(false)
    }
}
