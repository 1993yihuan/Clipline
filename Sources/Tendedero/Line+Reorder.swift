import AppKit

extension Line {
    struct ReorderState: Equatable {
        let draggedID: UUID
        let originIndex: Int
        var currentIndex: Int
        let zoneKept: Bool
        let pointerOffsetX: CGFloat
        var windowX: CGFloat
        var windowY: CGFloat
        let startWindowY: CGFloat
        let panelWidth: CGFloat
        let snapshotOrder: [UUID]
    }

    func canReorder(_ id: UUID) -> Bool {
        guard !isSearching,
              !(selectedIDs.contains(id) && selectedIDs.count > 1),
              let idx = itemIndexByID[id] else { return false }
        let item = items[idx]
        return !item.falling && !item.held && !item.flying
    }

    func settleToken(for id: UUID) -> UInt64 {
        settleTokens[id] ?? 0
    }

    func reorderVisualX(fallback: CGFloat, width: CGFloat) -> CGFloat {
        guard let state = reorder else { return fallback }
        return clampedVisualX(windowX: state.windowX, pointerOffsetX: state.pointerOffsetX, width: width)
    }

    func reorderOffsetY(ropeY: CGFloat) -> CGFloat {
        guard let state = reorder else { return 0 }
        let deltaDown = state.startWindowY - state.windowY
        let minOffset = -min(8, max(0, ropeY - Layout.pinAbove))
        return min(24, max(minOffset, deltaDown * 0.35))
    }

    @discardableResult
    func beginReorder(
        _ id: UUID,
        atWindowX windowX: CGFloat,
        windowY: CGFloat,
        startWindowX: CGFloat? = nil,
        startWindowY: CGFloat? = nil,
        panelWidth: CGFloat
    ) -> Bool {
        guard canReorder(id) else { return false }
        if hasFallingItems { sweepFallen() }
        guard let originIndex = itemIndexByID[id] else { return false }
        let item = items[originIndex]
        let anchorX = startWindowX ?? windowX
        let anchorY = startWindowY ?? windowY
        let slotX = panelWidth > 0
            ? Layout.x(index: originIndex, count: items.count, width: panelWidth,
                       visible: visibleCount, scroll: scroll, pinned: pinnedLead)
            : anchorX
        let maxOffset = Layout.cardWidth
        let pointerOffsetX = min(maxOffset, max(-maxOffset, anchorX - slotX))
        reorder = ReorderState(
            draggedID: id,
            originIndex: originIndex,
            currentIndex: originIndex,
            zoneKept: item.kept,
            pointerOffsetX: pointerOffsetX,
            windowX: windowX,
            windowY: windowY,
            startWindowY: anchorY,
            panelWidth: panelWidth,
            snapshotOrder: items.map(\.id)
        )
        updateReorder(windowX: windowX, windowY: windowY, panelWidth: panelWidth)
        return true
    }

    @discardableResult
    func updateReorder(windowX: CGFloat, windowY: CGFloat, panelWidth: CGFloat) -> Bool {
        guard var state = reorder else { return false }
        guard !isSearching,
              let actualIndex = itemIndexByID[state.draggedID],
              !items[actualIndex].falling,
              !items[actualIndex].held,
              !items[actualIndex].flying,
              !(selectedIDs.contains(state.draggedID) && selectedIDs.count > 1) else {
            cancelReorder()
            return false
        }
        state.currentIndex = actualIndex
        state.windowX = windowX
        state.windowY = windowY
        reorder = state

        guard panelWidth > 0,
              let range = visibleZoneRange(kept: state.zoneKept, currentIndex: actualIndex, panelWidth: panelWidth),
              range.count > 1 else {
            return true
        }

        let count = items.count
        let pinned = pinnedLead
        let visualX = clampedVisualX(windowX: windowX, pointerOffsetX: state.pointerOffsetX, width: panelWidth)
        var target = actualIndex

        while target > range.lowerBound {
            let leftX = Layout.x(index: target - 1, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let currX = Layout.x(index: target, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let step = currX - leftX
            guard step > 1 else { break }
            let hysteresis = min(14, step * 0.14)
            let midpoint = (leftX + currX) / 2
            if visualX < midpoint - hysteresis {
                target -= 1
            } else {
                break
            }
        }

        while target < range.upperBound {
            let currX = Layout.x(index: target, count: count, width: panelWidth,
                                 visible: visibleCount, scroll: scroll, pinned: pinned)
            let rightX = Layout.x(index: target + 1, count: count, width: panelWidth,
                                  visible: visibleCount, scroll: scroll, pinned: pinned)
            let step = rightX - currX
            guard step > 1 else { break }
            let hysteresis = min(14, step * 0.14)
            let midpoint = (currX + rightX) / 2
            if visualX > midpoint + hysteresis {
                target += 1
            } else {
                break
            }
        }

        if target != actualIndex {
            let moved = items.remove(at: actualIndex)
            items.insert(moved, at: target)
            state.currentIndex = target
            reorder = state
        }
        return true
    }

    func commitReorder() {
        guard let state = reorder else { return }
        reorder = nil
        settleTokens[state.draggedID, default: 0] &+= 1
        guard let item = items.first(where: { $0.id == state.draggedID && !$0.falling }) else { return }
        let zoneLive = items.filter { !$0.falling && $0.kept == state.zoneKept }
        let liveZoneIDs = Set(zoneLive.map(\.id))
        let zoneSnapshot = state.snapshotOrder.filter { liveZoneIDs.contains($0) }
        guard let originInZone = zoneSnapshot.firstIndex(of: state.draggedID),
              let currentInZone = zoneLive.firstIndex(where: { $0.id == state.draggedID }),
              originInZone != currentInZone else { return }
        let keptCount = items.filter { !$0.falling && $0.kept }.count
        let undoIndex = item.kept ? originInZone : keptCount + originInZone
        remember(TakenDown(url: item.url, index: undoIndex, trashed: nil,
                           kept: item.kept, byHand: item.byHand, droppedManually: item.droppedManually,
                           itemID: item.id, reorderChange: true), in: UUID())
        if !item.isSecret { save() }
    }

    func cancelReorder() {
        guard let state = reorder else { return }
        reorder = nil
        let liveByID = Dictionary(uniqueKeysWithValues: items.filter { !$0.falling }.map { ($0.id, $0) })
        let snapshotSet = Set(state.snapshotOrder)
        var restored: [Pegged] = []
        restored.reserveCapacity(items.count)
        for id in state.snapshotOrder {
            if let item = liveByID[id] { restored.append(item) }
        }
        for item in items where !item.falling && !snapshotSet.contains(item.id) {
            restored.append(item)
        }
        let kept = restored.filter(\.kept)
        let loose = restored.filter { !$0.kept }
        let fallen = items.filter(\.falling)
        let finalItems = kept + loose + fallen
        if finalItems.map(\.id) != items.map(\.id) {
            items = finalItems
        }
    }

    private func clampedVisualX(windowX: CGFloat, pointerOffsetX: CGFloat, width: CGFloat) -> CGFloat {
        let raw = windowX - pointerOffsetX
        guard width > 0 else { return raw }
        let margin = min(Layout.cardWidth * 0.35, width * 0.25)
        return min(max(margin, width - margin), max(margin, raw))
    }

    private func visibleZoneRange(kept: Bool, currentIndex: Int, panelWidth: CGFloat) -> ClosedRange<Int>? {
        guard items.indices.contains(currentIndex) else { return nil }
        let zoneIndices = items.indices.filter { !items[$0].falling && items[$0].kept == kept }
        guard let low = zoneIndices.first, let high = zoneIndices.last else { return nil }
        let fullRange = low...high
        guard panelWidth > 0, Line.keepOnLine != nil, items.count > visibleCount else {
            return fullRange
        }
        let count = items.count
        let pinned = pinnedLead
        let pinnedStay = Layout.pinnedEdge(count: count, width: panelWidth, visible: visibleCount, pinned: pinned) != nil
        if kept && pinnedStay {
            return fullRange
        }
        let knotX: CGFloat? = {
            guard let last = items.lastIndex(where: { $0.kept && !$0.falling }) else { return nil }
            let xAt = { (i: Int) in
                Layout.x(index: i, count: count, width: panelWidth, visible: self.visibleCount, scroll: self.scroll, pinned: pinned)
            }
            if pinnedStay {
                return xAt(last) + Layout.spacing / 2
            }
            let next = last + 1 < count ? xAt(last + 1) : xAt(last) + Layout.spacing
            return (xAt(last) + next) / 2
        }()
        let lowerBound = (!kept && pinnedStay) ? (knotX ?? 0) : 0
        let halfCard = Layout.cardWidth / 2
        let visible = zoneIndices.filter { i in
            if i == currentIndex { return true }
            let x = Layout.x(index: i, count: count, width: panelWidth, visible: visibleCount, scroll: scroll, pinned: pinned)
            return x - halfCard >= lowerBound - 1 && x + halfCard <= panelWidth + 1
        }
        guard let vLow = visible.min(), let vHigh = visible.max() else {
            return currentIndex...currentIndex
        }
        return min(vLow, currentIndex)...max(vHigh, currentIndex)
    }
}
