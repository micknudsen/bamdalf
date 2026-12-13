import CBAM
import Foundation

private struct VCFContigConflict: LocalizedError {
    let filename: String
    let reason: String
    var errorDescription: String? { "\(filename): \(reason)" }
}

/// Keeps the opened BGZF stream, header and the explicitly selected index together.
actor VCFFile {
    let url: URL
    let isEmpty: Bool
    private let handle: VCFHandle

    init(_ url: URL, index: URL) throws {
        var message = [CChar](repeating: 0, count: 512)
        var indexFailed: Int32 = 0
        var empty: Int32 = 0
        guard let handle = bamdalf_vcf_open(url.path, index.path, &message, message.count, &indexFailed, &empty) else {
            throw FileOpenError(fileURL: indexFailed == 0 ? url : index,
                                message: message.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        self.url = url
        self.handle = VCFHandle(handle)
        isEmpty = empty != 0
    }

    nonisolated func validate(contigs: [ReferenceSequence]) throws {
        if isEmpty && bamdalf_vcf_has_declarations(handle.pointer) == 0 { return }
        var sharesName = false
        for contig in contigs {
            var length: UnsafePointer<CChar>?
            var md5: UnsafePointer<CChar>?
            guard bamdalf_vcf_contig(handle.pointer, contig.name, &length, &md5) != 0 else { continue }
            sharesName = true
            if let length = headerValue(length), Int64(length) != contig.length {
                throw VCFContigConflict(filename: url.lastPathComponent, reason: "Contig ‘\(contig.name)’ has length \(length) in the VCF and \(contig.length) in the viewer.")
            }
            if let digest = headerValue(md5), let expected = contig.m5,
               digest.caseInsensitiveCompare(expected) != .orderedSame {
                throw VCFContigConflict(filename: url.lastPathComponent, reason: "The VCF checksum for ‘\(contig.name)’ differs from the viewer’s sequence checksum.")
            }
        }
        guard sharesName else {
            throw VCFContigConflict(filename: url.lastPathComponent, reason: "The VCF and the viewer have no contig names in common.")
        }
    }

    private nonisolated func headerValue(_ field: UnsafePointer<CChar>?) -> String? {
        field.map { String(cString: $0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    }

    func variants(in interval: GenomicInterval) throws -> VariantRegion {
        try Task.checkCancellation()
        guard let query = bamdalf_vcf_query_open(handle.pointer, interval.reference, interval.start, interval.end) else {
            throw RegionalLoadError(interval: interval, message: "Could not query the selected VCF index.")
        }
        defer { bamdalf_vcf_query_close(query) }
        var line: UnsafePointer<CChar>?
        var result = VariantRegion()
        while true {
            try Task.checkCancellation()
            var overlaps: Int32 = 0
            let status = bamdalf_vcf_query_next(query, &line, &overlaps)
            if status == -1 { return result }
            guard status == 0, let line,
                  result.add(String(cString: line), in: interval, overlaps: overlaps != 0) else {
                throw RegionalLoadError(interval: interval, message: "Could not read the VCF interval.")
            }
        }
    }
}

// Validation only reads the opened header and index names. The file actor serializes stream access.
private final class VCFHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { bamdalf_vcf_close(pointer) }
}
