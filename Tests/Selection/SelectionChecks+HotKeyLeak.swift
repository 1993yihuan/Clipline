import AppKit
import Carbon
@testable import TendederoCore

extension SelectionChecks {
    func checkHotKeyLeakPrevention() throws {
        let savedKeep = Line.keepOnLine
        defer {
            Line.keepOnLine = savedKeep
            GrabView.isShowingMenu = false
            Share.setOpenForTesting(false)
            GrabView.resetHoverCursorStateForTesting()
        }
        Line.keepOnLine = 100
        GrabView.resetHoverCursorStateForTesting()

        let deleteCombo = HotKeyCombination(keyCode: kVK_Delete, modifiers: [], key: "\u{8}")
        let spaceCombo = HotKeyCombination(keyCode: kVK_Space, modifiers: [], key: " ")
        let canProbeDelete = HotKey.probeRegistration(of: deleteCombo) == noErr
        let canProbeSpace = HotKey.probeRegistration(of: spaceCombo) == noErr
        let baselineActionCount = HotKey.activeActionCountForTesting

        let testLine = self.line()
        let urlA = try png("HotKeyLeak-A.png", red: 0.2)
        let urlB = try png("HotKeyLeak-B.png", red: 0.5)
        let urlC = try png("HotKeyLeak-C.png", red: 0.8)
        let idA = testLine.hang(urlA, quietly: true)!
        let idB = testLine.hang(urlB, quietly: true)!
        let idC = testLine.hang(urlC, quietly: true)!

        let harness = SelectionPanelHarness(line: testLine)
        let delegate = harness.delegate
        delegate.searchBar = SearchBar(line: testLine)
        defer {
            delegate.searchBar?.hide()
            harness.tearDown()
        }
        pump(0.25)
        harness.stopMouseTimer()
        delegate.wanted = false

        // Create an undoable deletion on C so holdPutBackKey can become active too.
        testLine.pressCorner(idC)
        try check(testLine.canPutBack, "Test line has an undoable deletion for putBackKey coverage")
        pump(0.2)

        guard let rectA = testLine.hitRects[idA] else {
            throw CheckFailed(message: "Missing hitRect for card A in checkHotKeyLeakPrevention")
        }
        let pointOverA = harness.screenPoint(flippedX: rectA.midX, flippedY: rectA.midY)

        // 1. Hovering card A with selection + undo registers photoKeys, selectionKeys, and putBackKey,
        // and setRevealed(false) immediately releases ALL of them WITHOUT running tick().
        testLine.toggleSelection(idB)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA
                  && delegate.selectionKeysHeld
                  && delegate.putBackKey != nil,
                  "Hovering revealed card A activates photoKeys, selectionKeys, and putBackKey")
        if canProbeDelete {
            try check(HotKey.probeRegistration(of: deleteCombo) != noErr,
                      "Carbon kVK_Delete is actively occupied while hovering card A")
        }
        if canProbeSpace {
            try check(HotKey.probeRegistration(of: spaceCombo) != noErr,
                      "Carbon kVK_Space is actively occupied while hovering card A")
        }

        // Critical root-cause regression: hide the line without calling tick() afterwards.
        delegate.setRevealed(false)
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil
                  && !delegate.keyboardHasLine
                  && delegate.keyboardKeys.isEmpty
                  && HotKey.activeActionCountForTesting == baselineActionCount,
                  "setRevealed(false) immediately releases photoKeys, selectionKeys, putBackKey, and keyboardKeys without waiting for tick()")
        if canProbeDelete {
            try check(HotKey.probeRegistration(of: deleteCombo) == noErr,
                      "Carbon kVK_Delete is unregistered immediately after setRevealed(false)")
        }
        if canProbeSpace {
            try check(HotKey.probeRegistration(of: spaceCombo) == noErr,
                      "Carbon kVK_Space is unregistered immediately after setRevealed(false)")
        }

        // 2. Hidden state must refuse direct registration attempts.
        testLine.toggleSelection(idB)
        delegate.holdPhotoKeys(over: idA)
        delegate.holdSelectionKeys(true)
        delegate.holdKeyboard(true)
        delegate.holdPutBackKey(true)
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && !delegate.keyboardHasLine
                  && delegate.keyboardKeys.isEmpty
                  && delegate.putBackKey == nil
                  && HotKey.activeActionCountForTesting == baselineActionCount,
                  "Hidden state refuses holdPhotoKeys, holdSelectionKeys, holdKeyboard, and holdPutBackKey")

        // Verify keyboardKeys are also released immediately by setRevealed(false).
        delegate.setRevealed(true)
        pump(0.15)
        delegate.holdKeyboard(true)
        try check(delegate.keyboardHasLine, "holdKeyboard(true) activates when revealed")
        delegate.setRevealed(false)
        try check(!delegate.keyboardHasLine
                  && delegate.keyboardKeys.isEmpty
                  && HotKey.activeActionCountForTesting == baselineActionCount,
                  "setRevealed(false) releases keyboardKeys immediately")

        // 3. Stationary pointer while revealed: opening context menu, Share sheet, or SearchBar releases keys.
        delegate.setRevealed(true)
        pump(0.2)
        testLine.toggleSelection(idB)
        // Two ticks at the exact same point establish stationary state.
        delegate.tick(at: pointOverA)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA
                  && delegate.selectionKeysHeld
                  && delegate.putBackKey != nil,
                  "Stationary pointer re-acquires photoKeys, selectionKeys, and putBackKey")

        // 3a. Context menu open while mouse stays stationary.
        GrabView.isShowingMenu = true
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil,
                  "Opening context menu while stationary immediately releases photoKeys, selectionKeys, and putBackKey")
        delegate.holdPhotoKeys(over: idA)
        try check(delegate.photoKeysFor == nil && delegate.photoKeys.isEmpty,
                  "holdPhotoKeys refuses registration while GrabView.isShowingMenu is true")
        GrabView.isShowingMenu = false
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA
                  && delegate.selectionKeysHeld
                  && delegate.putBackKey != nil,
                  "Closing context menu restores photoKeys, selectionKeys, and putBackKey under stationary pointer")

        // 3b. Share picker open while mouse stays stationary.
        Share.setOpenForTesting(true)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil,
                  "Opening Share sheet while stationary immediately releases photoKeys, selectionKeys, and putBackKey")
        delegate.holdPhotoKeys(over: idA)
        try check(delegate.photoKeysFor == nil && delegate.photoKeys.isEmpty,
                  "holdPhotoKeys refuses registration while Share.shared.isOpen is true")
        Share.setOpenForTesting(false)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA
                  && delegate.selectionKeysHeld
                  && delegate.putBackKey != nil,
                  "Closing Share sheet restores photoKeys, selectionKeys, and putBackKey under stationary pointer")

        // 3c. SearchBar open immediately releases keys without waiting for tick().
        delegate.startSearch()
        try check(delegate.searchBar.isShown
                  && delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil
                  && !delegate.keyboardHasLine
                  && delegate.keyboardKeys.isEmpty,
                  "startSearch() immediately releases photoKeys, selectionKeys, putBackKey, and keyboardKeys without waiting for tick()")
        delegate.holdPhotoKeys(over: idA)
        delegate.holdSelectionKeys(true)
        delegate.holdKeyboard(true)
        delegate.holdPutBackKey(true)
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && !delegate.keyboardHasLine
                  && delegate.putBackKey == nil,
                  "All transient line hotkeys remain blocked while SearchBar is shown")
        delegate.endSearch(tuckAway: false)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA && delegate.selectionKeysHeld,
                  "Ending search without tucking restores keys under pointer")

        // 4. Stale / race callback self-cleanup gating when state flips before tick runs.
        let countBeforeCallback = testLine.liveCount
        let selectedBeforeCallback = testLine.selectedIDs
        let stalePhotoKeys = delegate.photoKeys
        let staleSelectionKeys = delegate.selectionKeys
        let stalePutBackKey = delegate.putBackKey
        // Simulate Share opening in the narrow window before the next tick().
        Share.setOpenForTesting(true)
        if let staleDeleteKey = stalePhotoKeys.first {
            staleDeleteKey.triggerActionForTesting()
        }
        if let staleSelectionKey = staleSelectionKeys.first {
            staleSelectionKey.triggerActionForTesting()
        }
        stalePutBackKey?.triggerActionForTesting()
        try check(testLine.liveCount == countBeforeCallback
                  && testLine.selectedIDs == selectedBeforeCallback
                  && testLine.canPutBack
                  && delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil,
                  "Firing stale callbacks while Share.shared.isOpen is true performs no action and self-cleans all transient hotkeys")
        Share.setOpenForTesting(false)

        // Repeat stale callback check on the Space key when line becomes unrevealed unexpectedly without clearing keys first.
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA, "Re-acquires photoKeys before hidden-race callback test")
        let racePhotoKeys = delegate.photoKeys
        try check(racePhotoKeys.count == 2 || (!canProbeDelete && !canProbeSpace),
                  "Re-acquired photoKeys remain intact after invalidate()")
        delegate.isRevealed = false
        if let raceSpaceKey = racePhotoKeys.last {
            raceSpaceKey.triggerActionForTesting()
        }
        try check(testLine.liveCount == countBeforeCallback
                  && delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty,
                  "Firing stale photoKey callback when !isRevealed refuses deletion/QuickLook and self-cleans photoKeys")
        delegate.isRevealed = true
        delegate.setRevealed(false)

        // 5. stopMouseTracking() and releaseAllHotKeys() clean up everything.
        delegate.setRevealed(true)
        pump(0.15)
        delegate.tick(at: pointOverA)
        try check(delegate.photoKeysFor == idA, "photoKeys re-acquired before stopMouseTracking check")
        delegate.stopMouseTracking()
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.selectionKeys.isEmpty
                  && delegate.putBackKey == nil
                  && !delegate.keyboardHasLine
                  && delegate.keyboardKeys.isEmpty
                  && HotKey.activeActionCountForTesting == baselineActionCount,
                  "stopMouseTracking() clears all transient hotkeys and leaves zero active HotKey actions")

        delegate.setRevealed(true)
        pump(0.15)
        delegate.tick(at: pointOverA)
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        try check(delegate.photoKeysFor == nil
                  && delegate.photoKeys.isEmpty
                  && !delegate.selectionKeysHeld
                  && delegate.putBackKey == nil
                  && HotKey.activeActionCountForTesting == baselineActionCount,
                  "applicationWillTerminate releases all hotkeys cleanly")
    }
}
