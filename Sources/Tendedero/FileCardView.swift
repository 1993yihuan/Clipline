import AppKit
import SwiftUI

/// Card face for generic files and folders hanging on the line.
/// Shows a QuickLook content preview with a bottom filename strip when
/// available, or a clean frosted card with the system icon, filename, and
/// lightweight metadata when falling back to an icon.
struct FileCardView: View {
    let url: URL
    let thumb: NSImage
    let hasContentThumbnail: Bool
    let size: CGSize
    var precomputedSubtitle: String? = nil

    @Environment(\.colorScheme) private var scheme
    @State private var asyncSubtitle: String?

    static var fallbackInnerSize: CGSize {
        CGSize(width: (118 * Layout.size.scale).rounded(), height: Layout.photoMaxHeight)
    }

    private var u: CGFloat {
        max(0.7, min(size.width / 118, size.height / 104))
    }

    private var filename: String {
        url.lastPathComponent
    }

    private var subtitle: String {
        precomputedSubtitle ?? asyncSubtitle ?? FileThumbnail.cachedMetadataSubtitleIfReady(for: url) ?? ""
    }

    var body: some View {
        if hasContentThumbnail {
            ZStack(alignment: .bottom) {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(26, min(36, size.height * 0.36)))
                .allowsHitTesting(false)

                Text(filename)
                    .font(.system(size: max(9, 10 * u), weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
                    .padding(.horizontal, 7)
                    .padding(.bottom, 5)
                    .frame(width: size.width, alignment: .leading)
            }
            .frame(width: size.width, height: size.height)
        } else {
            let dark = scheme == .dark
            VStack(spacing: 5 * u) {
                Spacer(minLength: 2 * u)
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44 * u, height: 44 * u)
                    .shadow(color: .black.opacity(dark ? 0.35 : 0.14), radius: 3 * u, y: 1.5 * u)
                Spacer(minLength: 0)
                VStack(spacing: 1.5 * u) {
                    Text(filename)
                        .font(.system(size: 10.5 * u, weight: .semibold))
                        .foregroundStyle(dark ? Color(white: 0.95) : Color(white: 0.12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 8.5 * u, weight: .medium))
                            .foregroundStyle(dark ? Color.white.opacity(0.58) : Color(white: 0.45))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 8 * u)
                .padding(.bottom, 7 * u)
            }
            .frame(width: size.width, height: size.height)
            .background(
                LinearGradient(
                    colors: dark
                        ? [Color(white: 0.19), Color(white: 0.13)]
                        : [Color(white: 0.99), Color(white: 0.93)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .task(id: url) {
                guard precomputedSubtitle == nil else { return }
                if let cached = FileThumbnail.cachedMetadataSubtitleIfReady(for: url) {
                    if asyncSubtitle != cached { asyncSubtitle = cached }
                    return
                }
                FileThumbnail.prefetchMetadataSubtitle(for: url) { resolved in
                    asyncSubtitle = resolved
                }
            }
        }
    }
}

/// Rasterizes `FileCardView` into an `NSImage` for drag previews, falling
/// cards, and Zoom hover previews.
@MainActor
func fileCardImage(
    url: URL,
    thumb: NSImage,
    hasContentThumbnail: Bool,
    size: CGSize,
    scale: CGFloat = 2
) -> NSImage? {
    let dark = (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let subtitle = FileThumbnail.metadataSubtitle(for: url)
    let view = FileCardView(
        url: url,
        thumb: thumb,
        hasContentThumbnail: hasContentThumbnail,
        size: size,
        precomputedSubtitle: subtitle
    )
    .environment(\.colorScheme, dark ? .dark : .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = max(1, scale)
    guard let cg = renderer.cgImage else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}
