import SwiftUI

private extension View {
    /// Resets `progress` immediately without animation and drives it to `1`
    /// on the next runloop tick whenever `trigger` increments.
    func replayCopyProgress(
        _ progress: Binding<CGFloat>,
        trigger: Int,
        enabled: Bool,
        restingValue: CGFloat = 0,
        animation: Animation
    ) -> some View {
        task(id: trigger) {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { progress.wrappedValue = enabled ? 0 : restingValue }
            guard trigger > 0, enabled else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(animation) {
                progress.wrappedValue = 1
            }
        }
    }
}

/// Diagonal warm cream-gold shimmer sweep ("相纸柔光定影") clipped inside
/// the photo or paper surface. Replays whenever `trigger` increments.
struct CopiedPhotoShimmerOverlay: View {
    let trigger: Int
    let cornerRadius: CGFloat
    let reduceMotion: Bool

    @State private var progress: CGFloat = 0

    var body: some View {
        CopiedPhotoShimmerLayer(progress: progress, cornerRadius: cornerRadius)
            .allowsHitTesting(false)
            .replayCopyProgress(
                $progress,
                trigger: trigger,
                enabled: !reduceMotion,
                animation: .timingCurve(0.22, 0.85, 0.36, 1.0, duration: 0.26)
            )
    }
}

private struct CopiedPhotoShimmerLayer: View, Animatable {
    var progress: CGFloat
    let cornerRadius: CGFloat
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
            let envelope = sin(Double(progress) * .pi)
            let peakCore: Double = scheme == .dark ? 0.36 : 0.56
            let peakEdge: Double = scheme == .dark ? 0.20 : 0.28
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let bandWidth = max(36, min(74, (w + h) * 0.25))
                let bandLength = hypot(w, h) * 1.5
                let travel = (w + h) * 0.28 + bandWidth * 0.65
                let delta = -travel + (2 * travel) * progress

                Rectangle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: palette.shimmerEdge.opacity(peakEdge), location: 0.24),
                                .init(color: palette.shimmerCore.opacity(peakCore), location: 0.50),
                                .init(color: palette.shimmerEdge.opacity(peakEdge), location: 0.76),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: bandWidth, height: bandLength)
                    .rotationEffect(.degrees(45))
                    .offset(x: delta, y: delta)
                    .opacity(envelope)
                    .frame(width: w, height: h)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

/// Soft terracotta rim glow around the card frame when copied, fading out over
/// ~280ms (or a brief stationary breath when Reduce Motion is enabled).
struct CopiedRimGlowOverlay: View {
    let trigger: Int
    let cornerRadius: CGFloat
    let reduceMotion: Bool

    @State private var progress: CGFloat = 0

    var body: some View {
        CopiedRimGlowLayer(progress: progress, cornerRadius: cornerRadius, reduceMotion: reduceMotion)
            .allowsHitTesting(false)
            .replayCopyProgress(
                $progress,
                trigger: trigger,
                enabled: true,
                animation: .easeOut(duration: reduceMotion ? 0.22 : 0.28)
            )
    }
}

private struct CopiedRimGlowLayer: View, Animatable {
    var progress: CGFloat
    let cornerRadius: CGFloat
    let reduceMotion: Bool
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
            let intensity = p < 0.18 ? (p / 0.18) : pow(max(0, (1 - p) / 0.82), 1.45)
            let motionScale = reduceMotion ? 0.65 : 1.0
            let strokeAlpha = (scheme == .dark ? 0.66 : 0.54) * intensity * motionScale
            let haloAlpha = (scheme == .dark ? 0.28 : 0.22) * intensity * motionScale
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

            ZStack {
                shape
                    .strokeBorder(palette.selectionAccent.opacity(haloAlpha), lineWidth: 3.2)
                    .blur(radius: 1.4)
                shape
                    .strokeBorder(palette.selectionAccent.opacity(strokeAlpha), lineWidth: 1.4)
            }
            .clipShape(shape)
        }
    }
}

/// Hand-drawn checkmark path used inside `CopiedTagBadge`.
struct CopiedCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.41, y: rect.minY + rect.height * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.16))
        return path
    }
}

/// Warm washi paper tag that slides out below the card on copy and draws
/// its terracotta checkmark stroke over ~180ms (replaying on rapid re-clicks).
struct CopiedTagBadge: View {
    let copyTrigger: Int
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var scheme
    @State private var strokeProgress: CGFloat

    init(copyTrigger: Int, reduceMotion: Bool) {
        self.copyTrigger = copyTrigger
        self.reduceMotion = reduceMotion
        _strokeProgress = State(initialValue: reduceMotion ? 1 : 0)
    }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        HStack(spacing: 4.5) {
            CopiedCheckmarkShape()
                .trim(from: 0, to: reduceMotion ? 1 : strokeProgress)
                .stroke(
                    palette.selectionAccent,
                    style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 10.5, height: 9.5)

            Text(L("Copied"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
        }
        // Wider than a narrow card rather than broken over several lines.
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .washiCapsule()
        .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.40 : 0.18), radius: 5, y: 2)
        .replayCopyProgress(
            $strokeProgress,
            trigger: copyTrigger,
            enabled: !reduceMotion,
            restingValue: 1,
            animation: .easeOut(duration: 0.18)
        )
    }
}
