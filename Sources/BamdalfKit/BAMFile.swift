import Foundation
import CBAM

public struct ReferenceSequence: Equatable, Sendable {
    public let name: String
    public let length: Int64
    public let m5: String?

    init(name: String, length: Int64, m5: String? = nil) {
        self.name = name
        self.length = length
        self.m5 = m5
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name.utf8.elementsEqual(rhs.name.utf8) && lhs.length == rhs.length && lhs.m5 == rhs.m5
    }
}

/// Optional-query limits. Mandatory queries omit this budget and remain complete.
public struct RegionalQueryBudget: Sendable {
    public let maximumRecords: Int
    public let maximumBytes: Int

    public init(maximumRecords: Int, maximumBytes: Int) {
        precondition(maximumRecords > 0 && maximumBytes > 0)
        self.maximumRecords = maximumRecords
        self.maximumBytes = maximumBytes
    }
}

/// A stopped optional query contributes no records or completed coverage.
public struct RegionalQueryBudgetExceeded: Error, Sendable {}

/// Owns one opened BAM/header/index. Native access stays inside this actor.
public actor BAMFile {
    public nonisolated let url: URL
    public nonisolated let indexURL: URL
    public nonisolated let references: [ReferenceSequence]
    private let handle: BAMHandle

    public static func open(_ url: URL, indexURL: URL) async throws -> BAMFile {
        try await Task.detached { try BAMFile(url, indexURL: indexURL) }.value
    }

    /// Reuse the open reader if either path no longer identifies its original file.
    nonisolated func inspectionReader() async -> BAMFile {
        guard let reader = try? await Self.open(url, indexURL: indexURL),
              bamdalf_bam_same_source(handle.pointer, reader.handle.pointer) != 0 else { return self }
        return reader
    }

    public func alignments(in interval: GenomicInterval, budget: RegionalQueryBudget? = nil) throws -> [Alignment] {
        try Task.checkCancellation()
        guard let referenceLength = references.contig(named: interval.reference)?.length,
              let query = bamdalf_query_open(handle.pointer, interval.reference, interval.start - 1, interval.end) else {
            throw RegionalLoadError(interval: interval, message: "Could not query the selected BAM index.")
        }
        defer { bamdalf_query_close(query) }
        var result: [Alignment] = []
        var decodedRecords = 0
        var retainedBytes = 0
        while true {
            // The actor never suspends with a live iterator. Cancellation closes
            // it before another task can seek the shared native BAM handle.
            // A blocking HTSlib read itself cannot be interrupted here.
            try Task.checkCancellation()
            let status = bamdalf_query_next(query)
            try Task.checkCancellation()
            if status == -1 { return result }
            guard status >= 0 else {
                throw RegionalLoadError(interval: interval, message: "Could not decode alignment data from the selected BAM/index.")
            }
            decodedRecords += 1
            if let budget, decodedRecords > budget.maximumRecords { throw RegionalQueryBudgetExceeded() }
            let flags = bamdalf_record_flags(query)
            if flags & 0x704 != 0 { continue }
            let namePointer = bamdalf_record_name(query)!
            var readGroup: UnsafePointer<CChar>?
            guard bamdalf_record_read_group(query, &readGroup) == 0 else {
                throw RegionalLoadError(interval: interval, message: "Alignment \(String(cString: namePointer)) has an invalid RG tag; expected a string (Z).")
            }
            let cigarCount = bamdalf_record_cigar_count(query)
            let sequenceLength = Int(bamdalf_record_sequence_length(query))
            if let budget {
                // Bound app allocations before expanding sequence/CIGAR. HTSlib
                // has already decoded one native record; its I/O buffers and a
                // pathological raw record are not a process-memory guarantee.
                let strings = Int(strlen(namePointer)) + (readGroup.map { Int(strlen($0)) } ?? 0)
                let workingBytes = 2 * MemoryLayout<Alignment>.stride + 256 + 2 * strings
                    + 8 * sequenceLength
                    + Int(cigarCount) * (2 * MemoryLayout<AlignmentSegment>.stride + 64)
                guard workingBytes <= budget.maximumBytes - retainedBytes else { throw RegionalQueryBudgetExceeded() }
            }
            let name = String(cString: namePointer)
            guard cigarCount > 0 else {
                throw RegionalLoadError(interval: interval, message: "Mapped alignment \(name) has no CIGAR.")
            }
            let start = bamdalf_record_start(query) + 1
            var reference = start
            var queryOffset = 0
            let sequence = try (0..<sequenceLength).map { index in
                if index & 255 == 0 { try Task.checkCancellation() }
                return UInt8(bitPattern: bamdalf_record_base(query, Int32(index)))
            }
            let qualities = bamdalf_record_qualities(query)
            var segments: [AlignmentSegment] = []
            var cigar = ""
            for index in 0..<cigarCount {
                if index & 255 == 0 { try Task.checkCancellation() }
                let operation = bamdalf_record_cigar(query, index)
                let length = Int(operation >> 4)
                guard length > 0 else {
                    throw RegionalLoadError(interval: interval, message: "Invalid zero-length CIGAR operation for \(name).")
                }
                let code = operation & 15
                let symbols = Array("MIDNSHP=X")
                guard code < symbols.count else {
                    throw RegionalLoadError(interval: interval, message: "Invalid CIGAR operation for \(name).")
                }
                cigar += "\(length)\(symbols[Int(code)])"
                switch code {
                case 0, 1, 4, 7, 8:
                    guard sequenceLength == 0 || queryOffset + length <= sequenceLength else {
                        throw RegionalLoadError(interval: interval, message: "CIGAR and sequence lengths differ for \(name).")
                    }
                    let bases = sequenceLength == 0 ? nil : String(decoding: sequence[queryOffset..<(queryOffset + length)], as: UTF8.self)
                    let queryStart = queryOffset
                    queryOffset += length
                    if code == 1 {
                        segments.append(AlignmentSegment(kind: .insertion, start: reference, end: reference,
                                                         sequence: bases, insertionLength: length))
                        continue
                    }
                    let softClip = code == 4
                    let segmentStart = softClip && reference == start ? start - Int64(length) : reference
                    let scores = sequenceLength > 0 && qualities?[0] != 255 ? qualities.map {
                        Data(bytes: $0.advanced(by: queryStart), count: length)
                    } : nil
                    segments.append(AlignmentSegment(kind: softClip ? .softClip : .aligned, start: segmentStart,
                                                     end: segmentStart + Int64(length), sequence: bases, qualities: scores))
                    if !softClip { reference += Int64(length) }
                case 2, 3:
                    segments.append(AlignmentSegment(kind: code == 2 ? .deletion : .skip,
                                                     start: reference, end: reference + Int64(length), sequence: nil))
                    reference += Int64(length)
                case 5, 6:
                    break
                default:
                    throw RegionalLoadError(interval: interval, message: "Cannot interpret CIGAR for \(name).")
                }
            }
            guard sequenceLength == 0 || queryOffset == sequenceLength else {
                throw RegionalLoadError(interval: interval, message: "CIGAR and sequence lengths differ for \(name).")
            }
            let alignment = Alignment(id: bamdalf_record_id(query), name: name, readGroup: readGroup.map { String(cString: $0) },
                                      cigar: cigar, flags: flags, mappingQuality: bamdalf_record_mapq(query),
                                      referenceStart: start,
                                      referenceEnd: reference - 1, segments: segments)
            guard start >= 1, alignment.indexedEnd <= referenceLength else {
                throw RegionalLoadError(interval: interval, message: "Alignment \(name) exceeds the reference bounds.")
            }
            guard alignment.overlapsQuery(interval) else { continue }
            if let budget {
                let bytes = alignment.estimatedStorageBytes
                guard bytes <= budget.maximumBytes - retainedBytes else { throw RegionalQueryBudgetExceeded() }
                retainedBytes += bytes
            }
            result.append(alignment)
        }
    }

    private init(_ url: URL, indexURL: URL) throws {
        var message = [CChar](repeating: 0, count: 1024)
        var indexFailed: Int32 = 0
        guard let pointer = bamdalf_bam_open(url.path, indexURL.path, &message, message.count, &indexFailed) else {
            throw FileOpenError(fileURL: indexFailed == 0 ? url : indexURL,
                                message: String(decoding: message.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        handle = BAMHandle(pointer)
        self.url = url
        self.indexURL = indexURL
        references = try (0..<bamdalf_reference_count(pointer)).map { reference in
            guard let rawName = bamdalf_reference_name(pointer, reference), let name = String(validatingCString: rawName) else {
                throw FileOpenError(fileURL: url, message: "Invalid UTF-8 contig name in BAM header.")
            }
            var digest: UnsafePointer<CChar>?
            guard bamdalf_reference_m5(pointer, reference, &digest) == 0 else {
                throw FileOpenError(fileURL: url, message: "Could not read the M5 header tag for \(name).")
            }
            return ReferenceSequence(name: name, length: bamdalf_reference_length(pointer, reference),
                                     m5: digest.map { String(cString: $0) })
        }
    }
}

// Only BAMFile owns/uses this handle. The wrapper permits safe destruction when
// the actor's last reference is released on a different executor.
private final class BAMHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { bamdalf_bam_close(pointer) }
}
