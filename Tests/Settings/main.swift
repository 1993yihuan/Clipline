import AppKit
import SwiftUI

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
    var shortcutChangeCalls: [String] = []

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
            showShortcutDisplay: "⌃⌥T",
            searchShortcutDisplay: "⌃⌥F",
            clearShortcutDisplay: nil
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
            changeShowShortcut: { [unowned self] in
                self.shortcutChangeCalls.append("show")
                self.snapshot.showShortcutDisplay = "⌘⇧T"
            },
            changeSearchShortcut: { [unowned self] in
                self.shortcutChangeCalls.append("search")
                self.snapshot.searchShortcutDisplay = "⌘⇧F"
            },
            changeClearShortcut: { [unowned self] in
                self.shortcutChangeCalls.append("clear")
                self.snapshot.clearShortcutDisplay = "⌃⌥X"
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
        store.changeShowShortcut()
        store.changeSearchShortcut()
        store.changeClearShortcut()
        try require(backend.shortcutChangeCalls == ["show", "search", "clear"]
                    && store.snapshot.showShortcutDisplay == "⌘⇧T"
                    && store.snapshot.searchShortcutDisplay == "⌘⇧F"
                    && store.snapshot.clearShortcutDisplay == "⌃⌥X",
                    "Shortcut changes refresh displayed key combinations")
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

        print("\(passed) settings checks passed")
    }
}
