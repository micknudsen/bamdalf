import CBAM
import Foundation

private struct VCFContigConflict: LocalizedError {
    let filename: String
    let reason: String
    var errorDescription: String? { "\(filename): \(reason)" }
}

/// Keeps the opened BGZF stream, header and the explicitly selected index together.
final class VCFFile: @unchecked Sendable {
    let url: URL
    let isEmpty: Bool
    private let handle: OpaquePointer

    init(_ url: URL, index: URL) throws {
        var message = [CChar](repeating: 0, count: 512)
        var indexFailed: Int32 = 0
        var empty: Int32 = 0
        guard let handle = bamdalf_vcf_open(url.path, index.path, &message, message.count, &indexFailed, &empty) else {
            throw FileOpenError(fileURL: indexFailed == 0 ? url : index,
                                message: message.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        self.url = url
        self.handle = handle
        isEmpty = empty != 0
    }

    func validate(contigs: [ReferenceSequence]) throws {
        if isEmpty && bamdalf_vcf_has_declarations(handle) == 0 { return }
        var sharesName = false
        for contig in contigs {
            var length: UnsafePointer<CChar>?
            var md5: UnsafePointer<CChar>?
            guard bamdalf_vcf_contig(handle, contig.name, &length, &md5) != 0 else { continue }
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

    private func headerValue(_ field: UnsafePointer<CChar>?) -> String? {
        field.map { String(cString: $0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    }

    deinit { bamdalf_vcf_close(handle) }
}
