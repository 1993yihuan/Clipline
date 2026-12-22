import AppKit
import SwiftUI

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

    static let activeHoverViews = NSHashTable<GrabView>.weakObjects()
    static var hasAppliedPointingHandCursor = false
    static var cursorReinforcementGeneration: UInt64 = 0
    static var cursorReinforcementWorkItems: [UUID: DispatchWorkItem] = [:]
    static let cursorReinforcementDelays: [TimeInterval] = [0.05, 0.2]
    static var pointingHandApplyCountForTesting = 0

    var effectiveHitTestingEnabled: Bool {
        isHitTestingEnabled && isItemActive()
    }

    private var downPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var startedDrag = false
    private var isDragScrolling = false
    private var holdTimer: Timer?
    private var didLongPress = false
    var pressedCorner: CornerButton?
    var hoverTrackingArea: NSTrackingArea?
    var isHovered = false
    var hoveredCorner: CornerButton?
    var lastNotifiedHovered = false
    var lastNotifiedHoveredCorner: CornerButton?

    /// How long you hold before Markup opens. Long enough not to fire on a
    /// slow click, short enough to feel deliberate.
    private static let holdDuration: TimeInterval = 0.45
    /// Minimum pointer travel before a click turns into a drag-scroll or external drag.
    static let dragThreshold: CGFloat = 7
    /// Dragging below the panel's bottom edge hands off to system file drag.
    private static let externalDragThresholdY: CGFloat = -12
    /// Corner action hit size drawn at the top leading/trailing corners of the card.
    /// Handled here because this view sits on top of the SwiftUI card.
    static let crossHitSize: CGFloat = 26

    func endDragScrollIfNeeded() {
        guard isDragScrolling else { return }
        isDragScrolling = false
        startedDrag = false
        downPoint = nil
        lastDragPoint = nil
        onDragScrollEnd()
        syncHover(atScreenPoint: NSEvent.mouseLocation)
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

    func endPress() {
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
