import AppKit
import ServiceManagement

extension AppDelegate {
    func openSettingsWindow(section: TendederoSettingsSection? = nil) {
        settingsWindow.open(section: section)
    }

    func settingsDidChange() {
        settingsWindow.sync()
    }

    func currentSettingsSnapshot() -> TendederoSettingsSnapshot {
        let loginStatus = SMAppService.mainApp.status
        return TendederoSettingsSnapshot(
            keepsDown: Self.keepsDown,
            thumbnailSize: Layout.size,
            zoomOnHover: Zoom.isEnabled,
            soundOn: line.soundOn,
            openAtLogin: loginStatus == .enabled,
            loginRequiresApproval: loginStatus == .requiresApproval,
            handleScreenshots: Inbox.isEnabled && !inboxUnavailable,
            screenshotFolder: Inbox.folder,
            screenshotDefaultFolder: Inbox.defaultFolder,
            screenshotPrivateFolder: Inbox.privateFolder,
            screenshotCustomFolder: Inbox.customFolder,
            activeWatcherFolder: watcher.folder,
            copyEachScreenshot: Self.copiesScreenshots,
            extraFolders: Self.extraFolders,
            clipboardImages: ClipboardWatcher.imagesEnabled,
            clipboardText: ClipboardWatcher.textEnabled,
            clipboardLinks: ClipboardWatcher.linksEnabled,
            passwordSeconds: ClipboardWatcher.passwordSeconds,
            peeksAtNew: Self.peeksAtNew,
            opensFromMenuBar: Self.opensFromMenuBar,
            revealArea: RevealArea.current,
            hasDrawnRevealArea: RevealArea.drawn != nil,
            leavesOutNotch: RevealArea.leavesOutNotch,
            hasNotchScreen: NSScreen.screens.contains { Self.notch(of: $0) != nil },
            revealDelay: RevealArea.delay,
            showOverFullScreen: FullScreen.showLineOver,
            onlyOnThisDesktop: OneDesktop.chosen != nil,
            keepOnLine: Line.keepOnLine,
            keepMinutes: Line.keepMinutes,
            trashesOverflow: Line.trashesOverflow,
            showShortcutDisplay: Shortcut.current?.display,
            searchShortcutDisplay: Shortcut.search?.display,
            clearShortcutDisplay: Shortcut.clear?.display
        )
    }

    func makeSettingsActions() -> TendederoSettingsActions {
        TendederoSettingsActions(
            readSnapshot: { [unowned self] in
                self.currentSettingsSnapshot()
            },
            setKeepsDown: { [unowned self] on in
                Self.keepsDown = on
                self.tuckedByHand = false
                self.keepDownCheckedAt = .distantPast
                if on {
                    self.comeBackIfKeptDown(now: Date())
                }
            },
            setThumbnailSize: { [unowned self] size in
                self.setSize(size)
            },
            setZoomOnHover: { [unowned self] on in
                Zoom.isEnabled = on
                if !on { self.zoom.hide() }
            },
            setSoundOn: { [unowned self] on in
                self.line.soundOn = on
            },
            setOpenAtLogin: { on in
                let isEnabled = SMAppService.mainApp.status == .enabled
                if on != isEnabled {
                    Self.toggleLaunchAtLogin()
                }
            },
            openLoginItemsSettings: {
                SMAppService.openSystemSettingsLoginItems()
            },
            setHandleScreenshots: { [unowned self] on in
                if on != (Inbox.isEnabled && !self.inboxUnavailable) {
                    self.setInbox(on)
                }
            },
            selectDefaultScreenshotFolder: { [unowned self] in
                self.setScreenshotFolder(nil)
            },
            selectPrivateScreenshotFolder: { [unowned self] in
                self.setScreenshotFolder(Inbox.privateFolder)
            },
            chooseScreenshotFolder: { [unowned self] in
                self.chooseScreenshotFolder()
            },
            openScreenshotsFolder: { [unowned self] in
                NSWorkspace.shared.open(self.watcher.folder)
            },
            setCopyEachScreenshot: { on in
                Self.copiesScreenshots = on
            },
            addExtraFolder: { [unowned self] in
                self.chooseExtraFolder()
            },
            removeExtraFolder: { [unowned self] folder in
                Self.extraFolders.removeAll { $0.standardizedFileURL == folder.standardizedFileURL }
                self.startWatcher()
            },
            revealExtraFolder: { folder in
                NSWorkspace.shared.open(folder)
            },
            setClipboardImages: { [unowned self] on in
                ClipboardWatcher.imagesEnabled = on
                self.refreshClipboardWatcher()
            },
            setClipboardText: { [unowned self] on in
                ClipboardWatcher.textEnabled = on
                self.refreshClipboardWatcher()
            },
            setClipboardLinks: { [unowned self] on in
                ClipboardWatcher.linksEnabled = on
                self.refreshClipboardWatcher()
            },
            setPasswordSeconds: { [unowned self] seconds in
                ClipboardWatcher.passwordSeconds = seconds
                self.refreshClipboardWatcher()
            },
            setPeeksAtNew: { on in
                Self.peeksAtNew = on
            },
            setOpensFromMenuBar: { on in
                Self.opensFromMenuBar = on
            },
            selectRevealArea: { option in
                if let fixed = option.fixedRevealArea {
                    RevealArea.current = fixed
                    Self.opensFromMenuBar = true
                } else if let drawn = RevealArea.drawn {
                    RevealArea.current = drawn
                    Self.opensFromMenuBar = true
                }
            },
            drawCustomRevealArea: { [unowned self] in
                self.drawArea()
            },
            setLeavesOutNotch: { on in
                RevealArea.leavesOutNotch = on
            },
            setRevealDelay: { delay in
                RevealArea.delay = delay
            },
            setShowOverFullScreen: { [unowned self] on in
                FullScreen.showLineOver = on
                self.refresh()
            },
            setOnlyOnThisDesktop: { [unowned self] on in
                if on {
                    if OneDesktop.chosen == nil, let screen = LinePanel.screenUnderPointer() {
                        OneDesktop.chosen = OneDesktop.current(on: screen)
                    }
                } else {
                    OneDesktop.chosen = nil
                }
                self.refresh()
            },
            setKeepOnLine: { [unowned self] count in
                self.setKeep(count)
            },
            setKeepMinutes: { [unowned self] minutes in
                self.setKeepMinutes(minutes)
            },
            setTrashesOverflow: { on in
                Line.trashesOverflow = on
            },
            changeShowShortcut: { [unowned self] in
                self.changeShortcut()
            },
            changeSearchShortcut: { [unowned self] in
                self.changeSearchShortcut()
            },
            changeClearShortcut: { [unowned self] in
                self.changeClearShortcut()
            },
            checkForUpdates: {
                NSWorkspace.shared.open(Self.updatesURL)
            },
            revealAppInFinder: {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
        )
    }
}
