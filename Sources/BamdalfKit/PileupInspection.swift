import Foundation

struct BaseCounts {
    private var canonical: [CanonicalBase: Int] = [:]
    private var ambiguous = 0
    private var unresolved = 0

    private var deletions = 0
    private var skips = 0
    private var unavailable = 0
    private var insertions = 0

    init(records: [Alignment], position: Int64, reference: UInt8?) {
        for record in records {
            // Padded CIGARs can contain multiple insertion operations at the same boundary.
            if record.segments.contains(where: { $0.kind == .insertion && $0.start - 1 == position }) {
                insertions += 1
            }
            for segment in record.segments where segment.start <= position && position < segment.end {
                switch segment.kind {
                case .aligned:
                    guard var sequence = segment.sequence else {
                        unavailable += 1
                        continue
                    }
                    let symbol = sequence.withUTF8 { $0[Int(position - segment.start)] }
                    countBase(symbol, reference: reference)
                case .deletion: deletions += 1
                case .skip: skips += 1
                case .softClip, .insertion: break
                }
            }
        }
    }

    private mutating func countBase(_ symbol: UInt8, reference: UInt8?) {
        let base = (symbol == 61 ? reference : symbol).flatMap { CanonicalBase($0) }
        if let base {
            canonical[base, default: 0] += 1
        } else if symbol == 61 {
            unresolved += 1
        } else {
            ambiguous += 1
        }
    }

    var summary: String {
        let depth = canonical.values.reduce(ambiguous + unresolved, +)
        func category(_ name: String, _ count: Int) -> String {
            guard depth > 0 else { return "\(name) \(count)" }
            let percent = (Double(count) / Double(depth)).formatted(.percent.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...2)))
            return "\(name) \(count) (\(percent))"
        }
        var fields = ["Base depth \(depth)"]
        for base in [CanonicalBase.a, .c, .g, .t] {
            fields.append(category(String(UnicodeScalar(base.rawValue)), canonical[base, default: 0]))
        }
        if ambiguous > 0 { fields.append(category("Ambiguous", ambiguous)) }
        if unresolved > 0 { fields.append(category("Unresolved =", unresolved)) }
        if deletions > 0 { fields.append("Deletions \(deletions)") }
        if skips > 0 { fields.append("Reference skips \(skips)") }
        if unavailable > 0 { fields.append("Sequence unavailable \(unavailable)") }
        if insertions > 0 { fields.append("Insertion after this base \(insertions)") }
        return fields.joined(separator: "   ")
    }
}

struct DepthInspection {
    let position: GenomicInterval
    var reference: UInt8?
    enum Status { case loading, ready(BaseCounts), unavailable }
    var status: Status = .loading

    var heading: String {
        let coordinate = "\(position.reference):\(formatCoordinate(position.start))"
        return reference.map { "\(coordinate) · Reference \(UnicodeScalar($0))" } ?? coordinate
    }

    var detail: String {
        switch status {
        case .loading: "Loading…"
        case .unavailable: "Counts unavailable"
        case .ready(let counts): counts.summary
        }
    }
}

struct CoverageGroupInspection {
    let interval: GenomicInterval
    enum Status { case loading, ready(Double), unavailable }
    var status: Status = .loading

    func measured(with records: [Alignment]) -> Self {
        let bars = CoverageBars(groups: CoverageGroups(singleGroup: interval), records: records)
        return Self(interval: interval, status: .ready(bars.means[0]))
    }

    var detail: String {
        switch status {
        case .loading: "Loading coverage…"
        case .unavailable: "Coverage unavailable"
        case .ready(let mean): "Mean depth " + formatMeanDepth(mean)
        }
    }
}

struct AlignmentInspection {
    let record: Alignment
    let contig: String
    struct Hit {
        let segment: AlignmentSegment
        /// Pileup drawing column. For an insertion this is the boundary's right column.
        let column: Int64
    }
    let hit: Hit?
    var alignedPosition: Int64? { hit?.segment.kind == .aligned ? hit?.column : nil }
    var reference: UInt8?

    var detail: String {
        let interval = "\(contig):\(formatCoordinate(record.referenceStart))–\(formatCoordinate(record.referenceEnd))"
        let strand = record.isReverse ? "Reverse (−)" : "Forward (+)"
        let mapq = record.mappingQuality == 255 ? "MAPQ unavailable (255)" : "MAPQ \(record.mappingQuality)"
        let placement = record.isSupplementary ? "Supplementary" : "Primary"
        let summary = [placement, interval, strand, "CIGAR \(record.cigar)", mapq].joined(separator: " · ")
        guard let hit else { return summary }
        let segment = hit.segment
        if segment.kind == .insertion {
            let boundary = segment.start == 1 ? "before \(contig):1" : "after \(contig):\(formatCoordinate(segment.start - 1))"
            let sequence = segment.sequence.map { "Inserted sequence \($0)" } ?? "Sequence unavailable"
            return summary + "\n\(segment.insertionLength) bp insertion \(boundary) · \(sequence)"
        }
        if segment.kind == .deletion || segment.kind == .skip {
            let kind = segment.kind == .deletion ? "Deletion" : "Reference skip"
            let interval = "\(contig):\(formatCoordinate(segment.start))–\(formatCoordinate(segment.end - 1))"
            return summary + "\n\(kind) · \(interval) · \(segment.end - segment.start) bp · Clicked \(contig):\(formatCoordinate(hit.column))"
        }
        let offset = Int(hit.column - segment.start)
        var sequence = segment.sequence
        let letter = sequence?.withUTF8 { $0[offset] }
        let location: String
        if segment.kind == .softClip {
            let leading = hit.column < record.referenceStart
            let boundary = leading ? record.referenceStart : record.referenceEnd
            let distance = abs(hit.column - boundary)
            let direction = leading ? "before the alignment start" : "after the alignment end"
            location = "\(distance) \(distance == 1 ? "base" : "bases") \(direction) at \(contig):\(formatCoordinate(boundary))"
        } else {
            location = "\(contig):\(formatCoordinate(hit.column))"
        }
        var baseFields = [location]
        if segment.kind == .aligned, letter == UInt8(ascii: "=") {
            if let base = reference.flatMap({ CanonicalBase($0) }) {
                baseFields.append("Read \(UnicodeScalar(base.rawValue)) (stored as =)")
            } else {
                baseFields.append("Read = (matches reference)")
            }
        } else if let letter {
            baseFields.append("Read \(UnicodeScalar(letter))")
        } else {
            baseFields.append("Read sequence unavailable")
        }
        if let reference { baseFields.append("Reference \(UnicodeScalar(reference))") }
        if letter != nil {
            if let score = segment.qualities?[offset], score != 255 {
                baseFields.append("Base quality \(score)")
            } else {
                baseFields.append("Base quality unavailable")
            }
        }
        return summary + "\n" + baseFields.joined(separator: " · ")
    }
}

enum PileupInspection {
    case variant([VariantSite])
    case depth(DepthInspection)
    case group(CoverageGroupInspection)
    case alignment(AlignmentInspection)

    var coverageInterval: GenomicInterval? {
        switch self {
        case .depth(let depth): depth.position
        case .group(let group): group.interval
        case .alignment, .variant: nil
        }
    }
}
