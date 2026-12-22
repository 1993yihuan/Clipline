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
