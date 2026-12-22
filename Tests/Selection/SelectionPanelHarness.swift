import AppKit
import SwiftUI
@testable import TendederoCore

/// Shared headless panel harness for SelectionChecks.
/// Uses an explicit fixed panel width by default so tests never depend on the
/// host runner's physical/virtual screen width (e.g. 1024px CI displays).
@MainActor final class SelectionPanelHarness {
    nonisolated static let defaultPanelWidth: CGFloat = 1440

    let delegate: AppDelegate
    let host: NSHostingView<LineView>
    let dropView: LineDropView
    var panel: LinePanel { delegate.panel }

    init(
        line: Line,
        panelWidth: CGFloat? = defaultPanelWidth,
        updateCapacity: Bool = true,
        revealed: Bool = true,
        isPresent: Bool = true,
        wanted: Bool = true
    ) {
        let delegate = AppDelegate(line: line)
        let host = NSHostingView(rootView: LineView(line: line, motion: delegate.motionState))
        host.sizingOptions = []
        let dropView = LineDropView(line: line, content: host)
        delegate.dropView = dropView
        delegate.panel = LinePanel(content: dropView)
        delegate.configurePanel(delegate.panel)
        delegate.wireLineCallbacks()

        let screen = NSScreen.main ?? NSScreen.screens[0]
        delegate.panel.placeOnScreen(screen)
        if let panelWidth {
            delegate.panel.setFrame(
                NSRect(
                    x: screen.visibleFrame.minX,
                    y: screen.visibleFrame.maxY - Layout.panelHeight,
                    width: panelWidth,
                    height: Layout.panelHeight
                ),
                display: true
            )
        }
        if updateCapacity {
            delegate.updateCapacity()
        }
        delegate.isPresent = isPresent
        delegate.wanted = wanted
        if revealed {
            delegate.setRevealed(true)
        }

        self.delegate = delegate
        self.host = host
        self.dropView = dropView
    }

    func stopMouseTimer() {
        delegate.mouseTimer?.invalidate()
        delegate.mouseTimer = nil
    }

    func screenPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
        NSPoint(x: panel.frame.minX + flippedX, y: panel.frame.maxY - flippedY)
    }

    func windowPoint(flippedX: CGFloat, flippedY: CGFloat) -> NSPoint {
        NSPoint(x: flippedX, y: panel.frame.height - flippedY)
    }

    func sendMouse(
        _ type: NSEvent.EventType,
        flippedX: CGFloat,
        flippedY: CGFloat,
        shift: Bool = false,
        count: Int = 1,
        eventNumber: Int = 10
    ) {
        let pt = windowPoint(flippedX: flippedX, flippedY: flippedY)
        let event = NSEvent.mouseEvent(
            with: type,
            location: pt,
            modifierFlags: shift ? [.shift] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: eventNumber,
            clickCount: count,
            pressure: type == .leftMouseUp ? 0 : 1
        )!
        panel.sendEvent(event)
    }

    func sendClick(flippedX: CGFloat, flippedY: CGFloat, shift: Bool = false, count: Int = 1) {
        sendMouse(.leftMouseDown, flippedX: flippedX, flippedY: flippedY, shift: shift, count: count, eventNumber: 1)
        sendMouse(.leftMouseUp, flippedX: flippedX, flippedY: flippedY, shift: shift, count: count, eventNumber: 1)
    }

    func allGrabViews() -> [GrabView] {
        Self.collectGrabViews(dropView)
    }

    func grabView(for url: URL) throws -> GrabView {
        guard let view = allGrabViews().first(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) else {
            throw CheckFailed(message: "Missing GrabView for \(url.lastPathComponent)")
        }
        return view
    }

    static func collectGrabViews(_ view: NSView) -> [GrabView] {
        (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(collectGrabViews)
    }

    func tearDown(hideZoom: Bool = false) {
        if hideZoom {
            delegate.zoom.hide()
        }
        delegate.setRevealed(false)
        delegate.wanted = false
        delegate.stopMouseTracking()
        delegate.panel.orderOut(nil)
    }
}
