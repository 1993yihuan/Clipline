import AppKit

extension AppDelegate {
    struct MotionGate: Equatable {
        let isDragging: Bool
        let isShowingMenu: Bool
        let pressedID: UUID?
        let draggingID: UUID?
        let isDragScrolling: Bool
        let heldCount: Int
    }

    /// The line comes down on that screen for a moment, then tucks away.
    /// Without a screen, it uses the one under the pointer.
    func comeDown(on screen: NSScreen?) {
        panel.placeOnScreen(screen)
        updateCapacity()
        wanted = true
        refresh()
        if Self.peeksAtNew { reveal(peekFor: 2.5) }
    }

    func fly(_ id: UUID, from: CGRect) {
        guard isPresent, isRevealed, !Self.reducesMotion, CaptureFlight.flightsInProgress < 2,
              let screen = panel.screen,
              let to = cardFrame(for: id),
              let idx = line.itemIndexByID[id], idx < line.items.count else {
            line.land(id)
            return
        }
        let item = line.items[idx]
        // Sharp enough while it starts out at the captured size, which a
        // full Retina screen would otherwise take at full resolution.
        let pixels = min(1500, max(400, Int(max(from.width, from.height) * screen.backingScaleFactor)))
        let isTextItem = item.isText
        let paperRadius = Frame.radius(for: item)
        if let readyCG = item.thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let flight = CaptureFlight.fly(image: readyCG, from: from, to: to, tilt: CGFloat(item.tilt), pinned: item.kept, paperRadius: paperRadius, footerHeight: Frame.timestampFooterHeight(for: item), on: screen) { [weak self] in
                self?.line.land(id)
            }
            let token = flight.flightToken
            if Int(max(readyCG.width, readyCG.height)) < pixels {
                let url = item.url
                if isTextItem {
                    Task { @MainActor [weak flight] in
                        await Task.yield()
                        guard let flight, flight.isActive, flight.flightToken == token else { return }
                        if let hiRes = noteCard(url, maxPixels: pixels)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            flight.updateImage(hiRes, token: token)
                        }
                    }
                } else {
                    Task { @MainActor [weak flight] in
                        let hiRes = await Task.detached(priority: .userInitiated) {
                            makeThumbnail(url, maxPixels: pixels)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                        }.value
                        if let hiRes { flight?.updateImage(hiRes, token: token) }
                    }
                }
            }
            return
        }
        let url = item.url, tilt = CGFloat(item.tilt), pinned = item.kept
        Task { @MainActor [weak self] in
            let cg: CGImage?
            if isTextItem {
                await Task.yield()
                cg = noteCard(url, maxPixels: pixels)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            } else {
                cg = await Task.detached(priority: .userInitiated) {
                    makeThumbnail(url, maxPixels: pixels)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                }.value
            }
            guard let self else { return }
            guard let cg, self.isPresent, self.isRevealed,
                  let currentScreen = self.panel.screen,
                  let currentTo = self.cardFrame(for: id) else {
                self.line.land(id)
                return
            }
            CaptureFlight.fly(image: cg, from: from, to: currentTo, tilt: tilt, pinned: pinned, paperRadius: paperRadius, footerHeight: Frame.timestampFooterHeight(for: item), on: currentScreen) { [weak self] in
                self?.line.land(id)
            }
        }
    }

    /// A discarded card falls over the whole screen, from where it hangs.
    /// Reduce motion in Accessibility settings: photos land and leave
    /// without flying across the screen or falling down it.
    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Card 3D tilt and breeze stop whenever macOS Reduce Motion is on or the
    /// user turns off the in-app card motion preference.
    static var isCardMotionDisabled: Bool { reducesMotion || !CardMotionPreference.isEnabled }

    func fall(_ item: Pegged) {
        guard isPresent, isRevealed, !item.flying, !Self.reducesMotion, let screen = panel.screen,
              let card = cardFrame(for: item.id),
              let image = line.resolvedThumb(for: item).cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        CaptureFlight.fall(image: image, card: card, tilt: CGFloat(item.tilt), pinned: item.kept, paperRadius: Frame.radius(for: item), footerHeight: Frame.timestampFooterHeight(for: item), on: screen)
    }

    /// Where a card will hang, in screen coordinates, using the same layout
    /// as the line view.
    func cardFrame(for id: UUID) -> CGRect? {
        let activeItems = line.isSearching ? line.shown : line.items
        guard let index = activeItems.firstIndex(where: { $0.id == id }) else { return nil }
        let width = panel.frame.width
        let pinned = line.isSearching ? 0 : line.pinnedLead
        let scroll = line.isSearching ? 0 : line.scroll
        let x = Layout.x(index: index, count: activeItems.count, width: width,
                         visible: line.visibleCount, scroll: scroll, pinned: pinned)
        let viewTop = Layout.ropeY(x: x, width: width) - Layout.pinAbove
        let cardTop = viewTop + PeggedView.cardOffsetBelowTop
        let size = PeggedView.cardSize(for: activeItems[index])
        return CGRect(x: panel.frame.minX + x - size.width / 2,
                      y: panel.frame.maxY - cardTop - size.height,
                      width: size.width, height: size.height)
    }

    /// Decides whether the panel is ordered in at all: something to show,
    /// and no full screen app on that screen unless you asked for the line.
    func refresh() {
        // Opened on purpose, with the shortcut or the menu, it comes down on
        // any desktop and over full screen apps too.
        let screen = panel.screen ?? LinePanel.screenUnderPointer()
        let blocked = !openedOnPurpose
            && (screen.map { FullScreen.blocksLine(on: $0) || OneDesktop.blocksLine(on: $0) } ?? false)
        if wanted && !blocked {
            present()
        } else {
            dismiss()
        }
        // The cursor is watched while there is a line, even tucked away,
        // to notice it pushing against the top edge.
        syncMouseTracking()
    }

    private func present() {
        guard !isPresent else { return }
        isPresent = true
        panel.alphaValue = 1
        // The window itself only comes in while the line is down; see setRevealed.
        if isRevealed { panel.orderFrontRegardless() }
    }

    private func dismiss() {
        guard isPresent else { return }
        isPresent = false
        setRevealed(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.isPresent else { return }
            self.panel.orderOut(nil)
        }
    }

    /// The line is one window on every Space. After a long time running,
    /// macOS can leave it bound to a single Space, where ordering it in does
    /// nothing on the others while captures keep arriving (#80). Quitting and
    /// opening the app again fixes it because the window is new, so do the
    /// same here: a fresh window with the same contents, in the same place.
    func keepOnActiveSpace() {
        guard isPresent, isRevealed, panel.isVisible, !panel.isOnActiveSpace else { return }
        log.notice("The line was not on the active Space; making its window again")
        let old = panel!
        let content = old.contentView
        old.contentView = NSView()
        old.orderOut(nil)
        let fresh = LinePanel(content: content ?? NSView())
        configurePanel(fresh)
        fresh.setFrame(old.frame, display: false)
        fresh.ignoresMouseEvents = old.ignoresMouseEvents
        fresh.alphaValue = old.alphaValue
        panel = fresh
        fresh.orderFrontRegardless()
    }

    func reveal(pinned: Bool = false, peekFor seconds: TimeInterval = 0) {
        guard isPresent else { return }
        if pinned { self.pinned = true }
        if seconds > 0 { peekUntil = Date().addingTimeInterval(seconds) }
        awaySince = nil
        setRevealed(true)
    }

    var isLineCurrentlyRevealed: Bool { isRevealed }

    func setRevealed(_ on: Bool) {
        guard on != isRevealed else { return }
        isRevealed = on
        if on { tuckedByHand = false }
        line.revealed = on
        lastTickMouse = nil
        lastTickHitVersion = .max
        lastTickShownVersion = .max
        hoverSyncUntil = .distantPast
        lastTickInRevealTransition = on
        lastTickCanScroll = line.canScroll
        // It always comes down showing the newest.
        if on { line.scroll = 0 }
        // Tucked away, the line leaves no window behind: an invisible strip
        // over the top of the screen would still sit above other apps for
        // anything that checks what is on top, like screen automation.
        if on {
            if isPresent {
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in self?.keepOnActiveSpace() }
            }
            updateMousePassThrough(NSEvent.mouseLocation)
        } else {
            panel.resetRevealFallbackClick()
            panel.resetGapDrag()
            line.endDragScroll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, !self.isRevealed else { return }
                self.panel.orderOut(nil)
            }
        }
        if !on {
            motionState.reset()
            lastMotionGate = nil
            // Tucked away by any means, a search under way ends with it.
            if searchBar?.isShown == true { endSearch(tuckAway: false) }
            zoom.hide()
            undoAnchor = nil
            isExternalDropActive = false
            line.dropZone = nil
            externalDropMouseUpWork?.cancel()
            externalDropMouseUpWork = nil
            holdPutBackKey(false)
            line.clearSelection()
            holdSelectionKeys(false)
            holdKeyboard(false)
            pinned = false
            peekUntil = .distantPast
            panel.ignoresMouseEvents = true
            panel.syncGrabViewHovers(atScreenPoint: NSEvent.mouseLocation)
            // Opened on purpose lasts until the line tucks away, however that
            // happens: an empty line then goes, as with the shortcut, and over
            // a full screen app the line goes too.
            if keepOpen || openedOnPurpose {
                keepOpen = false
                openedOnPurpose = false
                if line.liveCount == 0 { wanted = false }
                refresh()
            }
        }
        syncMouseTracking()
        if !on {
            updateCoordinator.handleLineVisibilityDidChange()
        }
    }

    @objc func toggle() {
        tuckToken += 1
        if isRevealed && !keyboardHasLine && searchBar?.isShown != true {
            // In view without the keys: down by itself for a capture or the
            // pointer, or the keys went back while it stayed. The shortcut
            // keeps it and hands it the keyboard; pressed again, it goes up.
            keepOpen = true
            openedOnPurpose = true
            pinned = true
            holdKeyboard(true)
        } else if isRevealed {
            setRevealed(false)
            tuckedByHand = true
        } else {
            keepOpen = true
            wanted = true
            openedOnPurpose = true
            panel.placeOnScreen()
            updateCapacity()
            refresh()
            reveal(pinned: true)
            holdKeyboard(true)
        }
    }

    func syncMouseTracking() {
        guard wanted else {
            stopMouseTracking()
            return
        }
        installMouseMoveMonitors()
        if isRevealed {
            stopKeepDownTimer()
            ensureMouseTimer()
        } else {
            if Self.keepsDown && !tuckedByHand && line.liveCount > 0 {
                ensureKeepDownTimer()
            } else {
                stopKeepDownTimer()
            }
            if hotZoneSince != nil {
                ensureMouseTimer()
            } else {
                stopMouseTimerOnly()
            }
        }
    }

    private func ensureMouseTimer() {
        guard mouseTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
    }

    private func stopMouseTimerOnly() {
        mouseTimer?.invalidate()
        mouseTimer = nil
    }

    private func ensureKeepDownTimer() {
        guard keepDownTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.comeBackIfKeptDown(now: Date())
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        keepDownTimer = timer
    }

    private func stopKeepDownTimer() {
        keepDownTimer?.invalidate()
        keepDownTimer = nil
    }

    private func installMouseMoveMonitors() {
        guard mouseMoveMonitors.isEmpty else { return }
        let handler: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseMoved() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) {
            mouseMoveMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { e in handler(e); return e }) {
            mouseMoveMonitors.append(local)
        }
    }

    private func removeMouseMoveMonitors() {
        for monitor in mouseMoveMonitors {
            NSEvent.removeMonitor(monitor)
        }
        mouseMoveMonitors.removeAll()
    }

    private func handleMouseMoved() {
        if isRevealed {
            handleRevealedMouseMove()
        } else {
            handleHiddenMouseMove()
        }
    }

    func handleRevealedMouseMove(at mouse: NSPoint = NSEvent.mouseLocation) {
        guard wanted, isRevealed, panel != nil, !GrabView.isDragging, !line.isDragScrolling else { return }
        updateMousePassThrough(mouse)
    }

    private func handleHiddenMouseMove() {
        guard wanted, !isRevealed else { return }
        if !menuBarSuppressed && (line.liveCount == 0 || !Self.opensFromMenuBar || AreaEditor.isOpen) {
            return
        }
        let mouse = NSEvent.mouseLocation
        let screenUnderPointer = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        if menuBarSuppressed {
            let inMenuBar = screenUnderPointer.map { NSMouseInRect(mouse, Self.menuBarBand(of: $0), false) } ?? false
            if !inMenuBar { menuBarSuppressed = false }
        }
        guard line.liveCount > 0, Self.opensFromMenuBar, !menuBarSuppressed, !AreaEditor.isOpen,
              let screen = screenUnderPointer,
              revealRects(RevealArea.current, on: screen).contains(where: { NSMouseInRect(mouse, $0, false) }) else {
            return
        }
        if hotZoneSince == nil {
            hotZoneAnchor = mouse
            hotZoneSince = Date()
        }
        ensureMouseTimer()
    }

    func stopMouseTracking() {
        stopMouseTimerOnly()
        stopKeepDownTimer()
        removeMouseMoveMonitors()
        hotZoneSince = nil
        hotZoneAnchor = nil
        motionState.reset()
        lastMotionGate = nil
        lastTickMouse = nil
        lastTickHitVersion = .max
        lastTickShownVersion = .max
        hoverSyncUntil = .distantPast
        panel?.ignoresMouseEvents = true
        panel?.syncGrabViewHovers(atScreenPoint: NSEvent.mouseLocation)
        holdPutBackKey(false)
        holdPhotoKeys(over: nil)
        holdSelectionKeys(false)
    }

    /// How long the cursor rests against the top edge before the line comes
    /// down. Short enough to feel instant, long enough that a quick trip to
    /// the menu bar does not trigger it.
    /// The menu bar strip at the top of a screen. With an auto-hiding menu
    /// bar the visible frame reaches the top, so the system thickness is used.
    static func menuBarBand(of screen: NSScreen) -> NSRect {
        let key = ObjectIdentifier(screen)
        if let cached = menuBarBandCache[key] {
            return cached
        }
        var h = screen.frame.maxY - screen.visibleFrame.maxY
        if h < 1 { h = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top) }
        let rect = NSRect(x: screen.frame.minX, y: screen.frame.maxY - h, width: screen.frame.width, height: h)
        menuBarBandCache[key] = rect
        return rect
    }

    /// Whether Mission Control is open. There is no API for it, but while it
    /// is, the system's WindowManager covers each screen with a window on
    /// level 19, which it has at no other time. Owner, level and size need no
    /// permission to read, unlike window titles. Asked only when the line is
    /// about to come down and, twice a second, while it is down.
    static var missionControlIsOpen: Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Both its shield over the screen, on level 19, and its row of
        // desktops along the top, on level 14: Stage Manager and the other
        // things WindowManager draws do not show the two together.
        func shows(level: Int, minHeight: CGFloat) -> Bool {
            windows.contains { window in
                guard window[kCGWindowOwnerName as String] as? String == "WindowManager",
                      window[kCGWindowLayer as String] as? Int == level,
                      let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
                return (bounds["Width"] ?? 0) >= 400 && (bounds["Height"] ?? 0) >= minHeight
            }
        }
        return shows(level: 19, minHeight: 300) && shows(level: 14, minHeight: 40)
    }

    /// The camera housing, on screens that have one. Never part of the area.
    static func notch(of screen: NSScreen) -> NSRect? {
        let key = ObjectIdentifier(screen)
        if let cached = notchCache[key] {
            return cached
        }
        guard var left = screen.auxiliaryTopLeftArea, var right = screen.auxiliaryTopRightArea else {
            notchCache[key] = .some(nil)
            return nil
        }
        // Given relative to the screen on some systems, in global coordinates
        // on others. The area left of the notch starts at the screen's left edge.
        if abs(left.minX - screen.frame.minX) > 1 {
            left = left.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
            right = right.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        }
        guard right.minX > left.maxX else {
            notchCache[key] = .some(nil)
            return nil
        }
        let bar = menuBarBand(of: screen)
        let rect = NSRect(x: left.maxX, y: bar.minY, width: right.minX - left.maxX, height: bar.height)
        notchCache[key] = .some(rect)
        return rect
    }

    /// The parts of a screen's menu bar that bring the line down with `area`,
    /// leaving the notch out as set, or as asked for a preview.
    func revealRects(_ area: RevealArea, on screen: NSScreen, leavingOutNotch: Bool? = nil) -> [NSRect] {
        area.rects(bar: Self.menuBarBand(of: screen),
                   notch: (leavingOutNotch ?? RevealArea.leavesOutNotch) ? Self.notch(of: screen) : nil,
                   icon: area == .icon ? statusItem?.button?.window?.frame : nil)
    }

    /// A click anywhere in the top bar of any screen, a menu or an icon, puts the line away.
    func watchMenuBarClicks() {
        let handler: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMenuBarClick()
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler) {
            clickMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { e in handler(e); return e }) {
            clickMonitors.append(local)
        }
    }

    private func handleMenuBarClick(at point: NSPoint = NSEvent.mouseLocation) {
        // A new click ends the previous menu interaction. If this
        // click performs another undoable action it gets a new anchor.
        releaseUndoAnchor()
        guard NSScreen.screens.contains(where: { NSMouseInRect(point, Self.menuBarBand(of: $0), false) }) else { return }
        suppressLineInMenuBar()
    }

    func suppressLineInMenuBar() {
        releaseUndoAnchor()
        menuBarSuppressed = true
        hotZoneSince = nil
        if isRevealed {
            pinned = false
            setRevealed(false)
        }
    }

    /// How long the cursor is away before the line tucks back up.
    private static let retractDelay: TimeInterval = 0.5

    func tick(at mouse: NSPoint = NSEvent.mouseLocation) {
        let now = Date()

        guard isRevealed else {
            let screenUnderPointer = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            let inMenuBar = screenUnderPointer.map { NSMouseInRect(mouse, Self.menuBarBand(of: $0), false) } ?? false
            if !inMenuBar { menuBarSuppressed = false }
            let inRevealBand = screenUnderPointer.map { screen in
                revealRects(RevealArea.current, on: screen).contains { NSMouseInRect(mouse, $0, false) }
            } ?? false

            holdPutBackKey(false)
            holdPhotoKeys(over: nil)
            holdSelectionKeys(false)
            // Resting in the middle of the menu bar brings the line down on
            // that screen. Pushing against the top edge is part of it, and it
            // also works when another display sits above and the pointer
            // never stops.
            // An empty line stays up there: only the shortcut and the menu
            // bring it down on purpose.
            if line.liveCount > 0, Self.opensFromMenuBar, let screen = screenUnderPointer,
               inRevealBand, !menuBarSuppressed, !AreaEditor.isOpen {
                // The wait counts only while the pointer rests: moving on
                // starts it again.
                if let anchor = hotZoneAnchor, hypot(mouse.x - anchor.x, mouse.y - anchor.y) > RevealArea.stillness {
                    hotZoneSince = nil
                }
                if hotZoneSince == nil { hotZoneAnchor = mouse }
                let since = hotZoneSince ?? now
                hotZoneSince = since
                guard now.timeIntervalSince(since) >= RevealArea.delay else { return }
                // Asked of the window server only once the wait is over, not
                // thirty times a second: a full screen app, another desktop or
                // Mission Control start the wait again instead.
                if FullScreen.blocksLine(on: screen) || OneDesktop.blocksLine(on: screen) || Self.missionControlIsOpen {
                    hotZoneSince = now
                } else {
                    hotZoneSince = nil
                    hotZoneAnchor = nil
                    if panel.screen != screen {
                        panel.placeOnScreen()
                        updateCapacity()
                    }
                    refresh()
                    reveal()
                }
            } else {
                hotZoneSince = nil
                comeBackIfKeptDown(now: now)
                stopMouseTimerOnly()
            }
            return
        }

        // Mission Control has the top of the screen to itself: its row of
        // desktops is up there. Opened with the line down, the line goes up.
        if now.timeIntervalSince(missionControlCheckedAt) >= 0.5 {
            missionControlCheckedAt = now
            if Self.missionControlIsOpen {
                pinned = false
                setRevealed(false)
                return
            }
        }

        let searching = searchBar?.isShown == true
        let inRevealTransition = isInRevealTransition(now: now)
        let canScroll = line.canScroll
        let stationary = lastTickMouse == mouse
            && lastTickHitVersion == line.hitRectsVersion
            && lastTickShownVersion == line.shownVersion
            && lastTickPanelFrame == panel.frame
            && lastTickSearching == searching
            && lastTickInRevealTransition == inRevealTransition
            && lastTickCanScroll == canScroll
            && !GrabView.isDragging
            && !line.isDragScrolling
            && !GrabView.isShowingMenu
            && !keyboardHasLine

        let inside: Bool
        if stationary {
            inside = lastTickInside
            if zoom.needsTick {
                updateZoom(mouse)
            }
            if inside && now < hoverSyncUntil
                && !GrabView.isDragging && !line.isDragScrolling && !GrabView.isShowingMenu {
                panel.syncGrabViewHovers(atScreenPoint: mouse)
            }
        } else {
            if lastTickHitVersion != line.hitRectsVersion || lastTickShownVersion != line.shownVersion {
                hoverSyncUntil = now.addingTimeInterval(0.85)
            }
            lastTickMouse = mouse
            lastTickHitVersion = line.hitRectsVersion
            lastTickShownVersion = line.shownVersion
            lastTickPanelFrame = panel.frame
            lastTickSearching = searching
            lastTickInRevealTransition = inRevealTransition
            lastTickCanScroll = canScroll
            let screenUnderPointer = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            let inMenuBar = screenUnderPointer.map { NSMouseInRect(mouse, Self.menuBarBand(of: $0), false) } ?? false
            if !inMenuBar { menuBarSuppressed = false }
            updateMousePassThrough(mouse)
            updateZoom(mouse)

            // The line's zone runs from its lowest point up to the top of the
            // screen, menu bar included, so moving up never hides it.
            var zone = panel.frame
            if let screen = panel.screen { zone.size.height = screen.frame.maxY - zone.minY }
            inside = NSMouseInRect(mouse, zone, false)
            lastTickInside = inside
            holdPhotoKeys(over: inside && !searching ? photo(under: mouse) : nil)
        }

        updateCardMotion(mouse: mouse, now: now, stationary: stationary)

        // While searching, the keys belong to the search field: Space and
        // Delete type, and ⌘Z undoes typing.
        let atUndoAnchor = isAtUndoAnchor(mouse)
        if inside && pinned && !searching { pinned = false }
        holdPutBackKey((inside || atUndoAnchor) && !searching && !GrabView.isShowingMenu && !Share.shared.isOpen)
        holdSelectionKeys(inside && !searching && !GrabView.isShowingMenu && !Share.shared.isOpen)
        watchKeyboard(now: now)

        // A search keeps the line down until Escape or a click elsewhere, and
        // Keep the line down while something hangs on it.
        let keptDown = Self.keepsDown && line.liveCount > 0
        let busy = keptDown || pinned || searching || atUndoAnchor || GrabView.isDragging || line.isDragScrolling || GrabView.isShowingMenu || Share.shared.isOpen
            || isExternalDropActive || line.pressedID != nil || now < peekUntil
        if isExternalDropActive && NSEvent.pressedMouseButtons == 0 && !(dropView?.isPerformingDrop ?? false) {
            scheduleExternalDropCleanupIfNeeded()
        }
        if inside || busy {
            if inside {
                awaySince = nil
            } else if isExternalDropActive {
                let since = awaySince ?? now
                awaySince = since
                if now.timeIntervalSince(since) >= Self.retractDelay {
                    awaySince = nil
                    endExternalDrop()
                }
            } else {
                awaySince = nil
            }
        } else {
            let since = awaySince ?? now
            awaySince = since
            if now.timeIntervalSince(since) >= Self.retractDelay {
                awaySince = nil
                setRevealed(false)
            }
        }
    }

    /// Kept down, a line that went up by itself, for Mission Control, a full
    /// screen app or another desktop, comes back down where it was once
    /// that is over. Not after you put it away, and not while empty.
    func comeBackIfKeptDown(now: Date) {
        guard Self.keepsDown, !tuckedByHand, line.liveCount > 0, !AreaEditor.isOpen,
              now.timeIntervalSince(keepDownCheckedAt) >= 0.5 else { return }
        keepDownCheckedAt = now
        guard let screen = panel.screen ?? LinePanel.screenUnderPointer(),
              !FullScreen.blocksLine(on: screen), !OneDesktop.blocksLine(on: screen),
              !Self.missionControlIsOpen else { return }
        if panel.screen == nil {
            panel.placeOnScreen(screen)
            updateCapacity()
        }
        wanted = true
        refresh()
        reveal()
    }

    /// The card under the pointer opens larger below the line. Not while
    /// dragging, in a card's menu, or while one of our windows is in front,
    /// like Quick Look.
    func updateZoom(_ mouse: NSPoint) {
        guard Zoom.isEnabled, !GrabView.isDragging, !line.isDragScrolling, !GrabView.isShowingMenu, NSApp.keyWindow == nil,
              let screen = panel.screen else {
            zoom.hide()
            return
        }
        if let shown = zoom.shownID, line.itemIndexByID[shown] == nil {
            zoom.hide()
        }
        let local = panel.convertPoint(fromScreen: mouse)
        let flipped = CGPoint(x: local.x, y: panel.frame.height - local.y)
        // Under the pointer, or else where the arrow keys rest.
        let hit = line.hitRects.first { $0.value.contains(flipped) }
            ?? line.highlighted.flatMap { id in line.hitRects[id].map { (key: id, value: $0) } }
        // A hidden password has nothing to see larger.
        let item: Pegged? = hit.flatMap { hit in
            guard let idx = line.itemIndexByID[hit.key], idx < line.items.count else { return nil }
            let candidate = line.items[idx]
            return (!candidate.flying && !candidate.isSecret) ? candidate : nil
        }
        let card = hit.map {
            CGRect(x: panel.frame.minX + $0.value.minX, y: panel.frame.maxY - $0.value.maxY,
                   width: $0.value.width, height: $0.value.height)
        }
        zoom.update(item, card: card, on: screen)
    }

    func syncMotionPreference() {
        motionState.setDisabled(Self.isCardMotionDisabled)
    }

    private func updateCardMotion(mouse: NSPoint, now: Date, stationary: Bool) {
        let disabled = Self.isCardMotionDisabled
        motionState.setDisabled(disabled)
        guard !disabled, isRevealed, panel.frame.width > 0, panel.frame.height > 0 else { return }

        let menuOpen = GrabView.isShowingMenu
        let isDragging = GrabView.isDragging
        let draggingID = line.draggingID
        let pressedID = line.pressedID
        let isDragScrolling = line.isDragScrolling
        let gate = MotionGate(
            isDragging: isDragging,
            isShowingMenu: menuOpen,
            pressedID: pressedID,
            draggingID: draggingID,
            isDragScrolling: isDragScrolling,
            heldCount: line.heldCount
        )

        if stationary && !motionState.needsTick && gate == lastMotionGate {
            return
        }
        lastMotionGate = gate

        let flipped = CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        let hitRects = line.hitRects
        motionInputsScratch.removeAll(keepingCapacity: true)
        if motionInputsScratch.capacity < hitRects.count {
            motionInputsScratch.reserveCapacity(hitRects.count)
        }
        for (id, rect) in hitRects {
            guard let idx = line.itemIndexByID[id], idx < line.items.count else { continue }
            let item = line.items[idx]
            let suppressed = menuOpen || isDragging || isDragScrolling || item.held || item.flying
                || id == draggingID || id == pressedID
            motionInputsScratch.append(CardMotionInput(id: id, rect: rect, isSuppressed: suppressed))
        }
        motionState.step(mouseInPanel: flipped, cards: motionInputsScratch, globalSuppressed: menuOpen,
                         now: now.timeIntervalSinceReferenceDate)
    }

    static let revealSlideCorridorDuration: TimeInterval = 0.35

    func configurePanel(_ targetPanel: LinePanel) {
        targetPanel.onScroll = { [weak self] event in
            // Sideways on a trackpad, or the wheel of a mouse.
            let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
                ? event.scrollingDeltaX : event.scrollingDeltaY
            self?.line.scroll(by: -(event.hasPreciseScrollingDeltas ? delta : delta * 12))
        }
        targetPanel.onRevealFallbackHit = { [weak self] flippedPoint in
            self?.revealFallbackTarget(at: flippedPoint)
        }
        targetPanel.onRevealFallbackAction = { [weak self] action in
            self?.handleRevealFallbackAction(action)
        }
        targetPanel.canGapDragScroll = { [weak self] in
            self?.line.canScroll ?? false
        }
        targetPanel.onGapDragScrollBegin = { [weak self] in
            self?.line.beginDragScroll(sourceID: nil) ?? false
        }
        targetPanel.onGapDragScrollUpdate = { [weak self] deltaX in
            self?.line.updateDragScroll(by: deltaX)
        }
        targetPanel.onGapDragScrollEnd = { [weak self] in
            self?.line.endDragScroll()
        }
        targetPanel.onCancelActiveDragScroll = { [weak self] in
            self?.line.endDragScroll()
        }
    }

    func isInRevealTransition(now: Date = Date()) -> Bool {
        isRevealed && line.isInRevealTransition(now: now, duration: Self.revealSlideCorridorDuration)
    }

    func effectiveHitRects() -> [UUID: CGRect] {
        if line.hitRects.values.contains(where: { $0.maxY > 0 }) {
            return line.hitRects
        }
        return Layout.fallbackHitRects(for: line, width: panel.frame.width)
    }

    static func hitTestRect(_ rect: CGRect, extendToTop: Bool) -> CGRect {
        let expandedX = rect.minX - 4
        let expandedWidth = rect.width + 8
        if extendToTop {
            return CGRect(x: expandedX, y: 0, width: expandedWidth, height: max(0, rect.maxY) + 4)
        }
        return CGRect(x: expandedX, y: rect.minY - 4, width: expandedWidth, height: rect.height + 8)
    }

    static func scrollBand(from rects: [UUID: CGRect], extendToTop: Bool) -> CGRect? {
        let union = rects.values.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull else { return nil }
        return hitTestRect(union, extendToTop: extendToTop)
    }

    func revealFallbackTarget(at flipped: CGPoint) -> LinePanel.RevealFallbackTarget? {
        guard isInRevealTransition(), !GrabView.isDragging, !line.isDragScrolling, !GrabView.isShowingMenu else { return nil }
        let rects = effectiveHitRects()
        for item in line.shown {
            guard let rect = rects[item.id] else { continue }
            if Self.hitTestRect(rect, extendToTop: true).contains(flipped) {
                return LinePanel.RevealFallbackTarget(
                    id: item.id,
                    isSecret: item.isSecret,
                    isHeld: item.held,
                    isSelected: line.selectedIDs.contains(item.id)
                )
            }
        }
        return nil
    }

    func handleRevealFallbackAction(_ action: LinePanel.RevealFallbackAction) {
        switch action {
        case .copy(let id):
            line.copy(id)
        case .open(let id):
            line.open(id)
        case .toggleSelect(let id):
            line.toggleSelection(id)
        case .hangBack(let id):
            line.onHangBack?(id)
        case .press(let id):
            line.pressedID = id
        case .clearSelection:
            line.clearSelection()
        }
    }

    /// The panel spans the whole width of the screen, so it only accepts the
    /// mouse while the cursor is over a photo (or over the visible card band
    /// when the line can scroll). Everywhere else, clicks go to whatever is underneath.
    func updateMousePassThrough(_ mouse: NSPoint) {
        guard !GrabView.isDragging, !line.isDragScrolling else { return }
        if isExternalDropActive {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            return
        }
        guard isRevealed else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            panel.syncGrabViewHovers(atScreenPoint: mouse)
            return
        }
        let local = panel.convertPoint(fromScreen: mouse)
        let flipped = CGPoint(x: local.x, y: panel.frame.height - local.y)
        let extendToTop = isInRevealTransition()
        let rects = effectiveHitRects()
        let overPhoto = rects.values.contains {
            Self.hitTestRect($0, extendToTop: extendToTop).contains(flipped)
        }
        let inScrollBand = !overPhoto
            && line.canScroll
            && (Self.scrollBand(from: rects, extendToTop: extendToTop)?.contains(flipped) ?? false)
        let shouldCapture = overPhoto || inScrollBand
        if panel.ignoresMouseEvents == shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }
        panel.syncGrabViewHovers(atScreenPoint: mouse)
    }

    // MARK: External Drop-to-Hang Wakeup

    func installExternalDragMonitors() {
        guard externalDragMonitors.isEmpty else { return }
        let down: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleExternalMouseDown() }
        }
        let drag: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleExternalMouseDragged() }
        }
        let up: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleExternalMouseUp() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: down) {
            externalDragMonitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: drag) {
            externalDragMonitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: up) {
            externalDragMonitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { e in down(e); return e }) {
            externalDragMonitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged, handler: { e in drag(e); return e }) {
            externalDragMonitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp, handler: { e in up(e); return e }) {
            externalDragMonitors.append(m)
        }
    }

    func removeExternalDragMonitors() {
        for monitor in externalDragMonitors {
            NSEvent.removeMonitor(monitor)
        }
        externalDragMonitors.removeAll()
        externalDropMouseUpWork?.cancel()
        externalDropMouseUpWork = nil
    }

    private func handleExternalMouseDown() {
        externalDropMouseUpWork?.cancel()
        externalDropMouseUpWork = nil
        dragPasteboardCountAtMouseDown = NSPasteboard(name: .drag).changeCount
        externalDragConfirmed = false
    }

    private func handleExternalMouseDragged() {
        guard !GrabView.isDragging, line.draggingID == nil, !line.isDragScrolling else { return }
        if !externalDragConfirmed {
            guard let baseCount = dragPasteboardCountAtMouseDown else { return }
            let dragPB = NSPasteboard(name: .drag)
            guard dragPB.changeCount != baseCount, DropPayload.canAccept(dragPB) else { return }
            externalDragConfirmed = true
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return }
        let triggerBand = Self.menuBarBand(of: screen).insetBy(dx: 0, dy: -4)
        guard NSMouseInRect(mouse, triggerBand, false), !AreaEditor.isOpen else { return }
        guard !FullScreen.blocksLine(on: screen), !OneDesktop.blocksLine(on: screen), !Self.missionControlIsOpen else {
            return
        }
        activateExternalDrop(on: screen)
    }

    private func handleExternalMouseUp() {
        dragPasteboardCountAtMouseDown = nil
        externalDragConfirmed = false
        if isExternalDropActive {
            scheduleExternalDropCleanupIfNeeded()
        }
    }

    private func scheduleExternalDropCleanupIfNeeded() {
        guard externalDropMouseUpWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.externalDropMouseUpWork = nil
            guard self.isExternalDropActive, !(self.dropView?.isPerformingDrop ?? false) else { return }
            self.endExternalDrop()
        }
        externalDropMouseUpWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func activateExternalDrop(on screen: NSScreen) {
        if panel.screen != screen {
            panel.placeOnScreen(screen)
            updateCapacity()
        }
        isExternalDropActive = true
        panel.ignoresMouseEvents = false
        wanted = true
        refresh()
        reveal()
    }

    func endExternalDrop() {
        externalDropMouseUpWork?.cancel()
        externalDropMouseUpWork = nil
        guard isExternalDropActive || line.dropZone != nil else { return }
        isExternalDropActive = false
        line.dropZone = nil
        updateMousePassThrough(NSEvent.mouseLocation)
        if line.liveCount == 0 && !keepOpen && undoAnchor == nil {
            wanted = false
            refresh()
        }
    }

    func updateCapacity() {
        let usable = panel.frame.width - 200
        let fits = max(3, min(12, Int(usable / Layout.spacing)))
        line.visibleCount = fits
        // Fewer than fit is a choice too: five means five.
        line.maxItems = Line.keepOnLine ?? fits
    }
}
