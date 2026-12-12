import CBAM
import Foundation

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

    deinit { bamdalf_vcf_close(handle) }
}
