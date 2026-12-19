import AppKit
import ServiceManagement

extension AppDelegate {
    static func title(of area: RevealArea) -> String {
        switch area {
        case .middle: return L("Middle of the menu bar")
        case .smallMiddle: return L("Small middle")
        case .whole: return L("Whole menu bar")
        case .topLeft: return L("Top left corner")
        case .topRight: return L("Top right corner")
        case .icon: return L("Tendedero icon only")
        case .custom: return L("Custom…")
        }
    }

    /// Keep on line's own number, from 1 to 100: a field with arrows, as in
    /// any dialog that asks for a number. Starts from the number in use.
    func askKeep() {
        let alert = NSAlert()
        alert.messageText = L("Keep on line")
        alert.informativeText = L("How many photos the line keeps, from 1 to 100.")
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage { alert.icon = icon }

        let range = Line.keepRange
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)
        let field = NSTextField(frame: NSRect(x: 0, y: 2, width: 60, height: 22))
        field.formatter = formatter
        field.alignment = .right
        field.integerValue = Line.keepOnLine ?? 25
        let stepper = NSStepper(frame: NSRect(x: 64, y: 0, width: 19, height: 26))
        stepper.minValue = Double(range.lowerBound)
        stepper.maxValue = Double(range.upperBound)
        stepper.integerValue = field.integerValue
        stepper.valueWraps = false
        // The arrows and the field follow each other.
        let link = StepperLink(field: field, stepper: stepper)
        stepper.target = link
        stepper.action = #selector(StepperLink.stepped)
        field.delegate = link
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 84, height: 26))
        box.addSubview(field)
        box.addSubview(stepper)
        alert.accessoryView = box
        alert.window.initialFirstResponder = field

        // In front, so the field takes the keys.
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        withExtendedLifetime(link) {}
        // An empty field, or one the formatter refused, changes nothing.
        guard answer == .alertFirstButtonReturn, let number = field.objectValue as? NSNumber else { return }
        setKeep(min(max(number.intValue, range.lowerBound), range.upperBound))
    }

    /// For how long: days, hours and minutes, each with arrows, carrying
    /// over as on a clock. Up to 30 days.
    func askKeepTime() {
        let alert = NSAlert()
        alert.messageText = L("For how long")
        alert.informativeText = L("How long a photo stays on the line, up to 30 days.")
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage { alert.icon = icon }

        let picker = DurationPicker(minutes: Line.keepMinutes ?? 24 * 60, range: Line.keepMinutesRange)
        alert.accessoryView = picker.view
        alert.window.initialFirstResponder = picker.firstField

        // In front, so the fields take the keys.
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        guard answer == .alertFirstButtonReturn else { return }
        // A field still being typed in counts too.
        setKeepMinutes(picker.commit())
    }

    /// A menu item's title with a value greyed out at its right, where a
    /// menu shows an item's keys. Wider when both would not fit.
    private func greyedRight(_ title: String, _ value: String) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
            + (value as NSString).size(withAttributes: [.font: font]).width + 32
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: max(190, ceil(width)))]
        let text = NSMutableAttributedString(string: title + "\t", attributes: [.font: font, .paragraphStyle: style])
        text.append(NSAttributedString(string: value, attributes: [.font: font, .paragraphStyle: style,
                                                                   .foregroundColor: NSColor.secondaryLabelColor]))
        return text
    }

    func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        let menu = NSMenu()
        // Items say themselves whether they can be used, like Take everything
        // down on an empty line.
        menu.autoenablesItems = false
        menu.delegate = self
        statusMenu = menu

        // Keep statusItem.menu nil so AppKit invokes button.action on left click;
        // right clicks are intercepted by statusRightClickMonitor.
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp])
        }
        installStatusRightClickMonitor()
    }

    private func installStatusRightClickMonitor() {
        guard statusRightClickMonitor == nil else { return }
        statusRightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            let shouldConsume = MainActor.assumeIsolated {
                guard let self,
                      let button = self.statusItem?.button,
                      let statusWindow = button.window,
                      self.statusMenu != nil
                else { return false }
                let point = button.convert(event.locationInWindow, from: nil)
                guard StatusItemClickPolicy.shouldHandleRightClick(
                    windowMatches: event.window === statusWindow,
                    point: point,
                    buttonBounds: button.bounds
                ) else { return false }
                self.showStatusMenu(from: button)
                return true
            }
            return shouldConsume ? nil : event
        }
    }

    @objc func statusItemClicked(_ sender: Any?) {
        switch StatusItemClickPolicy.leftClickAction(for: NSApp.currentEvent) {
        case .openSettings:
            suppressLineInMenuBar()
            openSettingsWindow()
        case .openMenu:
            if let button = statusItem?.button {
                showStatusMenu(from: button)
            }
        }
    }

    func showStatusMenu(from button: NSStatusBarButton) {
        // Ensure the line tucks away before the tracking loop runs, without
        // relying on monitor registration order when rightMouseDown is consumed.
        suppressLineInMenuBar()
        let menuEdge = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        statusMenu?.popUp(positioning: nil, at: NSPoint(x: 0, y: menuEdge), in: button)
    }

    func removeStatusMonitors() {
        stopMouseTracking()
        if let statusRightClickMonitor {
            NSEvent.removeMonitor(statusRightClickMonitor)
            self.statusRightClickMonitor = nil
        }
        for monitor in clickMonitors {
            NSEvent.removeMonitor(monitor)
        }
        clickMonitors.removeAll()
    }

    /// The shirt fills in while copied images are hung, so it shows at a
    /// glance that the clipboard is being watched. It is dimmed while the
    /// line is empty, so resting in the menu bar and seeing nothing come down
    /// does not look broken.
    func refreshStatusIconForUpdates() {
        updateStatusIcon()
    }

    func updateStatusIcon() {
        let on = ClipboardWatcher.isEnabled
        let count = line.liveCount
        let description = on ? L("Tendedero, hanging copied images") : "Tendedero"
        let state = count == 0 ? L("The line is empty") : String(format: L("%d on the line"), count)
        applyUpdateStatusPresentation(
            symbolName: on ? "tshirt.fill" : "tshirt",
            description: description,
            state: state,
            lineCount: count
        )
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        prependUpdateMenuItemIfNeeded(to: menu)

        let toggleItem = ClosureMenuItem(isRevealed ? L("Hide line") : L("Show line")) { [weak self] in
            guard let self else { return }
            // Hide line hides, even a line that came down by itself.
            if self.isRevealed {
                self.setRevealed(false)
                self.tuckedByHand = true
            } else {
                self.toggle()
            }
        }
        if let equiv = Shortcut.current?.menuKeyEquivalent {
            toggleItem.keyEquivalent = equiv.key
            toggleItem.keyEquivalentModifierMask = equiv.modifiers
        }
        menu.addItem(toggleItem)

        // Once down, the line stays while something hangs on it. Turned on,
        // it comes down at once.
        let keepDownItem = ClosureMenuItem(L("Keep the line down")) { [weak self] in
            guard let self else { return }
            Self.keepsDown.toggle()
            self.tuckedByHand = false
            self.keepDownCheckedAt = .distantPast
            if Self.keepsDown { self.comeBackIfKeptDown(now: Date()) }
            self.syncMouseTracking()
            self.settingsDidChange()
        }
        keepDownItem.state = Self.keepsDown ? .on : .off
        menu.addItem(keepDownItem)

        let searchItem = ClosureMenuItem(L("Search the line")) { [weak self] in self?.startSearch() }
        if let equiv = Shortcut.search?.menuKeyEquivalent {
            searchItem.keyEquivalent = equiv.key
            searchItem.keyEquivalentModifierMask = equiv.modifiers
        }
        searchItem.isEnabled = line.liveCount > 0
        menu.addItem(searchItem)

        let clearItem = ClosureMenuItem(L("Take everything down")) { [weak self] in
            self?.line.clear()
        }
        if let equiv = Shortcut.clear?.menuKeyEquivalent {
            clearItem.keyEquivalent = equiv.key
            clearItem.keyEquivalentModifierMask = equiv.modifiers
        }
        clearItem.isEnabled = line.liveCount > 0
        menu.addItem(clearItem)

        let putBackItem = ClosureMenuItem(L("Put back"), key: "z") { [weak self] in
            self?.putBack()
        }
        putBackItem.isEnabled = line.canPutBack
        menu.addItem(putBackItem)

        if !Held.heldIDs.isEmpty {
            menu.addItem(ClosureMenuItem(L("Hang everything back")) { Held.hangEverythingBack() })
        }

        // Where screenshots and other images come from, together.
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Screenshots")))
        let handling = Inbox.isEnabled && !inboxUnavailable
        let inbox = ClosureMenuItem(L("Handle screenshots")) { [weak self] in
            self?.setInbox(!handling)
        }
        inbox.state = handling ? .on : .off
        inbox.toolTip = L("Screenshots hang instantly and skip the Desktop")
        menu.addItem(inbox)

        // Where screenshots are saved. Pictures/Tendedero, the hidden folder
        // only for whoever already had it, or a folder of your own.
        let locationItem = NSMenuItem(title: L("Screenshot location"), action: nil, keyEquivalent: "")
        let locations = NSMenu()
        let fm = FileManager.default
        let pictures = fm.displayName(atPath: Inbox.defaultFolder.deletingLastPathComponent().path)
        let ownItem = ClosureMenuItem("\(pictures) › Tendedero") { [weak self] in
            self?.setScreenshotFolder(nil)
        }
        ownItem.state = Inbox.folder.standardizedFileURL == Inbox.defaultFolder.standardizedFileURL ? .on : .off
        ownItem.toolTip = Inbox.defaultFolder.path
        locations.addItem(ownItem)
        if Inbox.folder.standardizedFileURL == Inbox.privateFolder.standardizedFileURL {
            let hidden = NSMenuItem(title: L("Tendedero’s hidden folder"), action: nil, keyEquivalent: "")
            hidden.state = .on
            hidden.toolTip = Inbox.privateFolder.path
            locations.addItem(hidden)
        }
        if let custom = Inbox.customFolder {
            let selected = NSMenuItem(title: fm.displayName(atPath: custom.path), action: nil, keyEquivalent: "")
            selected.state = .on
            selected.toolTip = custom.path
            locations.addItem(selected)
        }
        locations.addItem(.separator())
        locations.addItem(ClosureMenuItem(L("Choose Folder…")) { [weak self] in self?.chooseScreenshotFolder() })
        locationItem.submenu = locations
        menu.addItem(locationItem)

        menu.addItem(ClosureMenuItem(L("Open screenshots folder")) { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.watcher.folder)
        })

        let folderItem = NSMenuItem(title: L("Also watch folders"), action: nil, keyEquivalent: "")
        let folderMenu = NSMenu()
        folderMenu.autoenablesItems = false
        let folders = Self.extraFolders
        // Each folder is ticked: a click stops watching it, as with any
        // ticked item. Holding Option turns it into Show in Finder.
        for folder in folders {
            let name = FileManager.default.displayName(atPath: folder.path)
            let item = ClosureMenuItem(name) { [weak self] in
                AppDelegate.extraFolders.removeAll { $0.standardizedFileURL == folder.standardizedFileURL }
                self?.startWatcher()
            }
            item.state = .on
            folderMenu.addItem(item)
            let reveal = ClosureMenuItem(String(format: L("Show “%@” in Finder"), name)) {
                NSWorkspace.shared.open(folder)
            }
            reveal.isAlternate = true
            reveal.keyEquivalentModifierMask = .option
            folderMenu.addItem(reveal)
        }
        if !folders.isEmpty { folderMenu.addItem(.separator()) }
        let add = ClosureMenuItem(L("Add Folder…")) { [weak self] in self?.chooseExtraFolder() }
        add.isEnabled = folders.count < Self.maxExtraFolders
        folderMenu.addItem(add)
        folderItem.submenu = folderMenu
        menu.addItem(folderItem)

        let copyItem = ClosureMenuItem(L("Copy each screenshot")) { [weak self] in
            AppDelegate.copiesScreenshots.toggle()
            self?.settingsDidChange()
        }
        copyItem.state = Self.copiesScreenshots ? .on : .off
        copyItem.toolTip = L("Each new screenshot goes to the clipboard as it hangs")
        menu.addItem(copyItem)

        // What you copy, in a section of its own: each kind is its own choice.
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Hang what you copy")))
        let kinds: [(String, String, ReferenceWritableKeyPath<ClipboardWatcher.Type, Bool>)] = [
            (L("Images"), L("Images you copy hang on the line too"), \.imagesEnabled),
            (L("Text"), L("Text you copy hangs on the line too"), \.textEnabled),
            (L("Links"), L("Links you copy hang on the line too"), \.linksEnabled),
        ]
        for (title, tip, key) in kinds {
            let item = ClosureMenuItem(title) { [weak self] in
                ClipboardWatcher.self[keyPath: key].toggle()
                self?.refreshClipboardWatcher()
            }
            item.state = ClipboardWatcher.self[keyPath: key] ? .on : .off
            item.toolTip = tip
            menu.addItem(item)
        }
        // Passwords from a password manager, hidden, for a short while.
        let passwordsItem = NSMenuItem(title: L("Passwords"), action: nil, keyEquivalent: "")
        let passwords = NSMenu()
        let off = ClosureMenuItem(L("Off")) { [weak self] in
            ClipboardWatcher.passwordSeconds = 0
            self?.refreshClipboardWatcher()
        }
        off.state = ClipboardWatcher.passwordSeconds == 0 ? .on : .off
        passwords.addItem(off)
        passwords.addItem(.separator())
        passwords.addItem(.sectionHeader(title: L("Keep hidden on the line for")))
        for seconds in ClipboardWatcher.passwordChoices {
            let item = ClosureMenuItem(Line.duration(seconds: seconds)) { [weak self] in
                ClipboardWatcher.passwordSeconds = seconds
                self?.refreshClipboardWatcher()
            }
            item.state = ClipboardWatcher.passwordSeconds == seconds ? .on : .off
            passwords.addItem(item)
        }
        passwordsItem.submenu = passwords
        passwordsItem.toolTip = L("Passwords you copy from a password manager hang hidden, and only for a moment")
        menu.addItem(passwordsItem)
        menu.addItem(.separator())

        let bringDown = NSMenuItem(title: L("Bring the line down"), action: nil, keyEquivalent: "")
        let options = NSMenu()
        // When it comes down: something new, then the pointer.
        let peek = ClosureMenuItem(L("When something new hangs")) { [weak self] in
            AppDelegate.peeksAtNew.toggle()
            self?.settingsDidChange()
        }
        peek.state = Self.peeksAtNew ? .on : .off
        options.addItem(peek)

        // Resting the pointer: where in the menu bar, lit up on the bar itself
        // while the menu is open, and how long. Nowhere turns it off.
        let rests = NSMenuItem(title: L("When the pointer rests in the menu bar"), action: nil, keyEquivalent: "")
        rests.state = Self.opensFromMenuBar ? .on : .off
        let pointer = NSMenu()
        pointer.autoenablesItems = false
        pointer.delegate = AreaMenuPreview.shared
        let current = RevealArea.current
        let on = Self.opensFromMenuBar
        pointer.addItem(.sectionHeader(title: L("Area")))
        for area in RevealArea.fixed {
            let item = ClosureMenuItem(Self.title(of: area)) { [weak self] in
                RevealArea.current = area
                AppDelegate.opensFromMenuBar = true
                self?.settingsDidChange()
            }
            item.state = on && area == current ? .on : .off
            item.representedObject = AreaMenuPreview.Box(area)
            pointer.addItem(item)
        }
        let nowhere = ClosureMenuItem(L("Nowhere (shortcut only)")) { [weak self] in
            AppDelegate.opensFromMenuBar = false
            self?.settingsDidChange()
        }
        nowhere.state = on ? .off : .on
        nowhere.representedObject = AreaMenuPreview.nowhere
        pointer.addItem(nowhere)
        // An area of your own, drawn over the menu bar, as Keep on line asks
        // for its own number: ticked while in use, and opened again to change it.
        let drawn = RevealArea.drawn
        let customItem = ClosureMenuItem(L("Custom…")) { [weak self] in self?.drawArea() }
        customItem.state = { if on, case .custom = current { return .on } else { return .off } }()
        if let drawn { customItem.representedObject = AreaMenuPreview.Box(drawn) }
        pointer.addItem(customItem)
        // For any area, and only where there is a notch.
        if NSScreen.screens.contains(where: { Self.notch(of: $0) != nil }) {
            pointer.addItem(.separator())
            let notchItem = ClosureMenuItem(L("Leave out the notch")) { [weak self] in
                RevealArea.leavesOutNotch.toggle()
                self?.settingsDidChange()
            }
            notchItem.state = RevealArea.leavesOutNotch ? .on : .off
            notchItem.isEnabled = on
            // Hovered, it shows the area in use without the notch.
            notchItem.representedObject = AreaMenuPreview.Box(current, leavingOutNotch: true)
            pointer.addItem(notchItem)
        }
        pointer.addItem(.separator())
        pointer.addItem(.sectionHeader(title: L("Delay")))
        for (delay, title) in zip(RevealArea.delays, [L("Short wait"), L("Medium wait"), L("Long wait"), L("Very long wait")]) {
            let item = ClosureMenuItem(title) { [weak self] in
                RevealArea.delay = delay
                self?.settingsDidChange()
            }
            item.state = delay == RevealArea.delay ? .on : .off
            item.isEnabled = on
            pointer.addItem(item)
        }
        rests.submenu = pointer
        options.addItem(rests)

        // Where it may come down, after when.
        options.addItem(.separator())
        let fullScreen = ClosureMenuItem(L("Over full screen apps")) { [weak self] in
            FullScreen.showLineOver.toggle()
            self?.refresh()
            self?.settingsDidChange()
        }
        fullScreen.state = FullScreen.showLineOver ? .on : .off
        options.addItem(fullScreen)
        // Set on the desktop you are on; the shortcut still works everywhere.
        let oneDesktop = ClosureMenuItem(L("Only on this desktop")) { [weak self] in
            if OneDesktop.chosen != nil {
                OneDesktop.chosen = nil
            } else if let screen = LinePanel.screenUnderPointer() {
                OneDesktop.chosen = OneDesktop.current(on: screen)
            }
            self?.refresh()
            self?.settingsDidChange()
        }
        oneDesktop.state = OneDesktop.chosen != nil ? .on : .off
        options.addItem(oneDesktop)
        bringDown.submenu = options
        menu.addItem(bringDown)

        let keepItem = NSMenuItem(title: L("Keep on line"), action: nil, keyEquivalent: "")
        let keeps = NSMenu()
        let fit = ClosureMenuItem(L("As many as fit")) { [weak self] in self?.setKeep(nil) }
        fit.state = Line.keepOnLine == nil ? .on : .off
        keeps.addItem(fit)
        // Any number from 1 to 100, typed in a small dialog.
        // Once the menu has closed, so the dialog opens on its own.
        let custom = ClosureMenuItem(L("Custom…")) { [weak self] in DispatchQueue.main.async { self?.askKeep() } }
        custom.state = Line.keepOnLine != nil ? .on : .off
        // The number in use, greyed out at the right of the item, where a
        // menu shows an item's keys.
        if let n = Line.keepOnLine {
            custom.attributedTitle = greyedRight(L("Custom…"), String(format: L("%d photos"), n))
        }
        keeps.addItem(custom)
        // How long a photo stays: always, or a time in days, hours and
        // minutes, greyed out at the right like the number above.
        keeps.addItem(.separator())
        keeps.addItem(.sectionHeader(title: L("For how long")))
        let always = ClosureMenuItem(L("Always")) { [weak self] in self?.setKeepMinutes(nil) }
        always.state = Line.keepMinutes == nil ? .on : .off
        keeps.addItem(always)
        let customTime = ClosureMenuItem(L("Custom…")) { [weak self] in DispatchQueue.main.async { self?.askKeepTime() } }
        customTime.state = Line.keepMinutes != nil ? .on : .off
        if let minutes = Line.keepMinutes {
            customTime.attributedTitle = greyedRight(L("Custom…"), Line.duration(minutes: minutes))
        }
        keeps.addItem(customTime)
        // What happens to the oldest photo once the line is full.
        keeps.addItem(.separator())
        keeps.addItem(.sectionHeader(title: L("When the line is full")))
        for (trashes, title) in [(false, L("Leave the oldest in its folder")), (true, L("Move the oldest to the Trash"))] {
            let item = ClosureMenuItem(title) { [weak self] in
                Line.trashesOverflow = trashes
                self?.settingsDidChange()
            }
            item.state = Line.trashesOverflow == trashes ? .on : .off
            keeps.addItem(item)
        }
        keepItem.submenu = keeps
        menu.addItem(keepItem)

        let sizeItem = NSMenuItem(title: L("Size"), action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        for (size, title) in [(Layout.Size.small, L("Small")), (.medium, L("Medium")), (.large, L("Large"))] {
            let item = ClosureMenuItem(title) { [weak self] in self?.setSize(size) }
            item.state = Layout.size == size ? .on : .off
            sizes.addItem(item)
        }
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)

        let zoomItem = ClosureMenuItem(L("Zoom on hover")) { [weak self] in
            Zoom.isEnabled.toggle()
            if !Zoom.isEnabled { self?.zoom.hide() }
            self?.settingsDidChange()
        }
        zoomItem.state = Zoom.isEnabled ? .on : .off
        menu.addItem(zoomItem)

        let shortcutItem = NSMenuItem(title: L("Shortcut"), action: nil, keyEquivalent: "")
        let shortcuts = NSMenu()
        // One for showing the line, one for searching it and one for taking
        // everything down; clicking Change Shortcut… opens the Settings pane.
        let shortcutKinds: [(String, Shortcut?)] = [
            (L("Show line"), Shortcut.current),
            (L("Search the line"), Shortcut.search),
            (L("Take everything down"), Shortcut.clear),
        ]
        for (i, kind) in shortcutKinds.enumerated() {
            if i > 0 { shortcuts.addItem(.separator()) }
            shortcuts.addItem(.sectionHeader(title: kind.0))
            let current = NSMenuItem(title: kind.1?.display ?? L("None"), action: nil, keyEquivalent: "")
            current.isEnabled = false
            shortcuts.addItem(current)
            shortcuts.addItem(ClosureMenuItem(L("Change Shortcut…")) { [weak self] in
                self?.openSettingsWindow(section: .shortcuts)
            })
        }
        shortcutItem.submenu = shortcuts
        menu.addItem(shortcutItem)

        menu.addItem(.separator())

        let sound = ClosureMenuItem(L("Sounds")) { [weak self] in
            guard let self else { return }
            self.line.soundOn.toggle()
            self.settingsDidChange()
        }
        sound.state = line.soundOn ? .on : .off
        menu.addItem(sound)

        let login = ClosureMenuItem(L("Open at login")) { [weak self] in
            AppDelegate.toggleLaunchAtLogin()
            self?.settingsDidChange()
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Settings…"), key: ",") { [weak self] in
            self?.openSettingsWindow()
        })

        menu.addItem(ClosureMenuItem(L("Check for Updates…")) { [weak self] in
            self?.openAboutAndCheckForUpdates()
        })

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Quit Tendedero"), key: "q") {
            NSApp.terminate(nil)
        })
    }

    static func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Could not change the login setting")
            alert.informativeText = L("Move Tendedero to the Applications folder and try again.")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

/// Keeps a number field and its arrows showing the same number.
final class StepperLink: NSObject, NSTextFieldDelegate {
    private let field: NSTextField
    private let stepper: NSStepper

    init(field: NSTextField, stepper: NSStepper) {
        self.field = field
        self.stepper = stepper
    }

    @objc func stepped() { field.integerValue = stepper.integerValue }

    func controlTextDidChange(_ notification: Notification) {
        stepper.integerValue = field.integerValue
    }
}

/// Days, hours and minutes, each a field with arrows. Past 59 minutes or 23
/// hours the next one up takes 1, and below 0 it gives 1, as on a clock; a
/// number typed past them, 90 minutes, is carried the same way.
@MainActor
final class DurationPicker: NSObject, NSTextFieldDelegate {
    let view: NSView
    var firstField: NSTextField { fields[0] }
    private var fields: [NSTextField] = []
    private var steppers: [NSStepper] = []
    private let range: ClosedRange<Int>
    /// Minutes in a day, an hour and a minute.
    private static let units = [24 * 60, 60, 1]

    init(minutes: Int, range: ClosedRange<Int>) {
        self.range = range
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        view = stack
        super.init()
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = 0
        formatter.maximum = 99_999
        // One step past each end, so the arrows can carry or borrow.
        let limits = [range.upperBound / Self.units[0], 23, 59]
        for (i, label) in [L("days"), L("hours"), L("minutes")].enumerated() {
            let field = NSTextField()
            field.formatter = formatter
            field.alignment = .right
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 44).isActive = true
            let stepper = NSStepper()
            stepper.minValue = -1
            stepper.maxValue = Double(limits[i] + 1)
            stepper.valueWraps = false
            stepper.target = self
            stepper.action = #selector(stepped(_:))
            let name = NSTextField(labelWithString: label)
            fields.append(field)
            steppers.append(stepper)
            stack.addArrangedSubview(field)
            stack.addArrangedSubview(stepper)
            stack.addArrangedSubview(name)
            if i < 2 { stack.setCustomSpacing(14, after: name) }
        }
        set(minutes)
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
    }

    @objc private func stepped(_ stepper: NSStepper) {
        guard let i = steppers.firstIndex(of: stepper) else { return }
        var parts = fields.map(\.integerValue)
        parts[i] = stepper.integerValue
        set(total(parts))
    }

    func controlTextDidEndEditing(_ notification: Notification) { commit() }

    /// The time as typed, carried over, in minutes.
    @discardableResult
    func commit() -> Int {
        set(total(fields.map(\.integerValue)))
    }

    private func total(_ parts: [Int]) -> Int {
        zip(parts, Self.units).map(*).reduce(0, +)
    }

    @discardableResult
    private func set(_ minutes: Int) -> Int {
        let minutes = min(max(minutes, range.lowerBound), range.upperBound)
        let parts = [minutes / Self.units[0], minutes % Self.units[0] / 60, minutes % 60]
        for i in 0..<3 {
            fields[i].integerValue = parts[i]
            steppers[i].integerValue = parts[i]
        }
        return minutes
    }
}
