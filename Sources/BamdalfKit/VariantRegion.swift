import Foundation

struct VariantRegion: Sendable {
    private(set) var hasRecords = false
    private(set) var substitutions: [GenomicInterval] = []
    private static let bases = Set("ACGTN".utf8)

    mutating func add(_ line: String, on contig: String) -> Bool {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 7, let position = Int64(fields[1]), position >= 1 else { return false }
        let reference = Array(fields[3].uppercased().utf8)
        guard !reference.isEmpty, Int64(reference.count - 1) <= Int64.max - position else { return false }
        hasRecords = true
        for allele in fields[4].split(separator: ",") {
            let alternate = Array(allele.uppercased().utf8)
            guard alternate.count == reference.count, alternate.allSatisfy(Self.bases.contains),
                  reference.allSatisfy(Self.bases.contains) else { continue }
            var index = 0
            while index < reference.count {
                let start = index
                while index < reference.count && reference[index] != alternate[index] { index += 1 }
                if index > start {
                    substitutions.append(GenomicInterval(reference: contig, start: position + Int64(start),
                                                          end: position + Int64(index - 1)))
                } else {
                    index += 1
                }
            }
        }
        return true
    }
}
