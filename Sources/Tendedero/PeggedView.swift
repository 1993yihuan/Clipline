import SwiftUI

/// One photo with its clothespin. All the charm lives here: it drops onto
/// the line, swings, sways with the breeze and falls when you pull it off.
struct PeggedView: View, Equatable {
    let item: Pegged
    let copied: Bool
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

    @State private var swing: Double = 0
    @State private var arrived: Bool

    init(
        item: Pegged,
        copied: Bool,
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
        Image(systemName: spec.symbol)
            .font(.system(size: spec.size, weight: spec.weight))
            .foregroundStyle(.primary)
            .frame(width: 20, height: 20)
            .glassFrame(circle: true)
            .overlay {
                Circle()
                    .strokeBorder(Color.accentColor.opacity(0.88), lineWidth: 1.5)
                    .opacity(visible && highlighted ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: highlighted)
            }
            .padding(3)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible ? 1 : 0.6)
            .allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: -12) {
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
        // the card here just steps aside at once.
        .opacity(item.falling || item.flying ? 0 : (arrived ? 1 : 0))
        .transaction { t in if item.falling { t.animation = nil } }
        .animation(.easeOut(duration: 0.16), value: item.flying)
        .onAppear(perform: arrive)
        .onChange(of: item.flying) { was, now in if was && !now { land() } }
        .onChange(of: gust) { _, _ in breeze() }
        .onChange(of: copied) { _, isCopied in if isCopied { nudge(3) } }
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
    static let cardOffsetBelowTop: CGFloat = 26 - 12

    /// A hidden password is a small square of its own, not a picture.
    private var photoSize: CGSize {
        Self.photoSize(for: item)
    }

    static func cardSize(for item: Pegged) -> CGSize {
        let p = photoSize(for: item)
        return CGSize(width: p.width + Frame.inset * 2, height: p.height + Frame.inset * 2)
    }

    /// A photo shows its picture. Copied text is drawn live as a sheet from
    /// Notes, so it follows the light or dark appearance.
    @ViewBuilder private var content: some View {
        if item.isSecret {
            // Drawn live over the frame's glass, with no picture behind it.
            // Not the system's Liquid Glass: it does not turn with a card
            // swinging on its clip, and draws over its whole bounding box.
            SecretFace()
        } else if item.isText, let note = Note.cached(item.url) {
            NoteSheet(note: note, width: photoSize.width, height: photoSize.height)
        } else if item.isGenericFile {
            FileCardView(
                url: item.url,
                thumb: item.thumb,
                hasContentThumbnail: item.hasContentThumbnail,
                size: photoSize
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
        content
            .frame(width: photoSize.width, height: photoSize.height)
            // Concentric corners: the photo's radius is the frame's minus the
            // inset, the way macOS rounds nested shapes.
            .clipShape(RoundedRectangle(cornerRadius: Frame.radius - Frame.inset, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Frame.radius - Frame.inset, style: .continuous)
                    .strokeBorder(Color.white.opacity(item.isSecret ? 0 : 0.18), lineWidth: 0.5)
            )
            .overlay {
                // A recording says so with a play button over its first frame.
                if item.isRecording {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .glassFrame(circle: true)
                        .allowsHitTesting(false)
                }
            }
            .padding(Frame.inset)
            .glassFrame(cornerRadius: Frame.radius)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: Frame.radius, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                // Outside the frame and softer than a selection, like the
                // ring macOS draws around whatever the keyboard is on.
                if highlighted {
                    RoundedRectangle(cornerRadius: Frame.radius + 3.5, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 3.5)
                        .padding(-3.5)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(lifted ? 0.26 : 0.18),
                    radius: lifted ? 14 : 10,
                    y: lifted ? 8 : 5)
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
                    Label(L("Copied"), systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        // Wider than a narrow card rather than broken over several lines.
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassFrame(capsule: true)
                        .offset(y: 16)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Holding Command shows which number copies each of the newest.
                if let n = commandNumber {
                    Text("\u{2318}\(n)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .glassFrame(capsule: true)
                        .offset(y: 14)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.15), value: commandNumber != nil)
            .animation(.easeOut(duration: 0.18), value: lifted)
            .animation(copied ? nil : .easeOut(duration: 0.18), value: copied)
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
    static let radius: CGFloat = 16
    static let inset: CGFloat = 4
}

extension View {
    /// A crisp glass: the system's blurred material with a thin specular
    /// edge, lit from above. No refraction, so the background stays sharp
    /// around the frame instead of bending like gel.
    func glassFrame(cornerRadius: CGFloat = 0, circle: Bool = false, capsule: Bool = false) -> some View {
        let shape: AnyShape = circle ? AnyShape(Circle())
            : capsule ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        return background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
            )
            .overlay(shape.stroke(Color.black.opacity(0.10), lineWidth: 0.5).padding(-0.5))
    }
}

/// A minimal aluminium clip: a brushed metal pill with a slot where it
/// grips the line, and a soft shadow so it reads on any background.
struct Clothespin: View {
    /// Silver for what comes and goes, space grey for what you pinned, the
    /// way Macs come in both: what stays on the line reads at a glance.
    var pinned = false

    private let metal = LinearGradient(
        stops: [
            .init(color: Color(white: 0.70), location: 0),
            .init(color: Color(white: 0.93), location: 0.35),
            .init(color: Color(white: 0.82), location: 0.65),
            .init(color: Color(white: 0.62), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    private let spaceGrey = LinearGradient(
        stops: [
            .init(color: Color(white: 0.30), location: 0),
            .init(color: Color(white: 0.47), location: 0.35),
            .init(color: Color(white: 0.38), location: 0.65),
            .init(color: Color(white: 0.24), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(pinned ? spaceGrey : metal)
            .frame(width: 9, height: 26)
            .overlay(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(pinned ? 0.45 : 0.9), Color.black.opacity(0.18)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.6)
            )
            .overlay(alignment: .top) {
                // The slot the line passes through.
                Capsule()
                    .fill(Color.black.opacity(pinned ? 0.55 : 0.32))
                    .frame(width: 5, height: 1.4)
                    .padding(.top, 8.5)
            }
            .shadow(color: .black.opacity(0.30), radius: 2, y: 1.5)
            .allowsHitTesting(false)
    }
}
