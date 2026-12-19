import AppKit
import Foundation

enum StatusItemBadgeRenderer {
    static let fallbackCanvasSize = NSSize(width: 20, height: 18)

    static func makeImage(
        symbolName: String,
        accessibilityDescription: String,
        hasBadge: Bool,
        dimBase: Bool = false,
        symbolLoader: (String, String?) -> NSImage? = { name, description in
            NSImage(systemSymbolName: name, accessibilityDescription: description)
        }
    ) -> NSImage? {
        guard let base = symbolLoader(symbolName, accessibilityDescription) else {
            return nil
        }
        base.isTemplate = true
        guard hasBadge else { return base }
        return makeBadgedImage(from: base, dimBase: dimBase)
    }

    /// Renders the template symbol via `NSColor.labelColor` inside a transparency layer so it
    /// adapts to light and dark menu bars while keeping the top-right update dot vivid red.
    static func makeBadgedImage(from base: NSImage, dimBase: Bool = false) -> NSImage {
        let targetSize = NSSize(
            width: max(base.size.width, fallbackCanvasSize.width),
            height: max(base.size.height, fallbackCanvasSize.height)
        )
        let image = NSImage(size: targetSize, flipped: false) { rect in
            let symbolSize = base.size
            let symbolRect = NSRect(
                x: rect.midX - symbolSize.width / 2,
                y: rect.midY - symbolSize.height / 2,
                width: symbolSize.width,
                height: symbolSize.height
            )
            let tintColor = NSColor.labelColor.withAlphaComponent(dimBase ? 0.55 : 1.0)
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                base.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                ctx.setBlendMode(.sourceIn)
                tintColor.setFill()
                ctx.fill(rect)
                ctx.endTransparencyLayer()
            } else {
                base.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: dimBase ? 0.55 : 1.0)
            }

            let dotDiameter: CGFloat = 5.5
            let cutoutPadding: CGFloat = 1.0
            let dotRect = NSRect(
                x: rect.maxX - dotDiameter - 0.5,
                y: rect.maxY - dotDiameter - 0.5,
                width: dotDiameter,
                height: dotDiameter
            )
            let cutoutRect = dotRect.insetBy(dx: -cutoutPadding, dy: -cutoutPadding)
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                ctx.setBlendMode(.clear)
                ctx.fillEllipse(in: cutoutRect)
                ctx.restoreGState()
            }
            NSColor(srgbRed: 1.0, green: 59.0 / 255.0, blue: 48.0 / 255.0, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = L("Tendedero (Update Available)")
        return image
    }
}

extension AppDelegate {
    func makeUpdateCoordinator() -> UpdateCoordinator {
        let coordinator = UpdateCoordinator(
            dataDirectory: TendederoUpdatePaths.dataDirectory(),
            isLineVisible: { [weak self] in
                self?.isLineCurrentlyRevealed ?? false
            }
        )
        coordinator.onPresentationChange = { [weak self] _ in
            self?.refreshStatusIconForUpdates()
        }
        return coordinator
    }

    func openAboutAndCheckForUpdates() {
        openSettingsWindow(section: .about)
        updateCoordinator.updateModel.check()
    }

    func applyUpdateStatusPresentation(
        symbolName: String,
        description: String,
        state: String,
        lineCount: Int
    ) {
        let presentation = updateCoordinator.presentation
        let hasBadge = presentation.showStatusBadge
        let a11yBase = "\(description), \(state)"
        let a11yText = hasBadge ? "\(a11yBase), \(L("Update available"))" : a11yBase
        statusItem?.button?.image = StatusItemBadgeRenderer.makeImage(
            symbolName: symbolName,
            accessibilityDescription: a11yText,
            hasBadge: hasBadge,
            dimBase: lineCount == 0
        )
        statusItem?.button?.appearsDisabled = !hasBadge && lineCount == 0
        var tip = "\(description)\n\(state)"
        if let candidate = presentation.availableCandidate {
            tip += "\n" + String(format: L("Update available: v%@"), candidate.version.description)
        }
        statusItem?.button?.toolTip = tip
    }

    func prependUpdateMenuItemIfNeeded(to menu: NSMenu) {
        guard let candidate = updateCoordinator.presentation.availableCandidate else { return }
        let title = String(format: L("Update Available v%@…"), candidate.version.description)
        let item = ClosureMenuItem(title) { [weak self] in
            self?.openSettingsWindow(section: .about)
        }
        menu.addItem(item)
        menu.addItem(.separator())
    }
}
