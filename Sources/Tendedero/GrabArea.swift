import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bridges each photo to AppKit's drag and drop, so it can be dragged into
/// any app as a real file. Each destination means one thing:
///
/// - An app gets a copy, and the photo stays on the line.
/// - A folder or the Desktop keeps the file, and the photo leaves the line.
/// - The Trash discards it.
/// - Nowhere that accepts it: the photo flies back to the line.
///
/// Click copies, double click opens, press and hold opens Markup, the corner
/// cross discards.
struct GrabArea: NSViewRepresentable {
    let item: Pegged
    let line: Line
    var isSelected: Bool = false
    var isHitTestingEnabled: Bool = true
    var onHoverChange: (Bool) -> Void = { _ in }
    var onHoveredCornerChange: (GrabView.CornerButton?) -> Void = { _ in }

    final class Coordinator {
        var item: Pegged
        var line: Line
        var onHoverChange: (Bool) -> Void
        var onHoveredCornerChange: (GrabView.CornerButton?) -> Void
        var lastKept: Bool?
        init(
            item: Pegged,
            line: Line,
            onHoverChange: @escaping (Bool) -> Void,
            onHoveredCornerChange: @escaping (GrabView.CornerButton?) -> Void
        ) {
            self.item = item
            self.line = line
            self.onHoverChange = onHoverChange
            self.onHoveredCornerChange = onHoveredCornerChange
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            item: item,
            line: line,
            onHoverChange: onHoverChange,
            onHoveredCornerChange: onHoveredCornerChange
        )
    }

    func makeNSView(context: Context) -> GrabView {
        let view = GrabView()
        wire(view, coordinator: context.coordinator)
        sync(view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ view: GrabView, context: Context) {
        context.coordinator.item = item
        context.coordinator.line = line
        context.coordinator.onHoverChange = onHoverChange
        context.coordinator.onHoveredCornerChange = onHoveredCornerChange
        sync(view, coordinator: context.coordinator)
    }

    private func sync(_ view: GrabView, coordinator: Coordinator) {
        let item = coordinator.item
        let targetURL = item.isSecret ? nil : item.url
        if view.url != targetURL { view.url = targetURL }
        if view.dragImage !== item.thumb { view.dragImage = item.thumb }
        if view.isHeld != item.held { view.isHeld = item.held }
        let leadingEnabled = item.corner != nil && !item.held
        let trailingEnabled = item.pinAction != nil && !isSelected && !item.held
        if view.hasLeadingCorner != leadingEnabled {
            view.hasLeadingCorner = leadingEnabled
        }
        if view.hasTrailingCorner != trailingEnabled {
            view.hasTrailingCorner = trailingEnabled
        }
        if let lastKept = coordinator.lastKept, lastKept != item.kept {
            view.clearHoverForRelayout()
        }
        coordinator.lastKept = item.kept
        if !view.isItemActive() {
            view.clearHoverForRelayout()
        }
        if view.isHitTestingEnabled != isHitTestingEnabled {
            view.isHitTestingEnabled = isHitTestingEnabled
        }
        let tip: String? = item.isSecret ? nil : L("Shift-click to select photos")
        if view.toolTip != tip { view.toolTip = tip }
    }

    private func wire(_ view: GrabView, coordinator: Coordinator) {
        view.onSelect = { [weak coordinator] in
            guard let coordinator, !coordinator.item.isSecret else { return }
            coordinator.line.toggleSelection(coordinator.item.id)
        }
        // Pressing a selected photo keeps the selection, so it can be
        // dragged as a group; a plain click on it clears it when released.
        view.onPlainPress = { [weak coordinator] in
            guard let coordinator else { return }
            if !coordinator.line.selectedIDs.contains(coordinator.item.id) {
                coordinator.line.clearSelection()
            }
        }
        view.onPlainClick = { [weak coordinator] in
            coordinator?.line.clearSelection()
        }
        view.onHangBack = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.onHangBack?(coordinator.item.id)
        }
        view.onClick = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.copy(coordinator.item.id)
        }
        view.onDoubleClick = { [weak coordinator] in
            guard let coordinator else { return }
            if coordinator.item.isSecret {
                coordinator.line.copy(coordinator.item.id)
            } else {
                coordinator.line.open(coordinator.item.id)
            }
        }
        view.onDragStart = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.draggingID = coordinator.item.id
        }
        view.onDragEnd = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.draggingID = nil
            // Moved into a folder: it is saved where you wanted it.
            coordinator.line.prune()
        }
        view.canDragScroll = { [weak coordinator] in
            guard let coordinator else { return false }
            return coordinator.line.canDragScroll(coordinator.item.id)
        }
        view.isDragScrollActive = { [weak coordinator] in
            guard let coordinator else { return false }
            return coordinator.line.dragScrollID == coordinator.item.id
        }
        view.isAnyDragScrolling = { [weak coordinator] in
            coordinator?.line.isDragScrolling ?? false
        }
        view.isItemActive = { [weak coordinator] in
            guard let coordinator else { return false }
            let line = coordinator.line
            let id = coordinator.item.id
            if line.isSearching {
                return line.shown.contains(where: { $0.id == id })
            }
            return line.itemIndexByID[id] != nil
        }
        view.onDragScrollBegin = { [weak coordinator] in
            guard let coordinator else { return false }
            return coordinator.line.beginDragScroll(sourceID: coordinator.item.id)
        }
        view.onDragScrollUpdate = { [weak coordinator] deltaX in
            coordinator?.line.updateDragScroll(by: deltaX)
        }
        view.onDragScrollEnd = { [weak coordinator] in
            coordinator?.line.endDragScroll()
        }
        view.secret = { [weak coordinator] in
            guard let coordinator, coordinator.item.isSecret else { return nil }
            let id = coordinator.item.id
            return coordinator.line.items.first { $0.id == id }?.secret
        }
        // A photo selected with others drags them all, and they go to the
        // Trash together.
        view.dragImageProvider = { [weak coordinator] in
            guard let coordinator else { return nil }
            return coordinator.line.resolvedThumb(for: coordinator.item)
        }
        view.dragGroup = { [weak coordinator] in
            guard let coordinator, !coordinator.item.isSecret else { return [] }
            let line = coordinator.line
            let id = coordinator.item.id
            guard line.selectedIDs.contains(id) && line.selectedIDs.count > 1 else { return [] }
            return line.selectedItems.map { ($0.url, line.resolvedThumb(for: $0)) }
        }
        view.onTrash = { [weak coordinator] in
            guard let coordinator else { return }
            let line = coordinator.line
            let id = coordinator.item.id
            if coordinator.item.isSecret {
                line.discard(id)
            } else if line.selectedIDs.contains(id) && line.selectedIDs.count > 1 {
                line.trash(line.selectedItems.map(\.id))
            } else {
                line.trash(id)
            }
        }
        view.onDiscard = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.pressCorner(coordinator.item.id)
        }
        view.onPinCorner = { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.line.pressPinCorner(coordinator.item.id)
        }
        view.onLongPress = { [weak coordinator] in
            guard let coordinator, !coordinator.item.isSecret else { return }
            coordinator.line.markup(coordinator.item.id)
        }
        view.onForceClick = { [weak coordinator] in
            guard let coordinator, !coordinator.item.isSecret else { return }
            coordinator.line.quickLook(coordinator.item.id)
        }
        view.onPressChange = { [weak coordinator] pressed in
            guard let coordinator else { return }
            coordinator.line.pressedID = pressed ? coordinator.item.id : nil
        }
        view.onHoverChange = { [weak coordinator] hovering in
            coordinator?.onHoverChange(hovering)
        }
        view.onHoveredCornerChange = { [weak coordinator] hoveredCorner in
            coordinator?.onHoveredCornerChange(hoveredCorner)
        }
        view.menuProvider = { [weak view, weak coordinator] in
            guard let coordinator else { return NSMenu() }
            let item = coordinator.item
            let line = coordinator.line
            let id = item.id
            if item.isSecret {
                line.clearSelection()
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(id) })
                menu.addItem(.separator())
                menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                let all = ClosureMenuItem(L("Take everything down")) { line.clear() }
                all.isEnabled = line.liveCount > 0
                menu.addItem(all)
                return menu
            }
            if line.selectedIDs.contains(id) {
                return Self.selectionMenu(line.selectedItems, line: line, from: view)
            }
            line.clearSelection()
            let menu = NSMenu()
            // Items say themselves whether they can be used.
            menu.autoenablesItems = false
            menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(id) })
            menu.addItem(ClosureMenuItem(L("Copy Path")) { line.copyPath([id]) })
            menu.addItem(ClosureMenuItem(L("Open")) { line.openFile(id) })
            if let url = view?.url { menu.addItem(Self.openWithItem(url, id: id, line: line)) }
            if item.isText, Note.cached(item.url)?.link != nil {
                menu.addItem(ClosureMenuItem(L("Open Link")) { line.openLink(id) })
            }
            menu.addItem(ClosureMenuItem(L("Quick Look")) { line.quickLook(id) })
            if !item.isRecording && !item.isGenericFile {
                menu.addItem(ClosureMenuItem(L("Hold")) { line.onHold?(id) })
            }
            if !item.isRecording && !item.isText && !item.isGenericFile {
                menu.addItem(ClosureMenuItem(L("Markup")) { line.markup(id) })
            }
            menu.addItem(ClosureMenuItem(L("Show in Finder")) { line.reveal(id) })
            if let view, let url = view.url, let window = view.window {
                // Sending it away is a section of its own.
                menu.addItem(.separator())
                let card = window.convertToScreen(view.convert(view.bounds, to: nil))
                // Once the menu has closed, so the panel opens on its own.
                let share = ClosureMenuItem(L("Share…")) {
                    DispatchQueue.main.async { Share.shared.show(url, from: card) }
                }
                // The icon macOS uses for Share everywhere.
                share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
                menu.addItem(share)
                menu.addItem(.separator())
            }
            let currentItem = line.items.first(where: { $0.id == id })
            let kept = currentItem?.kept == true
            if !kept {
                menu.addItem(ClosureMenuItem(L("Pin")) { line.pin(id) })
            } else if currentItem?.byHand == false {
                menu.addItem(ClosureMenuItem(L("Unpin")) { line.unpin(id) })
            }
            let inInbox = line.trashesWhenTakenDown(id)
            menu.addItem(Self.saveToDesktopItem([id], line: line))
            menu.addItem(.separator())
            if kept {
                // A pinned photo never goes to the Trash from here. One hung
                // by hand comes down; one pinned from the line is unpinned above.
                if currentItem?.byHand == true {
                    menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                }
            } else if inInbox {
                menu.addItem(ClosureMenuItem(L("Discard")) { line.discard(id) })
            } else {
                menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                menu.addItem(ClosureMenuItem(L("Move to Trash")) { line.trash(id) })
            }
            let left = ClosureMenuItem(L("Take down everything to the left")) { line.takeDown(id, toTheLeft: true) }
            left.isEnabled = !line.neighbours(of: id, toTheLeft: true).isEmpty
            menu.addItem(left)
            let right = ClosureMenuItem(L("Take down everything to the right")) { line.takeDown(id, toTheLeft: false) }
            right.isEnabled = !line.neighbours(of: id, toTheLeft: false).isEmpty
            menu.addItem(right)
            // As in the menu bar, without going up there. Only here, for one
            // photo: a selection's menu acts on the selection alone.
            let all = ClosureMenuItem(L("Take everything down")) { line.clear() }
            all.isEnabled = line.liveCount > 0
            menu.addItem(all)
            return menu
        }
    }

    /// A menu captures the selection when it opens. New photos arriving
    /// while it is open cannot become part of an action by accident.
    private static func selectionMenu(_ photos: [Pegged], line: Line, from view: GrabView?) -> NSMenu {
        let ids = photos.map(\.id)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let count = NSMenuItem(title: String(format: L("%d selected"), photos.count), action: nil, keyEquivalent: "")
        count.isEnabled = false
        menu.addItem(count)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(ids) })
        menu.addItem(ClosureMenuItem(L("Copy Paths")) { line.copyPath(ids) })
        menu.addItem(ClosureMenuItem(L("Open")) { line.open(ids) })
        menu.addItem(ClosureMenuItem(L("Show in Finder")) { line.reveal(ids) })
        if let view, let window = view.window {
            let card = window.convertToScreen(view.convert(view.bounds, to: nil))
            menu.addItem(.separator())
            let share = ClosureMenuItem(L("Share…")) {
                DispatchQueue.main.async { Share.shared.show(photos.map(\.url), from: card) }
            }
            share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            menu.addItem(share)
        }
        menu.addItem(.separator())
        if photos.contains(where: { !$0.kept }) {
            menu.addItem(ClosureMenuItem(L("Pin")) { line.pin(ids) })
        }
        if photos.contains(where: { $0.kept && !$0.byHand }) {
            menu.addItem(ClosureMenuItem(L("Unpin")) { line.unpin(ids) })
        }
        menu.addItem(saveToDesktopItem(ids, line: line))
        menu.addItem(.separator())
        let inInbox = photos.allSatisfy { !$0.kept && line.trashesWhenTakenDown($0.id) }
        let discard = ClosureMenuItem(inInbox ? L("Discard") : L("Take down")) { line.discard(ids) }
        discard.isEnabled = line.canDiscard(ids)
        menu.addItem(discard)
        return menu
    }

    /// Open With, as Finder has it: the default app first, then every other
    /// app that opens the file, by name, and Other… for any app at all.
    /// Double click keeps opening in the default one.
    private static func openWithItem(_ url: URL, id: UUID, line: Line) -> NSMenuItem {
        let item = NSMenuItem(title: L("Open With"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let workspace = NSWorkspace.shared
        let standard = workspace.urlForApplication(toOpen: url)
        func entry(_ app: URL, isDefault: Bool) -> NSMenuItem {
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            let entry = ClosureMenuItem(isDefault ? String(format: L("%@ (default)"), name) : name) {
                line.open(id, with: app)
            }
            let icon = workspace.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            entry.image = icon
            return entry
        }
        if let standard { menu.addItem(entry(standard, isDefault: true)) }
        let others = workspace.urlsForApplications(toOpen: url)
            .filter { $0.standardizedFileURL != standard?.standardizedFileURL }
            .reduce(into: [URL]()) { list, app in
                // The same app installed twice shows once.
                let id = Bundle(url: app)?.bundleIdentifier
                if !list.contains(where: { Bundle(url: $0)?.bundleIdentifier == id }) { list.append(app) }
            }
            .sorted { FileManager.default.displayName(atPath: $0.path).localizedStandardCompare(FileManager.default.displayName(atPath: $1.path)) == .orderedAscending }
        if !others.isEmpty {
            menu.addItem(.separator())
            others.forEach { menu.addItem(entry($0, isDefault: false)) }
        }
        menu.addItem(.separator())
        // Once the menu has closed, so the panel opens on its own.
        menu.addItem(ClosureMenuItem(L("Other…")) {
            DispatchQueue.main.async {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.prompt = L("Open")
                NSApp.activate(ignoringOtherApps: true)
                if panel.runModal() == .OK, let app = panel.url { line.open(id, with: app) }
            }
        })
        item.submenu = menu
        return item
    }

    /// Keep the action discoverable for a single photo too, and explain
    /// why other source folders are not handled by this action.
    private static func saveToDesktopItem(_ ids: [UUID], line: Line) -> NSMenuItem {
        // Preserve the single-photo action, including a photo held in hand.
        let single = ids.count == 1 ? ids.first : nil
        let enabled = single.map { line.canSaveToDesktop($0) } ?? line.canSaveToDesktop(ids)
        let title = enabled ? L("Save to Desktop") : L("Save to Desktop (inbox or Desktop only)")
        let item = ClosureMenuItem(title) {
            if let single { line.saveToDesktop(single) } else { line.saveToDesktop(ids) }
        }
        item.isEnabled = enabled
        return item
    }
}

final class GrabView: NSView, NSDraggingSource {
    enum CornerButton: Equatable {
        case leading
        case trailing
    }

    static var isDragging = false
    /// A photo's menu is open. It reaches past the line, so the line waits.
    static var isShowingMenu = false

    var url: URL?
    /// A hidden password, which drags as its text into a field.
    var secret: (() -> String?)?
    private var draggingSecret = false
    var dragImage: NSImage?
    var dragImageProvider: (() -> NSImage?)?
    /// Every photo that drags along with this one, when it is selected with
    /// others. Empty for a drag of its own.
    var dragGroup: () -> [(URL, NSImage)] = { [] }
    /// Held in your hand: only its faded trace is on the line, and a click
    /// on it is all it answers, to bring the photo back.
    var isHeld = false
    var onHangBack: () -> Void = {}
    var onSelect: () -> Void = {}
    var onPlainPress: () -> Void = {}
    var onPlainClick: () -> Void = {}
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onDragStart: () -> Void = {}
    var onDragEnd: () -> Void = {}
    /// Test seam to intercept system `beginDraggingSession` in headless test runs.
    var externalDragSessionHandler: (([NSDraggingItem], NSEvent) -> Bool)?
    var canDragScroll: () -> Bool = { false }
    var isDragScrollActive: () -> Bool = { false }
    var isAnyDragScrolling: () -> Bool = { false }
    var isItemActive: () -> Bool = { true }
    var onDragScrollBegin: () -> Bool = { false }
    var onDragScrollUpdate: (CGFloat) -> Void = { _ in }
    var onDragScrollEnd: () -> Void = {}
    var onTrash: () -> Void = {}
    var onDiscard: () -> Void = {}
    var onPinCorner: () -> Void = {}
    var onLongPress: () -> Void = {}
    var onForceClick: () -> Void = {}
    var onPressChange: (Bool) -> Void = { _ in }
    var onHoverChange: (Bool) -> Void = { _ in }
    var onHoveredCornerChange: (CornerButton?) -> Void = { _ in }
    var hasLeadingCorner = true {
        didSet {
            guard hasLeadingCorner != oldValue else { return }
            revalidateHoveredCorner()
        }
    }
    var hasTrailingCorner = true {
        didSet {
            guard hasTrailingCorner != oldValue else { return }
            revalidateHoveredCorner()
        }
    }
    var menuProvider: () -> NSMenu = { NSMenu() }
    var isHitTestingEnabled = true {
        didSet {
            guard isHitTestingEnabled != oldValue else { return }
            updateTrackingAreas()
            window?.invalidateCursorRects(for: self)
        }
    }

    private static let activeHoverViews = NSHashTable<GrabView>.weakObjects()
    private static var hasAppliedPointingHandCursor = false
    private static var cursorReinforcementGeneration: UInt64 = 0
    private static var cursorReinforcementWorkItems: [UUID: DispatchWorkItem] = [:]
    private static let cursorReinforcementDelays: [TimeInterval] = [0.05, 0.2]
    private(set) static var pointingHandApplyCountForTesting = 0

    static var pendingCursorReinforcementCountForTesting: Int {
        cursorReinforcementWorkItems.count
    }

    private var effectiveHitTestingEnabled: Bool {
        isHitTestingEnabled && isItemActive()
    }

    private var isEligibleForActiveHover: Bool {
        guard isHovered, effectiveHitTestingEnabled, !isAnyDragScrolling() else { return false }
        if let window {
            return window.isVisible && !window.ignoresMouseEvents
        }
        return true
    }

    static var activeHoveredViewCount: Int {
        activeHoverViews.allObjects.filter(\.isEligibleForActiveHover).count
    }

    static var isPointingHandCursorActive: Bool {
        hasAppliedPointingHandCursor
    }

    static func resetHoverCursorStateForTesting() {
        for view in activeHoverViews.allObjects {
            view.isHovered = false
            view.hoveredCorner = nil
            view.lastNotifiedHovered = false
            view.lastNotifiedHoveredCorner = nil
        }
        activeHoverViews.removeAllObjects()
        isDragging = false
        isShowingMenu = false
        cancelCursorReinforcement()
        if hasAppliedPointingHandCursor || NSCursor.current == NSCursor.pointingHand {
            NSCursor.arrow.set()
        }
        hasAppliedPointingHandCursor = false
        pointingHandApplyCountForTesting = 0
    }

    private var downPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var startedDrag = false
    private var isDragScrolling = false
    private var holdTimer: Timer?
    private var didLongPress = false
    private var pressedCorner: CornerButton?
    private var hoverTrackingArea: NSTrackingArea?
    private(set) var isHovered = false
    private(set) var hoveredCorner: CornerButton?
    private var lastNotifiedHovered = false
    private var lastNotifiedHoveredCorner: CornerButton?

    /// How long you hold before Markup opens. Long enough not to fire on a
    /// slow click, short enough to feel deliberate.
    private static let holdDuration: TimeInterval = 0.45
    /// Minimum pointer travel before a click turns into a drag-scroll or external drag.
    static let dragThreshold: CGFloat = 7
    /// Dragging below the panel's bottom edge hands off to system file drag.
    private static let externalDragThresholdY: CGFloat = -12

    private func endDragScrollIfNeeded() {
        guard isDragScrolling else { return }
        isDragScrolling = false
        startedDrag = false
        downPoint = nil
        lastDragPoint = nil
        onDragScrollEnd()
        syncHover(atScreenPoint: NSEvent.mouseLocation)
    }

    private func updateActiveHoverRegistry() {
        if isEligibleForActiveHover {
            if !Self.activeHoverViews.contains(self) {
                Self.activeHoverViews.add(self)
            }
        } else {
            Self.activeHoverViews.remove(self)
        }
    }

    private static func pruneInactiveHoverViews() {
        for view in activeHoverViews.allObjects where !view.isEligibleForActiveHover {
            activeHoverViews.remove(view)
        }
    }

    private static func applyPointingHandCursor() {
        NSCursor.pointingHand.set()
        hasAppliedPointingHandCursor = true
        pointingHandApplyCountForTesting &+= 1
    }

    private static func cancelCursorReinforcement() {
        cursorReinforcementGeneration &+= 1
        for item in cursorReinforcementWorkItems.values {
            item.cancel()
        }
        cursorReinforcementWorkItems.removeAll()
    }

    private static func scheduleCursorReinforcement() {
        cancelCursorReinforcement()
        let generation = cursorReinforcementGeneration
        for delay in cursorReinforcementDelays {
            let token = UUID()
            let workItem = DispatchWorkItem {
                MainActor.assumeIsolated {
                    cursorReinforcementWorkItems.removeValue(forKey: token)
                    guard cursorReinforcementGeneration == generation else { return }
                    pruneInactiveHoverViews()
                    let hasHover = activeHoverViews.allObjects.contains(where: \.isEligibleForActiveHover)
                    if !hasHover || isDragging || isShowingMenu {
                        syncCursor()
                        return
                    }
                    guard !NSApp.isActive else { return }
                    applyPointingHandCursor()
                }
            }
            cursorReinforcementWorkItems[token] = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    static func syncCursor() {
        pruneInactiveHoverViews()
        let hasHover = activeHoverViews.allObjects.contains(where: \.isEligibleForActiveHover)
        if hasHover && !isDragging && !isShowingMenu {
            BackgroundCursor.enable()
            // While inactive, the foreground app can overwrite the WindowServer
            // cursor without updating NSCursor.current in our process.
            if !hasAppliedPointingHandCursor || NSCursor.current != NSCursor.pointingHand || !NSApp.isActive {
                applyPointingHandCursor()
            }
            if !NSApp.isActive {
                scheduleCursorReinforcement()
            } else {
                cancelCursorReinforcement()
            }
            return
        }
        cancelCursorReinforcement()
        if hasAppliedPointingHandCursor || NSCursor.current == NSCursor.pointingHand {
            NSCursor.arrow.set()
            hasAppliedPointingHandCursor = false
        }
    }

    private func deliverHoverCallbacksIfNeeded() {
        if lastNotifiedHovered != isHovered {
            lastNotifiedHovered = isHovered
            onHoverChange(isHovered)
        }
        if lastNotifiedHoveredCorner != hoveredCorner {
            lastNotifiedHoveredCorner = hoveredCorner
            onHoveredCornerChange(hoveredCorner)
        }
    }

    private func setHoverState(hovered: Bool, hoveredCorner: CornerButton?, deferStateUpdate: Bool = false, syncCursor: Bool = true) {
        let effectiveHovered = hovered && effectiveHitTestingEnabled
        let effectiveCorner: CornerButton?
        if effectiveHovered, let hoveredCorner, cornerRect(for: hoveredCorner) != nil {
            effectiveCorner = hoveredCorner
        } else {
            effectiveCorner = nil
        }
        let changed = isHovered != effectiveHovered || self.hoveredCorner != effectiveCorner
        isHovered = effectiveHovered
        self.hoveredCorner = effectiveCorner

        updateActiveHoverRegistry()
        if syncCursor && (changed || isEligibleForActiveHover) {
            Self.syncCursor()
        }

        guard changed else { return }
        if deferStateUpdate {
            DispatchQueue.main.async { [weak self] in
                self?.deliverHoverCallbacksIfNeeded()
            }
        } else {
            deliverHoverCallbacksIfNeeded()
        }
    }

    private func revalidateHoveredCorner() {
        guard let current = hoveredCorner else { return }
        let stillEnabled = (current == .leading && hasLeadingCorner) || (current == .trailing && hasTrailingCorner)
        if !stillEnabled {
            setHoverState(hovered: isHovered, hoveredCorner: nil, deferStateUpdate: window != nil)
        }
    }

    func clearHoverForRelayout() {
        pressedCorner = nil
        setHoverState(hovered: false, hoveredCorner: nil, deferStateUpdate: window != nil)
    }

    private func pointerLocationInBounds() -> NSPoint? {
        guard effectiveHitTestingEnabled,
              !isAnyDragScrolling(),
              let window,
              window.isVisible,
              !window.ignoresMouseEvents else { return nil }
        let screenPoint = NSEvent.mouseLocation
        guard window.frame.contains(screenPoint) else { return nil }
        let localPoint = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        return bounds.contains(localPoint) ? localPoint : nil
    }

    func syncHover(atScreenPoint screenPoint: NSPoint, syncCursor: Bool = true) {
        guard effectiveHitTestingEnabled,
              !isAnyDragScrolling(),
              let window,
              window.isVisible,
              !window.ignoresMouseEvents else {
            setHoverState(hovered: false, hoveredCorner: nil, syncCursor: syncCursor)
            return
        }
        let localPoint = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let inside = bounds.contains(localPoint)
        setHoverState(hovered: inside, hoveredCorner: inside ? cornerButton(at: localPoint) : nil, syncCursor: syncCursor)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        effectiveHitTestingEnabled ? super.hitTest(point) : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if effectiveHitTestingEnabled && !isAnyDragScrolling() {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        Self.syncCursor()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
            self.hoverTrackingArea = nil
        }
        guard effectiveHitTestingEnabled, window != nil else {
            setHoverState(hovered: false, hoveredCorner: nil, deferStateUpdate: true)
            return
        }
        var options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .cursorUpdate,
            .activeAlways,
            .inVisibleRect,
        ]
        if let localPoint = pointerLocationInBounds() {
            options.insert(.assumeInside)
            setHoverState(hovered: true, hoveredCorner: cornerButton(at: localPoint), deferStateUpdate: true)
        } else {
            setHoverState(hovered: false, hoveredCorner: nil, deferStateUpdate: true)
        }
        let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard effectiveHitTestingEnabled, !isAnyDragScrolling() else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        setHoverState(hovered: true, hoveredCorner: cornerButton(at: localPoint))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard effectiveHitTestingEnabled, !isAnyDragScrolling() else {
            if isHovered || hoveredCorner != nil {
                setHoverState(hovered: false, hoveredCorner: nil)
            }
            return
        }
        let localPoint = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(localPoint)
        setHoverState(hovered: inside, hoveredCorner: inside ? cornerButton(at: localPoint) : nil)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoverState(hovered: false, hoveredCorner: nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            endPress()
            endDragScrollIfNeeded()
            setHoverState(hovered: false, hoveredCorner: nil, deferStateUpdate: true)
        } else {
            updateTrackingAreas()
            window?.invalidateCursorRects(for: self)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Corner action hit size drawn at the top leading/trailing corners of the card.
    /// Handled here because this view sits on top of the SwiftUI card.
    static let crossHitSize: CGFloat = 26

    func cornerRect(for button: CornerButton) -> NSRect? {
        let enabled: Bool
        switch button {
        case .leading: enabled = hasLeadingCorner
        case .trailing: enabled = hasTrailingCorner
        }
        guard enabled, bounds.width > 0, bounds.height > 0 else { return nil }
        let maxHitWidth = (hasLeadingCorner && hasTrailingCorner)
            ? bounds.width / 2
            : bounds.width
        let width = min(Self.crossHitSize, maxHitWidth)
        let height = min(Self.crossHitSize, bounds.height)
        guard width > 0, height > 0 else { return nil }
        let x: CGFloat = button == .leading ? 0 : bounds.width - width
        let y: CGFloat = isFlipped ? 0 : bounds.height - height
        return NSRect(x: x, y: y, width: width, height: height)
    }

    func cornerButton(at point: NSPoint) -> CornerButton? {
        guard bounds.contains(point) else { return nil }
        if let leading = cornerRect(for: .leading), leading.contains(point) {
            return .leading
        }
        if let trailing = cornerRect(for: .trailing), trailing.contains(point) {
            return .trailing
        }
        return nil
    }

    func isInCross(point: NSPoint) -> Bool {
        cornerButton(at: point) == .leading
    }

    override func mouseDown(with event: NSEvent) {
        endDragScrollIfNeeded()
        pressedCorner = nil
        guard effectiveHitTestingEnabled else {
            downPoint = nil
            endPress()
            return
        }
        if event.modifierFlags.contains(.shift) {
            downPoint = nil
            endPress()
            if !isHeld { onSelect() }
            return
        }
        onPlainPress()
        if isHeld {
            downPoint = nil
            onHangBack()
            return
        }
        let localPoint = convert(event.locationInWindow, from: nil)
        if let corner = cornerButton(at: localPoint) {
            downPoint = nil
            pressedCorner = corner
            return
        }
        if event.clickCount == 2 {
            downPoint = nil
            onDoubleClick()
            return
        }
        if event.clickCount > 2 {
            downPoint = nil
            endPress()
            return
        }
        downPoint = event.locationInWindow
        lastDragPoint = nil
        startedDrag = false
        didLongPress = false
        onPressChange(true)
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.downPoint != nil, !self.startedDrag else { return }
                self.didLongPress = true
                self.onPressChange(false)
                self.onLongPress()
            }
        }
    }

    /// A force click on a trackpad opens Quick Look, as it does in Finder.
    /// It counts instead of the click and of a long press.
    override func pressureChange(with event: NSEvent) {
        guard event.stage == 2, downPoint != nil, !startedDrag, !didLongPress else { return }
        didLongPress = true
        endPress()
        onForceClick()
    }

    private func endPress() {
        holdTimer?.invalidate()
        holdTimer = nil
        onPressChange(false)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        if isDragScrolling {
            guard isDragScrollActive() else {
                isDragScrolling = false
                startedDrag = false
                downPoint = nil
                lastDragPoint = nil
                syncHover(atScreenPoint: NSEvent.mouseLocation)
                return
            }
            let prev = lastDragPoint ?? p
            lastDragPoint = p
            onDragScrollUpdate(p.x - prev.x)
            return
        }

        guard let start = downPoint, !startedDrag, url != nil || secret != nil else { return }
        let dx = p.x - start.x
        let dy = p.y - start.y
        guard hypot(dx, dy) > Self.dragThreshold, !didLongPress else { return }
        startedDrag = true
        endPress()
        if p.y >= Self.externalDragThresholdY, abs(dx) >= abs(dy), canDragScroll(), onDragScrollBegin() {
            isDragScrolling = true
            lastDragPoint = p
            onDragScrollUpdate(dx)
            setHoverState(hovered: false, hoveredCorner: nil)
            return
        }
        startExternalDrag(with: event)
    }

    private func startExternalDrag(with event: NSEvent) {
        if let secret, let text = secret() {
            dragSecret(text, event: event)
            return
        }
        guard let url else {
            GrabView.isDragging = false
            startedDrag = false
            downPoint = nil
            return
        }

        let group = dragGroup()
        ShareableDragProvider.begin()
        let items: [NSDraggingItem]
        if group.count > 1 {
            // A small pile, each with its own picture, set off a little.
            let base = imageFrame()
            items = group.enumerated().map { n, member in
                let item = NSDraggingItem(pasteboardWriter: Self.dragWriter(for: member.0))
                item.setDraggingFrame(base.offsetBy(dx: CGFloat(n) * 6, dy: CGFloat(-n) * 6), contents: member.1)
                return item
            }
        } else {
            let item = NSDraggingItem(pasteboardWriter: Self.dragWriter(for: url))
            let img = dragImageProvider?() ?? dragImage
            item.setDraggingFrame(imageFrame(for: img), contents: img)
            items = [item]
        }
        if externalDragSessionHandler?(items, event) == true {
            GrabView.isDragging = true
            GrabView.syncCursor()
            onDragStart()
            return
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        if items.count > 1 { session.draggingFormation = .pile }
        // Released where nothing accepts it: it flies back to the line.
        session.animatesToStartingPositionsOnCancelOrFail = true
        GrabView.isDragging = true
        GrabView.syncCursor()
        onDragStart()
    }

    /// A password drags as its text, to drop straight into a password field.
    /// The text is handed over only when dropped, and never to Finder or the
    /// Desktop, which would keep it in a file. It stays on the line after.
    private func dragSecret(_ text: String, event: NSEvent) {
        let entry = NSPasteboardItem()
        let provider = SecretDragProvider(text)
        entry.setDataProvider(provider, forTypes: [.string])
        entry.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        entry.setData(Data(), forType: selfCopyType)
        let item = NSDraggingItem(pasteboardWriter: entry)
        item.setDraggingFrame(imageFrame(), contents: dragImage)
        draggingSecret = true
        if externalDragSessionHandler?([item], event) == true {
            GrabView.isDragging = true
            GrabView.syncCursor()
            onDragStart()
            return
        }
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        objc_setAssociatedObject(session, &SecretDragProvider.key, provider, .OBJC_ASSOCIATION_RETAIN)
        GrabView.isDragging = true
        GrabView.syncCursor()
        onDragStart()
    }

    /// A photo drags as its file. A note drags as its words for apps, styled
    /// when it has a style, and as its file for Finder.
    private static func dragWriter(for url: URL) -> NSPasteboardWriting {
        guard isText(url) else { return ShareableDragProvider.writer(for: url) }
        let item = NSPasteboardItem()
        if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url),
           let rich = NSAttributedString(rtf: data, documentAttributes: nil) {
            item.setString(rich.string, forType: .string)
            item.setData(data, forType: .rtf)
        } else if let data = try? Data(contentsOf: url) {
            item.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
        item.setString(url.absoluteString, forType: .fileURL)
        return item
    }

    override func mouseUp(with event: NSEvent) {
        endPress()
        if isDragScrolling {
            isDragScrolling = false
            startedDrag = false
            downPoint = nil
            lastDragPoint = nil
            didLongPress = false
            onDragScrollEnd()
            syncHover(atScreenPoint: NSEvent.mouseLocation)
            return
        }
        if let corner = pressedCorner {
            pressedCorner = nil
            downPoint = nil
            let localPoint = convert(event.locationInWindow, from: nil)
            if effectiveHitTestingEnabled, cornerButton(at: localPoint) == corner {
                switch corner {
                case .leading:
                    onDiscard()
                    if !effectiveHitTestingEnabled {
                        setHoverState(hovered: false, hoveredCorner: nil)
                    }
                case .trailing:
                    onPinCorner()
                }
            }
            return
        }
        if effectiveHitTestingEnabled, downPoint != nil && !startedDrag && !didLongPress && event.clickCount == 1 {
            onPlainClick()
            onClick()
        }
        downPoint = nil
        lastDragPoint = nil
        startedDrag = false
        didLongPress = false
    }

    override func rightMouseDown(with event: NSEvent) {
        guard effectiveHitTestingEnabled, !isHeld else { return }
        if isDragScrolling {
            endDragScrollIfNeeded()
            return
        }
        endPress()
        // The menu runs until it closes, and the line stays down meanwhile.
        GrabView.isShowingMenu = true
        GrabView.syncCursor()
        NSMenu.popUpContextMenu(menuProvider(), with: event, for: self)
        GrabView.isShowingMenu = false
        syncHover(atScreenPoint: NSEvent.mouseLocation)
    }

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Apps pick copy. Finder picks move, so a folder or the Desktop keeps
        // the file. Delete is what lets the Dock's Trash accept it.
        // A password only ever copies: nothing to move, nothing to trash.
        if draggingSecret { return context == .outsideApplication ? .copy : [] }
        return context == .outsideApplication ? [.copy, .move, .delete] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        GrabView.isDragging = false
        startedDrag = false
        downPoint = nil
        log.notice("Drag ended with operation \(operation.rawValue, privacy: .public)")
        if draggingSecret {
            draggingSecret = false
            onDragEnd()
            syncHover(atScreenPoint: NSEvent.mouseLocation)
            return
        }
        // Dropped on the Trash: macOS only tells us, we move the file.
        if operation.contains(.delete) {
            onDragEnd()
            onTrash()
            syncHover(atScreenPoint: NSEvent.mouseLocation)
            return
        }
        onDragEnd()
        syncHover(atScreenPoint: NSEvent.mouseLocation)
        // Finder finishes a move a moment later. Check again then, so a photo
        // saved into a folder leaves the line.
        if operation.contains(.move) {
            let done = onDragEnd
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done() }
        }
    }

    /// The drag preview keeps the photo's aspect ratio inside the card.
    private func imageFrame(for image: NSImage? = nil) -> NSRect {
        guard let size = (image ?? dragImage)?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }
}

/// A HEIC photo drags as the copy any app can open, as it copies, decided
/// only when it is dropped. Dropped on Finder or the Desktop it is the photo
/// itself, which moves there to be kept, as any other; on the Trash it is
/// Tendedero that trashes the photo.
final class ShareableDragProvider: NSObject, NSPasteboardItemDataProvider {
    private static var live: [ShareableDragProvider] = []
    private let url: URL
    private let place: URL

    private init(_ url: URL, place: URL) {
        self.url = url
        self.place = place
    }

    /// A new drag: the last one's copies go.
    @MainActor static func begin() {
        live = []
        try? FileManager.default.removeItem(at: Line.shareableCopies("Dragged"))
    }

    @MainActor static func writer(for url: URL) -> NSPasteboardWriting {
        guard isHEIC(url) else { return url as NSURL }
        let place = Line.shareableCopies("Dragged").appendingPathComponent("\(live.count)", isDirectory: true)
        let provider = ShareableDragProvider(url, place: place)
        live.append(provider)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.fileURL])
        return item
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .fileURL else { return }
        let file = SecretDragProvider.overFinder() ? url : Line.shareable(url, in: place)
        item.setString(file.absoluteString, forType: .fileURL)
    }
}

/// Hands a dragged password over when it is dropped, unless it is dropped
/// on Finder or the Desktop, where it would end up in a text clipping file.
final class SecretDragProvider: NSObject, NSPasteboardItemDataProvider {
    nonisolated(unsafe) static var key = 0
    private let text: String
    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .string, !Self.overFinder() else { return }
        item.setString(text, forType: .string)
    }

    /// Whether the topmost window under the pointer is Finder's: a folder's
    /// window or the Desktop. Owner names need no permission to read.
    static func overFinder() -> Bool {
        let mouse = NSEvent.mouseLocation
        let top = NSScreen.screens.map(\.frame.maxY).max() ?? 0
        let point = CGPoint(x: mouse.x, y: top - mouse.y)
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        for window in windows {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0).contains(point),
                  (window[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0,
                  let owner = window[kCGWindowOwnerName as String] as? String,
                  owner != "Tendedero" else { continue }
            // The drag image and the menu bar sit above everything; skip them.
            if owner == "Window Server" || owner == "Dock" && (window[kCGWindowLayer as String] as? Int ?? 0) > 0 { continue }
            return owner == "Finder"
        }
        return false
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}
