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
    var timestampText: String? = nil
    var opaquePaper: Bool = false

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

    private var compactCaption: String {
        guard !subtitle.isEmpty else { return filename }
        let ext = url.pathExtension.uppercased()
        if !ext.isEmpty, subtitle.hasPrefix("\(ext) · ") {
            let trimmed = String(subtitle.dropFirst(ext.count + 3))
            return "\(filename) · \(trimmed)"
        }
        return "\(filename) · \(subtitle)"
    }

    var body: some View {
        let palette = WashiPalette(scheme: scheme)
        if hasContentThumbnail {
            ZStack(alignment: .bottom) {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)

                LinearGradient(
                    colors: [Color.clear, palette.fileContentOverlay],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(26, min(36, size.height * 0.36)))
                .allowsHitTesting(false)

                Text(filename)
                    .font(.system(size: max(9, 10 * u), weight: .semibold))
                    .foregroundStyle(palette.fileContentLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .shadow(color: palette.paperShadow.opacity(0.55), radius: 1.5, y: 0.5)
                    .padding(.horizontal, 7)
                    .padding(.bottom, 5)
                    .frame(width: size.width, alignment: .leading)
            }
            .frame(width: size.width, height: size.height)
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 10 * u)
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 38 * u, height: 38 * u)
                    .shadow(color: palette.paperShadow.opacity(scheme == .dark ? 0.40 : 0.16), radius: 3 * u, y: 1.5 * u)
                Spacer(minLength: 3 * u)
                Text(compactCaption)
                    .font(.system(size: 9.5 * u, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8 * u)
                if let timestampText, !timestampText.isEmpty {
                    Spacer(minLength: 2 * u)
                    Text(timestampText)
                        .font(.system(size: 7.5 * u))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8 * u)
                }
            }
            .padding(.bottom, 4.5 * u)
            .frame(width: size.width, height: size.height)
            .background {
                if opaquePaper {
                    LinearGradient(
                        colors: palette.paperGradientColors(.kraft),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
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
    scale: CGFloat = 2,
    timestampText: String? = nil
) -> NSImage? {
    let dark = (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let subtitle = FileThumbnail.metadataSubtitle(for: url)
    let view = FileCardView(
        url: url,
        thumb: thumb,
        hasContentThumbnail: hasContentThumbnail,
        size: size,
        precomputedSubtitle: subtitle,
        timestampText: hasContentThumbnail ? nil : timestampText,
        opaquePaper: !hasContentThumbnail
    )
    .environment(\.colorScheme, dark ? .dark : .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = max(1, scale)
    guard let cg = renderer.cgImage else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}
