import AppKit
import SwiftUI

/// Handles Cmd+W / Cmd+M inside the Settings window for an accessory app with no main menu bar.
private final class SettingsKeyHandlingWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, attachedSheet == nil {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()
            if flags == .command && chars == "w" {
                performClose(nil)
                return true
            }
            if flags == .command && chars == "m" {
                miniaturize(nil)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Manages the Settings window lifecycle, remembers its last frame across
/// delayed teardown, and releases the SwiftUI hierarchy + store after 30s closed.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    nonisolated static let defaultReleaseDelaySeconds: TimeInterval = 30.0

    let navigation = SettingsNavigationModel()

    private var window: NSWindow?
    private var store: TendederoSettingsStore?
    private var savedFrame: NSRect?
    private var releaseWorkItem: DispatchWorkItem?
    private let releaseDelaySeconds: TimeInterval
    private let actionsProvider: () -> TendederoSettingsActions
    private let versionProvider: () -> String?
    private let updateCoordinator: UpdateCoordinator?

    init(
        releaseDelaySeconds: TimeInterval = defaultReleaseDelaySeconds,
        actionsProvider: @escaping () -> TendederoSettingsActions,
        versionProvider: @escaping () -> String? = {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        },
        updateCoordinator: UpdateCoordinator? = nil
    ) {
        self.releaseDelaySeconds = max(1, releaseDelaySeconds)
        self.actionsProvider = actionsProvider
        self.versionProvider = versionProvider
        self.updateCoordinator = updateCoordinator
        super.init()
    }

    var isWindowCreated: Bool { window != nil }
    var isWindowVisible: Bool { window?.isVisible ?? false }
    var activeStore: TendederoSettingsStore? { store }

    func open(section: TendederoSettingsSection? = nil) {
        cancelDeferredRelease()
        if let section {
            navigation.selection = section
        }

        if window == nil {
            let createdStore = TendederoSettingsStore(actions: actionsProvider())
            let rootView = SettingsRootView(
                store: createdStore,
                navigation: navigation,
                version: versionProvider(),
                updateCoordinator: updateCoordinator
            )
            let hosting = NSHostingController(rootView: rootView)
            let createdWindow = SettingsKeyHandlingWindow(
                contentRect: NSRect(origin: .zero, size: SettingsWindowGeometry.preferredContentSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            createdWindow.contentViewController = hosting
            createdWindow.title = L("Tendedero Settings")
            createdWindow.titlebarAppearsTransparent = true
            createdWindow.titleVisibility = .hidden
            createdWindow.backgroundColor = TendederoSpecs.windowBackgroundNS
            createdWindow.isReleasedWhenClosed = false

            let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
                ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
            createdWindow.contentMinSize = SettingsWindowGeometry.minimumSize(fitting: visible)
            if let savedFrame, Self.isFrameUsable(savedFrame) {
                createdWindow.setFrame(savedFrame, display: false)
            } else {
                createdWindow.setContentSize(SettingsWindowGeometry.contentSize(fitting: visible))
                createdWindow.setFrameOrigin(
                    SettingsWindowGeometry.centeredOrigin(windowFrame: createdWindow.frame, fitting: visible)
                )
            }
            createdWindow.delegate = self
            self.store = createdStore
            self.window = createdWindow
        }

        store?.syncFromApp()
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func sync() {
        store?.syncFromApp()
    }

    func invalidate() {
        cancelDeferredRelease()
        releaseResources()
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        if let window, window.isVisible {
            savedFrame = window.frame
        }
    }

    func windowDidMove(_ notification: Notification) {
        if let window, window.isVisible {
            savedFrame = window.frame
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        store?.cancelRecording()
    }

    func windowWillClose(_ notification: Notification) {
        store?.cancelRecording()
        if let window {
            savedFrame = window.frame
        }
        scheduleDeferredRelease()
    }

    // MARK: - Deferred Release

    private func scheduleDeferredRelease() {
        cancelDeferredRelease()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.attemptDeferredRelease()
            }
        }
        releaseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + releaseDelaySeconds, execute: item)
    }

    private func cancelDeferredRelease() {
        releaseWorkItem?.cancel()
        releaseWorkItem = nil
    }

    private func attemptDeferredRelease() {
        releaseWorkItem = nil
        guard let window, !window.isVisible else { return }
        if shouldDeferRelease(for: window) {
            scheduleDeferredRelease()
            return
        }
        releaseResources()
    }

    private func shouldDeferRelease(for window: NSWindow) -> Bool {
        if window.attachedSheet != nil { return true }
        if AreaEditor.isOpen { return true }
        if NSApp.modalWindow != nil { return true }
        return false
    }

    private func releaseResources() {
        store?.cancelRecording()
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
        store = nil
    }

    private static func isFrameUsable(_ frame: NSRect) -> Bool {
        guard frame.width > 100, frame.height > 100 else { return false }
        return NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
    }
}
