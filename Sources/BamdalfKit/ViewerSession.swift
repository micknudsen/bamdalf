import Foundation

public struct FileOpenError: Error, Equatable, Sendable {
    public let fileURL: URL
    public let message: String
}

public struct IndexChoice: Equatable, Sendable {
    enum Source: String, Sendable {
        case bam = "BAM"
        case vcf = "VCF"
    }
    let source: Source
    public let fileURL: URL
    public let candidates: [URL]
}

public enum PanDirection: Sendable {
    case left, right
}

public enum ZoomDirection: Sendable {
    case `in`, out

    func resizedWidth(_ width: Int64, maximum: Int64) -> Int64 {
        switch self {
        case .in: width / 2 + width % 2
        case .out: width > maximum / 2 ? maximum : width * 2
        }
    }
}

/// Presentation shared by the application session and its native workspace.
public struct ViewerPresentation {
    public var windowTitle = "bamdalf"
    public var message = "No BAM file open"
    public var referenceURL: URL?
    public var referenceName: String?
    public var referenceBases: ReferenceRegion?
    public var bamURL: URL?
    public var indexURL: URL?
    public var references: [ReferenceSequence] = []
    public var intervalText = ""
    public var target: GenomicInterval?
    var inspectedColumn: InspectedSpan?
    var coverage: CoverageTrack?
    public var previewOffsetInBases = 0.0
    var visibleInterval: GenomicInterval? {
        guard let target, previewOffsetInBases != 0,
              let contig = references.contig(named: target.reference) else { return target }
        return target.visibleBases(atOffset: previewOffsetInBases, referenceLength: contig.length)
    }
    fileprivate var validationError: IntervalValidationError?
    public var intervalError: String? {
        get { validationError?.message }
        set { validationError = newValue.map { IntervalValidationError($0) } }
    }
    public var isAlignmentSuppressed = false
    public var isLoading = false
    public var isDownsampled = false
    fileprivate(set) var sampledOutInspectionID: UInt64?
    public var alignments: [Alignment] = []
    public var rowCount = 0
    public var verticalOffset = 0.0
    public var regionalError: RegionalLoadError?
    public var isOpening = false
    public var sessionID: UUID?
    public var intervalEntryAvailable: Bool { bamURL != nil || referenceURL != nil }
    public var openError: FileOpenError?
    public var indexChoice: IndexChoice?
}

@MainActor
public final class ViewerSession {
    public private(set) var presentation = ViewerPresentation() {
        didSet {
            if oldValue.target != presentation.target || oldValue.visibleInterval != presentation.visibleInterval {
                refreshVariants()
            }
            onPresentationChange?()
        }
    }
    public var onPresentationChange: (@MainActor () -> Void)?
    private(set) var variantRead: Task<Void, Never>?
    var loadVariants: @Sendable (VCFFile, GenomicInterval) async throws -> VariantRegion = { file, interval in
        try await file.variants(in: interval)
    }
    private(set) var variantTrack: VariantTrackContent?
    private(set) var selectedVCF: VCFFile? {
        didSet {
            refreshVariants()
            if case .variant = lastSuccessfulInspection?.selection { lastSuccessfulInspection = nil }
            if case .variant = inspection { closeInspection() }
            else { onPresentationChange?() }
        }
    }
    public private(set) var selectedReference: ReferenceBundle?
    let referenceAccess = ReferenceAccess()
    private var previewRead: Task<Void, Never>?
    private var previewDemand: GenomicInterval?
    private var failedPreviews: [GenomicInterval] = []
    private var navigationGeneration: UInt64 = 0
    private var viewportWidth = 0.0
    private let loadReferenceRegion: @Sendable (ReferenceBundle, GenomicInterval) async throws -> Data
    private var bam: BAMFile?
    private var groupReader: BAMFile?
    private(set) var inspection: PileupInspection? {
        didSet { onPresentationChange?() }
    }
    var displayedInspection: PileupInspection? {
        // A failed independent read still has a source of data while the viewport
        // is reading these bases. A failed or superseded viewport updates this state.
        guard case .group(let group) = inspection, case .unavailable = group.status,
              (dragOrigin ?? presentation).isLoading, let required = committedRequired,
              regionalData.missingCoverage(for: group.interval).allSatisfy({ $0.subtracting(required).isEmpty }) else { return inspection }
        return .group(CoverageGroupInspection(interval: group.interval))
    }
    private(set) var inspectionTask: Task<Void, Never>?
    private var openingID = UUID()
    private var scrollGeneration: UInt64 = 0
    private var lastSuccessful: ViewerPresentation?
    private var lastSuccessfulInspection: (selection: PileupInspection, wasLoading: Bool)?
    private var pendingPositionJump = false
    private var lastSuccessfulRecords: [Alignment] = []
    private var lastSuccessfulCoverage: GenomicInterval?
    private var sampling: AlignmentSampling
    private let samplingSeed: @Sendable () -> UInt64
    private var editorGeneration: UInt64 = 0
    private var draftGeneration: UInt64?
    private var regionalRequestID = UUID()
    private var regionalTask: Task<Void, Never>?
    private var dragOrigin: ViewerPresentation?
    private var dragFraction = 0.0
    private var deferredRegionalCompletion: (@MainActor () -> Void)?
    private var regionalData = RegionalData()
    private let alignmentVisibilityLimit: Int64
    private let tailSearchMargin: Int64 = 250
    private let loadRegion: @Sendable (BAMFile, GenomicInterval) async throws -> [Alignment]
    private let prefetch: PrefetchConfiguration
    private let loadPrefetchRegion: @Sendable (BAMFile, GenomicInterval, RegionalQueryBudget) async throws -> [Alignment]
    private(set) var prefetchTask: Task<Void, Never>?
    private var prefetchID = UUID()
    private struct PrefetchDemand {
        let required: GenomicInterval
        let desired: GenomicInterval
        let direction: PanDirection?
    }
    private var prefetchDemand: PrefetchDemand?
    private var prefetchMotionOrigin: GenomicInterval?
    private var requiredReadID: UUID?
    private var blockedPrefetch: [GenomicInterval] = []
    private var stoppedPrefetch = false
    private let loadFile: @Sendable (URL, URL) async throws -> BAMFile

    public init(prefetch: PrefetchConfiguration = .init(),
                loadBAM: (@Sendable (URL, URL) async throws -> BAMFile)? = nil,
                loadReferenceRegion: (@Sendable (ReferenceBundle, GenomicInterval) async throws -> Data)? = nil,
                loadRegion: (@Sendable (BAMFile, GenomicInterval) async throws -> [Alignment])? = nil,
                alignmentVisibilityLimit: Int64 = 10_000, samplingGroupBudget: Int = 2_000,
                samplingSeed: @escaping @Sendable () -> UInt64 = { UInt64.random(in: .min ... .max) },
                samplingPriority: (@Sendable (UInt64, [UInt8]) -> UInt64)? = nil,
                loadPrefetchRegion: (@Sendable (BAMFile, GenomicInterval, RegionalQueryBudget) async throws -> [Alignment])? = nil) {
        precondition(alignmentVisibilityLimit > 0)
        self.alignmentVisibilityLimit = alignmentVisibilityLimit
        self.sampling = AlignmentSampling(budget: samplingGroupBudget, priority: samplingPriority)
        self.samplingSeed = samplingSeed
        loadFile = loadBAM ?? BAMFile.open
        self.loadReferenceRegion = loadReferenceRegion ?? Self.readReference
        self.loadRegion = loadRegion ?? Self.readAlignments
        self.prefetch = prefetch
        self.loadPrefetchRegion = loadPrefetchRegion ?? Self.readAlignments
        regionalData = RegionalData(historicalLimit: prefetch.maximumBytes == 0 ? 8 : nil)
    }

    // Keep the default actor calls in the library. Swift 6.1 can emit a null
    // call target for these readers inside a public initializer's default arguments.
    private nonisolated static func readAlignments(_ bam: BAMFile, _ interval: GenomicInterval) async throws -> [Alignment] {
        try await bam.alignments(in: interval)
    }

    private nonisolated static func readAlignments(_ bam: BAMFile, _ interval: GenomicInterval,
                                                  _ budget: RegionalQueryBudget) async throws -> [Alignment] {
        try await bam.alignments(in: interval, budget: budget)
    }

    private nonisolated static func readReference(_ bundle: ReferenceBundle, _ interval: GenomicInterval) async throws -> Data {
        try await bundle.read(interval)
    }

    func closeInspection() {
        inspectionTask?.cancel()
        inspectionTask = nil
        inspection = nil
    }

    func inspect(_ sites: [VariantSite]) {
        inspectionTask?.cancel()
        inspectionTask = nil
        inspection = .variant(sites)
    }

    func inspect(_ selection: AlignmentInspection) {
        inspectionTask?.cancel()
        inspectionTask = nil
        var selected = selection
        selected.reference = nil
        guard let position = selected.alignedPosition, let bundle = selectedReference else {
            inspection = .alignment(selected)
            return
        }
        let point = GenomicInterval(reference: selected.contig, start: position, end: position)
        selected.reference = visibleReferenceBase(at: point)
        inspection = .alignment(selected)
        guard selected.reference == nil else { return }
        inspectionTask = Task {
            defer { if !Task.isCancelled { inspectionTask = nil } }
            let bases = try? await loadReferenceRegion(bundle, point)
            guard !Task.isCancelled, selectedReference === bundle, let letter = bases?.first else { return }
            selected.reference = letter
            inspection = .alignment(selected)
        }
    }

    private func visibleReferenceBase(at point: GenomicInterval) -> UInt8? {
        guard let region = presentation.referenceBases, region.interval.hasSameReference(as: point),
              region.interval.start <= point.start, point.start <= region.interval.end else { return nil }
        return region.bases[Int(point.start - region.interval.start)]
    }

    func inspect(_ group: CoverageGroupInspection) {
        inspectionTask?.cancel()
        inspectionTask = nil
        guard case .loading = group.status, let bam else {
            inspection = .group(group)
            return
        }
        let interval = group.interval
        let available = regionalData.available(for: interval)
        if available.missing.isEmpty {
            inspection = .group(group.measured(with: available.records))
            return
        }
        inspection = .group(group)
        inspectionTask = Task {
            defer { if !Task.isCancelled { inspectionTask = nil } }
            do {
                let reader = try await readerForGroupInspection(in: bam)
                let records = try await loadRegion(reader, interval)
                guard !Task.isCancelled, self.bam === bam else { return }
                let eligible = RegionalData.eligible(records, for: interval)
                inspection = .group(group.measured(with: eligible))
                admit(eligible, for: interval)
                refreshLoadingCoverage()
            } catch {
                guard !Task.isCancelled, self.bam === bam else { return }
                inspection = .group(CoverageGroupInspection(interval: interval, status: .unavailable))
            }
        }
    }

    /// The viewport can occupy its BAM handle for an entire indexed query.
    private func readerForGroupInspection(in source: BAMFile) async throws -> BAMFile {
        try Task.checkCancellation()
        if let groupReader { return groupReader }
        let reader = await source.inspectionReader()
        try Task.checkCancellation()
        guard bam === source else { throw CancellationError() }
        groupReader = reader
        return reader
    }

    func inspect(_ position: GenomicInterval) {
        guard let bam, let query = inspectionQuery(at: position) else { return }
        inspectionTask?.cancel()
        var selected = DepthInspection(position: position, reference: visibleReferenceBase(at: position))
        inspection = .depth(selected)
        let reference = selectedReference
        inspectionTask = Task {
            defer { if !Task.isCancelled { inspectionTask = nil } }
            var pointRead: [Alignment]?
            do {
                if let reference, selected.reference == nil {
                    let bases = try await loadReferenceRegion(reference, position)
                    try Task.checkCancellation()
                    selected.reference = bases.first
                    inspection = .depth(selected)
                }
                let available = regionalData.available(for: query)
                let records: [Alignment]
                if available.missing.isEmpty {
                    records = available.records
                } else {
                    let loaded = try await loadRegion(bam, query)
                    try Task.checkCancellation()
                    records = RegionalData.eligible(loaded, for: query)
                    pointRead = records
                }
                selected.status = .ready(BaseCounts(records: records, position: position.start, reference: selected.reference))
            } catch {
                selected.status = .unavailable
            }
            guard !Task.isCancelled, self.bam === bam, selectedReference === reference else { return }
            inspection = .depth(selected)
            if let pointRead {
                admit(pointRead, for: query)
                refreshLoadingCoverage()
            }
        }
    }

    private func inspectionQuery(at position: GenomicInterval) -> GenomicInterval? {
        guard let contig = bam?.references.contig(named: position.reference) else { return nil }
        // A leading insertion on an alignment starting at the next base supports this boundary.
        return GenomicInterval(reference: position.reference, start: position.start,
                               end: position.start < contig.length ? position.start + 1 : position.start)
    }

    public func openReference(_ url: URL?) async {
        guard let url else { return }
        let request = UUID()
        openingID = request
        presentation.isOpening = true
        presentation.openError = nil
        presentation.indexChoice = nil
        defer { if openingID == request { presentation.isOpening = false } }
        do {
            let bundle = try await Task.detached { try ReferenceBundle(opening: url) }.value
            guard openingID == request, !Task.isCancelled else { return }
            if let bam { try bundle.validateCompatibility(with: bam) }
            try selectedVCF?.validate(contigs: bundle.referenceSequences)
            try Task.checkCancellation()
            try referenceAccess.select(bundle) { selectedReference = bundle }
            await refreshReference()?.value
        } catch {
            guard openingID == request, !Task.isCancelled else { return }
            presentation.openError = FileOpenError(fileURL: url, message: error.localizedDescription)
        }
    }

    public func closeReference(confirmCloseBoth: (_ reason: String, _ closeBoth: @escaping @MainActor () -> Void) -> Void = { _, _ in }) {
        guard let reference = selectedReference else { return }
        if let vcf = selectedVCF, let conflict = conflictAfterClosingReference(with: vcf) {
            let previousBAM = bam
            confirmCloseBoth(conflict) { [weak self] in
                guard let self, selectedReference === reference, selectedVCF === vcf, bam === previousBAM else { return }
                closeVCF()
                removeReference()
            }
        } else {
            removeReference()
        }
    }

    private func conflictAfterClosingReference(with vcf: VCFFile) -> String? {
        guard let bam else {
            return "Closing the reference would leave \(vcf.url.lastPathComponent) without a BAM or reference."
        }
        do {
            try vcf.validate(contigs: bam.references)
            return nil
        } catch {
            return "Closing the reference would use \(bam.url.lastPathComponent) for coordinates. \(error.localizedDescription)"
        }
    }

    private func removeReference() {
        openingID = UUID()
        try? referenceAccess.select(nil) { selectedReference = nil }
        _ = refreshReference()
    }

    private func refreshReference() -> Task<Void, Never>? {
        let load = showSources(keepingInterval: true, keepingRows: bam != nil)
        // Refresh the selected coordinate after discarding the previous reference's visible bases.
        refreshInspection(inspection)
        return load
    }

    private func refreshInspection(_ selection: PileupInspection?) {
        switch selection {
        case .variant(let sites): inspect(sites)
        case .alignment(let selected): inspect(selected)
        case .depth(let selected): inspect(selected.position)
        case .group(let selected): inspect(selected)
        case nil: closeInspection()
        }
    }

    private func showSources(keepingInterval: Bool, keepingRows: Bool) -> Task<Void, Never>? {
        pendingPositionJump = false
        let prior = dragOrigin ?? presentation
        stopPreviewRead()
        failedPreviews.removeAll()
        retirePrefetch()
        regionalTask?.cancel()
        regionalTask = nil
        requiredReadID = nil
        regionalRequestID = UUID()
        dragOrigin = nil
        deferredRegionalCompletion = nil
        prefetchMotionOrigin = nil

        var next = ViewerPresentation()
        next.bamURL = bam?.url
        next.indexURL = bam?.indexURL
        if let bam { next.windowTitle = "\(bam.url.lastPathComponent) — bamdalf" }
        next.referenceURL = selectedReference?.url
        next.referenceName = selectedReference?.name
        next.references = selectedReference?.referenceSequences ?? bam?.references ?? []
        if next.intervalEntryAvailable {
            next.message = "Enter a genomic interval"
            next.sessionID = UUID()
        }
        let retainedTarget = prior.target.flatMap { target -> GenomicInterval? in
            guard keepingInterval, let contig = next.references.contig(named: target.reference),
                  target.end <= contig.length else { return nil }
            return target
        }
        if retainedTarget != nil, keepingRows, let previous = lastSuccessful?.target,
           isBAMContig(previous.reference) {
            // These rows still belong to this BAM. Recovery reads any newly required bases.
            lastSuccessful?.referenceBases = nil
        } else {
            discardRecovery()
        }
        guard let target = retainedTarget else {
            draftGeneration = nil
            presentation = next
            return nil
        }
        next.intervalText = draftGeneration == nil ? target.formatted : presentation.intervalText
        if let error = presentation.validationError, error.applies(to: next.references) {
            next.validationError = error
        }
        if keepingRows {
            next.target = target
            next.alignments = prior.alignments
            next.rowCount = prior.rowCount
            next.verticalOffset = presentation.verticalOffset
            next.isAlignmentSuppressed = prior.isAlignmentSuppressed
        }
        presentation = next
        return loadTarget(target, preservingPanContinuity: keepingRows, prefetchAfterLoad: true)
    }

    @discardableResult
    public func setViewportWidth(_ width: Double) -> Task<Void, Never>? {
        guard width.isFinite, width >= 0, width != viewportWidth else { return nil }
        let previousWidth = viewportWidth
        viewportWidth = width
        guard let target = (dragOrigin ?? presentation).target else { return nil }
        let referenceDetailChanged = (target.referenceScale(in: previousWidth) == nil) != (target.referenceScale(in: width) == nil)
        let previousGroup = coverageGroups(for: target, visible: target, width: previousWidth)?.size
        guard referenceDetailChanged || previousGroup != coverageGroups(for: target, visible: target, width: width)?.size else { return nil }
        _ = restoreDragOrigin()
        return loadTarget(target, preservingPanContinuity: true, prefetchAfterLoad: true)
    }

    public func editInterval(_ text: String) {
        guard !text.utf8.elementsEqual(presentation.intervalText.utf8) else { return }
        editorGeneration += 1
        draftGeneration = editorGeneration
        presentation.intervalText = text
        presentation.intervalError = nil
    }

    public func resetIntervalEditor() {
        draftGeneration = nil
        presentation.intervalText = presentation.target?.formatted ?? ""
        presentation.intervalError = nil
    }

    public func beginAlignmentDrag() {
        guard presentation.target != nil, !presentation.isOpening, dragOrigin == nil else { return }
        dragOrigin = presentation
        dragFraction = 0
    }

    /// Pointer displacement as a fraction of the viewport width, from pointer-down.
    @discardableResult
    public func previewAlignmentDrag(horizontalFraction: Double) -> Task<Void, Never>? {
        guard horizontalFraction.isFinite else { return nil }
        dragFraction = horizontalFraction
        let previous = presentation.target
        let previousOffset = presentation.previewOffsetInBases
        refreshDragPreview()
        if presentation.target != previous || presentation.previewOffsetInBases != previousOffset {
            startPrefetch(rollingFrom: previous)
        }
        return previewRead
    }

    private func refreshDragPreview() {
        guard let origin = dragOrigin, let target = origin.target,
              let reference = presentation.references.contig(named: target.reference) else { return }
        let minimum = 1 - target.start
        let maximum = reference.length - target.end
        let exactShift = min(Double(maximum), max(Double(minimum), -dragFraction * Double(target.end - target.start + 1)))
        let displacement = exactShift.rounded(.toNearestOrAwayFromZero)
        let shift = displacement <= Double(minimum) ? minimum
            : displacement >= Double(maximum) ? maximum : Int64(displacement)
        let preview = GenomicInterval(reference: target.reference, start: target.start + shift, end: target.end + shift)
        let remainder = exactShift - Double(shift)
        let visibleBases = preview.visibleBases(atOffset: remainder, referenceLength: reference.length)
        var next = presentation
        next.target = preview
        next.previewOffsetInBases = remainder
        let groups = coverageGroups(for: preview, visible: visibleBases, width: viewportWidth)
        let measured = groups?.interval ?? visibleBases
        let candidates = needsBAMRecords(for: target)
            ? regionalData.previewRecords(in: measured, required: requiredInterval(for: visibleBases, showingAlignments: !origin.isAlignmentSuppressed, groups: groups)) : []
        next.coverage = groups.map { groups in
            regionalData.missingCoverage(for: measured).isEmpty ? .ready(CoverageBars(groups: groups, records: candidates)) : .loading(groups)
        }
        let visibleRecords = measured == visibleBases ? candidates : RegionalData.visible(candidates, in: visibleBases)
        displaySample(origin.isAlignmentSuppressed ? [] : visibleRecords, in: &next, retaining: presentation.alignments)
        next.rowCount = max(presentation.rowCount, (next.alignments.map(\.row).max() ?? -1) + 1)
        next.isLoading = false
        if let bundle = selectedReference {
            let cached = [next.referenceBases, origin.referenceBases].compactMap { $0 }.first {
                $0.interval.start <= visibleBases.start && $0.interval.end >= visibleBases.end
            }
            if let cached { next.referenceBases = cached }
            if cached == nil && target.referenceScale(in: viewportWidth) != nil {
                readPreview(visibleBases, from: bundle)
            } else {
                stopPreviewRead()
            }
        }
        presentation = next
    }

    // Coalesce pointer motion to the latest visible interval while a bounded
    // optional read is running. A failed preview never completes a committed load.
    private func readPreview(_ interval: GenomicInterval, from bundle: ReferenceBundle) {
        guard previewDemand != interval else { return }
        previewDemand = interval
        guard previewRead == nil else { return }
        previewRead = Task {
            while !Task.isCancelled, let wanted = previewDemand {
                guard failedPreviews.count < 64,
                      !failedPreviews.contains(where: { $0.distance(to: wanted) == 0 }) else { break }
                do {
                    let bases = try await loadReferenceRegion(bundle, wanted)
                    guard !Task.isCancelled else { return }
                    if previewDemand == wanted { presentation.referenceBases = ReferenceRegion(interval: wanted, bases: bases) }
                } catch {
                    guard !Task.isCancelled else { return }
                    failedPreviews.append(wanted)
                }
                if previewDemand == wanted { break }
            }
            if !Task.isCancelled { previewRead = nil }
        }
    }

    private func stopPreviewRead() {
        previewRead?.cancel()
        previewRead = nil
        previewDemand = nil
    }

    @discardableResult
    public func endAlignmentDrag() -> Task<Void, Never>? {
        let preview = presentation
        let target = presentation.target
        guard let restored = restoreDragOrigin() else { return nil }
        if let target, target != restored.origin.target {
            presentation.alignments = preview.alignments
            presentation.rowCount = preview.rowCount
            presentation.intervalText = target.formatted
            return submitInterval(preservingPanContinuity: true, prefetchAfterLoad: false)
        }
        let task = regionalTask
        restored.completion?()
        return regionalTask ?? task
    }

    private func restoreDragOrigin() -> (origin: ViewerPresentation, completion: (@MainActor () -> Void)?)? {
        guard var origin = dragOrigin else { return nil }
        stopPreviewRead()
        let completion = deferredRegionalCompletion
        dragOrigin = nil
        deferredRegionalCompletion = nil
        origin.intervalText = presentation.intervalText
        origin.validationError = presentation.validationError
        origin.verticalOffset = presentation.verticalOffset
        origin.isOpening = presentation.isOpening
        origin.indexChoice = presentation.indexChoice
        origin.openError = presentation.openError
        presentation = origin
        refreshLoadingCoverage()
        return (origin, completion)
    }

    /// Pan by half the inclusive width, rounding an odd half up to a whole base.
    @discardableResult
    public func pan(_ direction: PanDirection) -> Task<Void, Never>? {
        guard let target = presentation.target,
              let reference = presentation.references.contig(named: target.reference) else { return nil }
        let width = target.end - target.start + 1
        let step = width / 2 + width % 2
        let shift: Int64
        switch direction {
        case .left: shift = -min(step, target.start - 1)
        case .right: shift = min(step, reference.length - target.end)
        }
        guard shift != 0 else { return nil }
        presentation.intervalText = GenomicInterval(reference: target.reference,
                                                    start: target.start + shift, end: target.end + shift).formatted
        return submitInterval(preservingPanContinuity: true, prefetchAfterLoad: false)
    }

    /// Halve (rounding up) or double width, breaking center ties toward lower coordinates.
    @discardableResult
    public func zoom(_ direction: ZoomDirection) -> Task<Void, Never>? {
        guard let target = presentation.target,
              let reference = presentation.references.contig(named: target.reference) else { return nil }
        let width = target.end - target.start + 1
        let newWidth = direction.resizedWidth(width, maximum: reference.length)
        guard newWidth != width else { return nil }
        let difference = width - newWidth
        let offset = difference / 2 - (difference < 0 && difference % 2 != 0 ? 1 : 0)
        let start = min(max(1, target.start + offset), reference.length - newWidth + 1)
        presentation.intervalText = GenomicInterval(reference: target.reference,
                                                    start: start, end: start + (newWidth - 1)).formatted
        return submitInterval()
    }

    /// Center on the base hit in the viewport; even-width center ties go left.
    @discardableResult
    public func zoom(_ direction: ZoomDirection, atHorizontalFraction fraction: Double) -> Task<Void, Never>? {
        guard fraction.isFinite, let target = presentation.target,
              let reference = presentation.references.contig(named: target.reference) else { return nil }
        let width = target.end - target.start + 1
        let newWidth = direction.resizedWidth(width, maximum: reference.length)
        guard newWidth != width else { return nil }
        let position = min(1, max(0, fraction)) * Double(width)
        let offset = position >= Double(width - 1) ? width - 1 : Int64(position)
        let locus = target.start + offset
        presentation.intervalText = GenomicInterval.centered(on: locus, span: newWidth, in: reference).formatted
        return submitInterval(preservingPanContinuity: true, prefetchAfterLoad: true)
    }

    @discardableResult
    public func submitInterval() -> Task<Void, Never>? {
        submitInterval(preservingPanContinuity: false, prefetchAfterLoad: true)
    }

    private func requiredInterval(for visible: GenomicInterval, showingAlignments: Bool, groups: CoverageGroups?) -> GenomicInterval {
        let measured = groups?.interval ?? visible
        guard showingAlignments else { return measured }
        let length = presentation.references.contig(named: visible.reference)!.length
        return GenomicInterval(reference: visible.reference,
                               start: min(measured.start, visible.start - min(tailSearchMargin, visible.start - 1)),
                               end: max(measured.end, visible.end + min(tailSearchMargin, length - visible.end)))
    }

    private var committedRequired: GenomicInterval? {
        let committed = dragOrigin ?? presentation
        guard let target = committed.target, isBAMContig(target.reference),
              needsBAMRecords(for: target) else { return nil }
        return requiredInterval(for: target, showingAlignments: !committed.isAlignmentSuppressed,
                                groups: coverageGroups(for: target, visible: target, width: viewportWidth))
    }

    private func admit(_ records: [Alignment], for interval: GenomicInterval) {
        let refreshPreview = dragOrigin != nil && previewRequired.map {
            !regionalData.missingCoverage(for: $0).isEmpty
        } == true
        let required = committedRequired
        regionalData.insert(records, for: interval, keeping: required ?? interval)
        if prefetch.maximumBytes > 0 {
            regionalData.trimOptional(keeping: required, recovery: lastSuccessfulCoverage,
                                      maximumBytes: prefetch.maximumBytes, chunkBases: prefetch.chunkBases)
        }
        if refreshPreview { refreshDragPreview() }
        refreshInspection(afterReading: interval)
    }

    private func refreshInspection(afterReading interval: GenomicInterval) {
        func completeRecords(for query: GenomicInterval) -> [Alignment]? {
            guard interval.distance(to: query) == 0 else { return nil }
            let available = regionalData.available(for: query)
            return available.missing.isEmpty ? available.records : nil
        }

        let measured: PileupInspection
        switch inspection {
        case .group(let group):
            if case .ready = group.status { return }
            guard let records = completeRecords(for: group.interval) else { return }
            measured = .group(group.measured(with: records))
        case .depth(var selected):
            if case .ready = selected.status { return }
            guard selectedReference == nil || selected.reference != nil,
                  let query = inspectionQuery(at: selected.position), let records = completeRecords(for: query) else { return }
            selected.status = .ready(BaseCounts(records: records, position: query.start, reference: selected.reference))
            measured = .depth(selected)
        default: return
        }
        // The region supplied the measurement before the independent inspection read.
        inspectionTask?.cancel()
        inspectionTask = nil
        inspection = measured
    }

    private var previewRequired: GenomicInterval? {
        guard let target = presentation.target, let visible = presentation.visibleInterval,
              needsBAMRecords(for: target) else { return nil }
        return requiredInterval(for: visible, showingAlignments: !presentation.isAlignmentSuppressed,
                                groups: coverageGroups(for: target, visible: visible, width: viewportWidth))
    }

    private func trimOptional() {
        if prefetch.maximumBytes > 0 {
            regionalData.trimOptional(keeping: committedRequired, recovery: lastSuccessfulCoverage,
                                      maximumBytes: prefetch.maximumBytes, chunkBases: prefetch.chunkBases)
        }
    }

    private func retirePrefetch() {
        prefetchID = UUID()
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchDemand = nil
    }

    private func suppressPrefetch(in interval: GenomicInterval) {
        blockedPrefetch.append(interval)
        // Failed reads and unretainable results share a bounded quiet backoff.
        // Required loads never consult it and may retry these ranges normally.
        if blockedPrefetch.count >= 64 { stoppedPrefetch = true }
    }

    /// Initial/jump/zoom fills establish both buffers. Rolling motion refreshes
    /// the latest demand only when a completed R-edge buffer runs low.
    private func startPrefetch(rollingFrom previous: GenomicInterval? = nil) {
        guard prefetch.maximumBytes > 0, !stoppedPrefetch, requiredReadID == nil,
              !presentation.isLoading, let bam, let target = presentation.target,
              bam.references.contig(named: target.reference) != nil, !presentation.isAlignmentSuppressed else { return }
        let required = previewRequired!
        let buffer = max(target.end - target.start + 1, tailSearchMargin)
        let length = presentation.references.contig(named: target.reference)!.length
        let desired = GenomicInterval(reference: target.reference,
                                       start: required.start - min(buffer, required.start - 1),
                                       end: required.end + min(buffer, length - required.end))
        let direction: PanDirection? = previous.flatMap {
            guard $0.hasSameReference(as: target), $0.start != target.start else { return nil }
            return target.start > $0.start ? .right : .left
        }
        if previous != nil {
            let threshold = Int64(Double(buffer) * prefetch.refillFraction)
            guard regionalData.missingCoverage(for: desired).contains(where: {
                max(0, $0.distance(to: required) - 1) <= threshold
            }) else { return }
        }
        prefetchDemand = PrefetchDemand(required: required, desired: desired, direction: direction)
        // A useful in-flight chunk can complete while motion coalesces into
        // this latest demand. Foreground reads retire the task separately.
        guard prefetchTask == nil else { return }
        let id = prefetchID
        prefetchTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { if prefetchID == id { prefetchTask = nil } }
            var attempted: [GenomicInterval] = []
            // Even failed/evicted chunks consume an attempt. This bounds work
            // without ever representing partial results as completed coverage.
            while prefetchID == id, !Task.isCancelled, !stoppedPrefetch, attempted.count < 80 {
                guard let demand = prefetchDemand else { break }
                let required = demand.required
                let missing = regionalData.missingCoverage(for: demand.desired)
                let candidates = missing.flatMap { Self.subtract(attempted + blockedPrefetch, from: $0) }
                guard let gap = candidates.min(by: {
                    let first = $0.distance(to: required), second = $1.distance(to: required)
                    if first != second { return first < second }
                    return demand.direction == .right ? $0.start > $1.start : $0.start < $1.start
                }) else { break }
                let interval: GenomicInterval
                if gap.start <= required.end && gap.end >= required.start {
                    let start = max(gap.start, required.start)
                    interval = GenomicInterval(reference: gap.reference, start: start,
                                                end: min(required.end, start + min(prefetch.chunkBases - 1, gap.end - start)))
                } else if gap.end < required.start {
                    interval = GenomicInterval(reference: gap.reference,
                                                start: max(gap.start, gap.end - min(prefetch.chunkBases - 1, gap.end - gap.start)), end: gap.end)
                } else {
                    interval = GenomicInterval(reference: gap.reference, start: gap.start,
                                                end: gap.start + min(prefetch.chunkBases - 1, gap.end - gap.start))
                }
                attempted.append(interval)
                do {
                    let budget = RegionalQueryBudget(maximumRecords: prefetch.maximumQueryRecords,
                                                     maximumBytes: min(prefetch.maximumQueryBytes, prefetch.maximumBytes))
                    let records = try await loadPrefetchRegion(bam, interval, budget)
                    guard self.bam === bam, prefetchID == id, !Task.isCancelled else { break }
                    admit(records, for: interval)
                    // Remember failed retention across motion updates, not
                    // just within this task. Otherwise each fractional pointer
                    // change can repeatedly read the same unretainable chunk.
                    if !regionalData.missingCoverage(for: interval).isEmpty {
                        suppressPrefetch(in: interval)
                        break
                    }
                } catch is CancellationError {
                    break
                } catch {
                    guard self.bam === bam, prefetchID == id, !Task.isCancelled else { break }
                    suppressPrefetch(in: interval)
                }
                await Task.yield()
            }
        }
    }

    private static func subtract(_ exclusions: [GenomicInterval], from interval: GenomicInterval) -> [GenomicInterval] {
        exclusions.reduce([interval]) { remaining, excluded in
            remaining.flatMap { $0.subtracting(excluded) }
        }
    }

    private func submitInterval(preservingPanContinuity: Bool, prefetchAfterLoad: Bool) -> Task<Void, Never>? {
        guard presentation.intervalEntryAvailable else { return nil }
        do {
            let entry = try IntervalEntry.parse(presentation.intervalText, references: presentation.references)
            let target: GenomicInterval
            let isPosition: Bool
            switch entry {
            case .interval(let interval):
                target = interval
                isPosition = false
            case .position(let position, let contig):
                target = .centered(on: position, span: positionJumpSpan(on: contig), in: contig)
                isPosition = true
            }
            if let restored = restoreDragOrigin(), target == restored.origin.target {
                restored.completion?()
            }
            draftGeneration = nil
            presentation.intervalText = target.formatted
            presentation.intervalError = nil
            if target == presentation.target {
                if isPosition {
                    pendingPositionJump = presentation.isLoading
                    if !isBAMContig(target.reference) { closeInspection() }
                }
                return regionalTask
            }
            pendingPositionJump = isPosition
            navigationGeneration = editorGeneration
            return loadTarget(target, preservingPanContinuity: preservingPanContinuity, prefetchAfterLoad: prefetchAfterLoad)
        } catch let error as IntervalValidationError {
            presentation.validationError = error
        } catch {
            presentation.intervalError = "Enter a valid reference:start-end interval."
        }
        return nil
    }

    private func isBAMContig(_ name: String) -> Bool {
        bam?.references.contig(named: name) != nil
    }

    private func positionJumpSpan(on destination: ReferenceSequence) -> Int64 {
        if let current = presentation.target, let scale = current.referenceScale(in: viewportWidth),
           isBAMContig(destination.name) || scale >= NucleotideCell.minimumLetterWidth {
            return current.end - current.start + 1
        }
        let readableSpan = (viewportWidth / NucleotideCell.minimumLetterWidth).rounded(.down)
        return max(1, Int64(exactly: readableSpan) ?? .max)
    }

    private func needsBAMRecords(for target: GenomicInterval) -> Bool {
        target.end - target.start + 1 <= alignmentVisibilityLimit || CoverageGroups.groupSize(for: target, width: viewportWidth) != nil
    }

    private func coverageGroups(for target: GenomicInterval, visible: GenomicInterval, width: Double) -> CoverageGroups? {
        guard let contig = bam?.references.contig(named: target.reference) else { return nil }
        return CoverageGroups(target: target, visible: visible, width: width, contigLength: contig.length)
    }

    private func refreshLoadingCoverage() {
        guard dragOrigin == nil, case .loading(let groups)? = presentation.coverage,
              regionalData.missingCoverage(for: groups.interval).isEmpty else { return }
        presentation.coverage = .ready(CoverageBars(groups: groups, records: regionalData.available(for: groups.interval).records))
    }

    private func loadTarget(_ target: GenomicInterval, preservingPanContinuity: Bool, prefetchAfterLoad: Bool) -> Task<Void, Never>? {
        if prefetchAfterLoad { retirePrefetch() }
        regionalTask?.cancel()
        let requestID = UUID()
        regionalRequestID = requestID
        presentation.regionalError = nil
        let generation = navigationGeneration
        let initialScrollGeneration = scrollGeneration
        let destinationInBAM = isBAMContig(target.reference)
        if !presentation.isLoading, let successful = lastSuccessful, successful.target == presentation.target {
            lastSuccessfulInspection = inspection.map { ($0, inspectionTask != nil) }
        }
        if pendingPositionJump && !destinationInBAM { closeInspection() }
        let suppressed = destinationInBAM && target.end - target.start + 1 > alignmentVisibilityLimit
        let previous = presentation.target
        prefetchMotionOrigin = prefetchAfterLoad ? nil : previous
        let continuous = !suppressed && !presentation.isAlignmentSuppressed && previous?.hasSameReference(as: target) == true
            && (preservingPanContinuity || (previous!.start <= target.end && previous!.end >= target.start))
        let queryBAM = destinationInBAM && needsBAMRecords(for: target) ? bam : nil
        let groups = coverageGroups(for: target, visible: target, width: viewportWidth)
        let required = requiredInterval(for: target, showingAlignments: !suppressed, groups: groups)
        if prefetch.maximumBytes > 0 {
            regionalData.trimOptional(keeping: queryBAM == nil ? nil : required, recovery: lastSuccessfulCoverage,
                                      maximumBytes: prefetch.maximumBytes, chunkBases: prefetch.chunkBases)
        }
        let available = queryBAM != nil ? regionalData.available(for: required) : (records: [], missing: [])
        let detail = target.referenceScale(in: viewportWidth) == nil ? nil : selectedReference
        if suppressed || !available.missing.isEmpty { retirePrefetch() }
        var next = presentation
        next.target = target
        next.message = suppressed ? "Zoom in to see alignments" : ""
        next.referenceBases = nil
        next.isLoading = detail != nil || !available.missing.isEmpty
        next.isAlignmentSuppressed = suppressed
        next.coverage = groups.map { groups in
            available.missing.contains { $0.distance(to: groups.interval) == 0 }
                ? .loading(groups) : .ready(CoverageBars(groups: groups, records: available.records))
        }
        displaySample(suppressed ? [] : RegionalData.visible(available.records, in: target),
                      in: &next, retaining: continuous ? presentation.alignments : [])
        if !continuous { next.verticalOffset = 0 }
        let availableRows = (next.alignments.map(\.row).max() ?? -1) + 1
        next.rowCount = continuous ? max(next.rowCount, availableRows) : availableRows
        next.regionalError = nil
        if suppressed { next.rowCount = 0 }
        presentation = next
        if !next.isLoading {
            pendingPositionJump = false
            regionalTask = nil
            requiredReadID = nil
            lastSuccessfulRecords = available.records
            lastSuccessfulCoverage = queryBAM == nil ? nil : required
            lastSuccessful = presentation
            trimOptional()
            startPrefetch(rollingFrom: prefetchMotionOrigin)
            return nil
        }
        requiredReadID = requestID
        regionalTask = Task {
            defer {
                if requiredReadID == requestID {
                    requiredReadID = nil
                    startPrefetch(rollingFrom: dragOrigin?.target ?? prefetchMotionOrigin)
                }
            }
            do {
                var region: ReferenceRegion?
                if let detail {
                    let bases = try await loadReferenceRegion(detail, target)
                    guard regionalRequestID == requestID else { return }
                    region = ReferenceRegion(interval: target, bases: bases)
                }
                var records = available.records
                for (index, missing) in available.missing.enumerated() {
                    guard let queryBAM else { return }
                    let loaded = try await loadRegion(queryBAM, missing)
                    guard self.bam === queryBAM else { return }
                    admit(loaded, for: missing)
                    // A superseded read or an intermediate gap can finish the active visible interval.
                    if regionalRequestID != requestID || index + 1 < available.missing.count {
                        refreshLoadingCoverage()
                    }
                    guard regionalRequestID == requestID else { return }
                    records = RegionalData.eligible(records + loaded, for: required)
                    if !suppressed && dragOrigin == nil && index + 1 < available.missing.count {
                        displaySample(RegionalData.visible(records, in: target), in: &presentation, retaining: presentation.alignments)
                        let requiredRows = (presentation.alignments.map(\.row).max() ?? -1) + 1
                        presentation.rowCount = continuous || scrollGeneration != initialScrollGeneration
                            ? max(presentation.rowCount, requiredRows) : requiredRows
                    }
                }
                if queryBAM != nil { admit(records, for: required) }
                completeRegionalLoad(.success((records, region)), requestID: requestID, generation: generation,
                                     initialScrollGeneration: initialScrollGeneration, continuous: continuous)
            } catch {
                let message = (error as? RegionalLoadError)?.message ?? error.localizedDescription
                let recovery = completeRegionalLoad(.failure(RegionalLoadError(interval: target, message: message)),
                                                    requestID: requestID, generation: generation,
                                                    initialScrollGeneration: initialScrollGeneration, continuous: continuous)
                await recovery?.value
            }
        }
        return regionalTask
    }

    @discardableResult
    private func completeRegionalLoad(_ result: Result<([Alignment], ReferenceRegion?), RegionalLoadError>, requestID: UUID,
                                      generation: UInt64, initialScrollGeneration: UInt64, continuous: Bool) -> Task<Void, Never>? {
        guard regionalRequestID == requestID else { return nil }
        if requiredReadID == requestID { requiredReadID = nil }
        if dragOrigin != nil {
            deferredRegionalCompletion = { [weak self] in
                self?.completeRegionalLoad(result, requestID: requestID, generation: generation,
                                           initialScrollGeneration: initialScrollGeneration, continuous: continuous)
            }
            startPrefetch(rollingFrom: dragOrigin?.target)
            return nil
        }
        switch result {
        case .success(let (records, region)):
            presentation.referenceBases = region
            if let region {
                failedPreviews.removeAll {
                    $0.hasSameReference(as: region.interval) && region.interval.start <= $0.start && region.interval.end >= $0.end
                }
            }
            let target = presentation.target!
            if case .loading(let groups)? = presentation.coverage {
                presentation.coverage = .ready(CoverageBars(groups: groups, records: records))
            }
            displaySample(presentation.isAlignmentSuppressed ? [] : RegionalData.visible(records, in: target),
                          in: &presentation, retaining: presentation.alignments)
            lastSuccessfulRecords = records
            lastSuccessfulCoverage = committedRequired
            let requiredRows = (presentation.alignments.map(\.row).max() ?? -1) + 1
            presentation.rowCount = continuous || scrollGeneration != initialScrollGeneration
                ? max(presentation.rowCount, requiredRows) : requiredRows
            presentation.isLoading = false
            lastSuccessful = presentation
            trimOptional()
            startPrefetch(rollingFrom: prefetchMotionOrigin)
        case .failure(let error):
            if let read = recoveryRead(for: error, requestID: requestID) {
                requiredReadID = requestID
                regionalTask = Task {
                    guard regionalRequestID == requestID else { return }
                    await read()
                    // Recheck the request, drag state and current grouping after the read.
                    let remaining = completeRegionalLoad(result, requestID: requestID, generation: generation,
                        initialScrollGeneration: initialScrollGeneration, continuous: continuous)
                    await remaining?.value
                }
                return regionalTask
            }
            restoreSuccessfulView(for: error, generation: generation)
        }
        pendingPositionJump = false
        presentation.isLoading = false
        regionalTask = nil
        return nil
    }

    public func scrollVertically(to offset: Double) {
        guard offset.isFinite else { return }
        let offset = max(0, offset)
        guard offset != presentation.verticalOffset else { return }
        scrollGeneration += 1
        presentation.verticalOffset = offset
    }

    private func displaySample(_ candidates: [Alignment], in view: inout ViewerPresentation, retaining previous: [Alignment]) {
        let sample = sampling.select(candidates)
        view.alignments = Self.pack(sample.records, retaining: previous)
        view.isDownsampled = sample.isDownsampled
        view.sampledOutInspectionID = sampledOutInspection(in: view, candidates: candidates)
    }

    private func sampledOutInspection(in view: ViewerPresentation, candidates: [Alignment]) -> UInt64? {
        guard view.isDownsampled, case .alignment(let selection) = inspection,
              !view.alignments.contains(where: { $0.id == selection.record.id }),
              candidates.contains(where: { $0.id == selection.record.id }) else { return nil }
        return selection.record.id
    }

    private static func pack(_ records: [Alignment], retaining previous: [Alignment] = []) -> [Alignment] {
        var result = records.sorted {
            $0.drawnStart == $1.drawnStart ? $0.id < $1.id : $0.drawnStart < $1.drawnStart
        }
        if previous.isEmpty {
            // With no fixed occupants, sorted newcomers only need each row's
            // final endpoint. Retained layouts below must also search gaps.
            var ends: [Int64] = []
            for index in result.indices {
                let start = result[index].drawnStart
                if let row = ends.firstIndex(where: { $0 < start }) {
                    result[index].row = row
                    ends[row] = result[index].drawnEnd
                } else {
                    result[index].row = ends.count
                    ends.append(result[index].drawnEnd)
                }
            }
            return result
        }
        let retained = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0.row) })
        var occupied: [[ClosedRange<Int64>]] = []
        for index in result.indices {
            guard let row = retained[result[index].id] else { continue }
            result[index].row = row
            while occupied.count <= row { occupied.append([]) }
            occupied[row].append(result[index].drawnStart...result[index].drawnEnd)
        }
        for index in result.indices {
            guard retained[result[index].id] == nil else { continue }
            let extent = result[index].drawnStart...result[index].drawnEnd
            if let row = occupied.firstIndex(where: { ranges in
                // Sorted extents let the common append case use only the last
                // bound; an earlier newcomer checks its two neighboring ranges.
                let position = insertionPosition(of: extent.lowerBound, in: ranges)
                return (position == 0 || ranges[position - 1].upperBound < extent.lowerBound)
                    && (position == ranges.count || ranges[position].lowerBound > extent.upperBound)
            }) {
                result[index].row = row
                let position = insertionPosition(of: extent.lowerBound, in: occupied[row])
                occupied[row].insert(extent, at: position)
            } else {
                result[index].row = occupied.count
                occupied.append([extent])
            }
        }
        return result
    }

    private static func insertionPosition(of start: Int64, in ranges: [ClosedRange<Int64>]) -> Int {
        if let last = ranges.last, last.lowerBound <= start { return ranges.count }
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = low + (high - low) / 2
            if ranges[middle].lowerBound < start { low = middle + 1 }
            else { high = middle }
        }
        return low
    }

    private var recoveryGroups: CoverageGroups? {
        lastSuccessful?.target.flatMap { coverageGroups(for: $0, visible: $0, width: viewportWidth) }
    }

    /// Resizing during a required read can change which BAM or reference bases
    /// the viewer needs to restore the previous successful interval.
    private func recoveryRead(for error: RegionalLoadError, requestID: UUID) -> (@MainActor () async -> Void)? {
        if let bam, let groups = recoveryGroups {
            let gaps = lastSuccessfulCoverage.map { groups.interval.subtracting($0) } ?? [groups.interval]
            if !gaps.isEmpty {
                return { await self.extendRecoveryCoverage(to: groups.interval, gaps: gaps, from: bam, requestID: requestID) }
            }
        }
        guard let bundle = selectedReference, let prior = lastSuccessful, let target = prior.target,
              prior.referenceBases == nil, target.referenceScale(in: viewportWidth) != nil else { return nil }
        guard target != error.interval else {
            discardRecovery()
            return nil
        }
        return {
            let bases = try? await self.loadReferenceRegion(bundle, target)
            guard self.regionalRequestID == requestID else { return }
            if let bases {
                self.lastSuccessful?.referenceBases = ReferenceRegion(interval: target, bases: bases)
            } else if target.referenceScale(in: self.viewportWidth) != nil {
                self.discardRecovery()
            }
        }
    }

    private func extendRecoveryCoverage(to interval: GenomicInterval, gaps: [GenomicInterval],
                                        from bam: BAMFile, requestID: UUID) async {
        var records = lastSuccessfulRecords
        for gap in gaps {
            let available = regionalData.available(for: gap)
            records += available.records
            for missing in available.missing {
                do {
                    records += try await loadRegion(bam, missing)
                    guard regionalRequestID == requestID else { return }
                } catch {
                    // A further resize may have removed some or all of these
                    // bases. Retry only the portion the new groups still need.
                    if regionalRequestID == requestID, let needed = recoveryGroups?.interval,
                       needed.start <= missing.start, needed.end >= missing.end {
                        discardRecovery()
                    }
                    return
                }
            }
        }
        let measured = GenomicInterval(reference: interval.reference,
            start: min(lastSuccessfulCoverage?.start ?? interval.start, interval.start),
            end: max(lastSuccessfulCoverage?.end ?? interval.end, interval.end))
        lastSuccessfulRecords = RegionalData.eligible(records, for: measured)
        lastSuccessfulCoverage = measured
    }

    private func discardRecovery() {
        lastSuccessful = nil
        lastSuccessfulInspection = nil
        lastSuccessfulCoverage = nil
        lastSuccessfulRecords = []
    }

    private func restoreSuccessfulView(for error: RegionalLoadError, generation: UInt64) {
        var restored = presentation
        restored.referenceBases = lastSuccessful?.referenceBases
        restored.target = lastSuccessful?.target
        restored.coverage = recoveryGroups.map { groups in
            .ready(CoverageBars(groups: groups, records: lastSuccessfulRecords))
        }
        restored.alignments = lastSuccessful?.alignments ?? []
        restored.rowCount = lastSuccessful?.rowCount ?? 0
        restored.verticalOffset = 0
        restored.message = lastSuccessful?.message ?? "Enter a genomic interval"
        restored.isLoading = false
        restored.isDownsampled = lastSuccessful?.isDownsampled ?? false
        restored.isAlignmentSuppressed = lastSuccessful?.isAlignmentSuppressed ?? false
        if let coverage = lastSuccessfulCoverage {
            // Restoration already holds a complete result, even if intervening
            // partial queries evicted its historical cache entries.
            regionalData.insert(lastSuccessfulRecords, for: coverage, keeping: coverage)
        }
        if draftGeneration == nil || draftGeneration! <= generation {
            restored.intervalText = restored.target?.formatted ?? ""
            restored.intervalError = nil
            draftGeneration = nil
        }
        restored.regionalError = RegionalLoadError(id: regionalRequestID, interval: error.interval, message: error.message)
        presentation = restored
        if pendingPositionJump { restoreSuccessfulInspection() }
        presentation.sampledOutInspectionID = sampledOutInspection(in: restored, candidates: lastSuccessfulRecords)
        trimOptional()
    }

    private func restoreSuccessfulInspection() {
        guard let saved = lastSuccessfulInspection else { closeInspection(); return }
        if saved.wasLoading || lastSuccessful?.sessionID != presentation.sessionID {
            refreshInspection(saved.selection)
        } else {
            // Completed offscreen details may outlive their cached records or reference bases.
            inspectionTask?.cancel()
            inspectionTask = nil
            inspection = saved.selection
        }
    }

    public func dismissRegionalError(_ id: UUID) {
        guard presentation.regionalError?.id == id else { return }
        presentation.regionalError = nil
    }

    public func dismissOpenError() {
        presentation.openError = nil
    }

    func openVCF(_ url: URL?) async {
        guard let url, presentation.intervalEntryAvailable else { return }
        await openIndexed(url, source: .vcf)
    }

    private func loadVCF(_ url: URL, index: URL) async {
        let request = openingID
        presentation.isOpening = true
        defer { if openingID == request { presentation.isOpening = false } }
        do {
            let contigs = presentation.references
            let file = try await Task.detached {
                let candidate = try VCFFile(url, index: index)
                try candidate.validate(contigs: contigs)
                return candidate
            }.value
            guard openingID == request, !Task.isCancelled else { return }
            selectedVCF = file
        } catch {
            guard openingID == request, !Task.isCancelled else { return }
            presentation.openError = error as? FileOpenError ?? FileOpenError(fileURL: url, message: error.localizedDescription)
        }
    }

    private func refreshVariants() {
        variantRead?.cancel()
        variantRead = nil
        variantTrack = nil
        guard let file = selectedVCF else { return }
        guard !file.isEmpty else {
            variantTrack = .message("No records in this VCF")
            return
        }
        guard let target = presentation.target, let interval = presentation.visibleInterval else { return }
        // A fractional pan queries the partly visible neighbor without changing the zoom.
        guard target.end - target.start < 10_000 else {
            variantTrack = .message("Zoom in to see variants")
            return
        }
        variantTrack = .loading
        variantRead = Task { [weak self, loadVariants] in
            let content: VariantTrackContent
            do {
                content = .markers(try await loadVariants(file, interval))
            } catch {
                content = .message("Could not load variants for this interval")
            }
            guard !Task.isCancelled, let self else { return }
            variantTrack = content
            onPresentationChange?()
        }
    }

    func closeVCF() { selectedVCF = nil }

    public func openBAM(_ url: URL?) async {
        guard let url else { return }
        await openIndexed(url, source: .bam)
    }

    private func openIndexed(_ url: URL, source: IndexChoice.Source) async {
        openingID = UUID()
        presentation.openError = nil
        presentation.indexChoice = nil
        presentation.isOpening = false
        let expected: [URL]
        let missing: String
        switch source {
        case .bam:
            let stem = url.deletingPathExtension()
            expected = [url.appendingPathExtension("bai"), stem.appendingPathExtension("bai"),
                        url.appendingPathExtension("csi"), stem.appendingPathExtension("csi")]
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            missing = "No supported BAM index was found beside \(url.lastPathComponent). Expected a sibling BAI or CSI index."
        case .vcf:
            expected = ["tbi", "csi"].map { url.appendingPathExtension($0) }
            missing = "Expected " + expected.map(\.lastPathComponent).joined(separator: " or ") + " beside the VCF."
        }
        let candidates = expected.filter { FileManager.default.fileExists(atPath: $0.path) }
        let choice = IndexChoice(source: source, fileURL: url, candidates: candidates)
        if candidates.count > 1 {
            presentation.indexChoice = choice
        } else if let index = candidates.first {
            await load(choice, index: index)
        } else {
            presentation.openError = FileOpenError(fileURL: url, message: missing)
        }
    }

    public func chooseIndex(_ url: URL?) async {
        let choice = presentation.indexChoice
        presentation.indexChoice = nil
        guard let url, let choice, choice.candidates.contains(url) else { return }
        await load(choice, index: url)
    }

    private func load(_ choice: IndexChoice, index: URL) async {
        switch choice.source {
        case .bam: await loadBAM(choice.fileURL, index: index)
        case .vcf: await loadVCF(choice.fileURL, index: index)
        }
    }

    private func loadBAM(_ url: URL, index: URL) async {
        let requestID = openingID
        presentation.isOpening = true
        defer {
            if requestID == openingID { presentation.isOpening = false }
        }
        do {
            let file = try await loadFile(url, index)
            guard requestID == openingID, !Task.isCancelled else { return }
            if let selectedReference {
                try selectedReference.validateCompatibility(with: file)
            } else {
                try selectedVCF?.validate(contigs: file.references)
            }
            try Task.checkCancellation()
            blockedPrefetch = []
            stoppedPrefetch = false
            closeInspection()
            bam = file
            groupReader = nil
            sampling.seed = samplingSeed()
            regionalData = RegionalData(historicalLimit: prefetch.maximumBytes == 0 ? 8 : nil)
            await showSources(keepingInterval: selectedReference != nil || selectedVCF != nil, keepingRows: false)?.value
        } catch let error as FileOpenError {
            guard requestID == openingID, !Task.isCancelled else { return }
            presentation.openError = error
        } catch {
            guard requestID == openingID, !Task.isCancelled else { return }
            presentation.openError = FileOpenError(fileURL: url, message: error.localizedDescription)
        }
    }
}
