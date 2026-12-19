import AppKit
import ServiceManagement
import SwiftUI

enum TendederoSettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general
    case sources
    case behavior
    case shortcuts
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("General")
        case .sources: return L("Sources")
        case .behavior: return L("Behavior")
        case .shortcuts: return L("Shortcut")
        case .about: return L("About")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .sources: return "tray.and.arrow.down"
        case .behavior: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

enum RevealAreaOption: String, CaseIterable, Identifiable, Hashable {
    case middle
    case smallMiddle
    case whole
    case topLeft
    case topRight
    case icon
    case custom

    var id: String { rawValue }

    init(area: RevealArea) {
        switch area {
        case .middle: self = .middle
        case .smallMiddle: self = .smallMiddle
        case .whole: self = .whole
        case .topLeft: self = .topLeft
        case .topRight: self = .topRight
        case .icon: self = .icon
        case .custom: self = .custom
        }
    }

    var fixedRevealArea: RevealArea? {
        switch self {
        case .middle: return .middle
        case .smallMiddle: return .smallMiddle
        case .whole: return .whole
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .icon: return .icon
        case .custom: return nil
        }
    }

    var title: String {
        switch self {
        case .middle: return L("Middle of the menu bar")
        case .smallMiddle: return L("Small middle")
        case .whole: return L("Whole menu bar")
        case .topLeft: return L("Top left corner")
        case .topRight: return L("Top right corner")
        case .icon: return L("Tendedero icon only")
        case .custom: return L("Custom…")
        }
    }
}

struct DurationBreakdown: Equatable {
    var days: Int
    var hours: Int
    var minutes: Int

    static let maxMinutes = Line.keepMinutesRange.upperBound
    static let minMinutes = Line.keepMinutesRange.lowerBound
    static let defaultCustomMinutes = 24 * 60

    init(totalMinutes: Int) {
        let clamped = min(max(totalMinutes, Self.minMinutes), Self.maxMinutes)
        self.days = clamped / (24 * 60)
        self.hours = (clamped % (24 * 60)) / 60
        self.minutes = clamped % 60
    }

    init(days: Int, hours: Int, minutes: Int) {
        let total = days * 24 * 60 + hours * 60 + minutes
        self.init(totalMinutes: total)
    }

    var totalMinutes: Int {
        min(max(days * 24 * 60 + hours * 60 + minutes, Self.minMinutes), Self.maxMinutes)
    }
}

struct TendederoSettingsSnapshot: Equatable {
    var keepsDown: Bool
    var thumbnailSize: Layout.Size
    var zoomOnHover: Bool
    var soundOn: Bool
    var openAtLogin: Bool
    var loginRequiresApproval: Bool

    var handleScreenshots: Bool
    var screenshotFolder: URL
    var screenshotDefaultFolder: URL
    var screenshotPrivateFolder: URL
    var screenshotCustomFolder: URL?
    var activeWatcherFolder: URL
    var copyEachScreenshot: Bool
    var extraFolders: [URL]

    var clipboardImages: Bool
    var clipboardText: Bool
    var clipboardLinks: Bool
    var passwordSeconds: Int

    var peeksAtNew: Bool
    var opensFromMenuBar: Bool
    var revealArea: RevealArea
    var hasDrawnRevealArea: Bool
    var leavesOutNotch: Bool
    var hasNotchScreen: Bool
    var revealDelay: TimeInterval
    var showOverFullScreen: Bool
    var onlyOnThisDesktop: Bool

    var keepOnLine: Int?
    var keepMinutes: Int?
    var trashesOverflow: Bool
    var cardMotionEnabled: Bool
    var systemReducesMotion: Bool

    var showShortcut: Shortcut?
    var searchShortcut: Shortcut?
    var clearShortcut: Shortcut?

    var showShortcutDisplay: String? { showShortcut?.display }
    var searchShortcutDisplay: String? { searchShortcut?.display }
    var clearShortcutDisplay: String? { clearShortcut?.display }

    func shortcut(for slot: ShortcutSlot) -> Shortcut? {
        switch slot {
        case .show: return showShortcut
        case .search: return searchShortcut
        case .clear: return clearShortcut
        }
    }
}

struct ShortcutSlotError: Equatable {
    var slot: ShortcutSlot
    var message: String
}

@MainActor
struct TendederoSettingsActions {
    var readSnapshot: () -> TendederoSettingsSnapshot
    var setKeepsDown: (Bool) -> Void
    var setThumbnailSize: (Layout.Size) -> Void
    var setZoomOnHover: (Bool) -> Void
    var setSoundOn: (Bool) -> Void
    var setOpenAtLogin: (Bool) -> Void
    var openLoginItemsSettings: () -> Void

    var setHandleScreenshots: (Bool) -> Void
    var selectDefaultScreenshotFolder: () -> Void
    var selectPrivateScreenshotFolder: () -> Void
    var chooseScreenshotFolder: () -> Void
    var openScreenshotsFolder: () -> Void
    var setCopyEachScreenshot: (Bool) -> Void

    var addExtraFolder: () -> Void
    var removeExtraFolder: (URL) -> Void
    var revealExtraFolder: (URL) -> Void

    var setClipboardImages: (Bool) -> Void
    var setClipboardText: (Bool) -> Void
    var setClipboardLinks: (Bool) -> Void
    var setPasswordSeconds: (Int) -> Void

    var setPeeksAtNew: (Bool) -> Void
    var setOpensFromMenuBar: (Bool) -> Void
    var selectRevealArea: (RevealAreaOption) -> Void
    var drawCustomRevealArea: () -> Void
    var setLeavesOutNotch: (Bool) -> Void
    var setRevealDelay: (TimeInterval) -> Void
    var setShowOverFullScreen: (Bool) -> Void
    var setOnlyOnThisDesktop: (Bool) -> Void

    var setKeepOnLine: (Int?) -> Void
    var setKeepMinutes: (Int?) -> Void
    var setTrashesOverflow: (Bool) -> Void
    var setCardMotionEnabled: (Bool) -> Void

    var setShortcut: (Shortcut?, ShortcutSlot) -> ShortcutUpdateResult
    var setShortcutRecordingActive: (Bool) -> Void

    var checkForUpdates: () -> Void
    var revealAppInFinder: () -> Void
}

@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published var selection: TendederoSettingsSection

    init(selection: TendederoSettingsSection = .general) {
        self.selection = selection
    }
}

@MainActor
final class TendederoSettingsStore: ObservableObject {
    @Published private(set) var snapshot: TendederoSettingsSnapshot
    @Published var lastCustomKeepCount: Int
    @Published var lastCustomKeepMinutes: Int
    @Published private(set) var recordingSlot: ShortcutSlot?
    @Published private(set) var shortcutError: ShortcutSlotError?

    private let actions: TendederoSettingsActions

    init(actions: TendederoSettingsActions) {
        self.actions = actions
        let initial = actions.readSnapshot()
        self.snapshot = initial
        self.lastCustomKeepCount = initial.keepOnLine ?? 25
        self.lastCustomKeepMinutes = initial.keepMinutes ?? DurationBreakdown.defaultCustomMinutes
    }

    func syncFromApp() {
        let updated = actions.readSnapshot()
        if let count = updated.keepOnLine {
            lastCustomKeepCount = min(max(count, Line.keepRange.lowerBound), Line.keepRange.upperBound)
        }
        if let minutes = updated.keepMinutes {
            lastCustomKeepMinutes = min(max(minutes, Line.keepMinutesRange.lowerBound), Line.keepMinutesRange.upperBound)
        }
        if updated != snapshot {
            snapshot = updated
        }
    }

    // MARK: - General

    func setKeepsDown(_ value: Bool) {
        actions.setKeepsDown(value)
        syncFromApp()
    }

    func setThumbnailSize(_ size: Layout.Size) {
        actions.setThumbnailSize(size)
        syncFromApp()
    }

    func setZoomOnHover(_ value: Bool) {
        actions.setZoomOnHover(value)
        syncFromApp()
    }

    func setSoundOn(_ value: Bool) {
        actions.setSoundOn(value)
        syncFromApp()
    }

    func setOpenAtLogin(_ value: Bool) {
        actions.setOpenAtLogin(value)
        syncFromApp()
    }

    func openLoginItemsSettings() {
        actions.openLoginItemsSettings()
    }

    // MARK: - Sources

    func setHandleScreenshots(_ value: Bool) {
        actions.setHandleScreenshots(value)
        syncFromApp()
    }

    func selectDefaultScreenshotFolder() {
        actions.selectDefaultScreenshotFolder()
        syncFromApp()
    }

    func selectPrivateScreenshotFolder() {
        actions.selectPrivateScreenshotFolder()
        syncFromApp()
    }

    func chooseScreenshotFolder() {
        actions.chooseScreenshotFolder()
        syncFromApp()
    }

    func openScreenshotsFolder() {
        actions.openScreenshotsFolder()
    }

    func setCopyEachScreenshot(_ value: Bool) {
        actions.setCopyEachScreenshot(value)
        syncFromApp()
    }

    var canAddExtraFolder: Bool {
        snapshot.extraFolders.count < AppDelegate.maxExtraFolders
    }

    func addExtraFolder() {
        actions.addExtraFolder()
        syncFromApp()
    }

    func removeExtraFolder(_ url: URL) {
        actions.removeExtraFolder(url)
        syncFromApp()
    }

    func revealExtraFolder(_ url: URL) {
        actions.revealExtraFolder(url)
    }

    func setClipboardImages(_ value: Bool) {
        actions.setClipboardImages(value)
        syncFromApp()
    }

    func setClipboardText(_ value: Bool) {
        actions.setClipboardText(value)
        syncFromApp()
    }

    func setClipboardLinks(_ value: Bool) {
        actions.setClipboardLinks(value)
        syncFromApp()
    }

    func setPasswordSeconds(_ seconds: Int) {
        actions.setPasswordSeconds(seconds)
        syncFromApp()
    }

    // MARK: - Behavior

    func setPeeksAtNew(_ value: Bool) {
        actions.setPeeksAtNew(value)
        syncFromApp()
    }

    func setOpensFromMenuBar(_ value: Bool) {
        actions.setOpensFromMenuBar(value)
        syncFromApp()
    }

    var selectedRevealAreaOption: RevealAreaOption {
        RevealAreaOption(area: snapshot.revealArea)
    }

    func selectRevealArea(_ option: RevealAreaOption) {
        actions.selectRevealArea(option)
        syncFromApp()
    }

    func drawCustomRevealArea() {
        actions.drawCustomRevealArea()
        syncFromApp()
    }

    func setLeavesOutNotch(_ value: Bool) {
        actions.setLeavesOutNotch(value)
        syncFromApp()
    }

    func setRevealDelay(_ delay: TimeInterval) {
        actions.setRevealDelay(delay)
        syncFromApp()
    }

    func setShowOverFullScreen(_ value: Bool) {
        actions.setShowOverFullScreen(value)
        syncFromApp()
    }

    func setOnlyOnThisDesktop(_ value: Bool) {
        actions.setOnlyOnThisDesktop(value)
        syncFromApp()
    }

    var isCustomKeepCount: Bool {
        snapshot.keepOnLine != nil
    }

    func setCustomKeepCountEnabled(_ enabled: Bool) {
        if enabled {
            let clamped = min(max(lastCustomKeepCount, Line.keepRange.lowerBound), Line.keepRange.upperBound)
            actions.setKeepOnLine(clamped)
        } else {
            actions.setKeepOnLine(nil)
        }
        syncFromApp()
    }

    func setCustomKeepCount(_ value: Int) {
        let clamped = min(max(value, Line.keepRange.lowerBound), Line.keepRange.upperBound)
        lastCustomKeepCount = clamped
        actions.setKeepOnLine(clamped)
        syncFromApp()
    }

    var isCustomKeepDuration: Bool {
        snapshot.keepMinutes != nil
    }

    var currentDurationBreakdown: DurationBreakdown {
        DurationBreakdown(totalMinutes: snapshot.keepMinutes ?? lastCustomKeepMinutes)
    }

    func setCustomKeepDurationEnabled(_ enabled: Bool) {
        if enabled {
            let clamped = min(max(lastCustomKeepMinutes, Line.keepMinutesRange.lowerBound), Line.keepMinutesRange.upperBound)
            actions.setKeepMinutes(clamped)
        } else {
            actions.setKeepMinutes(nil)
        }
        syncFromApp()
    }

    func setCustomKeepDuration(days: Int, hours: Int, minutes: Int) {
        let breakdown = DurationBreakdown(days: days, hours: hours, minutes: minutes)
        lastCustomKeepMinutes = breakdown.totalMinutes
        actions.setKeepMinutes(breakdown.totalMinutes)
        syncFromApp()
    }

    func setTrashesOverflow(_ value: Bool) {
        actions.setTrashesOverflow(value)
        syncFromApp()
    }

    func setCardMotionEnabled(_ value: Bool) {
        actions.setCardMotionEnabled(value)
        syncFromApp()
    }

    // MARK: - Shortcuts

    func beginRecording(for slot: ShortcutSlot) {
        shortcutError = nil
        guard recordingSlot != slot else { return }
        let wasRecording = (recordingSlot != nil)
        recordingSlot = slot
        if !wasRecording {
            actions.setShortcutRecordingActive(true)
        }
    }

    func cancelRecording() {
        guard recordingSlot != nil else { return }
        recordingSlot = nil
        actions.setShortcutRecordingActive(false)
    }

    func selectDoubleTap(_ tap: TapModifier, for slot: ShortcutSlot) {
        applyShortcutUpdate(.doubleTap(tap), for: slot)
    }

    func clearShortcut(for slot: ShortcutSlot) {
        applyShortcutUpdate(nil, for: slot)
    }

    func applyRecordedCombination(_ combination: HotKeyCombination, for slot: ShortcutSlot) {
        applyShortcutUpdate(.combination(combination), for: slot)
    }

    func reportInvalidRecordingKey(for slot: ShortcutSlot) {
        shortcutError = ShortcutSlotError(
            slot: slot,
            message: L("Include Command, Control, or Option with another key.")
        )
    }

    func clearShortcutError() {
        shortcutError = nil
    }

    private func applyShortcutUpdate(_ shortcut: Shortcut?, for slot: ShortcutSlot) {
        let wasRecording = (recordingSlot != nil)
        let result = actions.setShortcut(shortcut, slot)
        if wasRecording {
            recordingSlot = nil
            actions.setShortcutRecordingActive(false)
        }
        switch result {
        case .applied:
            shortcutError = nil
        case .rejected(let message):
            shortcutError = ShortcutSlotError(slot: slot, message: message)
        }
        syncFromApp()
    }

    // MARK: - About

    func checkForUpdates() {
        actions.checkForUpdates()
    }

    func revealAppInFinder() {
        actions.revealAppInFinder()
    }
}
