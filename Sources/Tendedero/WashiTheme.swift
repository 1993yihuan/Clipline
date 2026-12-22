import AppKit
import SwiftUI

/// Visual tokens and hand-crafted paper, jute, washi-tape, and wood-clothespin
/// primitives for the Washi & Jute ("日式手账淡彩") theme.
struct WashiPalette {
    enum PaperKind {
        case photo
        case note
        case kraft
        case capsule
    }

    enum TapeTone {
        case peach
        case sage
    }

    let dark: Bool

    init(dark: Bool) {
        self.dark = dark
    }

    init(scheme: ColorScheme) {
        self.dark = scheme == .dark
    }

    // MARK: - Jute rope & knot

    var ropeTop: Color {
        dark ? Color(red: 0.875, green: 0.780, blue: 0.643) : Color(red: 0.820, green: 0.714, blue: 0.573)
    }

    var ropeBottom: Color {
        dark ? Color(red: 0.710, green: 0.584, blue: 0.431) : Color(red: 0.651, green: 0.529, blue: 0.380)
    }

    var ropeGroove: Color {
        dark ? Color(red: 0.424, green: 0.314, blue: 0.208) : Color(red: 0.482, green: 0.369, blue: 0.251)
    }

    var ropeHighlight: Color {
        dark ? Color(red: 0.961, green: 0.914, blue: 0.831) : Color(red: 0.937, green: 0.878, blue: 0.776)
    }

    var ropeOutline: Color {
        dark ? Color(red: 0.322, green: 0.235, blue: 0.153).opacity(0.78)
             : Color(red: 0.431, green: 0.329, blue: 0.231).opacity(0.65)
    }

    var ropeShadow: Color {
        dark ? Color(red: 0.04, green: 0.03, blue: 0.02).opacity(0.50)
             : Color(red: 0.322, green: 0.235, blue: 0.149).opacity(0.26)
    }

    // MARK: - Paper & ink

    func paperGradientColors(_ kind: PaperKind) -> [Color] {
        switch kind {
        case .photo, .note:
            return dark
                ? [Color(red: 0.161, green: 0.137, blue: 0.118), Color(red: 0.133, green: 0.114, blue: 0.098)]
                : [Color(red: 0.980, green: 0.965, blue: 0.933), Color(red: 0.957, green: 0.925, blue: 0.875)]
        case .kraft:
            return dark
                ? [Color(red: 0.188, green: 0.157, blue: 0.129), Color(red: 0.149, green: 0.125, blue: 0.102)]
                : [Color(red: 0.949, green: 0.906, blue: 0.839), Color(red: 0.914, green: 0.855, blue: 0.769)]
        case .capsule:
            return dark
                ? [Color(red: 0.173, green: 0.149, blue: 0.125).opacity(0.94), Color(red: 0.137, green: 0.118, blue: 0.098).opacity(0.92)]
                : [Color(red: 0.984, green: 0.969, blue: 0.937).opacity(0.95), Color(red: 0.953, green: 0.918, blue: 0.851).opacity(0.92)]
        }
    }

    var paperBorder: Color {
        dark ? Color(red: 0.749, green: 0.647, blue: 0.529).opacity(0.32)
             : Color(red: 0.541, green: 0.447, blue: 0.353).opacity(0.45)
    }

    var photoInnerBorder: Color {
        dark ? Color(red: 0.749, green: 0.647, blue: 0.529).opacity(0.24)
             : Color(red: 0.541, green: 0.447, blue: 0.353).opacity(0.28)
    }

    var paperShadow: Color {
        dark ? Color(red: 0.047, green: 0.031, blue: 0.016)
             : Color(red: 0.322, green: 0.235, blue: 0.149)
    }

    var inkPrimary: Color {
        dark ? Color(red: 0.949, green: 0.918, blue: 0.878) : Color(red: 0.227, green: 0.180, blue: 0.145)
    }

    var inkBody: Color {
        dark ? Color(red: 0.839, green: 0.792, blue: 0.745) : Color(red: 0.322, green: 0.267, blue: 0.220)
    }

    var inkMuted: Color {
        dark ? Color(red: 0.647, green: 0.588, blue: 0.525) : Color(red: 0.604, green: 0.545, blue: 0.486)
    }

    var inkPrimaryNS: NSColor {
        dark ? NSColor(red: 0.949, green: 0.918, blue: 0.878, alpha: 1)
             : NSColor(red: 0.227, green: 0.180, blue: 0.145, alpha: 1)
    }

    var inkBodyNS: NSColor {
        dark ? NSColor(red: 0.839, green: 0.792, blue: 0.745, alpha: 1)
             : NSColor(red: 0.322, green: 0.267, blue: 0.220, alpha: 1)
    }

    var linkAccent: Color {
        dark ? Color(red: 0.859, green: 0.627, blue: 0.490) : Color(red: 0.710, green: 0.420, blue: 0.271)
    }

    var linkAccentNS: NSColor {
        dark ? NSColor(red: 0.859, green: 0.627, blue: 0.490, alpha: 1)
             : NSColor(red: 0.710, green: 0.420, blue: 0.271, alpha: 1)
    }

    var selectionAccent: Color {
        dark ? Color(red: 0.851, green: 0.533, blue: 0.357) : Color(red: 0.761, green: 0.431, blue: 0.263)
    }

    var dashedDivider: Color {
        dark ? Color(red: 0.647, green: 0.588, blue: 0.525).opacity(0.42)
             : Color(red: 0.604, green: 0.545, blue: 0.486).opacity(0.48)
    }

    var codeFill: Color {
        dark ? Color(red: 0.196, green: 0.169, blue: 0.141) : Color(red: 0.937, green: 0.906, blue: 0.851)
    }

    var codeBorder: Color {
        dark ? Color(red: 0.749, green: 0.647, blue: 0.529).opacity(0.18)
             : Color(red: 0.541, green: 0.447, blue: 0.353).opacity(0.20)
    }

    var fileContentOverlay: Color {
        Color(red: 0.165, green: 0.122, blue: 0.086).opacity(0.72)
    }

    var fileContentLabel: Color {
        Color(red: 0.980, green: 0.965, blue: 0.933)
    }

    // MARK: - CoreGraphics card backdrop for CaptureFlight

    var flightPaperCG: CGColor {
        dark ? NSColor(red: 0.153, green: 0.129, blue: 0.110, alpha: 1).cgColor
             : NSColor(red: 0.973, green: 0.953, blue: 0.914, alpha: 1).cgColor
    }

    var flightBorderCG: CGColor {
        dark ? NSColor(red: 0.749, green: 0.647, blue: 0.529, alpha: 0.34).cgColor
             : NSColor(red: 0.541, green: 0.447, blue: 0.353, alpha: 0.48).cgColor
    }

    var flightShadowCG: CGColor {
        dark ? NSColor(red: 0.047, green: 0.031, blue: 0.016, alpha: 1).cgColor
             : NSColor(red: 0.322, green: 0.235, blue: 0.149, alpha: 1).cgColor
    }

    // MARK: - Washi tape

    func tapeColors(_ tone: TapeTone) -> [Color] {
        switch tone {
        case .peach:
            return dark
                ? [Color(red: 0.965, green: 0.745, blue: 0.663).opacity(0.66),
                   Color(red: 0.925, green: 0.675, blue: 0.588).opacity(0.60),
                   Color(red: 0.980, green: 0.784, blue: 0.710).opacity(0.64)]
                : [Color(red: 0.969, green: 0.776, blue: 0.702).opacity(0.74),
                   Color(red: 0.949, green: 0.706, blue: 0.620).opacity(0.70),
                   Color(red: 0.976, green: 0.820, blue: 0.757).opacity(0.72)]
        case .sage:
            return dark
                ? [Color(red: 0.686, green: 0.816, blue: 0.678).opacity(0.66),
                   Color(red: 0.608, green: 0.753, blue: 0.604).opacity(0.60),
                   Color(red: 0.745, green: 0.859, blue: 0.737).opacity(0.64)]
                : [Color(red: 0.761, green: 0.847, blue: 0.753).opacity(0.74),
                   Color(red: 0.675, green: 0.784, blue: 0.667).opacity(0.70),
                   Color(red: 0.820, green: 0.890, blue: 0.812).opacity(0.72)]
        }
    }

    func tapeBorder(_ tone: TapeTone) -> Color {
        switch tone {
        case .peach:
            return dark ? Color(red: 0.96, green: 0.78, blue: 0.70).opacity(0.20)
                        : Color(red: 0.74, green: 0.48, blue: 0.40).opacity(0.22)
        case .sage:
            return dark ? Color(red: 0.78, green: 0.89, blue: 0.78).opacity(0.20)
                        : Color(red: 0.44, green: 0.58, blue: 0.44).opacity(0.24)
        }
    }
}

// MARK: - Paper frame modifiers

extension View {
    /// Warm acid-free journal paper surface with hand-drawn brown hairline edge.
    func washiCardFrame(paper: WashiPalette.PaperKind, cornerRadius: CGFloat) -> some View {
        modifier(WashiCardFrameModifier(paper: paper, cornerRadius: cornerRadius))
    }

    func washiCapsule() -> some View {
        modifier(WashiPillModifier(circle: false))
    }

    func washiCircle() -> some View {
        modifier(WashiPillModifier(circle: true))
    }
}

private struct WashiCardFrameModifier: ViewModifier {
    let paper: WashiPalette.PaperKind
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let palette = WashiPalette(scheme: scheme)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                LinearGradient(
                    colors: palette.paperGradientColors(paper),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: shape
            )
            .overlay(
                shape.strokeBorder(palette.paperBorder, lineWidth: 0.85)
            )
    }
}

private struct WashiPillModifier: ViewModifier {
    let circle: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let palette = WashiPalette(scheme: scheme)
        let shape: AnyShape = circle ? AnyShape(Circle()) : AnyShape(Capsule())
        content
            .background(
                LinearGradient(
                    colors: palette.paperGradientColors(.capsule),
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: shape
            )
            .overlay(shape.stroke(palette.paperBorder, lineWidth: 0.8))
    }
}

// MARK: - Hand-torn watercolor washi tape

struct WashiTapeView: View {
    let tone: WashiPalette.TapeTone
    var scale: CGFloat = 1

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        let shape = WashiTapeShape()
        ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: palette.tapeColors(tone),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            // Soft horizontal paper-fiber highlight across the center of the tape.
            shape
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.0), Color.white.opacity(scheme == .dark ? 0.14 : 0.22), Color.white.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            shape
                .stroke(palette.tapeBorder(tone), lineWidth: 0.5)
        }
        .frame(width: 52 * scale, height: 12.5 * scale)
        .rotationEffect(.degrees(-0.8))
        .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.25 : 0.10), radius: 1.5, y: 1)
        .allowsHitTesting(false)
    }
}

private struct WashiTapeShape: Shape {
    private static let leftOffsets: [CGFloat] = [0.0, 1.5, 0.4, 1.8, 0.3, 1.6, 0.2]
    private static let rightOffsets: [CGFloat] = [0.2, 1.7, 0.3, 1.9, 0.5, 1.4, 0.0]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = Self.leftOffsets.count - 1
        p.move(to: CGPoint(x: rect.minX + Self.leftOffsets[0], y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - Self.rightOffsets[0], y: rect.minY))
        for i in 1...steps {
            let y = rect.minY + rect.height * CGFloat(i) / CGFloat(steps)
            p.addLine(to: CGPoint(x: rect.maxX - Self.rightOffsets[i], y: y))
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let y = rect.minY + rect.height * CGFloat(i) / CGFloat(steps)
            p.addLine(to: CGPoint(x: rect.minX + Self.leftOffsets[i], y: y))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - Twisted two-strand jute rope & knot

struct JuteRopeView: View, Equatable {
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme

    static func == (lhs: JuteRopeView, rhs: JuteRopeView) -> Bool {
        lhs.width == rhs.width
    }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        Canvas { ctx, size in
            guard size.width > 0 else { return }
            let start = CGPoint(x: -20, y: Layout.ropeTop)
            let control = CGPoint(x: size.width / 2, y: Layout.ropeTop + 2 * Layout.sag(width: size.width))
            let end = CGPoint(x: size.width + 20, y: Layout.ropeTop)

            var ropePath = Path()
            ropePath.move(to: start)
            ropePath.addQuadCurve(to: end, control: control)

            // 1. Soft warm drop shadow underneath the rope.
            ctx.drawLayer { shadowCtx in
                shadowCtx.translateBy(x: 0, y: 2.0)
                shadowCtx.addFilter(.blur(radius: 1.5))
                shadowCtx.stroke(
                    ropePath,
                    with: .color(palette.ropeShadow),
                    style: StrokeStyle(lineWidth: 4.0, lineCap: .round)
                )
            }

            // 2. Warm jute body gradient + diagonal twisted-strand grooves clipped inside rope contour.
            let ropeFillShape = ropePath.strokedPath(StrokeStyle(lineWidth: 3.6, lineCap: .round))
            ctx.drawLayer { bodyCtx in
                bodyCtx.clip(to: ropeFillShape)
                bodyCtx.stroke(
                    ropePath,
                    with: .linearGradient(
                        Gradient(colors: [palette.ropeTop, palette.ropeBottom]),
                        startPoint: CGPoint(x: 0, y: Layout.ropeTop - 2),
                        endPoint: CGPoint(x: 0, y: Layout.ropeTop + Layout.sag(width: size.width) + 2)
                    ),
                    style: StrokeStyle(lineWidth: 3.8, lineCap: .round)
                )

                let totalSpan = max(1, size.width + 40)
                let stepCount = max(24, Int(totalSpan / 4.2))
                for i in 0...stepCount {
                    let t = CGFloat(i) / CGFloat(stepCount)
                    let omt = 1 - t
                    let px = omt * omt * start.x + 2 * omt * t * control.x + t * t * end.x
                    let py = omt * omt * start.y + 2 * omt * t * control.y + t * t * end.y
                    let txRaw = 2 * omt * (control.x - start.x) + 2 * t * (end.x - control.x)
                    let tyRaw = 2 * omt * (control.y - start.y) + 2 * t * (end.y - control.y)
                    let len = max(0.001, hypot(txRaw, tyRaw))
                    let tx = txRaw / len
                    let ty = tyRaw / len
                    let nx = -ty
                    let ny = tx

                    var groove = Path()
                    groove.move(to: CGPoint(x: px - tx * 1.4 - nx * 2.1, y: py - ty * 1.4 - ny * 2.1))
                    groove.addQuadCurve(
                        to: CGPoint(x: px + tx * 1.4 + nx * 2.1, y: py + ty * 1.4 + ny * 2.1),
                        control: CGPoint(x: px + tx * 0.35, y: py + ty * 0.35)
                    )
                    bodyCtx.stroke(groove, with: .color(palette.ropeGroove.opacity(0.72)),
                                   style: StrokeStyle(lineWidth: 0.95, lineCap: .round))

                    var ridge = Path()
                    ridge.move(to: CGPoint(x: px + tx * 0.4 - nx * 1.9, y: py + ty * 0.4 - ny * 1.9))
                    ridge.addQuadCurve(
                        to: CGPoint(x: px + tx * 2.6 + nx * 1.9, y: py + ty * 2.6 + ny * 1.9),
                        control: CGPoint(x: px + tx * 1.65, y: py + ty * 1.65)
                    )
                    bodyCtx.stroke(ridge, with: .color(palette.ropeHighlight.opacity(0.55)),
                                   style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
                }
            }

            // 3. Delicate warm brown edge contour along the top and bottom of the jute twine.
            ctx.stroke(ropeFillShape, with: .color(palette.ropeOutline), lineWidth: 0.6)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        )
        .allowsHitTesting(false)
    }
}

struct JuteKnotView: View, Equatable {
    @Environment(\.colorScheme) private var scheme

    static func == (lhs: JuteKnotView, rhs: JuteKnotView) -> Bool { true }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height / 2

            // Two naturally curved dangling tails below the knot (left slightly shorter than right).
            var leftTail = Path()
            leftTail.move(to: CGPoint(x: cx - 1.5, y: cy + 2.5))
            leftTail.addCurve(
                to: CGPoint(x: cx - 4.5, y: cy + 19.5),
                control1: CGPoint(x: cx - 5.2, y: cy + 8.5),
                control2: CGPoint(x: cx - 5.8, y: cy + 14.5)
            )

            var rightTail = Path()
            rightTail.move(to: CGPoint(x: cx + 1.5, y: cy + 2.5))
            rightTail.addCurve(
                to: CGPoint(x: cx + 4.8, y: cy + 22.0),
                control1: CGPoint(x: cx + 5.6, y: cy + 9.0),
                control2: CGPoint(x: cx + 6.2, y: cy + 16.0)
            )

            ctx.drawLayer { shadowCtx in
                shadowCtx.translateBy(x: 0, y: 1.5)
                shadowCtx.addFilter(.blur(radius: 1.2))
                for tail in [leftTail, rightTail] {
                    shadowCtx.stroke(tail, with: .color(palette.ropeShadow),
                                     style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                }
                shadowCtx.fill(Path(ellipseIn: CGRect(x: cx - 5.5, y: cy - 4.5, width: 11, height: 9)),
                               with: .color(palette.ropeShadow))
            }

            for tail in [leftTail, rightTail] {
                let tailContour = tail.strokedPath(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ctx.fill(tailContour, with: .linearGradient(
                    Gradient(colors: [palette.ropeTop, palette.ropeBottom]),
                    startPoint: CGPoint(x: cx - 6, y: cy + 2),
                    endPoint: CGPoint(x: cx + 6, y: cy + 22)
                ))
                ctx.stroke(tailContour, with: .color(palette.ropeOutline), lineWidth: 0.6)
            }

            // Twist tick marks along both hanging tails.
            let leftTicks: [(CGPoint, CGPoint)] = [
                (CGPoint(x: cx - 4.2, y: cy + 6.5), CGPoint(x: cx - 1.8, y: cy + 8.5)),
                (CGPoint(x: cx - 5.5, y: cy + 11.2), CGPoint(x: cx - 3.2, y: cy + 13.0)),
                (CGPoint(x: cx - 5.4, y: cy + 15.6), CGPoint(x: cx - 3.4, y: cy + 17.4)),
            ]
            let rightTicks: [(CGPoint, CGPoint)] = [
                (CGPoint(x: cx + 2.0, y: cy + 6.5), CGPoint(x: cx + 4.4, y: cy + 8.5)),
                (CGPoint(x: cx + 3.6, y: cy + 11.5), CGPoint(x: cx + 5.8, y: cy + 13.5)),
                (CGPoint(x: cx + 3.9, y: cy + 16.5), CGPoint(x: cx + 5.9, y: cy + 18.5)),
            ]
            for (a, b) in leftTicks + rightTicks {
                var tick = Path()
                tick.move(to: a)
                tick.addLine(to: b)
                ctx.stroke(tick, with: .color(palette.ropeGroove.opacity(0.68)),
                           style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
            }

            // Crossed wrapped knot loops centered on the rope.
            func drawWrap(center: CGPoint, angle: Double, size knotSize: CGSize) {
                ctx.drawLayer { wrapCtx in
                    wrapCtx.translateBy(x: center.x, y: center.y)
                    wrapCtx.rotate(by: .degrees(angle))
                    let rect = CGRect(x: -knotSize.width / 2, y: -knotSize.height / 2,
                                      width: knotSize.width, height: knotSize.height)
                    let shape = Path(roundedRect: rect, cornerRadius: knotSize.height / 2)
                    wrapCtx.fill(shape, with: .linearGradient(
                        Gradient(colors: [palette.ropeHighlight.opacity(0.92), palette.ropeTop, palette.ropeBottom]),
                        startPoint: CGPoint(x: 0, y: rect.minY),
                        endPoint: CGPoint(x: 0, y: rect.maxY)
                    ))
                    wrapCtx.stroke(shape, with: .color(palette.ropeOutline), lineWidth: 0.75)

                    var strand = Path()
                    strand.move(to: CGPoint(x: -1.4, y: rect.minY + 0.8))
                    strand.addLine(to: CGPoint(x: 1.4, y: rect.maxY - 0.8))
                    wrapCtx.stroke(strand, with: .color(palette.ropeGroove.opacity(0.62)),
                                   style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
                }
            }

            drawWrap(center: CGPoint(x: cx - 1.8, y: cy + 0.2), angle: -24, size: CGSize(width: 8.6, height: 5.8))
            drawWrap(center: CGPoint(x: cx + 1.8, y: cy - 0.2), angle: 22, size: CGSize(width: 9.0, height: 6.0))
            drawWrap(center: CGPoint(x: cx, y: cy), angle: -6, size: CGSize(width: 7.2, height: 5.4))
        }
        .frame(width: 28, height: 48)
        .allowsHitTesting(false)
    }
}

// MARK: - Wooden clothespin renderer (shared between SwiftUI and CaptureFlight CALayer)

enum WashiClothespinRenderer {
    static let size = CGSize(width: 12, height: 28)

    private struct CacheKey: Hashable {
        let pinned: Bool
        let dark: Bool
        let scale: Int
    }

    @MainActor private static var cache: [CacheKey: CGImage] = [:]

    @MainActor static func cgImage(pinned: Bool, dark: Bool, scale: CGFloat) -> CGImage? {
        let intScale = max(1, min(3, Int(scale.rounded())))
        let key = CacheKey(pinned: pinned, dark: dark, scale: intScale)
        if let hit = cache[key] { return hit }
        guard let image = render(pinned: pinned, dark: dark, scale: CGFloat(intScale)) else { return nil }
        cache[key] = image
        return image
    }

    @MainActor static func nsImage(pinned: Bool, dark: Bool, scale: CGFloat) -> NSImage? {
        guard let cg = cgImage(pinned: pinned, dark: dark, scale: scale) else { return nil }
        return NSImage(cgImage: cg, size: size)
    }

    private static func render(pinned: Bool, dark: Bool, scale: CGFloat) -> CGImage? {
        let w = Int((size.width * scale).rounded())
        let h = Int((size.height * scale).rounded())
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Flip to top-down coordinates (y = 0 is top of pin, y = 9.5 is rope/spring, y = 28 is tip over card).
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)

        draw(in: ctx, pinned: pinned, dark: dark)
        return ctx.makeImage()
    }

    private static func draw(in ctx: CGContext, pinned: Bool, dark: Bool) {
        let cs = CGColorSpaceCreateDeviceRGB()

        // Outer tapered wooden body silhouette (top 9.6pt wide -> bottom 11.4pt wide).
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 2.2, y: 0.7))
        body.addLine(to: CGPoint(x: 9.8, y: 0.7))
        body.addQuadCurve(to: CGPoint(x: 10.6, y: 1.7), control: CGPoint(x: 10.5, y: 0.7))
        body.addLine(to: CGPoint(x: 11.5, y: 26.1))
        body.addQuadCurve(to: CGPoint(x: 10.5, y: 27.3), control: CGPoint(x: 11.5, y: 27.3))
        body.addLine(to: CGPoint(x: 1.5, y: 27.3))
        body.addQuadCurve(to: CGPoint(x: 0.5, y: 26.1), control: CGPoint(x: 0.5, y: 27.3))
        body.addLine(to: CGPoint(x: 1.4, y: 1.7))
        body.addQuadCurve(to: CGPoint(x: 2.2, y: 0.7), control: CGPoint(x: 1.5, y: 0.7))
        body.closeSubpath()

        // Left & right halves separated by a subtle upper jaw V-notch and tight lower seam.
        let leftHalf = CGMutablePath()
        leftHalf.move(to: CGPoint(x: 2.2, y: 0.7))
        leftHalf.addLine(to: CGPoint(x: 5.55, y: 0.7))
        leftHalf.addLine(to: CGPoint(x: 5.85, y: 9.5))
        leftHalf.addLine(to: CGPoint(x: 5.85, y: 27.3))
        leftHalf.addLine(to: CGPoint(x: 1.5, y: 27.3))
        leftHalf.addQuadCurve(to: CGPoint(x: 0.5, y: 26.1), control: CGPoint(x: 0.5, y: 27.3))
        leftHalf.addLine(to: CGPoint(x: 1.4, y: 1.7))
        leftHalf.addQuadCurve(to: CGPoint(x: 2.2, y: 0.7), control: CGPoint(x: 1.5, y: 0.7))
        leftHalf.closeSubpath()

        let rightHalf = CGMutablePath()
        rightHalf.move(to: CGPoint(x: 6.45, y: 0.7))
        rightHalf.addLine(to: CGPoint(x: 9.8, y: 0.7))
        rightHalf.addQuadCurve(to: CGPoint(x: 10.6, y: 1.7), control: CGPoint(x: 10.5, y: 0.7))
        rightHalf.addLine(to: CGPoint(x: 11.5, y: 26.1))
        rightHalf.addQuadCurve(to: CGPoint(x: 10.5, y: 27.3), control: CGPoint(x: 11.5, y: 27.3))
        rightHalf.addLine(to: CGPoint(x: 6.15, y: 27.3))
        rightHalf.addLine(to: CGPoint(x: 6.15, y: 9.5))
        rightHalf.closeSubpath()

        let woodColors: [CGColor]
        let grainColor: CGColor
        let outlineColor: CGColor
        if pinned {
            woodColors = dark
                ? [CGColor(red: 0.745, green: 0.502, blue: 0.337, alpha: 1),
                   CGColor(red: 0.639, green: 0.404, blue: 0.251, alpha: 1),
                   CGColor(red: 0.498, green: 0.294, blue: 0.169, alpha: 1)]
                : [CGColor(red: 0.690, green: 0.451, blue: 0.290, alpha: 1),
                   CGColor(red: 0.580, green: 0.357, blue: 0.212, alpha: 1),
                   CGColor(red: 0.447, green: 0.255, blue: 0.137, alpha: 1)]
            grainColor = CGColor(red: 0.341, green: 0.184, blue: 0.094, alpha: 0.36)
            outlineColor = CGColor(red: 0.298, green: 0.165, blue: 0.086, alpha: 0.92)
        } else {
            woodColors = dark
                ? [CGColor(red: 0.945, green: 0.835, blue: 0.690, alpha: 1),
                   CGColor(red: 0.882, green: 0.753, blue: 0.592, alpha: 1),
                   CGColor(red: 0.765, green: 0.620, blue: 0.451, alpha: 1)]
                : [CGColor(red: 0.925, green: 0.816, blue: 0.675, alpha: 1),
                   CGColor(red: 0.859, green: 0.725, blue: 0.561, alpha: 1),
                   CGColor(red: 0.729, green: 0.569, blue: 0.388, alpha: 1)]
            grainColor = CGColor(red: 0.635, green: 0.482, blue: 0.306, alpha: 0.30)
            outlineColor = CGColor(red: 0.416, green: 0.306, blue: 0.204, alpha: 0.88)
        }

        let woodGradient = CGGradient(colorsSpace: cs, colors: woodColors as CFArray, locations: [0, 0.52, 1])!

        for half in [leftHalf, rightHalf] {
            ctx.saveGState()
            ctx.addPath(half)
            ctx.clip()
            ctx.drawLinearGradient(woodGradient, start: CGPoint(x: 1, y: 14), end: CGPoint(x: 11, y: 14), options: [])
            // Subtle warm bevel highlight near the top & left edges.
            ctx.setStrokeColor(CGColor(red: 1, green: 0.96, blue: 0.90, alpha: pinned ? 0.18 : 0.32))
            ctx.setLineWidth(0.75)
            ctx.move(to: CGPoint(x: 1.5, y: 1.5))
            ctx.addLine(to: CGPoint(x: 10.5, y: 1.5))
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Delicate vertical wood grain streaks.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        ctx.setStrokeColor(grainColor)
        ctx.setLineWidth(0.55)
        ctx.setLineCap(.round)
        for (x0, y0, x1, y1) in [
            (2.9, 3.0, 2.5, 24.5),
            (4.3, 11.5, 4.1, 25.5),
            (7.6, 2.8, 7.9, 25.0),
            (9.4, 12.0, 9.7, 24.5),
        ] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            ctx.move(to: CGPoint(x: x0, y: y0))
            ctx.addLine(to: CGPoint(x: x1, y: y1))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Outer wood outlines & center split seam.
        ctx.setStrokeColor(outlineColor)
        ctx.setLineWidth(0.8)
        ctx.setLineJoin(.round)
        ctx.addPath(leftHalf)
        ctx.strokePath()
        ctx.addPath(rightHalf)
        ctx.strokePath()

        // Metal wire spring bar + center coil ring aligned to Layout.pinAbove (y = 9.5).
        let wireY: CGFloat = 9.5
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(red: 0.32, green: 0.28, blue: 0.24, alpha: 0.92))
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: 0.8, y: wireY))
        ctx.addLine(to: CGPoint(x: 11.2, y: wireY))
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.84, green: 0.82, blue: 0.78, alpha: 1))
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: 0.8, y: wireY))
        ctx.addLine(to: CGPoint(x: 11.2, y: wireY))
        ctx.strokePath()

        // Center circular wire loop.
        let ringRect = CGRect(x: 6.0 - 2.0, y: wireY - 2.0, width: 4.0, height: 4.0)
        ctx.setFillColor(CGColor(red: 0.80, green: 0.78, blue: 0.74, alpha: 1))
        ctx.fillEllipse(in: ringRect)
        ctx.setStrokeColor(CGColor(red: 0.32, green: 0.28, blue: 0.24, alpha: 0.95))
        ctx.setLineWidth(0.85)
        ctx.strokeEllipse(in: ringRect)
        ctx.setFillColor(CGColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: 5.3, y: wireY - 0.8, width: 1.4, height: 1.4))
    }
}
