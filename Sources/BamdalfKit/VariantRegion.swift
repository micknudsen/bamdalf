import Foundation

enum VariantMarker: Sendable {
    case bar(GenomicInterval)
    /// One-based reference position before the insertion, or zero before the first base.
    case insertion(after: Int64)

    static func markers(reference: [UInt8], alternate: [UInt8], contig: String, position: Int64) -> [Self] {
        let bases = "ACGTN".utf8
        guard !alternate.isEmpty, alternate != reference,
              alternate.allSatisfy(bases.contains), reference.allSatisfy(bases.contains) else { return [] }
        if alternate.count != reference.count {
            let prefix = zip(reference, alternate).prefix(while: ==).count
            let suffix = zip(reference.dropFirst(prefix).reversed(), alternate.dropFirst(prefix).reversed())
                .prefix(while: ==).count
            if prefix + suffix == alternate.count {
                return [.bar(GenomicInterval(reference: contig, start: position + Int64(prefix),
                                             end: position + Int64(reference.count - suffix - 1)))]
            }
            if prefix + suffix == reference.count { return [.insertion(after: position + Int64(prefix - 1))] }
            return []
        }
        var markers: [Self] = []
        var index = 0
        while index < reference.count {
            let start = index
            while index < reference.count && reference[index] != alternate[index] { index += 1 }
            if index > start {
                markers.append(.bar(GenomicInterval(reference: contig, start: position + Int64(start),
                                                    end: position + Int64(index - 1))))
            } else {
                index += 1
            }
        }
        return markers
    }
}

struct VariantSite: Sendable {
    struct ID: Hashable, Sendable {
        let contig: String
        let position: Int64
        let reference: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.position == rhs.position && lhs.reference == rhs.reference && lhs.contig.utf8.elementsEqual(rhs.contig.utf8)
        }
    }

    struct Record: Sendable {
        let alt: String
        let id: String
        let quality: String
        let filter: String

        var detail: String { "ALT \(alt) · ID \(id) · QUAL \(quality) · FILTER \(filter)" }
    }

    let id: ID
    var alternates: [String] = []
    var markers: [VariantMarker] = []
    var records: [Record] = []

    mutating func add(_ record: Record, supportedAlternates: [String], markers: [VariantMarker]) {
        for alternate in supportedAlternates where !alternates.contains(alternate) {
            alternates.append(alternate)
        }
        self.markers += markers
        records.append(record)
    }

    var recordDetails: String { records.map(\.detail).joined(separator: "\n") }

    var heading: String {
        "\(id.contig):\(formatCoordinate(id.position)) · \(id.reference) → \(alternates.joined(separator: ", "))"
    }
}

struct VariantRegion: Sendable {
    private(set) var hasOverlappingRecords = false
    private(set) var hasUnsupportedAlleles = false
    private(set) var sites: [VariantSite] = []

    private var siteIndices: [VariantSite.ID: Int] = [:]

    mutating func add(_ line: String, in interval: GenomicInterval, overlaps: Bool) -> Bool {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 7, fields.allSatisfy({ !$0.isEmpty }),
              let position = Int64(fields[1]), position >= 1 else { return false }
        let reference = Array(fields[3].uppercased().utf8)
        guard Int64(reference.count - 1) <= Int64.max - position else { return false }
        if overlaps { hasOverlappingRecords = true }
        var markers: [VariantMarker] = []
        var alternates: [String] = []
        for allele in fields[4].split(separator: ",", omittingEmptySubsequences: false) {
            guard !allele.isEmpty else { return false }
            let shapes = VariantMarker.markers(reference: reference, alternate: Array(allele.uppercased().utf8),
                                               contig: interval.reference, position: position)
            if shapes.isEmpty {
                if overlaps { hasUnsupportedAlleles = true }
            } else {
                alternates.append(String(allele))
                markers += shapes
            }
        }
        guard !markers.isEmpty else { return true }
        // Padding records are fetched to find insertions on either edge. Projection clips
        // their other markers, while inspection can still describe the complete record.
        let id = VariantSite.ID(contig: String(fields[0]), position: position, reference: String(fields[3]))
        let index = siteIndices[id] ?? sites.count
        if index == sites.count {
            siteIndices[id] = index
            sites.append(VariantSite(id: id))
        }
        let record = VariantSite.Record(alt: String(fields[4]), id: String(fields[2]),
                                        quality: String(fields[5]), filter: String(fields[6]))
        sites[index].add(record, supportedAlternates: alternates, markers: markers)
        return true
    }
}
