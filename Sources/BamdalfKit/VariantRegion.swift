import Foundation

struct VariantRegion: Sendable {
    private(set) var hasRecords = false
    private(set) var hasUnsupportedAlleles = false
    private(set) var bars: [GenomicInterval] = []
    /// One-based reference position immediately before each insertion (zero before the first base).
    private(set) var insertionBoundaries: [Int64] = []
    private static let bases = Set("ACGTN".utf8)

    mutating func add(_ line: String, in interval: GenomicInterval, overlaps: Bool) -> Bool {
        if overlaps { return addRecord(line, on: interval.reference) }
        var neighbor = VariantRegion()
        guard neighbor.addRecord(line, on: interval.reference) else { return false }
        for boundary in neighbor.insertionBoundaries where boundary == interval.start - 1 || boundary == interval.end {
            insertionBoundaries.append(boundary)
            hasRecords = true
        }
        return true
    }

    private mutating func addRecord(_ line: String, on contig: String) -> Bool {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 7, let position = Int64(fields[1]), position >= 1 else { return false }
        let reference = Array(fields[3].uppercased().utf8)
        guard !reference.isEmpty, Int64(reference.count - 1) <= Int64.max - position else { return false }
        hasRecords = true
        for allele in fields[4].split(separator: ",", omittingEmptySubsequences: false) {
            let alternate = Array(allele.uppercased().utf8)
            guard !alternate.isEmpty, alternate != reference,
                  alternate.allSatisfy(Self.bases.contains), reference.allSatisfy(Self.bases.contains) else {
                hasUnsupportedAlleles = true
                continue
            }
            if alternate.count != reference.count {
                let prefix = zip(reference, alternate).prefix(while: ==).count
                let suffix = zip(reference.dropFirst(prefix).reversed(), alternate.dropFirst(prefix).reversed())
                    .prefix(while: ==).count
                if prefix + suffix == alternate.count {
                    bars.append(GenomicInterval(reference: contig, start: position + Int64(prefix),
                                                end: position + Int64(reference.count - suffix - 1)))
                } else if prefix + suffix == reference.count {
                    insertionBoundaries.append(position + Int64(prefix - 1))
                } else {
                    hasUnsupportedAlleles = true
                }
                continue
            }
            var index = 0
            while index < reference.count {
                let start = index
                while index < reference.count && reference[index] != alternate[index] { index += 1 }
                if index > start {
                    bars.append(GenomicInterval(reference: contig, start: position + Int64(start),
                                                end: position + Int64(index - 1)))
                } else {
                    index += 1
                }
            }
        }
        return true
    }
}
