import AppKit
import SwiftUI

private extension NSAppearance {
    var tendederoIsDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

/// Dynamic light/dark semantic tokens aligned with Ring's macOS settings design.
enum TendederoSpecs {
    private struct RGBA: Sendable {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat

        init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) {
            self.r = r
            self.g = g
            self.b = b
            self.a = a
        }

        static func byte(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1.0) -> RGBA {
            RGBA(CGFloat(r) / 255.0, CGFloat(g) / 255.0, CGFloat(b) / 255.0, a)
        }

        var nsColor: NSColor {
            NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
    }

    private static func dynamicNSColor(name: String, light: RGBA, dark: RGBA) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            appearance.tendederoIsDark ? dark.nsColor : light.nsColor
        }
    }

    private static func dynamicColor(name: String, light: RGBA, dark: RGBA) -> Color {
        Color(nsColor: dynamicNSColor(name: name, light: light, dark: dark))
    }

    // Window & Sidebar
    static let windowBackgroundNS = dynamicNSColor(
        name: "TendederoWindowBackground",
        light: .byte(246, 246, 248),
        dark: .byte(28, 28, 30)
    )
    static let windowBackground = Color(nsColor: windowBackgroundNS)

    static let sidebarBackground = dynamicColor(
        name: "TendederoSidebarBackground",
        light: .byte(242, 243, 245),
        dark: .byte(36, 36, 38)
    )
    static let sidebarSelectedBackground = dynamicColor(
        name: "TendederoSidebarSelectedBackground",
        light: .byte(223, 223, 225),
        dark: RGBA(1, 1, 1, 0.11)
    )
    static let sidebarBorder = dynamicColor(
        name: "TendederoSidebarBorder",
        light: RGBA(0, 0, 0, 0.07),
        dark: RGBA(1, 1, 1, 0.08)
    )

    // Typography
    static let textColorNS = dynamicNSColor(
        name: "TendederoTextPrimary",
        light: .byte(29, 29, 31),
        dark: .byte(245, 245, 247)
    )
    static let textColor = Color(nsColor: textColorNS)
    static let textBodyMuted = dynamicColor(
        name: "TendederoTextBodyMuted",
        light: RGBA(0, 0, 0, 0.65),
        dark: RGBA(1, 1, 1, 0.72)
    )
    static let textSecondary = dynamicColor(
        name: "TendederoTextSecondary",
        light: RGBA(0, 0, 0, 0.50),
        dark: RGBA(1, 1, 1, 0.56)
    )
    static let textTertiary = dynamicColor(
        name: "TendederoTextTertiary",
        light: RGBA(0, 0, 0, 0.42),
        dark: RGBA(1, 1, 1, 0.44)
    )

    // Accent & Status
    static let accentBlueNS = dynamicNSColor(
        name: "TendederoAccentBlue",
        light: .byte(0, 122, 255),
        dark: .byte(10, 132, 255)
    )
    static let accentBlue = Color(nsColor: accentBlueNS)
    static let warningText = dynamicColor(
        name: "TendederoWarningText",
        light: .byte(180, 83, 9),
        dark: .byte(251, 191, 36)
    )

    // Cards & Surfaces
    static let cardBackground = dynamicColor(
        name: "TendederoCardBackground",
        light: RGBA(1, 1, 1, 0.92),
        dark: .byte(40, 40, 43, 0.94)
    )
    static let cardBorder = dynamicColor(
        name: "TendederoCardBorder",
        light: RGBA(0, 0, 0, 0.06),
        dark: RGBA(1, 1, 1, 0.09)
    )
    static let cardCorner: CGFloat = 12
    static let cardShadowColor = dynamicColor(
        name: "TendederoCardShadow",
        light: RGBA(0, 0, 0, 0.03),
        dark: RGBA(0, 0, 0, 0.25)
    )

    static let elevatedSurface = dynamicColor(
        name: "TendederoElevatedSurface",
        light: RGBA(1, 1, 1, 1.0),
        dark: .byte(54, 54, 58)
    )
    static let inputBackground = dynamicColor(
        name: "TendederoInputBackground",
        light: RGBA(0, 0, 0, 0.04),
        dark: RGBA(1, 1, 1, 0.07)
    )
    static let nestedSurface = dynamicColor(
        name: "TendederoNestedSurface",
        light: RGBA(0, 0, 0, 0.025),
        dark: RGBA(1, 1, 1, 0.045)
    )
    static let controlTrackBackground = dynamicColor(
        name: "TendederoControlTrackBackground",
        light: RGBA(0, 0, 0, 0.06),
        dark: RGBA(1, 1, 1, 0.08)
    )
    static let controlTrackBorder = dynamicColor(
        name: "TendederoControlTrackBorder",
        light: RGBA(0, 0, 0, 0.04),
        dark: RGBA(1, 1, 1, 0.07)
    )
    static let badgeBackground = dynamicColor(
        name: "TendederoBadgeBackground",
        light: RGBA(0, 0, 0, 0.06),
        dark: RGBA(1, 1, 1, 0.10)
    )
    static let divider = dynamicColor(
        name: "TendederoDivider",
        light: RGBA(0, 0, 0, 0.06),
        dark: RGBA(1, 1, 1, 0.09)
    )
    static let popoverBorder = dynamicColor(
        name: "TendederoPopoverBorder",
        light: RGBA(0, 0, 0, 0.10),
        dark: RGBA(1, 1, 1, 0.12)
    )

    // Footer
    static let footerHeight: CGFloat = 54
    static let footerBackground = dynamicColor(
        name: "TendederoFooterBackground",
        light: .byte(249, 249, 250),
        dark: .byte(32, 32, 34)
    )
    static let footerBorder = dynamicColor(
        name: "TendederoFooterBorder",
        light: RGBA(0, 0, 0, 0.07),
        dark: RGBA(1, 1, 1, 0.08)
    )
}

enum SettingsWindowGeometry {
    static let sidebarWidth: CGFloat = 210
    static let preferredContentSize = CGSize(width: 880, height: 600)
    static let minimumContentSize = CGSize(width: 800, height: 560)
    static let screenInset: CGFloat = 40

    static func contentSize(fitting visibleFrame: CGRect) -> CGSize {
        let limit = contentLimit(fitting: visibleFrame)
        return CGSize(
            width: min(preferredContentSize.width, limit.width),
            height: min(preferredContentSize.height, limit.height)
        )
    }

    static func minimumSize(fitting visibleFrame: CGRect) -> CGSize {
        let limit = contentLimit(fitting: visibleFrame)
        return CGSize(
            width: min(minimumContentSize.width, limit.width),
            height: min(minimumContentSize.height, limit.height)
        )
    }

    static func centeredOrigin(windowFrame: CGRect, fitting visibleFrame: CGRect) -> CGPoint {
        let centredX = visibleFrame.midX - windowFrame.width / 2
        let centredY = visibleFrame.midY - windowFrame.height / 2
        return CGPoint(
            x: min(max(centredX, visibleFrame.minX), max(visibleFrame.maxX - windowFrame.width, visibleFrame.minX)),
            y: min(max(centredY, visibleFrame.minY), max(visibleFrame.maxY - windowFrame.height, visibleFrame.minY))
        )
    }

    private static func contentLimit(fitting visibleFrame: CGRect) -> CGSize {
        CGSize(
            width: max(visibleFrame.width - screenInset * 2, 1),
            height: max(visibleFrame.height - screenInset * 2, 1)
        )
    }
}

struct SettingsPageHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(TendederoSpecs.textColor)
                .frame(height: 27)
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(TendederoSpecs.textSecondary)
                .frame(minHeight: 19, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }
}

struct SettingsCard<Content: View>: View {
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 14
    @ViewBuilder var content: Content

    init(horizontalPadding: CGFloat = 16, verticalPadding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: TendederoSpecs.cardCorner, style: .continuous)
                    .fill(TendederoSpecs.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TendederoSpecs.cardCorner, style: .continuous)
                    .strokeBorder(TendederoSpecs.cardBorder, lineWidth: 1)
            )
            .shadow(color: TendederoSpecs.cardShadowColor, radius: 1, x: 0, y: 1)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(TendederoSpecs.divider)
            .frame(height: 1)
    }
}

struct SettingsSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    let selection: Option?
    let itemWidth: CGFloat?
    let trackWidth: CGFloat?
    let isDisabled: Bool
    let label: (Option) -> String
    let onSelect: (Option) -> Void

    init(
        options: [Option],
        selection: Option?,
        itemWidth: CGFloat? = nil,
        trackWidth: CGFloat? = nil,
        isDisabled: Bool = false,
        label: @escaping (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) {
        self.options = options
        self.selection = selection
        self.itemWidth = itemWidth
        self.trackWidth = trackWidth
        self.isDisabled = isDisabled
        self.label = label
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    onSelect(option)
                } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .foregroundColor(isSelected ? .white : TendederoSpecs.textBodyMuted)
                        .padding(.horizontal, itemWidth == nil ? 12 : 6)
                        .frame(width: itemWidth, height: 24)
                        .background(
                            Group {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .circular)
                                        .fill(TendederoSpecs.accentBlue)
                                } else {
                                    Color.clear
                                }
                            }
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .accessibilityLabel(label(option))
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .frame(width: trackWidth, height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(TendederoSpecs.controlTrackBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(TendederoSpecs.controlTrackBorder, lineWidth: 1)
        )
        .opacity(isDisabled ? 0.5 : 1)
    }
}

struct SettingsToggleRow: View {
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool
    var isDisabled: Bool = false

    init(title: String, subtitle: String? = nil, isOn: Binding<Bool>, isDisabled: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
        self.isDisabled = isDisabled
    }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(TendederoSpecs.textColor)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(TendederoSpecs.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            Toggle(isOn: $isOn) {
                Text(title)
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(TendederoSpecs.accentBlue)
            .disabled(isDisabled)
            .accessibilityLabel(title)
        }
    }
}

struct SettingsRowContainer<Control: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var control: () -> Control

    init(title: String, subtitle: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.control = control
    }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(TendederoSpecs.textColor)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(TendederoSpecs.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            control()
        }
    }
}

struct SettingsActionButtonStyle: ButtonStyle {
    var prominent = false
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(prominent ? Color.white : TendederoSpecs.textColor)
            .padding(.horizontal, iconOnly ? 0 : 16)
            .frame(width: iconOnly ? 32 : nil, height: 32)
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .background(
                prominent ? TendederoSpecs.accentBlue : TendederoSpecs.elevatedSurface,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(TendederoSpecs.popoverBorder, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
