import AppKit
import Combine
import Quartz
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let line: Line

    init(line: Line) {
        self.line = line
        super.init()
    }

    convenience override init() {
        self.init(line: Line())
    }

    var panel: LinePanel!
    var statusItem: NSStatusItem!
    var statusMenu: NSMenu!
    var statusRightClickMonitor: Any?
    var watcher: ScreenshotWatcher!
    /// In inbox mode, a second watcher on the Desktop. If a macOS version
    /// ignores the screenshot settings (macOS 27 renamed one), captures keep
    /// landing on the Desktop, and they still hang on the line.
    /// Folders chosen in "Also watch folders", like the one another
    /// screenshot app saves to.
    var folderWatchers: [ScreenshotWatcher] = []
    var clipboardWatcher: ClipboardWatcher!
    private var noteWatcher: NoteWatcher!
    private var signalSources: [DispatchSourceSignal] = []
    var hotKey: HotKey?
    /// Searches the line.
    var searchHotKey: HotKey?
    /// Takes everything down, from anywhere. None unless chosen.
    var clearHotKey: HotKey?
    let doubleTapMonitor = DoubleTapMonitor()
    var isRecordingShortcuts = false
    var searchBar: SearchBar!
    var zoom = Zoom()
    var dropView: LineDropView!
    var isExternalDropActive = false
    var externalDragMonitors: [Any] = []
    var dragPasteboardCountAtMouseDown: Int?
    var externalDragConfirmed = false
    var externalDropMouseUpWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    lazy var updateCoordinator: UpdateCoordinator = makeUpdateCoordinator()
    lazy var settingsWindow = SettingsWindowController(
        actionsProvider: { [unowned self] in
            self.makeSettingsActions()
        },
        updateCoordinator: updateCoordinator
    )
    var mouseTimer: Timer?
    var keepDownTimer: Timer?
    var mouseMoveMonitors: [Any] = []
    let motionState = CardMotionState()
    var motionInputsScratch: [CardMotionInput] = []
    var lastMotionGate: MotionGate?
    var lastTickMouse: NSPoint?
    var lastTickHitVersion: UInt64 = .max
    var lastTickShownVersion: UInt64 = .max
    var hoverSyncUntil = Date.distantPast
    var lastTickPanelFrame: NSRect = .zero
    var lastTickInside = false
    var lastTickSearching = false
    var lastTickInRevealTransition = false
    var lastTickCanScroll = false
    static var menuBarBandCache: [ObjectIdentifier: NSRect] = [:]
    static var notchCache: [ObjectIdentifier: NSRect?] = [:]
    /// Once a minute, photos past Keep on line's For how long leave the line.
    private var expiryTimer: Timer?

    /// Whether the panel is ordered in. It can be in and still tucked away
    /// above the top edge, like an auto-hiding Dock.
    var isPresent = false
    /// Whether the line has slid down into view.
    var isRevealed = false
    /// Opened on purpose with the shortcut or the menu: it stays down until
    /// the cursor has visited it and left, or the shortcut is pressed again.
    var pinned = false
    /// A new screenshot shows itself for a moment, then tucks away.
    var peekUntil = Date.distantPast
    var hotZoneSince: Date?
    /// Where the pointer settled in the reveal area. Moving off it starts the
    /// wait again, so passing through on the way to a tab does not count.
    var hotZoneAnchor: NSPoint?
    /// Handle screenshots is on, but its folder could not be used at launch.
    var inboxUnavailable = false
    /// Set once startup proceeds past any early Move-to-Applications relaunch.
    private var didCompleteLaunch = false
    /// When the line, while down, last looked for Mission Control.
    var missionControlCheckedAt = Date.distantPast
    /// After a click in the menu bar the line stays up there hidden until the
    /// pointer leaves the menu bar, so it does not come back over a menu.
    var menuBarSuppressed = false
    var clickMonitors: [Any] = []
    var awaySince: Date?
    /// Whether the line should be up, if nothing prevents it. A full screen
    /// app on that screen does: the line waits until you leave full screen.
    var wanted = false
    /// Set when you open the line on purpose, so it stays up while empty.
    var keepOpen = false
    /// Opened on purpose with the shortcut or the menu, which counts over a
    /// full screen app too, until the line tucks away.
    var openedOnPurpose = false
    /// Put away with the shortcut or Hide line while Keep the line down is
    /// on: it stays up until brought down again.
    var tuckedByHand = false
    /// When the line, kept down but tucked away, last asked whether it can
    /// come back: twice a second at most.
    var keepDownCheckedAt = Date.distantPast

    var photoKeys: [HotKey] = []
    var photoKeysFor: UUID?
    var selectionKeys: [HotKey] = []
    var selectionKeysHeld = false
    var keyboardKeys: [HotKey] = []
    var keyboardHasLine = false
    var keyboardClickMonitor: Any?
    var keyboardUsedAt = Date.distantPast
    static let keyboardIdle: TimeInterval = 8
    var tuckToken = 0
    var putBackKey: HotKey?
    var putBackMonitor: Any?
    var undoAnchor: (point: NSPoint, application: pid_t?)?
    var putBackKeyRefused = false

    /// Keep the line down, from the menu: once down, the line stays while
    /// something hangs on it, for photos to keep in view as you work. Off
    /// unless turned on.
    private static let keepsDownCache = CachedDefault { UserDefaults.standard.bool(forKey: "keepLineDown") }
    static var keepsDown: Bool {
        get { keepsDownCache.value }
        set { keepsDownCache.set(newValue) { UserDefaults.standard.set(newValue, forKey: "keepLineDown") } }
    }

    // What brings the line down, from the menu bar's "Bring the line down".
    // Out of the box, the first two are on and the third off.

    /// Resting the pointer in the menu bar. Off, only the shortcut and the
    /// menu open it.
    private static let opensFromMenuBarCache = CachedDefault { !UserDefaults.standard.bool(forKey: "menuBarRevealOff") }
    static var opensFromMenuBar: Bool {
        get { opensFromMenuBarCache.value }
        set { opensFromMenuBarCache.set(newValue) { UserDefaults.standard.set(!newValue, forKey: "menuBarRevealOff") } }
    }

    /// Something new hanging shows itself for a moment. Off, it hangs
    /// quietly and waits for you to bring the line down.
    private static let peeksAtNewCache = CachedDefault { !UserDefaults.standard.bool(forKey: "quietHang") }
    static var peeksAtNew: Bool {
        get { peeksAtNewCache.value }
        set { peeksAtNewCache.set(newValue) { UserDefaults.standard.set(!newValue, forKey: "quietHang") } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ApplicationsInstaller.promptAndInstallIfNeeded() == .installedAndRelaunching {
            NSApp.terminate(nil)
            return
        }
        didCompleteLaunch = true

        let host = NSHostingView(rootView: LineView(line: line, motion: motionState))
        host.sizingOptions = []
        dropView = LineDropView(line: line, content: host)
        dropView.onDragExit = { [weak self] in
            self?.line.dropZone = nil
        }
        dropView.onDropComplete = { [weak self] succeeded in
            guard let self else { return }
            if succeeded {
                self.peekUntil = Date().addingTimeInterval(2.5)
            }
            self.endExternalDrop()
        }
        panel = LinePanel(content: dropView)
        configurePanel(panel)
        panel.placeOnScreen()
        updateCapacity()

        RevealPreview.shared.geometry = { [weak self] area, screen, leavingOutNotch in
            (Self.menuBarBand(of: screen), self?.revealRects(area, on: screen, leavingOutNotch: leavingOutNotch) ?? [])
        }

        // Before the first-launch offer, which marks the install as used.
        Inbox.settle()
        if Inbox.isEnabled {
            do {
                try Inbox.apply()
            } catch {
                // The folder may be on a drive that is not there yet. Left
                // off for this session only; the next launch tries again.
                Inbox.restore()
                inboxUnavailable = true
                DispatchQueue.main.async { [weak self] in self?.showScreenshotFolderError(error) }
            }
        }
        restoreSettingsOnTermination()
        startWatcher()
        clipboardWatcher = ClipboardWatcher { [weak self] url in self?.hangCapture(url) }
        clipboardWatcher.onSecret = { [weak self] text in self?.hangSecret(text) }
        if ClipboardWatcher.isEnabled { clipboardWatcher.start() }
        // A note edited elsewhere shows its new words; one deleted leaves the line.
        noteWatcher = NoteWatcher { [weak self] in
            self?.line.prune()
            self?.line.refreshEdited()
        }
        noteWatcher.start()

        searchBar = SearchBar(line: line)
        searchBar.onReturn = { [weak self] in self?.copyFirstMatch() }
        // Escape ends the search; a line kept down stays where it is.
        searchBar.onEnd = { [weak self] in self?.endSearch(tuckAway: !Self.keepsDown) }
        searchBar.onArrow = { [weak self] in self?.line.moveHighlight(by: $0) }
        searchBar.onNumber = { [weak self] n in
            guard let self else { return }
            guard let id = self.line.numbered(n) else { NSSound.beep(); return }
            self.line.copy(id)
            self.tuckAfterCopy()
        }
        registerGlobalShortcuts()

        let expiry = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.line.expire() }
        }
        expiry.tolerance = 10
        RunLoop.main.add(expiry, forMode: .common)
        expiryTimer = expiry

        setUpStatusItem()
        updateCoordinator.start()
        watchMenuBarClicks()
        watchPutBackKey()
        installExternalDragMonitors()

        // Hang on Tendedero, in the menu of images in Finder and other apps.
        NSApp.servicesProvider = self
        DispatchQueue.main.async {
            NSUpdateDynamicServices()
        }

        Markup.shared.onSaved = { [weak self] url in self?.line.reloadThumbnail(for: url) }
        Share.shared.clearAll()
        Trim.shared.onSaved = { [weak self] url in self?.line.reloadThumbnail(for: url) }
        wireLineCallbacks()

        line.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.itemsChanged() }
            .store(in: &cancellables)
        // Photos kept from last time show themselves for a moment.
        if line.liveCount > 0 { comeDown(on: nil) }

        // Entering or leaving full screen switches Space. Check again once the
        // switch animation has settled.
        let workspace = NSWorkspace.shared.notificationCenter
        syncMotionPreference()
        workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMotionPreference()
                self?.settingsDidChange()
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.doubleTapMonitor.resetBaselines()
                self?.updateCoordinator.handleSystemDidWake()
            }
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Opened on purpose counts for the Space it was opened on.
                    if name == NSWorkspace.activeSpaceDidChangeNotification { self?.openedOnPurpose = false }
                    // Gone to another app, the keys go back to it.
                    self?.holdKeyboard(false)
                    self?.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        self?.refresh()
                        self?.keepOnActiveSpace()
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Self.menuBarBandCache.removeAll()
                Self.notchCache.removeAll()
                self?.panel.placeOnScreen()
                self?.updateCapacity()
            }
        }

        if !Inbox.wasOffered {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.offerInbox()
                self?.offerCopying()
            }
        } else if !Self.copyingOffered {
            // Updated from a version that only hung screenshots: shown once.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.offerCopying() }
        } else if Self.shouldOfferLogin {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Self.offerLogin() }
        }

        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            keepOpen = true
            wanted = true
            refresh()
            reveal(pinned: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.line.liveCount == 0 else { return }
                self.keepOpen = false
                self.wanted = false
                self.refresh()
            }
        }
    }

    func wireLineCallbacks() {
        line.onFall = { [weak self] item in self?.fall(item) }
        line.onHold = { [weak self] id in self?.hold(id) }
        line.onHangBack = { id in Held.hangBack(id) }
        line.onUndoableAction = { [weak self] in self?.keepUndoAtPointer() }
        line.onHitRectsChanged = { [weak self] in
            guard let self else { return }
            if let shown = self.zoom.shownID, self.line.itemIndexByID[shown] == nil {
                self.zoom.hide()
            }
            guard self.isRevealed else { return }
            self.updateMousePassThrough(NSEvent.mouseLocation)
        }
        line.onDragScrollChanged = { [weak self] isDragScrolling in
            guard let self, let panel = self.panel else { return }
            if isDragScrolling {
                self.zoom.hide()
                panel.syncGrabViewHovers(atScreenPoint: NSEvent.mouseLocation)
            } else if self.isRevealed {
                self.updateMousePassThrough(NSEvent.mouseLocation)
            } else {
                if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
                panel.syncGrabViewHovers(atScreenPoint: NSEvent.mouseLocation)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        releaseAllHotKeys()
        guard didCompleteLaunch else { return }
        updateCoordinator.stop()
        removeStatusMonitors()
        removeExternalDragMonitors()
        settingsWindow.invalidate()
        if Inbox.isEnabled { Inbox.restore() }
        Share.shared.clearAll()
    }

    /// Quitting from the menu or logging out runs applicationWillTerminate.
    /// A plain kill does not, so settings are also restored on those signals.
    private func restoreSettingsOnTermination() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                if Inbox.isEnabled { Inbox.restore() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: Showing and hiding

    /// An empty line goes away, unless it was opened on purpose.
    func itemsChanged() {
        updateStatusIcon()
        Held.forget(except: Set(line.items.filter(\.held).map(\.id)))
        syncMouseTracking()
        guard line.liveCount == 0, !keepOpen, undoAnchor == nil, !isExternalDropActive else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.line.liveCount == 0, !self.keepOpen, self.undoAnchor == nil, !self.isExternalDropActive else { return }
            self.wanted = false
            self.refresh()
        }
    }

    // MARK: The capture flying to the line

    /// A new screenshot lifts off from where it was taken and flies to its
    /// place on the line. Without a known capture area it simply drops in.
    func hangCapture(_ url: URL, screenshot: Bool = false) {
        // Several watchers may report a file we just saved. Keep ignoring
        // that same file after either a move or a copy.
        guard !line.isDesktopSave(url) else { return }
        // Already hanging: a photo put back with ⌘Z comes out of the Trash
        // into the folder, and the watcher sees it arrive. It must not pull
        // the line over to the screen it was first taken on.
        guard !line.items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL })
        else { return }
        let from = captureRect(of: url)
        let screen = from.flatMap { from in
            NSScreen.screens.first { NSMouseInRect(CGPoint(x: from.midX, y: from.midY), $0.frame, false) }
        }
        // Every capture brings the line down before it hangs, on the screen it
        // was taken on. On a full line the oldest photo then falls in view as
        // the new one flies in.
        comeDown(on: screen)
        // A screenshot macOS took already played its shutter, so it hangs
        // without a chime of its own. Copied images and watched folders,
        // which come with no sound, keep it.
        guard let id = line.hang(url, quietly: from != nil, flying: from != nil) else {
            // Nothing hung after all, so an empty line goes away again.
            itemsChanged()
            return
        }
        // Recordings hang from the same folder, but the option is for screenshots.
        if screenshot, Self.copiesScreenshots, !isRecording(url) { line.copy(id) }
        guard let from else { return }
        // Let the line come down and lay out before measuring the landing spot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.fly(id, from: from)
        }
    }

    /// A password from a password manager hangs hidden for the time chosen
    /// under Passwords, as a copied image would hang.
    private func hangSecret(_ text: String) {
        let seconds = ClipboardWatcher.passwordSeconds
        guard seconds > 0, !line.items.contains(where: { $0.secret == text }) else { return }
        comeDown(on: nil)
        if line.hangSecret(text, for: TimeInterval(seconds)) == nil { itemsChanged() }
    }

    // MARK: Searching the line

    /// Brings the line down and opens the search field under it.
    func startSearch() {
        tuckToken += 1
        if !isRevealed { toggle() }
        keepOpen = true
        pinned = true
        searchBar.show(below: panel.frame)
        // The field has the keyboard and owns Delete/Space/⌘Z/Esc.
        releaseTransientLineHotKeys()
    }

    /// Return copies the newest photo, note or link that matches, and the
    /// line goes back up, as after picking a result in Spotlight.
    func copyFirstMatch() {
        if let id = line.highlighted {
            line.copy(id)
        } else {
            guard line.isSearching, let item = line.shown.first else { return }
            line.copy(item.id)
        }
        tuckAfterCopy()
    }

    /// The whole line comes back. With Escape it also tucks away; after a
    /// click elsewhere it stays as it is.
    func endSearch(tuckAway: Bool) {
        line.query = ""
        line.clearHighlight()
        searchBar.hide()
        if tuckAway, isRevealed { setRevealed(false) }
    }

    // MARK: Holding

    /// Takes a photo off the line to hold in front of you. The line goes
    /// up, so it is out of the way of the photo you are looking at.
    private func hold(_ id: UUID) {
        guard let item = line.items.first(where: { $0.id == id && !$0.held }) else { return }
        line.setHeld(id, true)
        Held.show(id, url: item.url, line: line) { [weak self] id, frame in self?.hangBack(id, from: frame) }
    }

    /// Back onto its clip: the line comes down and the photo flies home.
    private func hangBack(_ id: UUID, from frame: CGRect) {
        line.setHeld(id, false)
        comeDown(on: NSScreen.screens.first { $0.frame.intersects(frame) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.fly(id, from: frame)
        }
    }

    // MARK: Hang on Tendedero

    /// The service macOS lists for images and text files in Finder and
    /// elsewhere. What you hang yourself is pinned, and the line comes down
    /// to show it. A text file is copied in as a note.
    @objc func hangOnLine(_ pasteboard: NSPasteboard, userData: String?,
                          error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        comeDown(on: nil)
        var any = false
        for url in urls {
            let hung = NoteFolder.isTextFile(url) ? NoteFolder.adopt(url) : url
            if let hung, line.hangKept(hung) { any = true }
        }
        if !any { NSSound.beep() }
    }

    func setKeepMinutes(_ minutes: Int?) {
        guard minutes != Line.keepMinutes else { return }
        Line.keepMinutes = minutes
        line.expire()
        settingsDidChange()
        line.refreshPathFlags()
    }

    func setKeep(_ n: Int?) {
        guard n != Line.keepOnLine else { return }
        Line.keepOnLine = n
        updateCapacity()
        line.trim()
        if isRevealed { updateMousePassThrough(NSEvent.mouseLocation) }
        settingsDidChange()
        line.refreshPathFlags()
    }

    func setSize(_ size: Layout.Size) {
        guard size != Layout.size else { return }
        Layout.size = size
        panel.placeOnScreen(panel.screen)
        updateCapacity()
        line.reloadThumbnails()
        settingsDidChange()
        line.refreshPathFlags()
    }

    // MARK: Where the line comes down from

    /// Custom…, an area drawn over the menu bar of the screen in use. Once it is kept, the
    /// drawn area is the one in use.
    func drawArea() {
        guard let screen = LinePanel.screenUnderPointer() else { return }
        let bar = Self.menuBarBand(of: screen)
        // From the drawn area if there is one, else from the area in use.
        let start = (RevealArea.drawn ?? RevealArea.current).spans(bar: bar)
        // Once the menu has closed, so the editor takes the keys.
        DispatchQueue.main.async { [weak self] in
            let bars = NSScreen.screens.map { AreaEditor.Bar(screen: $0, bar: Self.menuBarBand(of: $0), notch: Self.notch(of: $0)) }
            AreaEditor.leavesOutNotch = RevealArea.leavesOutNotch
            AreaEditor.open(bars: bars, on: screen, spans: start) { spans in
                RevealArea.current = .custom(spans)
                AppDelegate.opensFromMenuBar = true
                RevealPreview.shared.show(RevealArea.current)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { RevealPreview.shared.hide() }
                self?.settingsDidChange()
            }
        }
    }

    // MARK: Quick Look

    /// With no window of ours in front, Quick Look finds its controller here.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLook.shared.take(panel)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLook.shared.release(panel)
    }
}
