import AppKit

@MainActor
final class GenomicAlignmentView: GenomicTrackView {
    static let rowHeight: CGFloat = 18
    override var presentation: ViewerPresentation {
        didSet {
            prepareDifferences(previous: oldValue)
            if !isScrolling { needsDisplay = true }
        }
    }
    private static func bodyY(for row: Int) -> ClosedRange<CGFloat> {
        let top = CGFloat(row) * rowHeight + 3
        return top...(top + 12)
    }

    private var isScrolling = false

    // AppKit moves existing pixels and invalidates the exposed strip. Refresh
    // its comparison cells without requesting a second, full-viewport redraw.
    func updateScrollOffset(_ offset: Double) {
        isScrolling = true
        defer { isScrolling = false }
        presentation.verticalOffset = offset
    }

    private var differences: [UInt64: [Int64: [BaseDifference]]] = [:]
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityLabel("Alignment stack")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// Retain comparison cells only for the selected, vertically visible rows of one loaded region.
    /// A fractional drag, scroll, or field edit can reuse cells by their BAM record identity.
    private func prepareDifferences(previous: ViewerPresentation) {
        guard let target = presentation.target, target.referenceScale(in: bounds.width) != nil,
              let region = presentation.referenceBases, region.interval.hasSameReference(as: target) else {
            differences.removeAll()
            return
        }
        let reusable = previous.sessionID == presentation.sessionID && previous.referenceBases == region
        let top = CGFloat(presentation.verticalOffset)
        let visibleY = top...(top + (enclosingScrollView?.contentSize.height ?? bounds.height))
        var visible: [UInt64: [Int64: [BaseDifference]]] = [:]
        for alignment in presentation.alignments {
            guard Self.bodyY(for: alignment.row).overlaps(visibleY) else { continue }
            visible[alignment.id] = (reusable ? differences[alignment.id] : nil) ?? alignment.differences(in: region)
        }
        differences = visible
    }

    var inspect: ((AlignmentInspection) -> Void)?
    var selection: AlignmentInspection?

    var selectionVisibilityNote: String? {
        guard let selection else { return nil }
        guard let target = presentation.target, target.reference.utf8.elementsEqual(selection.contig.utf8) else {
            return "outside current view"
        }
        let scale = bounds.width / CGFloat(target.end - target.start + 1)
        let body = recordRect(selection.record, y: 0, in: target, scale: scale)
        guard body.maxX > 0, body.minX < bounds.width else { return "outside current view" }
        if presentation.sampledOutInspectionID == selection.record.id { return "Hidden by downsampling" }
        guard let displayed = presentation.alignments.first(where: { $0.id == selection.record.id }) else { return nil }
        let rowBody = Self.bodyY(for: displayed.row)
        if rowBody.upperBound <= visibleRect.minY || rowBody.lowerBound >= visibleRect.maxY { return "Selected row outside view" }
        if let hit = selection.hit, hit.segment.kind == .aligned || hit.segment.kind == .softClip {
            let x = columnX(hit.column, in: target, scale: scale)
            if x + scale <= 0 || x >= bounds.width { return "Selected base outside current view" }
        }
        return nil
    }

    private func columnX(_ position: Int64, in target: GenomicInterval, scale: CGFloat) -> CGFloat {
        (CGFloat(position - target.start) - presentation.previewOffsetInBases) * scale
    }

    private func segmentRect(_ segment: AlignmentSegment, y: CGFloat, in target: GenomicInterval, scale: CGFloat) -> NSRect {
        NSRect(x: columnX(segment.start, in: target, scale: scale), y: y,
               width: CGFloat(segment.end - segment.start) * scale, height: 12)
    }

    private static func pointedSegment(in record: Alignment) -> Int? {
        let block: (AlignmentSegment) -> Bool = { $0.kind == .aligned || $0.kind == .softClip }
        return record.isReverse ? record.segments.firstIndex(where: block) : record.segments.lastIndex(where: block)
    }

    private func recordRect(_ record: Alignment, y: CGFloat, in target: GenomicInterval, scale: CGFloat) -> NSRect {
        NSRect(x: columnX(record.drawnStart, in: target, scale: scale), y: y,
               width: CGFloat(record.drawnEnd - record.drawnStart + 1) * scale, height: 12)
    }

    private static let insertionCapHalfWidth: CGFloat = 2

    /// A stem and two caps clipped to the record's width, shared by painting and pointer hits.
    private func insertionMarker(at x: CGFloat, in body: NSRect) -> NSBezierPath {
        let clip = body.insetBy(dx: 0, dy: -1)
        let path = NSBezierPath()
        for rect in [NSRect(x: x - 0.75, y: body.minY, width: 1.5, height: body.height),
                     NSRect(x: x - Self.insertionCapHalfWidth, y: body.minY - 0.75, width: 2 * Self.insertionCapHalfWidth, height: 1.5),
                     NSRect(x: x - Self.insertionCapHalfWidth, y: body.maxY - 0.75, width: 2 * Self.insertionCapHalfWidth, height: 1.5)] {
            let visible = rect.intersection(clip)
            if !visible.isEmpty { path.appendRect(visible) }
        }
        return path
    }

    override func inspectionAction(at point: NSPoint) -> (() -> Void)? {
        guard let target = presentation.target, let inspect, point.y >= 0 else { return nil }
        let row = Int(point.y / Self.rowHeight)
        let y = Self.bodyY(for: row).lowerBound
        let scale = bounds.width / CGFloat(target.end - target.start + 1)
        let position = target.start + Int64(point.x / scale)
        func select(_ record: Alignment, segment: AlignmentSegment, column: Int64) -> () -> Void {
            let hit = scale >= 1 ? AlignmentInspection.Hit(segment: segment, column: column) : nil
            let selection = AlignmentInspection(record: record, contig: target.reference, hit: hit)
            return { inspect(selection) }
        }
        for record in presentation.alignments where record.row == row {
            for insertion in record.segments.reversed() where insertion.kind == .insertion {
                let x = columnX(insertion.start, in: target, scale: scale)
                guard abs(point.x - x) <= Self.insertionCapHalfWidth else { continue }
                let body = recordRect(record, y: y, in: target, scale: scale)
                if insertionMarker(at: x, in: body).contains(point) {
                    return select(record, segment: insertion, column: insertion.start)
                }
            }
            guard let index = record.segments.firstIndex(where: { $0.start <= position && position < $0.end }) else { continue }
            let segment = record.segments[index]
            let rect = segmentRect(segment, y: y, in: target, scale: scale)
            switch segment.kind {
            case .aligned, .softClip:
                guard Self.bodyPath(in: rect, pointed: index == Self.pointedSegment(in: record),
                                    reverse: record.isReverse).contains(point) else { continue }
            case .deletion, .skip:
                guard abs(point.y - rect.midY) <= 1 else { continue }
            case .insertion: continue
            }
            return select(record, segment: segment, column: position)
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        guard let target = presentation.target else { return }
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: true)
        let scale = bounds.width / CGFloat(target.end - target.start + 1)
        for alignment in presentation.alignments {
            let bodyY = Self.bodyY(for: alignment.row)
            guard bodyY.overlaps((dirtyRect.minY - 3)...(dirtyRect.maxY + 3)) else { continue }
            let y = bodyY.lowerBound
            let point = Self.pointedSegment(in: alignment)
            for (index, segment) in alignment.segments.enumerated() {
                let rect = segmentRect(segment, y: y, in: target, scale: scale)
                let x = rect.minX
                switch segment.kind {
                case .aligned:
                    if segment.sequence == nil && presentation.referenceURL != nil {
                        NSGraphicsContext.saveGraphicsState()
                        NSBezierPath(rect: rect).addClip()
                        Self.drawOutline(in: rect, pointed: index == point, reverse: alignment.isReverse)
                        NSGraphicsContext.restoreGraphicsState()
                        continue
                    }
                    NSColor.labelColor.setFill()
                    let body = Self.bodyPath(in: rect, pointed: index == point, reverse: alignment.isReverse)
                    body.fill()
                    if scale >= 1, let cells = differences[alignment.id]?[segment.start] {
                        NSGraphicsContext.saveGraphicsState()
                        body.addClip()
                        for cell in cells {
                            let offset = CGFloat(cell.position - segment.start) * scale
                            let cellRect = NSRect(x: x + offset, y: y, width: scale, height: 12)
                            if cellRect.intersects(dirtyRect) {
                                NucleotideCell.draw(cell.base, in: cellRect, indeterminate: cell.isIndeterminate)
                            }
                        }
                        NSGraphicsContext.restoreGraphicsState()
                    }
                case .deletion, .skip:
                    (segment.kind == .deletion ? NSColor.labelColor : NSColor(calibratedRed: 0.40, green: 0.50, blue: 0.62, alpha: 1)).setStroke()
                    let path = NSBezierPath()
                    path.lineWidth = 1
                    path.move(to: NSPoint(x: rect.minX, y: rect.midY))
                    path.line(to: NSPoint(x: rect.maxX, y: rect.midY))
                    path.stroke()
                case .insertion: break // Painted above both neighboring blocks.
                case .softClip:
                    if let sequence = segment.sequence {
                        NSGraphicsContext.saveGraphicsState()
                        if index == point {
                            Self.bodyPath(in: rect, pointed: true, reverse: alignment.isReverse).addClip()
                        }
                        let bases = Array(sequence.utf8)
                        let first = max(0, min(bases.count, Int(floor((dirtyRect.minX - x) / scale))))
                        let last = max(first, min(bases.count, Int(ceil((dirtyRect.maxX - x) / scale))))
                        for baseIndex in first..<last {
                            let rect = NSRect(x: x + CGFloat(baseIndex) * scale, y: y, width: scale, height: 12)
                            NucleotideCell.draw(bases[baseIndex], in: rect)
                        }
                        NSGraphicsContext.restoreGraphicsState()
                    } else {
                        Self.drawOutline(in: rect, pointed: index == point, reverse: alignment.isReverse)
                    }
                }
            }
            let selected = selection?.record.id == alignment.id ? selection : nil
            lazy var body = recordRect(alignment, y: y, in: target, scale: scale)
            for segment in alignment.segments where segment.kind == .insertion {
                let highlighted = scale >= 1 && selected?.hit?.segment.kind == .insertion && selected?.hit?.column == segment.start
                (highlighted ? NSColor.controlAccentColor : .systemPurple).setFill()
                insertionMarker(at: columnX(segment.start, in: target, scale: scale), in: body).fill()
            }
            if let selected {
                let outline = NSBezierPath(rect: body.insetBy(dx: -0.5, dy: -0.5))
                NSColor.controlAccentColor.setStroke()
                outline.lineWidth = 1
                outline.stroke()
                if scale >= 1, let hit = selected.hit, hit.segment.kind != .insertion {
                    let connector = hit.segment.kind == .deletion || hit.segment.kind == .skip
                    let first = connector ? hit.segment.start : hit.column
                    let last = connector ? hit.segment.end : hit.column + 1
                    let x = columnX(first, in: target, scale: scale)
                    let width = CGFloat(last - first) * scale
                    NSColor.controlAccentColor.setFill()
                    for edge in [y - 3, y + 13] {
                        NSRect(x: x, y: edge, width: width, height: 2).fill()
                    }
                }
            }
        }
        presentation.inspectedColumn?.drawOutline(in: bounds, behindBases: false)
    }

    private static func drawOutline(in rect: NSRect, pointed: Bool, reverse: Bool) {
        NSColor.labelColor.setStroke()
        let outline = bodyPath(in: rect.insetBy(dx: 0, dy: 0.5), pointed: pointed, reverse: reverse)
        outline.lineWidth = 1
        outline.stroke()
    }

    private static func bodyPath(in rect: NSRect, pointed: Bool, reverse: Bool) -> NSBezierPath {
        guard pointed else { return NSBezierPath(rect: rect) }
        let tip = min(4, rect.width / 2)
        let path = NSBezierPath()
        if reverse {
            path.move(to: NSPoint(x: rect.minX, y: rect.midY))
            path.line(to: NSPoint(x: rect.minX + tip, y: rect.minY))
            path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            path.line(to: NSPoint(x: rect.minX + tip, y: rect.maxY))
        } else {
            path.move(to: NSPoint(x: rect.minX, y: rect.minY))
            path.line(to: NSPoint(x: rect.maxX - tip, y: rect.minY))
            path.line(to: NSPoint(x: rect.maxX, y: rect.midY))
            path.line(to: NSPoint(x: rect.maxX - tip, y: rect.maxY))
            path.line(to: NSPoint(x: rect.minX, y: rect.maxY))
        }
        path.close()
        return path
    }

}
