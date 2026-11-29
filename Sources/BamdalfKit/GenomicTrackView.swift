import AppKit

/// Pointer navigation and selection on the shared genomic axis.
@MainActor
class GenomicTrackView: NSView {
    var presentation = ViewerPresentation() {
        didSet {
            if presentation.sessionID != oldValue.sessionID || presentation.target != oldValue.target {
                cancelPendingClick()
            }
            if presentation.sessionID != oldValue.sessionID { dragStart = nil }
        }
    }
    var canNavigate: (() -> Bool)?
    var beginDrag: (() -> Void)?
    var previewDrag: ((Double) -> Void)?
    var endDrag: (() -> Void)?
    var zoomAt: ((ZoomDirection, Double) -> Void)?
    /// Capture the displayed item on mouse-down, before row packing or scrolling can change it.
    func inspectionAction(at point: NSPoint) -> (() -> Void)? { nil }
    private(set) var pendingClick: Task<Void, Never>?
    private var clickAction: (() -> Void)?
    private var dragStart: CGFloat?
    func cancelPendingClick() {
        pendingClick?.cancel()
        pendingClick = nil
        clickAction = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard canNavigate?() == true, bounds.width > 0 else { return }
        clickAction = nil
        let point = convert(event.locationInWindow, from: nil)
        let x = point.x
        if event.modifierFlags.contains(.option) {
            zoomAt?(.out, Double(x / bounds.width))
            return
        }
        if event.clickCount == 2 {
            cancelPendingClick()
            zoomAt?(.in, Double(x / bounds.width))
            return
        }
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .control, .command, .option, .function]).isEmpty,
           x >= 0, x < bounds.width {
            clickAction = inspectionAction(at: point)
        }
        dragStart = x
        beginDrag?()
    }

    override func mouseDragged(with event: NSEvent) {
        clickAction = nil
        guard canNavigate?() == true, let start = dragStart, bounds.width > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        previewDrag?(Double((x - start) / bounds.width))
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart else { return }
        let action = clickAction
        let releasedAtStart = convert(event.locationInWindow, from: nil).x == start
        let source = presentation.sessionID
        let target = presentation.target
        mouseDragged(with: event)
        dragStart = nil
        endDrag?()
        guard let action, releasedAtStart else { return }
        // AppKit delivers a double click's first down/up as a single click.
        pendingClick?.cancel()
        pendingClick = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard !Task.isCancelled, let self, canNavigate?() == true,
                  presentation.sessionID == source, presentation.target == target else { return }
            action()
        }
    }
}
