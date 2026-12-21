import AppKit

/// AppKit NSDraggingDestination container wrapping the SwiftUI line view so
/// external files, images, links, and text can be dropped directly onto the line.
@MainActor
final class LineDropView: NSView {
    let line: Line
    let contentView: NSView

    var onDropZoneChange: ((DropZone?) -> Void)?
    var onDragExit: (() -> Void)?
    var onDropComplete: ((Bool) -> Void)?

    private(set) var isPerformingDrop = false

    init(line: Line, content: NSView) {
        self.line = line
        self.contentView = content
        super.init(frame: .zero)
        autoresizesSubviews = true
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        registerForDraggedTypes(DropPayload.acceptedDragTypes)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func shouldReject(pasteboard: NSPasteboard, draggingSource: Any?) -> Bool {
        if draggingSource != nil { return true }
        if GrabView.isDragging || line.draggingID != nil || line.isDragScrolling { return true }
        return !DropPayload.canAccept(pasteboard)
    }

    func computeZone(at locationInView: NSPoint, optionPressed: Bool) -> DropZone {
        let knot = Layout.knotX(for: line, width: bounds.width)
        return DropPayload.zone(locationX: locationInView.x, knotX: knot, optionPressed: optionPressed)
    }

    private func setDropZone(_ zone: DropZone?) {
        if line.dropZone != zone {
            line.dropZone = zone
            onDropZoneChange?(zone)
        }
    }

    func clearDropState() {
        setDropZone(nil)
    }

    // MARK: NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !shouldReject(pasteboard: sender.draggingPasteboard, draggingSource: sender.draggingSource) else {
            clearDropState()
            return []
        }
        let local = convert(sender.draggingLocation, from: nil)
        let option = NSEvent.modifierFlags.contains(.option)
        setDropZone(computeZone(at: local, optionPressed: option))
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !shouldReject(pasteboard: sender.draggingPasteboard, draggingSource: sender.draggingSource) else {
            clearDropState()
            return []
        }
        let local = convert(sender.draggingLocation, from: nil)
        let option = NSEvent.modifierFlags.contains(.option)
        setDropZone(computeZone(at: local, optionPressed: option))
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropState()
        onDragExit?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !shouldReject(pasteboard: sender.draggingPasteboard, draggingSource: sender.draggingSource)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !shouldReject(pasteboard: sender.draggingPasteboard, draggingSource: sender.draggingSource) else {
            clearDropState()
            onDropComplete?(false)
            return false
        }
        isPerformingDrop = true
        defer { isPerformingDrop = false }

        let local = convert(sender.draggingLocation, from: nil)
        let option = NSEvent.modifierFlags.contains(.option)
        let targetZone = computeZone(at: local, optionPressed: option)
        let urls = DropPayload.materialize(from: sender.draggingPasteboard)
        let affected = line.hangDropped(urls, zone: targetZone)
        let succeeded = !affected.isEmpty
        clearDropState()
        onDropComplete?(succeeded)
        return succeeded
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        clearDropState()
        onDragExit?()
    }
}
