import AppKit

/// Exact aligned bases in a completed interval, before display sampling.
struct BaseDepths {
    let start: Int64
    let values: [Int]
    let maximum: Int

    init(in interval: GenomicInterval, records: [Alignment]) {
        start = interval.start
        var changes = Array(repeating: 0, count: Int(interval.end - interval.start + 1))
        for record in records {
            for segment in record.segments where segment.kind == .aligned && segment.sequence != nil {
                let first = max(segment.start, interval.start)
                let last = min(segment.end - 1, interval.end)
                guard first <= last else { continue }
                changes[Int(first - interval.start)] += 1
                if last < interval.end { changes[Int(last - interval.start) + 1] -= 1 }
            }
        }
        var depth = 0
        var peak = 0
        for index in changes.indices {
            depth += changes[index]
            changes[index] = depth
            peak = max(peak, depth)
        }
        values = changes
        maximum = peak
    }
}

enum CoverageTrack {
    case loading
    case ready(BaseDepths)

    var label: String {
        switch self {
        case .loading: "Loading coverage…"
        case .ready(let depths): "\(depths.maximum)×"
        }
    }
}

@MainActor
final class GenomicCoverageView: GenomicTrackView {
    // Keep the scale legend above the plotting area, clear of every bar.
    static let legendHeight: CGFloat = 14
    static let plotHeight: CGFloat = 40

    override var presentation: ViewerPresentation {
        didSet {
            setAccessibilityValue(presentation.coverage?.label)
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Coverage")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    var inspect: ((GenomicInterval) -> Void)?

    override func inspectionAction(at point: NSPoint) -> (() -> Void)? {
        guard presentation.coverage != nil, let target = presentation.target,
              let scale = target.referenceScale(in: bounds.width), let inspect else { return nil }
        let base = target.start + Int64(point.x / scale)
        return { inspect(GenomicInterval(reference: target.reference, start: base, end: base)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let coverage = presentation.coverage, let target = presentation.target,
              let scale = target.referenceScale(in: bounds.width) else { return }
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        if case .ready(let depths) = coverage, depths.maximum > 0 {
            NSColor.systemGray.setFill()
            for (index, depth) in depths.values.enumerated() where depth > 0 {
                let offset = CGFloat(depths.start - target.start) + CGFloat(index) - presentation.previewOffsetInBases
                let height = (bounds.height - Self.legendHeight) * CGFloat(depth) / CGFloat(depths.maximum)
                NSRect(x: offset * scale, y: 0, width: scale, height: height).fill()
            }
        }
        (coverage.label as NSString).draw(at: NSPoint(x: 3, y: bounds.maxY - Self.legendHeight), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ])
        // Keep the marker visible over both empty columns and full-height bars.
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: true)
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: false)
    }
}
