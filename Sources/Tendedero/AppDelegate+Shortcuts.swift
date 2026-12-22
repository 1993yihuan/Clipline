import AppKit
import Carbon
import Quartz

extension AppDelegate {
    // MARK: Keys over a photo

    var canHoldPhotoKeys: Bool {
        isRevealed && searchBar?.isShown != true && !GrabView.isShowingMenu && !Share.shared.isOpen
    }

    private func clearHotKeys(_ keys: inout [HotKey]) {
        keys.forEach { $0.invalidate() }
        keys = []
    }

    func releaseTransientLineHotKeys() {
        holdPutBackKey(false)
        holdPhotoKeys(over: nil)
        holdSelectionKeys(false)
        holdKeyboard(false)
    }

    func releaseAllHotKeys() {
        releaseTransientLineHotKeys()
        hotKey?.invalidate()
        hotKey = nil
        searchHotKey?.invalidate()
        searchHotKey = nil
        clearHotKey?.invalidate()
        clearHotKey = nil
        doubleTapMonitor.update(bindings: [:])
    }

    /// Delete and Space while the pointer rests on a photo: Delete does what
    /// its corner button does, Space takes a quick look, as in Finder. Like
    /// ⌘Z, they are borrowed as hot keys only then, so every other app keeps
    /// them.
    func holdPhotoKeys(over id: UUID?) {
        let id = canHoldPhotoKeys
            ? id.flatMap { id in line.items.first { $0.id == id && !$0.held }?.id }
            : nil
        guard id != photoKeysFor || (id == nil && !photoKeys.isEmpty) else { return }
        photoKeysFor = id
        clearHotKeys(&photoKeys)
        guard let id else { return }
        photoKeys = [
            HotKey(Shortcut(keyCode: kVK_Delete, modifiers: [], key: "\u{8}")) { [weak self] in
                guard let self else { return }
                guard self.canHoldPhotoKeys, self.photoKeysFor == id else {
                    self.holdPhotoKeys(over: nil)
                    return
                }
                let ids = self.line.selectedItems.map(\.id)
                if ids.isEmpty { self.line.pressCorner(id) } else { self.line.discard(ids) }
            },
            HotKey(Shortcut(keyCode: kVK_Space, modifiers: [], key: " ")) { [weak self] in
                guard let self else { return }
                guard self.canHoldPhotoKeys, self.photoKeysFor == id else {
                    self.holdPhotoKeys(over: nil)
                    return
                }
                self.quickLookToggle(id)
            },
        ].compactMap { $0 }
    }

    /// Like Delete and undo, these belong to the line only while the
    /// pointer is over it. Selection never takes focus from another app.
    func holdSelectionKeys(_ hold: Bool) {
        let hold = hold && canHoldPhotoKeys && !line.selectedIDs.isEmpty
        guard hold != selectionKeysHeld else {
            if !hold && !selectionKeys.isEmpty { clearHotKeys(&selectionKeys) }
            return
        }
        selectionKeysHeld = hold
        clearHotKeys(&selectionKeys)
        guard hold else { return }
        selectionKeys = [
            // With the keyboard on the line, its own Escape does this first.
            keyboardHasLine ? nil : HotKey(Shortcut(keyCode: kVK_Escape, modifiers: [], key: "\u{1b}")) { [weak self] in
                guard let self else { return }
                guard self.canHoldPhotoKeys, !self.line.selectedIDs.isEmpty else {
                    self.holdSelectionKeys(false)
                    return
                }
                self.line.clearSelection()
            },
            HotKey(Shortcut(keyCode: kVK_ANSI_C, modifiers: [.command], key: "c")) { [weak self] in
                guard let self else { return }
                guard self.canHoldPhotoKeys, !self.line.selectedIDs.isEmpty else {
                    self.holdSelectionKeys(false)
                    return
                }
                self.line.copy(self.line.selectedItems.map(\.id))
            },
        ].compactMap { $0 }
    }

    // MARK: Choosing with the keyboard

    /// Brought down with the shortcut or from the menu, the line takes the
    /// arrows, Command and a number, Return and Escape. They go back when it
    /// goes up, when you click in or switch to another app, when you type
    /// anything else, or after a few seconds without them: brought down
    /// only to look, it never keeps the arrows from the app you go back to.
    /// Down by itself, for a capture or the pointer, it takes none of them.
    func holdKeyboard(_ hold: Bool) {
        let hold = hold && canHoldPhotoKeys
        guard hold != keyboardHasLine else {
            if !hold && !keyboardKeys.isEmpty { clearHotKeys(&keyboardKeys) }
            return
        }
        // The selection's Escape steps aside, or comes back; the pointer
        // takes it again on the next tick.
        clearHotKeys(&selectionKeys)
        selectionKeysHeld = false
        keyboardHasLine = hold
        clearHotKeys(&keyboardKeys)
        guard hold else {
            line.clearHighlight()
            if let monitor = keyboardClickMonitor { NSEvent.removeMonitor(monitor) }
            keyboardClickMonitor = nil
            return
        }
        keyboardUsedAt = Date()
        keyboardClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdKeyboard(false) }
        }
        func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags = [], _ action: @escaping (AppDelegate) -> Void) -> HotKey? {
            HotKey(Shortcut(keyCode: code, modifiers: modifiers, key: "")) { [weak self] in
                guard let self else { return }
                guard self.canHoldPhotoKeys else {
                    self.holdKeyboard(false)
                    return
                }
                self.keyboardUsedAt = Date()
                action(self)
            }
        }
        var keys: [HotKey?] = [
            key(kVK_LeftArrow) { $0.line.moveHighlight(by: -1) },
            key(kVK_RightArrow) { $0.line.moveHighlight(by: 1) },
            // The highlighted photo, or with none yet the newest, as the
            // first result in Spotlight.
            key(kVK_Return) { $0.copyAndTuck($0.line.highlighted ?? $0.line.numbered(1)) },
            key(kVK_Escape) { delegate in
                if !delegate.line.selectedIDs.isEmpty { delegate.line.clearSelection(); return }
                delegate.setRevealed(false)
                delegate.tuckedByHand = true
            },
        ]
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, code) in digits.enumerated() {
            keys.append(key(code, .command) { $0.copyAndTuck($0.line.numbered(i + 1)) })
        }
        keyboardKeys = keys.compactMap { $0 }
    }

    /// Each tick: Command shows the numbers, and the
    /// keys go back once they are left alone or something else is typed.
    func watchKeyboard(now: Date) {
        guard keyboardHasLine else { return }
        guard canHoldPhotoKeys else {
            holdKeyboard(false)
            return
        }
        let sinceOurs = now.timeIntervalSince(keyboardUsedAt)
        // Read from the session, which needs no permission: a key pressed
        // after the last of ours was typed into another app.
        let sinceAnyKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        // A key of ours is counted here a moment before its action stamps
        // it, so a key is judged only once that moment has passed.
        let typedElsewhere = sinceAnyKey > 0.2 && sinceAnyKey < sinceOurs - 0.3
        if sinceOurs > Self.keyboardIdle || typedElsewhere {
            holdKeyboard(false)
            return
        }
        // NSEvent's copy only follows the events this app receives, and
        // the keyboard is another app's.
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let command = flags.contains(.maskCommand)
            && flags.isDisjoint(with: [.maskAlternate, .maskControl, .maskShift])
        if line.showsNumbers != command { line.showsNumbers = command }
        // Holding Command to read the numbers is using them too.
        if command { keyboardUsedAt = now }
    }

    /// Copied, and the line goes back up, as after Return in a search.
    private func copyAndTuck(_ id: UUID?) {
        guard let id else { NSSound.beep(); return }
        line.copy(id)
        tuckAfterCopy()
    }

    /// Up a moment after a copy from the keyboard, so its Copied shows
    /// first. The keys go back at once; the shortcut in between keeps the
    /// line down. A line kept down stays down: only the search ends.
    func tuckAfterCopy() {
        holdKeyboard(false)
        tuckToken += 1
        let token = tuckToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.tuckToken == token else { return }
            let keptDown = Self.keepsDown && self.line.liveCount > 0
            if self.searchBar?.isShown == true { self.endSearch(tuckAway: !keptDown); return }
            guard self.isRevealed else { return }
            if keptDown {
                // Down as Keep the line down holds it, not as the shortcut did.
                self.pinned = false
                return
            }
            self.setRevealed(false)
            self.tuckedByHand = true
        }
    }

    /// The photo whose card is under the pointer, if any.
    func photo(under mouse: NSPoint) -> UUID? {
        let local = panel.convertPoint(fromScreen: mouse)
        let flipped = CGPoint(x: local.x, y: panel.frame.height - local.y)
        return line.hitRects.first { $0.value.contains(flipped) }?.key
    }

    /// Space opens Quick Look, and closes it again if it is already open.
    private func quickLookToggle(_ id: UUID) {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        } else {
            line.quickLook(id)
        }
    }

    // MARK: Putting back

    /// Key events delivered to Tendedero itself also need a route to undo,
    /// such as after a menu activates it. The global hot key covers other
    /// apps; this consumes only a local key in the same narrow undo scope.
    func watchPutBackKey() {
        putBackMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.putBackKey != nil,
                  self.canHoldPhotoKeys,
                  Int(event.keyCode) == Shortcut.putBack.keyCode,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return event }
            self.putBack()
            return nil
        }
    }

    func keepUndoAtPointer() {
        guard canHoldPhotoKeys else { return }
        undoAnchor = (NSEvent.mouseLocation, NSWorkspace.shared.frontmostApplication?.processIdentifier)
        holdPutBackKey(true)
    }

    /// A context menu can end below the photo band. Keep that spot part of
    /// the undo interaction until the pointer moves, another app is chosen,
    /// or a new click starts something else. Other apps keep their own undo.
    func isAtUndoAnchor(_ point: NSPoint) -> Bool {
        guard let anchor = undoAnchor else { return false }
        guard line.canPutBack,
              abs(point.x - anchor.point.x) <= 12, abs(point.y - anchor.point.y) <= 12,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == anchor.application else {
            releaseUndoAnchor()
            return false
        }
        return true
    }

    func releaseUndoAnchor() {
        guard undoAnchor != nil else { return }
        undoAnchor = nil
        holdPutBackKey(false)
        itemsChanged()
    }

    func holdPutBackKey(_ hold: Bool) {
        guard hold && canHoldPhotoKeys && line.canPutBack else {
            putBackKey?.invalidate()
            putBackKey = nil
            putBackKeyRefused = false
            return
        }
        guard putBackKey == nil, !putBackKeyRefused else { return }
        putBackKey = HotKey(Shortcut.putBack) { [weak self] in
            guard let self else { return }
            guard self.canHoldPhotoKeys else {
                self.holdPutBackKey(false)
                return
            }
            self.putBack()
        }
        putBackKeyRefused = putBackKey == nil
    }

    /// From the menu the line is usually up, so it comes down for a moment
    /// to show the photos going back.
    func putBack() {
        if !isRevealed {
            panel.placeOnScreen()
            updateCapacity()
            wanted = true
            refresh()
            reveal(peekFor: 2.5)
        }
        line.putBack()
    }

    // MARK: Shortcut

    private func action(for slot: ShortcutSlot) -> () -> Void {
        switch slot {
        case .show: return { [weak self] in self?.toggle() }
        case .search: return { [weak self] in self?.startSearch() }
        case .clear: return { [weak self] in self?.line.clear() }
        }
    }

    func registerGlobalShortcuts() {
        hotKey = nil
        searchHotKey = nil
        clearHotKey = nil
        guard !isRecordingShortcuts else {
            doubleTapMonitor.update(bindings: [:])
            return
        }

        var tapBindings: [TapModifier: () -> Void] = [:]
        for slot in ShortcutSlot.allCases {
            guard let shortcut = Shortcut.shortcut(for: slot) else { continue }
            let slotAction = action(for: slot)
            switch shortcut {
            case .combination(let combo):
                let registered = HotKey(combo, action: slotAction)
                switch slot {
                case .show: hotKey = registered
                case .search: searchHotKey = registered
                case .clear: clearHotKey = registered
                }
            case .doubleTap(let tap):
                // First slot wins if external defaults somehow contain duplicates.
                if tapBindings[tap] == nil {
                    tapBindings[tap] = slotAction
                }
            }
        }
        doubleTapMonitor.update(bindings: tapBindings)
    }

    func setShortcutRecordingActive(_ active: Bool) {
        guard isRecordingShortcuts != active else { return }
        isRecordingShortcuts = active
        registerGlobalShortcuts()
    }

    func applyShortcut(_ shortcut: Shortcut?, for slot: ShortcutSlot) -> ShortcutUpdateResult {
        if let shortcut {
            if let conflicting = Shortcut.conflictingSlot(for: shortcut, assigningTo: slot) {
                return .rejected(String(format: L("Already used by “%@”."), conflicting.title))
            }
            if case .combination(let combo) = shortcut {
                if let reason = combo.reservedReason {
                    return .rejected(reason)
                }
                let unchangedCombination = Shortcut.shortcut(for: slot)?.combination?.matchesTrigger(combo) ?? false
                if !unchangedCombination {
                    if !isRecordingShortcuts {
                        switch slot {
                        case .show: hotKey = nil
                        case .search: searchHotKey = nil
                        case .clear: clearHotKey = nil
                        }
                    }
                    let status = HotKey.probeRegistration(of: combo)
                    if status != noErr {
                        if !isRecordingShortcuts {
                            registerGlobalShortcuts()
                        }
                        return .rejected(L("Could not register this shortcut because it is already used by another app."))
                    }
                }
            }
        }

        Shortcut.set(shortcut, for: slot)
        if !isRecordingShortcuts {
            registerGlobalShortcuts()
        }
        return .applied
    }
}
