import AppKit
import Carbon
import SwiftUI
@testable import TendederoCore

struct CheckFailed: Error {
    let message: String
}

@MainActor
final class FakeSettingsBackend {
    var snapshot: TendederoSettingsSnapshot
    var openLoginItemsCount = 0
    var openScreenshotsFolderCount = 0
    var chooseScreenshotFolderCount = 0
    var addExtraFolderQueue: [URL] = []
    var checkForUpdatesCount = 0
    var revealAppCount = 0
    var drawAreaCalled = 0
    var shortcutRecordingStates: [Bool] = []
    var rejectedCombinationReason: String?

    init(root: URL) {
        let defaultDir = root.appendingPathComponent("Pictures/Tendedero", isDirectory: true)
        let privateDir = root.appendingPathComponent("AppSupport/Tendedero/Screenshots", isDirectory: true)
        snapshot = TendederoSettingsSnapshot(
            keepsDown: false,
            thumbnailSize: .medium,
            zoomOnHover: false,
            soundOn: true,
            openAtLogin: false,
            loginRequiresApproval: false,
            handleScreenshots: false,
            screenshotFolder: defaultDir,
            screenshotDefaultFolder: defaultDir,
            screenshotPrivateFolder: privateDir,
            screenshotCustomFolder: nil,
            activeWatcherFolder: defaultDir,
            copyEachScreenshot: false,
            extraFolders: [],
            clipboardImages: false,
            clipboardText: false,
            clipboardLinks: false,
            passwordSeconds: 0,
            peeksAtNew: true,
            opensFromMenuBar: true,
            revealArea: .middle,
            hasDrawnRevealArea: false,
            leavesOutNotch: true,
            hasNotchScreen: true,
            revealDelay: RevealArea.delays[0],
            showOverFullScreen: false,
            onlyOnThisDesktop: false,
            keepOnLine: nil,
            keepMinutes: nil,
            trashesOverflow: false,
            cardMotionEnabled: true,
            systemReducesMotion: false,
            showShortcut: .standard,
            searchShortcut: .standardSearch,
            clearShortcut: nil
        )
    }

    func makeActions() -> TendederoSettingsActions {
        TendederoSettingsActions(
            readSnapshot: { [unowned self] in self.snapshot },
            setKeepsDown: { [unowned self] in self.snapshot.keepsDown = $0 },
            setThumbnailSize: { [unowned self] in self.snapshot.thumbnailSize = $0 },
            setZoomOnHover: { [unowned self] in self.snapshot.zoomOnHover = $0 },
            setSoundOn: { [unowned self] in self.snapshot.soundOn = $0 },
            setOpenAtLogin: { [unowned self] in self.snapshot.openAtLogin = $0 },
            openLoginItemsSettings: { [unowned self] in self.openLoginItemsCount += 1 },
            setHandleScreenshots: { [unowned self] in self.snapshot.handleScreenshots = $0 },
            selectDefaultScreenshotFolder: { [unowned self] in
                self.snapshot.screenshotFolder = self.snapshot.screenshotDefaultFolder
                self.snapshot.screenshotCustomFolder = nil
                self.snapshot.activeWatcherFolder = self.snapshot.screenshotDefaultFolder
            },
            selectPrivateScreenshotFolder: { [unowned self] in
                self.snapshot.screenshotFolder = self.snapshot.screenshotPrivateFolder
                self.snapshot.screenshotCustomFolder = nil
                self.snapshot.activeWatcherFolder = self.snapshot.screenshotPrivateFolder
            },
            chooseScreenshotFolder: { [unowned self] in
                self.chooseScreenshotFolderCount += 1
            },
            openScreenshotsFolder: { [unowned self] in
                self.openScreenshotsFolderCount += 1
            },
            setCopyEachScreenshot: { [unowned self] in self.snapshot.copyEachScreenshot = $0 },
            addExtraFolder: { [unowned self] in
                guard self.snapshot.extraFolders.count < AppDelegate.maxExtraFolders,
                      !self.addExtraFolderQueue.isEmpty else { return }
                let next = self.addExtraFolderQueue.removeFirst()
                if !self.snapshot.extraFolders.contains(next) {
                    self.snapshot.extraFolders.append(next)
                }
            },
            removeExtraFolder: { [unowned self] url in
                self.snapshot.extraFolders.removeAll { $0 == url }
            },
            revealExtraFolder: { _ in },
            setClipboardImages: { [unowned self] in self.snapshot.clipboardImages = $0 },
            setClipboardText: { [unowned self] in self.snapshot.clipboardText = $0 },
            setClipboardLinks: { [unowned self] in self.snapshot.clipboardLinks = $0 },
            setPasswordSeconds: { [unowned self] in self.snapshot.passwordSeconds = $0 },
            setPeeksAtNew: { [unowned self] in self.snapshot.peeksAtNew = $0 },
            setOpensFromMenuBar: { [unowned self] in self.snapshot.opensFromMenuBar = $0 },
            selectRevealArea: { [unowned self] option in
                if let fixed = option.fixedRevealArea {
                    self.snapshot.revealArea = fixed
                    self.snapshot.opensFromMenuBar = true
                } else if self.snapshot.hasDrawnRevealArea {
                    self.snapshot.revealArea = .custom([Span(from: 0.2, to: 0.5)])
                    self.snapshot.opensFromMenuBar = true
                }
            },
            drawCustomRevealArea: { [unowned self] in
                self.drawAreaCalled += 1
                self.snapshot.hasDrawnRevealArea = true
                self.snapshot.revealArea = .custom([Span(from: 0.1, to: 0.4)])
                self.snapshot.opensFromMenuBar = true
            },
            setLeavesOutNotch: { [unowned self] in self.snapshot.leavesOutNotch = $0 },
            setRevealDelay: { [unowned self] in self.snapshot.revealDelay = $0 },
            setShowOverFullScreen: { [unowned self] in self.snapshot.showOverFullScreen = $0 },
            setOnlyOnThisDesktop: { [unowned self] in self.snapshot.onlyOnThisDesktop = $0 },
            setKeepOnLine: { [unowned self] in self.snapshot.keepOnLine = $0 },
            setKeepMinutes: { [unowned self] in self.snapshot.keepMinutes = $0 },
            setTrashesOverflow: { [unowned self] in self.snapshot.trashesOverflow = $0 },
            setCardMotionEnabled: { [unowned self] in self.snapshot.cardMotionEnabled = $0 },
            setShortcut: { [unowned self] shortcut, slot in
                if let shortcut {
                    for other in ShortcutSlot.allCases where other != slot {
                        if let existing = self.snapshot.shortcut(for: other), existing.conflicts(with: shortcut) {
                            return .rejected("Already used by “\(other.title)”.")
                        }
                    }
                    if case .combination(let combo) = shortcut {
                        if let reserved = combo.reservedReason {
                            return .rejected(reserved)
                        }
                        if let rejected = self.rejectedCombinationReason {
                            return .rejected(rejected)
                        }
                    }
                }
                switch slot {
                case .show: self.snapshot.showShortcut = shortcut
                case .search: self.snapshot.searchShortcut = shortcut
                case .clear: self.snapshot.clearShortcut = shortcut
                }
                return .applied
            },
            setShortcutRecordingActive: { [unowned self] active in
                self.shortcutRecordingStates.append(active)
            },
            checkForUpdates: { [unowned self] in self.checkForUpdatesCount += 1 },
            revealAppInFinder: { [unowned self] in self.revealAppCount += 1 }
        )
    }
}

@MainActor
@main
struct SettingsChecks {
    static var passed = 0

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    static func main() throws {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tendedero-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. DurationBreakdown carry-over, borrow, clamping
        let carried = DurationBreakdown(days: 0, hours: 25, minutes: 65)
        try require(carried.days == 1 && carried.hours == 2 && carried.minutes == 5,
                    "DurationBreakdown carries hours and minutes into days")
        let borrowed = DurationBreakdown(days: 1, hours: 0, minutes: -1)
        try require(borrowed.days == 0 && borrowed.hours == 23 && borrowed.minutes == 59,
                    "DurationBreakdown borrows from days/hours when decrementing below zero")
        let minClamped = DurationBreakdown(days: 0, hours: 0, minutes: 0)
        try require(minClamped.totalMinutes == 1,
                    "DurationBreakdown clamps zero to minimum 1 minute")
        let maxClamped = DurationBreakdown(days: 35, hours: 10, minutes: 0)
        try require(maxClamped.totalMinutes == Line.keepMinutesRange.upperBound,
                    "DurationBreakdown clamps durations above 30 days")

        // 2. SettingsWindowGeometry clamps cleanly on small and large displays
        let roomy = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        try require(SettingsWindowGeometry.contentSize(fitting: roomy) == SettingsWindowGeometry.preferredContentSize,
                    "SettingsWindowGeometry keeps preferred size on roomy screen")
        let tight = CGRect(x: 0, y: 0, width: 820, height: 580)
        let tightSize = SettingsWindowGeometry.contentSize(fitting: tight)
        try require(tightSize.width == 740 && tightSize.height == 500,
                    "SettingsWindowGeometry caps content size with screen inset on compact screen")

        // 3. TendederoSettingsStore mutations and immediate snapshot sync
        let backend = FakeSettingsBackend(root: root)
        let store = TendederoSettingsStore(actions: backend.makeActions())

        store.setKeepsDown(true)
        store.setThumbnailSize(.large)
        store.setZoomOnHover(true)
        store.setSoundOn(false)
        store.setOpenAtLogin(true)
        try require(store.snapshot.keepsDown
                    && store.snapshot.thumbnailSize == .large
                    && store.snapshot.zoomOnHover
                    && !store.snapshot.soundOn
                    && store.snapshot.openAtLogin,
                    "General tab mutations update backend and store snapshot")

        // Sources & extraFolders limit
        store.setHandleScreenshots(true)
        store.setCopyEachScreenshot(true)
        let f1 = root.appendingPathComponent("Watch1")
        let f2 = root.appendingPathComponent("Watch2")
        let f3 = root.appendingPathComponent("Watch3")
        let f4 = root.appendingPathComponent("Watch4")
        backend.addExtraFolderQueue = [f1, f2, f3, f4]
        for _ in 0..<4 { store.addExtraFolder() }
        try require(store.snapshot.extraFolders == [f1, f2, f3] && !store.canAddExtraFolder,
                    "Extra folders enforce maxExtraFolders cap and disable further additions")
        store.removeExtraFolder(f2)
        try require(store.snapshot.extraFolders == [f1, f3] && store.canAddExtraFolder,
                    "Removing an extra folder updates snapshot and re-enables Add")

        store.setClipboardImages(true)
        store.setClipboardText(true)
        store.setClipboardLinks(true)
        store.setPasswordSeconds(90)
        try require(store.snapshot.clipboardImages
                    && store.snapshot.clipboardText
                    && store.snapshot.clipboardLinks
                    && store.snapshot.passwordSeconds == 90,
                    "Clipboard settings sync through store")

        // Behavior: RevealArea + custom duration/count clamping + memory
        store.setOpensFromMenuBar(false)
        try require(!store.snapshot.opensFromMenuBar, "Pointer reveal can be turned off for shortcut-only mode")
        store.selectRevealArea(.topRight)
        try require(store.snapshot.opensFromMenuBar && store.snapshot.revealArea == .topRight,
                    "Selecting a reveal area re-enables pointer reveal")
        store.drawCustomRevealArea()
        try require(backend.drawAreaCalled == 1 && store.snapshot.hasDrawnRevealArea
                    && store.selectedRevealAreaOption == .custom,
                    "Drawing custom reveal area updates drawn state and selection")
        store.selectRevealArea(.smallMiddle)
        try require(store.snapshot.hasDrawnRevealArea && store.selectedRevealAreaOption == .smallMiddle,
                    "Switching back to a fixed area keeps the drawn custom area available")

        store.setCustomKeepCountEnabled(true)
        try require(store.snapshot.keepOnLine == 25,
                    "Enabling custom keep count defaults to 25")
        store.setCustomKeepCount(500)
        try require(store.snapshot.keepOnLine == 100 && store.lastCustomKeepCount == 100,
                    "Custom keep count clamps upper bound to 100")
        store.setCustomKeepCount(0)
        try require(store.snapshot.keepOnLine == 1 && store.lastCustomKeepCount == 1,
                    "Custom keep count clamps lower bound to 1")
        store.setCustomKeepCount(42)
        store.setCustomKeepCountEnabled(false)
        try require(store.snapshot.keepOnLine == nil,
                    "Disabling custom keep count returns to As many as fit")
        store.setCustomKeepCountEnabled(true)
        try require(store.snapshot.keepOnLine == 42,
                    "Re-enabling custom keep count restores previous custom value")

        store.setCustomKeepDurationEnabled(true)
        try require(store.snapshot.keepMinutes == 24 * 60,
                    "Enabling custom duration defaults to 1 day")
        store.setCustomKeepDuration(days: 2, hours: 3, minutes: 15)
        store.setCustomKeepDurationEnabled(false)
        try require(store.snapshot.keepMinutes == nil,
                    "Disabling custom duration returns to Always")
        store.setCustomKeepDurationEnabled(true)
        try require(store.snapshot.keepMinutes == (2 * 24 * 60 + 3 * 60 + 15),
                    "Re-enabling custom duration restores previous custom minutes")

        store.setTrashesOverflow(true)
        try require(store.snapshot.trashesOverflow, "Overflow policy updates through store")

        // Shortcuts & About actions
        store.selectDoubleTap(.option, for: .show)
        store.selectDoubleTap(.command, for: .search)
        store.beginRecording(for: .clear)
        try require(store.recordingSlot == .clear && backend.shortcutRecordingStates == [true],
                    "Beginning inline shortcut recording suspends global hotkeys")
        store.applyRecordedCombination(
            HotKeyCombination(keyCode: kVK_ANSI_X, modifiers: [.control, .option], key: "x"),
            for: .clear
        )
        try require(store.recordingSlot == nil
                    && backend.shortcutRecordingStates == [true, false]
                    && store.snapshot.showShortcut == .doubleTap(.option)
                    && store.snapshot.searchShortcut == .doubleTap(.command)
                    && store.snapshot.clearShortcutDisplay == "⌃⌥X"
                    && store.shortcutError == nil,
                    "Inline shortcut updates support double-tap presets, combinations, and resume hotkeys")

        // Conflict rejection preserves previous shortcut and reports slot error
        store.selectDoubleTap(.option, for: .search)
        try require(store.snapshot.searchShortcut == .doubleTap(.command)
                    && store.shortcutError?.slot == .search,
                    "Conflicting preset across slots is rejected while keeping existing shortcut")

        // Switching recording row and cancelling restores hotkeys
        store.beginRecording(for: .show)
        store.beginRecording(for: .search)
        try require(store.recordingSlot == .search && backend.shortcutRecordingStates == [true, false, true],
                    "Switching recording between rows keeps global hotkeys paused without re-arming")
        store.cancelRecording()
        try require(store.recordingSlot == nil && backend.shortcutRecordingStates == [true, false, true, false],
                    "Cancelling recording resumes global hotkeys")

        // Rejected combination during recording restores hotkeys and previous binding
        backend.rejectedCombinationReason = "Taken by another app"
        store.beginRecording(for: .clear)
        store.applyRecordedCombination(
            HotKeyCombination(keyCode: kVK_ANSI_K, modifiers: [.command], key: "k"),
            for: .clear
        )
        try require(store.recordingSlot == nil
                    && backend.shortcutRecordingStates == [true, false, true, false, true, false]
                    && store.snapshot.clearShortcutDisplay == "⌃⌥X"
                    && store.shortcutError?.slot == .clear,
                    "System-rejected combination keeps prior shortcut, displays error, and restores hotkeys")
        backend.rejectedCombinationReason = nil

        store.clearShortcut(for: .clear)
        try require(store.snapshot.clearShortcut == nil && store.snapshot.clearShortcutDisplay == nil,
                    "Clearing a shortcut sets the slot to nil")

        // Restore standard combinations on fake backend before menu/window checks
        store.beginRecording(for: .show)
        store.applyRecordedCombination(HotKeyCombination(keyCode: kVK_ANSI_T, modifiers: [.control, .option], key: "t"), for: .show)
        store.beginRecording(for: .search)
        store.applyRecordedCombination(HotKeyCombination(keyCode: kVK_ANSI_F, modifiers: [.control, .option], key: "f"), for: .search)

        store.checkForUpdates()
        store.revealAppInFinder()
        try require(backend.checkForUpdatesCount == 1 && backend.revealAppCount == 1,
                    "About actions forward to update URL and Finder reveal")

        // 4. Simulated menu bar mutation -> syncFromApp() (bidirectional sync)
        backend.snapshot.keepsDown = false
        backend.snapshot.thumbnailSize = .small
        backend.snapshot.handleScreenshots = false
        backend.snapshot.passwordSeconds = 300
        backend.snapshot.revealDelay = RevealArea.delays[2]
        backend.snapshot.onlyOnThisDesktop = true
        backend.snapshot.keepOnLine = 88
        store.syncFromApp()
        try require(!store.snapshot.keepsDown
                    && store.snapshot.thumbnailSize == .small
                    && !store.snapshot.handleScreenshots
                    && store.snapshot.passwordSeconds == 300
                    && store.snapshot.revealDelay == RevealArea.delays[2]
                    && store.snapshot.onlyOnThisDesktop
                    && store.snapshot.keepOnLine == 88
                    && store.lastCustomKeepCount == 88,
                    "External menu bar changes synchronize immediately into store snapshot")

        // 5. Real SettingsWindowController lifecycle & all 5 sections rendering
        let controller = SettingsWindowController(
            releaseDelaySeconds: 5,
            actionsProvider: { backend.makeActions() },
            versionProvider: { "2.3.0" }
        )
        for section in TendederoSettingsSection.allCases {
            controller.open(section: section)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            try require(controller.isWindowCreated && controller.navigation.selection == section,
                        "SettingsWindowController opens and switches cleanly to \(section.rawValue)")
        }
        backend.snapshot.soundOn = true
        controller.sync()
        try require(controller.activeStore?.snapshot.soundOn == true,
                    "SettingsWindowController.sync() refreshes active store")
        controller.invalidate()
        try require(!controller.isWindowCreated && controller.activeStore == nil,
                    "SettingsWindowController.invalidate() releases window and store")

        // 6. Menu bar retention check: Settings… added while every legacy item remains
        let delegate = AppDelegate()
        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)
        let requiredLegacyTitles = [
            L("Show line"),
            L("Keep the line down"),
            L("Search the line"),
            L("Take everything down"),
            L("Put back"),
            L("Handle screenshots"),
            L("Screenshot location"),
            L("Open screenshots folder"),
            L("Also watch folders"),
            L("Copy each screenshot"),
            L("Images"),
            L("Text"),
            L("Links"),
            L("Passwords"),
            L("Bring the line down"),
            L("Keep on line"),
            L("Size"),
            L("Zoom on hover"),
            L("Shortcut"),
            L("Sounds"),
            L("Open at login"),
            L("Check for Updates…"),
            L("Quit Tendedero"),
        ]
        for title in requiredLegacyTitles {
            try require(titles.contains(title), "Menu bar preserves existing item: \(title)")
        }
        let settingsMenuItem = menu.items.first { $0.title == L("Settings…") }
        try require(settingsMenuItem != nil && settingsMenuItem?.keyEquivalent == ",",
                    "Menu bar includes Settings… with Cmd+, key equivalent")

        // 7. Status item left/right click dispatch & menu retention
        try require(StatusItemClickPolicy.leftClickAction(for: nil) == .openSettings,
                    "Nil currentEvent defaults left click to openSettings")
        let plainLeftEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )
        let controlLeftEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: .zero,
            modifierFlags: [.control],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )
        try require(StatusItemClickPolicy.leftClickAction(for: plainLeftEvent) == .openSettings,
                    "Plain left click dispatches to Settings window")
        try require(StatusItemClickPolicy.leftClickAction(for: controlLeftEvent) == .openMenu,
                    "Control + left click preserves status menu pop-up")

        let buttonBounds = CGRect(x: 0, y: 0, width: 28, height: 22)
        try require(StatusItemClickPolicy.shouldHandleRightClick(
                        windowMatches: true,
                        point: CGPoint(x: 14, y: 11),
                        buttonBounds: buttonBounds
                    ),
                    "Right click inside status button bounds matches")
        try require(!StatusItemClickPolicy.shouldHandleRightClick(
                        windowMatches: false,
                        point: CGPoint(x: 14, y: 11),
                        buttonBounds: buttonBounds
                    ),
                    "Right click in another window does not match status button")
        try require(!StatusItemClickPolicy.shouldHandleRightClick(
                        windowMatches: true,
                        point: CGPoint(x: 32, y: 11),
                        buttonBounds: buttonBounds
                    ),
                    "Right click outside status button bounds does not match")

        delegate.setUpStatusItem()
        try require(delegate.statusItem != nil && delegate.statusItem.menu == nil,
                    "Status item leaves menu nil so left click triggers button action")
        try require(delegate.statusItem.button?.target === delegate
                        && delegate.statusItem.button?.action == #selector(AppDelegate.statusItemClicked(_:)),
                    "Status button wires left-click action to AppDelegate.statusItemClicked")
        try require(delegate.statusMenu != nil
                        && delegate.statusMenu.delegate === delegate
                        && !delegate.statusMenu.autoenablesItems,
                    "AppDelegate retains statusMenu with NSMenuDelegate intact")
        try require(delegate.statusRightClickMonitor != nil,
                    "Status item installs right-click local event monitor")

        delegate.menuNeedsUpdate(delegate.statusMenu)
        let statusMenuTitles = delegate.statusMenu.items.map(\.title)
        for title in requiredLegacyTitles {
            try require(statusMenuTitles.contains(title),
                        "Status right-click menu retains legacy item: \(title)")
        }
        try require(statusMenuTitles.contains(L("Settings…")),
                    "Status right-click menu includes Settings… entry")

        delegate.statusItemClicked(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try require(delegate.settingsWindow.isWindowCreated && delegate.settingsWindow.isWindowVisible,
                    "Left-clicking status item opens Settings window")

        delegate.settingsWindow.invalidate()
        delegate.removeStatusMonitors()
        if let statusItem = delegate.statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        try require(delegate.statusRightClickMonitor == nil,
                    "removeStatusMonitors clears right-click local monitor")

        // 8. Window close cancels active inline shortcut recording
        let recController = SettingsWindowController(
            releaseDelaySeconds: 5,
            actionsProvider: { backend.makeActions() },
            versionProvider: { "2.3.0" }
        )
        recController.open(section: .shortcuts)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let countBeforeRec = backend.shortcutRecordingStates.count
        recController.activeStore?.beginRecording(for: .show)
        try require(recController.activeStore?.recordingSlot == .show,
                    "SettingsWindowController store enters inline recording on Shortcuts page")
        recController.invalidate()
        try require(backend.shortcutRecordingStates.dropFirst(countBeforeRec) == [true, false],
                    "Invalidating SettingsWindowController cancels active shortcut recording and resumes hotkeys")

        // 9. Shortcut persistence, backward compatibility, and 3-slot conflict rules (isolated UserDefaults)
        let suiteName = "local.tendedero.shortcut-tests.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        try require(Shortcut.shortcut(for: .show, defaults: isolatedDefaults) == .standard
                    && Shortcut.shortcut(for: .search, defaults: isolatedDefaults) == .standardSearch
                    && Shortcut.shortcut(for: .clear, defaults: isolatedDefaults) == nil,
                    "Unset defaults resolve to standard show/search shortcuts and nil clear")

        // Legacy dictionary without "kind"
        isolatedDefaults.set([
            "keyCode": kVK_ANSI_K,
            "modifiers": NSEvent.ModifierFlags([.command, .shift]).rawValue,
            "key": "k"
        ] as [String: Any], forKey: ShortcutSlot.show.defaultsKey)
        try require(Shortcut.shortcut(for: .show, defaults: isolatedDefaults)
                    == Shortcut(keyCode: kVK_ANSI_K, modifiers: [.command, .shift], key: "k"),
                    "Legacy UserDefaults combination dictionary decodes cleanly")

        // Explicit empty dictionary means removed (nil), not default
        isolatedDefaults.set([:] as [String: Any], forKey: ShortcutSlot.search.defaultsKey)
        try require(Shortcut.shortcut(for: .search, defaults: isolatedDefaults) == nil,
                    "Empty dictionary preserves explicit shortcut removal")

        // Double-tap persistence round-trip and menu keyEquivalent safety
        Shortcut.set(.doubleTap(.option), for: .show, defaults: isolatedDefaults)
        Shortcut.set(.doubleTap(.command), for: .search, defaults: isolatedDefaults)
        try require(Shortcut.shortcut(for: .show, defaults: isolatedDefaults) == .doubleTap(.option)
                    && Shortcut.shortcut(for: .search, defaults: isolatedDefaults) == .doubleTap(.command),
                    "Double-tap Option and Command persist and decode accurately")
        try require(Shortcut.doubleTap(.option).menuKeyEquivalent == nil
                    && Shortcut.standard.menuKeyEquivalent?.key == "t",
                    "Double-tap shortcuts omit NSMenu keyEquivalent while single-char combinations preserve it")

        // Cross-slot conflict checks
        try require(Shortcut.conflictingSlot(for: .doubleTap(.option), assigningTo: .clear, defaults: isolatedDefaults) == .show
                    && Shortcut.conflictingSlot(for: .doubleTap(.option), assigningTo: .show, defaults: isolatedDefaults) == nil
                    && Shortcut.conflictingSlot(for: .doubleTap(.command), assigningTo: .clear, defaults: isolatedDefaults) == .search,
                    "3-slot conflict check rejects duplicate double-taps across distinct slots")

        // 10. Recorded key classification & reserved macOS shortcuts
        func makeKeyEvent(keyCode: UInt16, flags: NSEvent.ModifierFlags, chars: String, isRepeat: Bool = false) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: isRepeat,
                keyCode: keyCode
            )!
        }
        try require(Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_Escape), flags: [], chars: "\u{1b}")) == .cancel,
                    "Plain Escape classifies as cancel during inline recording")
        try require(Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_Delete), flags: [], chars: "\u{8}")) == .clear
                    && Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_ForwardDelete), flags: [], chars: "\u{7f}")) == .clear,
                    "Plain Delete and ForwardDelete classify as clear during inline recording")
        try require(Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_ANSI_A), flags: [.shift], chars: "A")) == .invalid,
                    "Key without Command/Control/Option classifies as invalid")
        try require(Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_ANSI_T), flags: [.control, .option], chars: "t", isRepeat: true)) == nil,
                    "Key auto-repeat events are ignored during recording")
        try require(Shortcut.classifyRecordedKey(event: makeKeyEvent(keyCode: UInt16(kVK_ANSI_1), flags: [.command, .shift], chars: "1"))
                    == .combination(HotKeyCombination(keyCode: kVK_ANSI_1, modifiers: [.command, .shift], key: "1")),
                    "Valid modifier + key event classifies as HotKeyCombination")
        try require(HotKeyCombination(keyCode: kVK_Space, modifiers: .command, key: " ").reservedReason != nil
                    && HotKeyCombination(keyCode: kVK_Tab, modifiers: .command, key: "\t").reservedReason != nil
                    && HotKeyCombination(keyCode: kVK_Space, modifiers: .option, key: " ").reservedReason == nil,
                    "Reserved macOS combinations (Cmd+Space, Cmd+Tab) are rejected while Option+Space is allowed")

        // 11. DoubleTapRecognizer + ModifierPollState + DoubleTapSchedule state machine behavior
        var recognizer = DoubleTapRecognizer()
        // Same-side left double-tap triggers once on second release
        try require(recognizer.handle(.down(.left), at: 1.00) == .none
                    && recognizer.handle(.up(.left), at: 1.08) == .none
                    && recognizer.handle(.down(.left), at: 1.20) == .none
                    && recognizer.handle(.up(.left), at: 1.27) == .triggered(.left)
                    && !recognizer.isActive,
                    "Same-side left double-tap triggers once on second tap release and resets to idle")
        // Same-side right double-tap triggers once
        try require(recognizer.handle(.down(.right), at: 2.00) == .none
                    && recognizer.handle(.up(.right), at: 2.05) == .none
                    && recognizer.handle(.down(.right), at: 2.15) == .none
                    && recognizer.handle(.up(.right), at: 2.22) == .triggered(.right),
                    "Same-side right double-tap triggers once on second tap release")
        // Cross-side alternation (left then right) does not trigger
        try require(recognizer.handle(.down(.left), at: 3.00) == .none
                    && recognizer.handle(.up(.left), at: 3.06) == .none
                    && recognizer.handle(.down(.right), at: 3.15) == .reset
                    && recognizer.handle(.up(.right), at: 3.20) == .none,
                    "Alternating left and right modifiers cancels without triggering")
        // Hold too long on first tap (> 0.4s)
        recognizer.reset()
        try require(recognizer.handle(.down(.left), at: 4.00) == .none
                    && recognizer.handle(.up(.left), at: 4.45) == .reset
                    && recognizer.handle(.down(.left), at: 4.55) == .none
                    && recognizer.handle(.up(.left), at: 4.62) == .none,
                    "First hold exceeding maxHoldDuration resets and prevents false trigger")
        // Gap too long between taps (> 0.35s) expires first tap and lets next pair trigger
        recognizer.reset()
        try require(recognizer.handle(.down(.left), at: 5.00) == .none
                    && recognizer.handle(.up(.left), at: 5.05) == .none
                    && recognizer.handle(.down(.left), at: 5.45) == .none
                    && recognizer.handle(.up(.left), at: 5.50) == .none
                    && recognizer.handle(.down(.left), at: 5.60) == .none
                    && recognizer.handle(.up(.left), at: 5.65) == .triggered(.left),
                    "Gap exceeding maxGapBetweenTaps expires first tap and starts a fresh sequence")
        // Second tap held too long (> 0.4s) cancels on timeout/release
        recognizer.reset()
        try require(recognizer.handle(.down(.left), at: 6.00) == .none
                    && recognizer.handle(.up(.left), at: 6.05) == .none
                    && recognizer.handle(.down(.left), at: 6.15) == .none
                    && recognizer.handle(.up(.left), at: 6.60) == .reset,
                    "Second hold exceeding maxHoldDuration cancels instead of triggering")
        // Interference cancels pending sequence
        try require(recognizer.handle(.down(.left), at: 7.00) == .none
                    && recognizer.handle(.up(.left), at: 7.05) == .none
                    && recognizer.handle(.interference, at: 7.10) == .reset
                    && recognizer.handle(.down(.left), at: 7.15) == .none
                    && recognizer.handle(.up(.left), at: 7.20) == .none,
                    "Interference event cancels pending tap sequence")

        // ModifierPollState baseline, wakeup keyDownCount immunity, and interference filtering
        var pollState = ModifierPollState()
        // Baseline established while Option is already held must not fire down
        try require(pollState.consume(ModifierPollSnapshot(leftDown: true, rightDown: false, aggregateFlag: true, keyDownCount: 10)).isEmpty
                    && pollState.consume(ModifierPollSnapshot(leftDown: false, rightDown: false, aggregateFlag: false, keyDownCount: 10)).isEmpty,
                    "Initial held modifier establishes baseline without inventing press/release")
        // Resuming from 0Hz pause after ordinary typing (keyDownCount grew 10 -> 25) still allows Option down
        try require(pollState.consume(
                        ModifierPollSnapshot(leftDown: true, rightDown: false, aggregateFlag: true, keyDownCount: 25),
                        resumingFromPause: true
                    ) == [.down(.left)],
                    "Wakeup frame from 0Hz pause ignores prior typing keyDownCount delta")
        // Pressing an ordinary key while Option is held (e.g., Option+E) emits single interference
        try require(pollState.consume(
                        ModifierPollSnapshot(leftDown: true, rightDown: false, aggregateFlag: true, keyDownCount: 26),
                        resumingFromPause: false
                    ) == [.interference],
                    "Ordinary keyDown while modifier is held emits interference")
        // Releasing and pressing cleanly again works; mouse button or foreign modifier triggers interference
        try require(pollState.consume(ModifierPollSnapshot(leftDown: false, rightDown: false, aggregateFlag: false, keyDownCount: 26)).isEmpty
                    && pollState.consume(ModifierPollSnapshot(leftDown: true, rightDown: false, aggregateFlag: true, otherModifiers: true, keyDownCount: 26)) == [.interference]
                    && pollState.consume(ModifierPollSnapshot(leftDown: false, rightDown: false, aggregateFlag: false, keyDownCount: 26)).isEmpty
                    && pollState.consume(ModifierPollSnapshot(leftDown: true, rightDown: false, aggregateFlag: true, mouseButtonsPressed: true, keyDownCount: 26)) == [.interference]
                    && pollState.consume(ModifierPollSnapshot(leftDown: false, rightDown: false, aggregateFlag: false, keyDownCount: 26)).isEmpty
                    && pollState.consume(ModifierPollSnapshot(leftDown: true, rightDown: true, aggregateFlag: true, keyDownCount: 26)) == [.interference],
                    "Foreign modifiers, mouse clicks, and ambiguous dual-side presses emit interference")

        // Adaptive polling schedule transitions (0Hz paused when idle with flags monitor, 120Hz active during tap)
        var schedule = DoubleTapSchedule()
        try require(schedule.mode(hasTargets: false, hasActiveSequence: false, anyKeyDown: false, now: 10.0, hasFlagsMonitor: true) == .paused
                    && schedule.mode(hasTargets: true, hasActiveSequence: false, anyKeyDown: false, now: 10.0, hasFlagsMonitor: true) == .paused
                    && schedule.mode(hasTargets: true, hasActiveSequence: false, anyKeyDown: false, now: 10.0, hasFlagsMonitor: false) == .idle,
                    "Schedule stays at 0Hz when flags monitor is present and drops to 60Hz only as fallback")
        schedule.noteActivity(at: 10.0)
        try require(schedule.mode(hasTargets: true, hasActiveSequence: true, anyKeyDown: false, now: 10.2, hasFlagsMonitor: true) == .active
                    && schedule.mode(hasTargets: true, hasActiveSequence: false, anyKeyDown: false, now: 10.6, hasFlagsMonitor: true) == .paused,
                    "Schedule bursts to 120Hz during active double-tap window and returns to 0Hz afterwards")

        // 12. UserDefaults-backed in-memory caches invalidate immediately on direct defaults writes
        let ud = UserDefaults.standard
        let savedBundleID = Bundle.main.bundleIdentifier!
        ud.set("topRight", forKey: "revealArea")
        ud.set(1.0, forKey: "revealDelay")
        ud.set(true, forKey: "keepLineDown")
        ud.set(true, forKey: "zoomOn")
        ud.set(true, forKey: "clipboardEnabled")
        ud.set(true, forKey: "showOverFullScreen")
        try require(RevealArea.current == .topRight
                    && RevealArea.delay == 1.0
                    && AppDelegate.keepsDown
                    && Zoom.isEnabled
                    && ClipboardWatcher.imagesEnabled
                    && FullScreen.showLineOver,
                    "Cached UserDefaults settings reflect direct defaults writes immediately")
        ud.removePersistentDomain(forName: savedBundleID)
        try require(RevealArea.current == .middle
                    && RevealArea.delay == RevealArea.delays[0]
                    && !AppDelegate.keepsDown
                    && !Zoom.isEnabled
                    && !ClipboardWatcher.imagesEnabled
                    && !FullScreen.showLineOver,
                    "Cached UserDefaults settings reset immediately when persistent domain is cleared")

        // 13. AboutSettingsPage, GitHubMarkShape, UpdatePromptView & UpdateCoordinator integration
        let shapePath = GitHubMarkShape().path(in: CGRect(x: 0, y: 0, width: 16, height: 16))
        try require(!shapePath.isEmpty && shapePath.contains(CGPoint(x: 8.0, y: 2.0)) && !shapePath.contains(CGPoint(x: 8.0, y: 7.5)),
                    "GitHubMarkShape produces valid Invertocat vector contour")

        let stubService = SettingsTestUpdateService()
        let testBundle = Bundle.main
        let testUpdateModel = UpdateModel(bundle: testBundle, service: stubService)
        let coordDataDir = root.appendingPathComponent("coord-support", isDirectory: true)
        let coordinator = UpdateCoordinator(
            dataDirectory: coordDataDir,
            updateModel: testUpdateModel,
            isLineVisible: { false }
        )

        var openedURLs: [URL] = []
        let aboutPage = AboutSettingsPage(
            store: store,
            update: testUpdateModel,
            version: "0.0.1",
            updateCoordinator: coordinator,
            openURL: { openedURLs.append($0) }
        )
        aboutPage.openGitHubRepository()
        try require(openedURLs == [UpdatePolicy.repositoryURL],
                    "AboutSettingsPage opens Tendedero GitHub repository URL")

        let aboutHost = NSHostingView(rootView: aboutPage)
        aboutHost.frame = NSRect(x: 0, y: 0, width: 520, height: 480)
        for appearanceName: NSAppearance.Name in [.aqua, .darkAqua] {
            aboutHost.appearance = NSAppearance(named: appearanceName)
            aboutHost.layoutSubtreeIfNeeded()
            try require(aboutHost.fittingSize.height > 0,
                        "AboutSettingsPage lays out cleanly in \(appearanceName.rawValue)")
        }

        let promptCand = UpdateCandidate(
            version: SemanticVersion(major: 99, minor: 0, patch: 0),
            notes: "## What's New & Improved\n\n- In-app updates.",
            asset: ReleaseAssetInfo(
                name: "Tendedero-99.0.0.dmg",
                size: 1024,
                digest: "sha256:" + String(repeating: "a", count: 64),
                browserDownloadURL: "https://example.com/Tendedero-99.0.0.dmg"
            ),
            digest: "sha256:" + String(repeating: "a", count: 64)
        )
        let promptView = UpdatePromptView(
            update: testUpdateModel,
            candidate: promptCand,
            onRemindLater: {},
            onSkipVersion: {}
        )
        let promptController = UpdatePromptWindowController(
            updateModel: testUpdateModel,
            onRemindLater: { _ in },
            onSkipVersion: { _ in }
        )
        let promptWindow = promptController.makeWindow(rootView: promptView)
        try require(promptController.windowShouldClose(promptWindow),
                    "UpdatePromptWindowController allows closing when idle")

        func pumpMainRunLoop(timeout: TimeInterval = 2.0, until condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition(), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                if !condition() {
                    usleep(5_000)
                }
            }
        }

        stubService.fetchResult = .success(.modified(
            releases: [ReleaseInfo(
                tagName: "v99.0.0",
                name: "v99.0.0",
                body: promptCand.notes,
                draft: false,
                prerelease: false,
                assets: [promptCand.asset]
            )],
            etag: "\"v99\""
        ))
        testUpdateModel.check()
        pumpMainRunLoop { coordinator.presentation.showAboutBadge && coordinator.presentation.showStatusBadge }
        try require(coordinator.presentation.showAboutBadge && coordinator.presentation.showStatusBadge,
                    "UpdateCoordinator exposes sidebar and status badges when newer release is available")

        let coordSettingsController = SettingsWindowController(
            releaseDelaySeconds: 5,
            actionsProvider: { backend.makeActions() },
            versionProvider: { "0.0.1" },
            updateCoordinator: coordinator
        )
        coordSettingsController.open(section: .about)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try require(coordSettingsController.isWindowCreated && coordSettingsController.navigation.selection == .about,
                    "SettingsWindowController renders SettingsRootView with UpdateCoordinator")
        coordSettingsController.invalidate()
        try require(coordinator.presentation.showAboutBadge,
                    "UpdateCoordinator state persists after SettingsWindowController tears down views")

        coordinator.skipVersion(promptCand.version)
        try require(!coordinator.presentation.showAboutBadge && coordinator.skippedVersion == promptCand.version,
                    "Skipping version clears sidebar badge and records skippedVersion")
        coordinator.restoreSkippedVersion()
        try require(coordinator.presentation.showAboutBadge && coordinator.skippedVersion == nil,
                    "Restoring skipped version brings back sidebar badge")
        coordinator.stop()

        // AppDelegate menu & status icon update badge integration
        let mockAppService = SettingsTestUpdateService()
        mockAppService.fetchResult = .success(.modified(
            releases: [ReleaseInfo(
                tagName: "v99.0.0",
                name: "v99.0.0",
                body: "Release",
                draft: false,
                prerelease: false,
                assets: [promptCand.asset]
            )],
            etag: "\"v99-menu\""
        ))
        let updateDelegate = AppDelegate()
        updateDelegate.updateCoordinator = UpdateCoordinator(
            dataDirectory: root.appendingPathComponent("appdelegate-coord", isDirectory: true),
            updateModel: UpdateModel(bundle: testBundle, service: mockAppService),
            isLineVisible: { false }
        )
        updateDelegate.updateCoordinator.onPresentationChange = { [weak updateDelegate] _ in
            updateDelegate?.refreshStatusIconForUpdates()
        }
        updateDelegate.setUpStatusItem()
        updateDelegate.updateCoordinator.updateModel.check()
        pumpMainRunLoop { updateDelegate.updateCoordinator.presentation.availableCandidate != nil }
        let updateMenu = NSMenu()
        updateDelegate.menuNeedsUpdate(updateMenu)
        let updateMenuTitles = updateMenu.items.map(\.title)
        try require(updateMenuTitles.first == String(format: L("Update Available v%@…"), "99.0.0"),
                    "AppDelegate menu prepends Update Available item when candidate exists")
        try require(updateMenuTitles.contains(L("Check for Updates…")),
                    "AppDelegate menu retains Check for Updates… item")
        try require(updateDelegate.statusItem.button?.toolTip?.contains("99.0.0") == true,
                    "AppDelegate status button tooltip includes available version")

        // Card motion preference toggle & Reduce Motion settings page state
        let motionStore = TendederoSettingsStore(actions: backend.makeActions())
        try require(motionStore.snapshot.cardMotionEnabled == true,
                    "Card motion preference defaults to enabled")
        motionStore.setCardMotionEnabled(false)
        try require(motionStore.snapshot.cardMotionEnabled == false,
                    "TendederoSettingsStore updates cardMotionEnabled to false")
        motionStore.setCardMotionEnabled(true)
        try require(motionStore.snapshot.cardMotionEnabled == true,
                    "TendederoSettingsStore updates cardMotionEnabled to true")

        backend.snapshot.systemReducesMotion = true
        let reducedStore = TendederoSettingsStore(actions: backend.makeActions())
        let reducedView = BehaviorSettingsPage(store: reducedStore).frame(width: 600, height: 700)
        try require(ImageRenderer(content: reducedView).cgImage != nil,
                    "BehaviorSettingsPage renders cleanly when system Reduce Motion is active")

        let liveActions = updateDelegate.makeSettingsActions()
        UserDefaults.standard.removeObject(forKey: "cardMotionOff")
        try require(liveActions.readSnapshot().cardMotionEnabled == true,
                    "AppDelegate settings snapshot defaults cardMotionEnabled to true")
        liveActions.setCardMotionEnabled(false)
        try require(liveActions.readSnapshot().cardMotionEnabled == false
                    && CardMotionPreference.isEnabled == false
                    && AppDelegate.isCardMotionDisabled == true,
                    "Turning off card motion preference persists and disables card motion")
        liveActions.setCardMotionEnabled(true)
        try require(liveActions.readSnapshot().cardMotionEnabled == true
                    && CardMotionPreference.isEnabled == true
                    && AppDelegate.isCardMotionDisabled == AppDelegate.reducesMotion,
                    "Turning on card motion preference restores system-driven motion state")

        updateDelegate.updateCoordinator.stop()
        updateDelegate.removeStatusMonitors()
        if let si = updateDelegate.statusItem {
            NSStatusBar.system.removeStatusItem(si)
        }

        print("\(passed) settings checks passed")
    }
}

private final class SettingsTestUpdateService: UpdateServicing, @unchecked Sendable {
    var quitsAfterInstall = false
    var fetchResult: Result<UpdateClient.ReleasesFetchResponse, UpdateFailure> = .failure(.noPublishedRelease)

    func fetchReleases(ifNoneMatch etag: String?,
                       completion: @escaping @Sendable (Result<UpdateClient.ReleasesFetchResponse, UpdateFailure>) -> Void) {
        completion(fetchResult)
    }

    func prepare(_ candidate: UpdateCandidate,
                 progress: @escaping @Sendable (Double) -> Void,
                 completion: @escaping @Sendable (Result<UpdateInstaller.Prepared, UpdateFailure>) -> Void) -> (@Sendable () -> Void)? {
        completion(.failure(.installFailed("unused")))
        return nil
    }

    func install(_ prepared: UpdateInstaller.Prepared, target: URL) -> Result<Void, UpdateFailure> {
        .success(())
    }
}
