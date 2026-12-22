import SwiftUI

/// Hand-drawn checkmark path used inside `CopiedStampBadge`.
struct CopiedCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.41, y: rect.minY + rect.height * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.16))
        return path
    }
}

/// Restrained cinnabar ink halo expanding from the stamp border upon impact.
private struct CopiedInkHaloLayer: View, Animatable {
    var progress: CGFloat
    @Environment(\.colorScheme) private var scheme

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        if progress <= 0.001 || progress >= 0.999 {
            Color.clear
        } else {
            let palette = WashiPalette(scheme: scheme)
            let p = Double(progress)
            let scale = 0.88 + 0.50 * p
            let intensity = p < 0.15 ? (p / 0.15) : pow(max(0, (1 - p) / 0.85), 1.6)
            let glowAlpha = (scheme == .dark ? 0.26 : 0.22) * intensity
            let lineAlpha = (scheme == .dark ? 0.52 : 0.44) * intensity
            let haloShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

            ZStack {
                haloShape
                    .strokeBorder(palette.stampInk.opacity(glowAlpha), lineWidth: 3.5)
                    .blur(radius: 1.8)
                haloShape
                    .strokeBorder(palette.stampInk.opacity(lineAlpha), lineWidth: 1.1)
            }
            .scaleEffect(scale)
        }
    }
}

/// Hand-crafted cinnabar terracotta double-line hanko stamp ("朱印落章")
/// anchored along the bottom edge of the card, slamming onto paper with a
/// subtle ink halo upon copy and replaying cleanly on rapid re-clicks.
struct CopiedStampBadge: View {
    let copyTrigger: Int
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var scheme
    @State private var stampScale: CGFloat
    @State private var stampOpacity: Double
    @State private var haloProgress: CGFloat = 0

    init(copyTrigger: Int, reduceMotion: Bool) {
        self.copyTrigger = copyTrigger
        self.reduceMotion = reduceMotion
        _stampScale = State(initialValue: reduceMotion ? 1.0 : 1.55)
        _stampOpacity = State(initialValue: reduceMotion ? 1.0 : 0.0)
    }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        let outerShape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)

        HStack(spacing: 4) {
            CopiedCheckmarkShape()
                .stroke(
                    palette.stampInk,
                    style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9.5, height: 8.5)

            Text(L("Copied"))
                .font(.system(size: 11, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(palette.stampInk)
        }
        // Wider than a narrow card rather than broken over several lines.
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(palette.stampPaperFill, in: outerShape)
        .overlay {
            outerShape.strokeBorder(palette.stampInk, lineWidth: 1.6)
        }
        .overlay {
            innerShape
                .strokeBorder(palette.stampInk.opacity(0.85), lineWidth: 0.75)
                .padding(2.5)
        }
        .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.42 : 0.20), radius: 4, y: 1.5)
        .background {
            CopiedInkHaloLayer(progress: haloProgress)
        }
        .rotationEffect(.degrees(-4.5))
        .scaleEffect(stampScale)
        .opacity(stampOpacity)
        .allowsHitTesting(false)
        .task(id: copyTrigger) {
            await playStampAnimation()
        }
    }

    @MainActor
    private func playStampAnimation() async {
        var reset = Transaction()
        reset.disablesAnimations = true
        if reduceMotion || copyTrigger <= 0 {
            withTransaction(reset) {
                stampScale = 1.0
                stampOpacity = 1.0
                haloProgress = 0
            }
            return
        }

        withTransaction(reset) {
            stampScale = 1.55
            stampOpacity = 0.0
            haloProgress = 0
        }
        await Task.yield()
        guard !Task.isCancelled else { return }

        // Phase 1 (0-110ms): decisive downward slam onto the card edge.
        withAnimation(.timingCurve(0.22, 0.92, 0.36, 1.0, duration: 0.11)) {
            stampScale = 0.94
            stampOpacity = 1.0
        }

        try? await Task.sleep(for: .milliseconds(105))
        guard !Task.isCancelled else { return }

        // Phase 2 (105-230ms): crisp spring settle + outward cinnabar ink halo (~260ms).
        withAnimation(.spring(response: 0.13, dampingFraction: 0.56)) {
            stampScale = 1.0
        }
        withAnimation(.easeOut(duration: 0.26)) {
            haloProgress = 1.0
        }
    }
}
