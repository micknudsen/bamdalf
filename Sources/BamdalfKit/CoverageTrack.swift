import AppKit

/// Contig-anchored groups whose bars intersect the visible interval.
struct CoverageGroups {
    let interval: GenomicInterval
    let size: Int64

    static func groupSize(for target: GenomicInterval, width: Double) -> Int64? {
        let span = target.end - target.start + 1
        guard width >= 1, Double(span) <= width || span <= 10_000 else { return nil }
        return Int64(ceil(Double(span) / width))
    }

    init?(target: GenomicInterval, visible: GenomicInterval, width: Double, contigLength: Int64) {
        guard let size = Self.groupSize(for: target, width: width) else { return nil }
        self.size = size
        let start = visible.start - (visible.start - 1) % size
        let remaining = size - 1 - (visible.end - 1) % size
        interval = GenomicInterval(reference: target.reference, start: start,
                                   end: visible.end + min(remaining, contigLength - visible.end))
    }

    init(singleGroup interval: GenomicInterval) {
        self.interval = interval
        self.size = interval.end - interval.start + 1
    }

    var count: Int { Int((interval.end - interval.start) / size + 1) }

    func index(containing base: Int64) -> Int? {
        guard interval.start <= base, base <= interval.end else { return nil }
        return Int((base - interval.start) / size)
    }

    func baseOffsets(forGroup index: Int) -> Range<Int> {
        let first = index * Int(size)
        return first..<min(first + Int(size), Int(interval.end - interval.start + 1))
    }

    func genomicInterval(forGroup index: Int) -> GenomicInterval {
        let offsets = baseOffsets(forGroup: index)
        return GenomicInterval(reference: interval.reference, start: interval.start + Int64(offsets.lowerBound),
                               end: interval.start + Int64(offsets.upperBound - 1))
    }
}

/// Mean aligned depth before display sampling. A group of one gives exact base depth.
struct CoverageBars {
    let groups: CoverageGroups
    let means: [Double]
    let maximum: Double

    init(groups: CoverageGroups, records: [Alignment]) {
        self.groups = groups
        let interval = groups.interval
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
        var means: [Double] = []
        means.reserveCapacity(groups.count)
        var depth = 0
        for group in 0..<groups.count {
            let offsets = groups.baseOffsets(forGroup: group)
            var total = 0
            for index in offsets {
                depth += changes[index]
                total += depth
            }
            means.append(Double(total) / Double(offsets.count))
        }
        self.means = means
        maximum = means.max() ?? 0
    }
}

func formatMeanDepth(_ depth: Double) -> String {
    let number = depth.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
        .grouping(.never).precision(.fractionLength(0...2)))
    return depth > 0 && number == "0" ? "<0.01×" : number + "×"
}

enum CoverageTrack {
    case loading(CoverageGroups)
    case ready(CoverageBars)

    func inspection(at base: Int64) -> CoverageGroupInspection? {
        switch self {
        case .loading(let groups):
            guard let index = groups.index(containing: base) else { return nil }
            return CoverageGroupInspection(interval: groups.genomicInterval(forGroup: index))
        case .ready(let bars):
            guard let index = bars.groups.index(containing: base) else { return nil }
            return CoverageGroupInspection(interval: bars.groups.genomicInterval(forGroup: index), status: .ready(bars.means[index]))
        }
    }

    var label: String {
        switch self {
        case .loading: "Loading coverage…"
        case .ready(let bars): formatMeanDepth(bars.maximum)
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
    var inspectGroup: ((CoverageGroupInspection) -> Void)?
    var inspectedGroup: InspectedSpan?

    override func inspectionAction(at point: NSPoint) -> (() -> Void)? {
        guard let coverage = presentation.coverage, let target = presentation.target else { return nil }
        let span = CGFloat(target.end - target.start + 1)
        let base = target.start + Int64(point.x * span / bounds.width)
        if bounds.width >= span, let inspect {
            return { inspect(GenomicInterval(reference: target.reference, start: base, end: base)) }
        }
        guard let group = coverage.inspection(at: base), let inspectGroup else { return nil }
        return { inspectGroup(group) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let coverage = presentation.coverage, let target = presentation.target,
              bounds.width > 0 else { return }
        let scale = bounds.width / CGFloat(target.end - target.start + 1)
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        if case .ready(let bars) = coverage, bars.maximum > 0 {
            NSColor.systemGray.setFill()
            for (index, mean) in bars.means.enumerated() where mean > 0 {
                let interval = bars.groups.genomicInterval(forGroup: index)
                let offset = CGFloat(interval.start - target.start) - presentation.previewOffsetInBases
                let height = (bounds.height - Self.legendHeight) * mean / bars.maximum
                NSRect(x: offset * scale, y: 0, width: CGFloat(interval.end - interval.start + 1) * scale, height: height).fill()
            }
        }
        (coverage.label as NSString).draw(at: NSPoint(x: 3, y: bounds.maxY - Self.legendHeight), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ])
        // Keep the marker visible over both empty columns and full-height bars.
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: true)
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: false)
        inspectedGroup?.drawGroupOutline(in: NSRect(x: 0, y: 0, width: bounds.width,
                                                   height: bounds.height - Self.legendHeight))
    }
}
