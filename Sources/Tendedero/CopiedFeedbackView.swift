import SwiftUI

/// Hand-drawn checkmark path used inside `CopiedHangingTag`.
struct CopiedCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.41, y: rect.minY + rect.height * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.16))
        return path
    }
}

/// Adaptive vertical typography strategy for the localized "Copied" hanging tag.
enum CopiedTagTypography: Equatable {
    case stackedCJK
    case rotatedVertical

    static func layoutMode(for text: String) -> CopiedTagTypography {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4,
              trimmed.unicodeScalars.allSatisfy(isCJKOrHangul)
        else {
            return .rotatedVertical
        }
        return .stackedCJK
    }

    private static func isCJKOrHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,   // CJK Unified Ideographs
             0x3400...0x4DBF,   // CJK Unified Ideographs Extension A
             0xAC00...0xD7AF,   // Hangul Syllables
             0x1100...0x11FF,   // Hangul Jamo
             0x3130...0x318F,   // Hangul Compatibility Jamo
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF:   // Katakana
            return true
        default:
            return false
        }
    }
}

/// Classic chamfered-top luggage/journal tag silhouette with concentric `inset(by:)` support.
struct HangingTagShape: InsettableShape {
    var chamferRatio: CGFloat = 0.28
    var topCornerRadius: CGFloat = 1.5
    var bottomCornerRadius: CGFloat = 3.0
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> HangingTagShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 1, r.height > 1 else { return Path() }

        let baseChamfer = min(rect.width * chamferRatio, rect.height * 0.35)
        let chamfer = max(0.8, baseChamfer - insetAmount * 0.5858)
        let topR = max(0.4, topCornerRadius - insetAmount * 0.5)
        let bottomR = max(0.6, bottomCornerRadius - insetAmount * 0.5)

        let p0 = CGPoint(x: r.minX + chamfer, y: r.minY)
        let p1 = CGPoint(x: r.maxX - chamfer, y: r.minY)
        let p2 = CGPoint(x: r.maxX, y: r.minY + chamfer)
        let p3 = CGPoint(x: r.maxX, y: r.maxY)
        let p4 = CGPoint(x: r.minX, y: r.maxY)
        let p5 = CGPoint(x: r.minX, y: r.minY + chamfer)

        var path = Path()
        path.move(to: CGPoint(x: r.midX, y: r.minY))
        path.addArc(tangent1End: p1, tangent2End: p2, radius: topR)
        path.addArc(tangent1End: p2, tangent2End: p3, radius: topR)
        path.addArc(tangent1End: p3, tangent2End: p4, radius: bottomR)
        path.addArc(tangent1End: p4, tangent2End: p5, radius: bottomR)
        path.addArc(tangent1End: p5, tangent2End: p0, radius: topR)
        path.addArc(tangent1End: p0, tangent2End: p1, radius: topR)
        path.closeSubpath()
        return path
    }
}

/// Tag silhouette with a punched circular eyelet cutout (filled using `eoFill: true`).
private struct HangingTagCutoutShape: Shape {
    let baseShape: HangingTagShape
    let holeCenterY: CGFloat
    let holeRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = baseShape.path(in: rect)
        let holeRect = CGRect(
            x: rect.midX - holeRadius,
            y: rect.minY + holeCenterY - holeRadius,
            width: holeRadius * 2,
            height: holeRadius * 2
        )
        path.addEllipse(in: holeRect)
        return path
    }
}

/// Measures a rotated single-line child using swapped width/height so vertical tags
/// wrap long Latin/Kana/Cyrillic strings without clipping or line wrapping.
private struct VerticalRotatedLayout: SwiftUI.Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let measured = subview.sizeThatFits(.unspecified)
        return CGSize(width: measured.height, height: measured.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: .unspecified
        )
    }
}

/// Stationary twine wrap and frayed knot tails anchored onto the main jute rope.
private struct TwineRopeAnchorView: View {
    let scale: CGFloat
    let palette: WashiPalette

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let ropeY = size.height / 2

            // Two short frayed twine whiskers rising above the rope knot.
            var leftWhisker = Path()
            leftWhisker.move(to: CGPoint(x: cx - 0.6 * scale, y: ropeY - 1.2 * scale))
            leftWhisker.addQuadCurve(
                to: CGPoint(x: cx - 2.6 * scale, y: ropeY - 4.4 * scale),
                control: CGPoint(x: cx - 2.0 * scale, y: ropeY - 2.6 * scale)
            )
            var rightWhisker = Path()
            rightWhisker.move(to: CGPoint(x: cx + 0.8 * scale, y: ropeY - 1.2 * scale))
            rightWhisker.addQuadCurve(
                to: CGPoint(x: cx + 3.2 * scale, y: ropeY - 4.0 * scale),
                control: CGPoint(x: cx + 2.4 * scale, y: ropeY - 2.2 * scale)
            )
            for whisker in [leftWhisker, rightWhisker] {
                ctx.stroke(whisker, with: .color(palette.tagTwineShadow),
                           style: StrokeStyle(lineWidth: 1.15 * scale, lineCap: .round))
                ctx.stroke(whisker, with: .color(palette.tagTwinePrimary),
                           style: StrokeStyle(lineWidth: 0.7 * scale, lineCap: .round))
            }

            // Small wrapped twine loop hugging the main jute rope.
            let loopRect = CGRect(
                x: cx - 2.1 * scale,
                y: ropeY - 2.3 * scale,
                width: 4.2 * scale,
                height: 4.6 * scale
            )
            let loopShape = Path(roundedRect: loopRect, cornerRadius: 2.0 * scale)
            ctx.fill(loopShape, with: .color(palette.tagTwinePrimary))
            ctx.stroke(loopShape, with: .color(palette.tagTwineShadow), lineWidth: 0.75 * scale)
        }
        .allowsHitTesting(false)
    }
}

/// Dangling twine cord connecting the main rope knot into the tag eyelet hole.
private struct TwineHangingCordView: View {
    let scale: CGFloat
    let length: CGFloat
    let palette: WashiPalette

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            var cord = Path()
            cord.move(to: CGPoint(x: cx, y: 0))
            cord.addCurve(
                to: CGPoint(x: cx, y: length),
                control1: CGPoint(x: cx - 1.1 * scale, y: length * 0.38),
                control2: CGPoint(x: cx + 0.9 * scale, y: length * 0.72)
            )
            ctx.stroke(cord, with: .color(palette.tagTwineShadow.opacity(0.65)),
                       style: StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round))
            ctx.stroke(cord, with: .color(palette.tagTwinePrimary),
                       style: StrokeStyle(lineWidth: 1.15 * scale, lineCap: .round))

            // Tiny knot tuck at the eyelet top rim.
            let knotDot = CGRect(
                x: cx - 1.05 * scale,
                y: length - 1.1 * scale,
                width: 2.1 * scale,
                height: 2.1 * scale
            )
            ctx.fill(Path(ellipseIn: knotDot), with: .color(palette.tagTwinePrimary))
            ctx.stroke(Path(ellipseIn: knotDot), with: .color(palette.tagTwineShadow), lineWidth: 0.55 * scale)
        }
        .allowsHitTesting(false)
    }
}

/// Kraft paper hanging tag ("木夹联动牛皮纸吊牌") tethered to the main jute rope
/// beside the card's clothespin, gently swinging out upon copy with zero card occlusion.
struct CopiedHangingTag: View {
    let copyTrigger: Int
    let reduceMotion: Bool
    var scale: CGFloat = Layout.size.scale
    var text: String = L("Copied")

    @Environment(\.colorScheme) private var scheme
    @State private var swingAngle: Double
    @State private var dropOffset: CGFloat
    @State private var tagScale: CGFloat
    @State private var tagOpacity: Double

    init(copyTrigger: Int, reduceMotion: Bool, scale: CGFloat = Layout.size.scale, text: String = L("Copied")) {
        self.copyTrigger = copyTrigger
        self.reduceMotion = reduceMotion
        self.scale = scale
        self.text = text
        _swingAngle = State(initialValue: 0)
        _dropOffset = State(initialValue: reduceMotion ? 0 : -10 * scale)
        _tagScale = State(initialValue: reduceMotion ? 1.0 : 0.90)
        _tagOpacity = State(initialValue: reduceMotion ? 1.0 : 0.0)
    }

    /// Distance from the top of `CopiedHangingTag` to the center of the main jute rope knot.
    static func ropeAnchorOffset(scale: CGFloat) -> CGFloat {
        5.5 * scale
    }

    static func tagWidth(scale: CGFloat) -> CGFloat {
        (25.0 * scale).rounded()
    }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        let tagWidth = Self.tagWidth(scale: scale)
        let ropeY = Self.ropeAnchorOffset(scale: scale)
        let cordVisibleLength = 7.5 * scale
        let holeCenterY = 6.8 * scale
        let holeRadius = 1.55 * scale
        let baseShape = HangingTagShape(
            chamferRatio: 0.28,
            topCornerRadius: 1.5 * scale,
            bottomCornerRadius: 3.0 * scale
        )
        let cutoutShape = HangingTagCutoutShape(
            baseShape: baseShape,
            holeCenterY: holeCenterY,
            holeRadius: holeRadius
        )

        ZStack(alignment: .top) {
            // 1. Stationary twine knot wrapped around the main jute rope.
            TwineRopeAnchorView(scale: scale, palette: palette)
                .frame(width: tagWidth, height: ropeY * 2)
                .opacity(tagOpacity)
                .zIndex(2)

            // 2. Swinging assembly pivoted around the main rope knot (`anchor: .top`).
            ZStack(alignment: .top) {
                tagCardBody(
                    palette: palette,
                    tagWidth: tagWidth,
                    baseShape: baseShape,
                    cutoutShape: cutoutShape,
                    holeCenterY: holeCenterY,
                    holeRadius: holeRadius
                )
                .padding(.top, cordVisibleLength)

                TwineHangingCordView(
                    scale: scale,
                    length: cordVisibleLength + holeCenterY - holeRadius * 0.45,
                    palette: palette
                )
                .frame(width: tagWidth, height: cordVisibleLength + holeCenterY + 2 * scale)
            }
            .scaleEffect(tagScale, anchor: .top)
            .offset(y: dropOffset)
            .rotationEffect(.degrees(swingAngle), anchor: .top)
            .opacity(tagOpacity)
            .padding(.top, ropeY)
        }
        .allowsHitTesting(false)
        .task(id: copyTrigger) {
            await playHangingAnimation()
        }
    }

    @ViewBuilder
    private func tagCardBody(
        palette: WashiPalette,
        tagWidth: CGFloat,
        baseShape: HangingTagShape,
        cutoutShape: HangingTagCutoutShape,
        holeCenterY: CGFloat,
        holeRadius: CGFloat
    ) -> some View {
        let mode = CopiedTagTypography.layoutMode(for: text)

        VStack(spacing: 3.5 * scale) {
            CopiedCheckmarkShape()
                .stroke(
                    palette.tagCheckmark,
                    style: StrokeStyle(lineWidth: 1.75 * scale, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9.0 * scale, height: 7.5 * scale)

            tagLabel(mode: mode, palette: palette)
        }
        .padding(.top, holeCenterY + holeRadius + 4.8 * scale)
        .padding(.bottom, 10.5 * scale)
        .padding(.horizontal, 4.0 * scale)
        .frame(width: tagWidth)
        .frame(minHeight: (mode == .stackedCJK ? 70.0 : 66.0) * scale, alignment: .top)
        .background(
            cutoutShape
                .fill(
                    LinearGradient(
                        colors: [palette.tagPaperTop, palette.tagPaperBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: FillStyle(eoFill: true)
                )
        )
        .overlay {
            baseShape
                .strokeBorder(palette.tagBorder, lineWidth: 0.9 * scale)
        }
        .overlay {
            baseShape
                .inset(by: 2.5 * scale)
                .strokeBorder(
                    palette.tagBorder.opacity(0.75),
                    style: StrokeStyle(
                        lineWidth: 0.72 * scale,
                        lineCap: .round,
                        dash: [2.1 * scale, 1.7 * scale]
                    )
                )
        }
        .overlay(alignment: .top) {
            Circle()
                .strokeBorder(palette.tagEyeletRing, lineWidth: 1.15 * scale)
                .frame(width: (holeRadius * 2) + 1.8 * scale, height: (holeRadius * 2) + 1.8 * scale)
                .offset(y: holeCenterY - holeRadius - 0.9 * scale)
        }
        .shadow(
            color: palette.paperShadow.opacity(scheme == .dark ? 0.50 : 0.24),
            radius: 4.5 * scale,
            x: 0.8 * scale,
            y: 2.2 * scale
        )
    }

    @ViewBuilder
    private func tagLabel(mode: CopiedTagTypography, palette: WashiPalette) -> some View {
        switch mode {
        case .stackedCJK:
            VStack(spacing: 0.5 * scale) {
                ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: 10.5 * scale, weight: .semibold))
                        .foregroundStyle(palette.tagInk)
                        .lineLimit(1)
                }
            }
            .fixedSize()
        case .rotatedVertical:
            VerticalRotatedLayout {
                Text(text)
                    .font(.system(size: 9.5 * scale, weight: .semibold))
                    .kerning(0.25 * scale)
                    .foregroundStyle(palette.tagInk)
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(90))
            }
        }
    }

    @MainActor
    private func playHangingAnimation() async {
        var reset = Transaction()
        reset.disablesAnimations = true
        if reduceMotion || copyTrigger <= 0 {
            withTransaction(reset) {
                swingAngle = 0
                dropOffset = 0
                tagScale = 1.0
                tagOpacity = 1.0
            }
            return
        }

        withTransaction(reset) {
            swingAngle = -14
            dropOffset = -10 * scale
            tagScale = 0.90
            tagOpacity = 0.0
        }
        await Task.yield()
        guard !Task.isCancelled else { return }

        // Phase 1: Drop out from behind the clothespin/rope and swing forward.
        withAnimation(.easeOut(duration: 0.12)) {
            dropOffset = 0
            tagScale = 1.0
            tagOpacity = 1.0
        }
        withAnimation(.easeInOut(duration: 0.14)) {
            swingAngle = 5.0
        }

        try? await Task.sleep(for: .milliseconds(135))
        guard !Task.isCancelled else { return }

        // Phase 2: Damped rebound back across center.
        withAnimation(.easeInOut(duration: 0.14)) {
            swingAngle = -2.0
        }

        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }

        // Phase 3: Gentle spring settle at rest (~0.45s total).
        withAnimation(.spring(response: 0.22, dampingFraction: 0.68)) {
            swingAngle = 0
        }
    }
}

/// Rope-level slot that tethers `CopiedHangingTag` directly onto the main jute rope curve,
/// decoupled from card 3D motion, hover scaling, and card sway transforms.
struct CopiedHangingTagSlot: View {
    let copied: Bool
    let copyToken: Int
    let reduceMotion: Bool
    var scale: CGFloat = Layout.size.scale

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .overlay(alignment: .top) {
                if copied {
                    CopiedHangingTag(
                        copyTrigger: copyToken,
                        reduceMotion: reduceMotion,
                        scale: scale
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .identity,
                                removal: .opacity
                                    .combined(with: .offset(y: -8 * scale))
                                    .combined(with: .scale(scale: 0.92, anchor: .top))
                            )
                    )
                    .offset(y: -CopiedHangingTag.ropeAnchorOffset(scale: scale))
                }
            }
            .animation(
                copied
                    ? (reduceMotion ? .easeOut(duration: 0.16) : nil)
                    : .easeOut(duration: 0.18),
                value: copied
            )
            .allowsHitTesting(false)
    }
}
