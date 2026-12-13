import AppKit

/// Selected bases on the genomic axis, including a live drag's fractional offset.
struct InspectedSpan {
    private let leading: CGFloat
    private let trailing: CGFloat

    init?(_ position: GenomicInterval?, in presentation: ViewerPresentation) {
        guard let position, let target = presentation.target, target.hasSameReference(as: position) else { return nil }
        let offset = CGFloat(position.start - target.start) - presentation.previewOffsetInBases
        let span = CGFloat(target.end - target.start + 1)
        let end = offset + CGFloat(position.end - position.start + 1)
        guard offset < span, end > 0 else { return nil }
        leading = offset / span
        trailing = end / span
    }

    func bar(in bounds: NSRect) -> NSRect {
        let x = max(0, leading * bounds.width)
        let width = min(bounds.width, trailing * bounds.width) - x
        let left = width < 1 ? floor(x) : x
        return NSRect(x: left, y: bounds.midY - 4, width: max(1, width), height: 8)
    }

    func center(in width: CGFloat) -> CGFloat {
        min(width, max(0, (leading + trailing) * width / 2))
    }

    @MainActor
    func drawGroupOutline(in plot: NSRect) {
        let rect = NSRect(x: leading * plot.width, y: plot.minY,
                          width: (trailing - leading) * plot.width, height: plot.height)
        NSColor.controlAccentColor.set()
        if rect.width <= 1 {
            rect.fill()
        } else {
            // Stroke the full interval. The view clips borders that have scrolled offscreen.
            let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    @MainActor
    func drawOutline(in bounds: NSRect, behindBases: Bool) {
        let left = leading * bounds.width
        let right = trailing * bounds.width
        // At narrow scales, paint under the cells so the neighboring mismatch colors survive.
        guard behindBases == (right - left < 4) else { return }
        NSColor.controlAccentColor.setFill()
        for x in [left, max(left, right - 1)] {
            NSRect(x: x, y: bounds.minY, width: 1, height: bounds.height).fill()
        }
    }
}
