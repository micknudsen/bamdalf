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

    private func columnX(_ position: Int64, in target: GenomicInterval, scale: CGFloat) -> CGFloat {
        (CGFloat(position - target.start) - presentation.previewOffsetInBases) * scale
    }

    private static func pointedSegment(in record: Alignment) -> Int? {
        let block: (AlignmentSegment) -> Bool = { $0.kind == .aligned || $0.kind == .softClip }
        return record.isReverse ? record.segments.firstIndex(where: block) : record.segments.lastIndex(where: block)
    }

    override func inspectionAction(at point: NSPoint) -> (() -> Void)? {
        guard let target = presentation.target, let inspect, point.y >= 0 else { return nil }
        let row = Int(point.y / Self.rowHeight)
        guard Self.bodyY(for: row).contains(point.y) else { return nil }
        let scale = bounds.width / CGFloat(target.end - target.start + 1)
        let position = target.start + Int64(point.x / scale)
        for record in presentation.alignments where record.row == row {
            guard let index = record.segments.firstIndex(where: { $0.start <= position && position < $0.end }) else { continue }
            let segment = record.segments[index]
            let y = Self.bodyY(for: row).lowerBound
            let x = columnX(segment.start, in: target, scale: scale)
            let rect = NSRect(x: x, y: y, width: CGFloat(segment.end - segment.start) * scale, height: 12)
            switch segment.kind {
            case .aligned, .softClip:
                guard Self.bodyPath(in: rect, pointed: index == Self.pointedSegment(in: record),
                                    reverse: record.isReverse).contains(point) else { continue }
            case .deletion, .skip:
                guard abs(point.y - rect.midY) <= 1 else { continue }
            case .insertion: continue
            }
            let aligned = scale >= 1 && segment.kind == .aligned
            let base = aligned ? AlignmentInspection.Base(position: position, segment: segment) : nil
            let selection = AlignmentInspection(record: record, contig: target.reference, base: base)
            return { inspect(selection) }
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
                let x = columnX(segment.start, in: target, scale: scale)
                let width = CGFloat(segment.end - segment.start) * scale
                switch segment.kind {
                case .aligned:
                    let rect = NSRect(x: x, y: y, width: width, height: 12)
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
                    path.move(to: NSPoint(x: x, y: y + 6))
                    path.line(to: NSPoint(x: x + width, y: y + 6))
                    path.stroke()
                case .insertion:
                    // Clip decoration to this record's full drawn extent. It
                    // cannot widen the genomic axis or force retained rows apart.
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: NSRect(x: CGFloat(Double(alignment.drawnStart - target.start) - presentation.previewOffsetInBases) * scale,
                                              y: y - 1, width: CGFloat(alignment.drawnEnd - alignment.drawnStart + 1) * scale,
                                              height: 14)).addClip()
                    NSColor.systemPurple.setStroke()
                    let path = NSBezierPath()
                    path.lineWidth = 1.5
                    path.move(to: NSPoint(x: x, y: y))
                    path.line(to: NSPoint(x: x, y: y + 12))
                    for edge in [y, y + 12] {
                        path.move(to: NSPoint(x: x - 2, y: edge))
                        path.line(to: NSPoint(x: x + 2, y: edge))
                    }
                    path.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                case .softClip:
                    if let sequence = segment.sequence {
                        NSGraphicsContext.saveGraphicsState()
                        if index == point {
                            Self.bodyPath(in: NSRect(x: x, y: y, width: width, height: 12),
                                          pointed: true, reverse: alignment.isReverse).addClip()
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
                        Self.drawOutline(in: NSRect(x: x, y: y, width: width, height: 12),
                                         pointed: index == point, reverse: alignment.isReverse)
                    }
                }
            }
            if let selection, selection.record.id == alignment.id {
                let left = columnX(alignment.drawnStart, in: target, scale: scale)
                let width = CGFloat(alignment.drawnEnd - alignment.drawnStart + 1) * scale
                let outline = NSBezierPath(rect: NSRect(x: left - 0.5, y: y - 0.5, width: width + 1, height: 13))
                NSColor.controlAccentColor.setStroke()
                outline.lineWidth = 1
                outline.stroke()
                if scale >= 1, let base = selection.base?.position {
                    let x = columnX(base, in: target, scale: scale)
                    NSColor.controlAccentColor.setFill()
                    for edge in [y - 3, y + 13] {
                        NSRect(x: x, y: edge, width: scale, height: 2).fill()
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
