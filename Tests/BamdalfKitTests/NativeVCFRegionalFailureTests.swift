import AppKit
@testable import BamdalfKit
import Testing

extension NativeVCFOpenTests {
    private static let variantFailure = "Could not load variants for this interval"
    private static let omission = "Unsupported variants omitted"

    private func failureWindow(_ files: FixtureFiles, session: ViewerSession) throws -> InspectionWindow {
        let calls = try files.callset("regional-failure", named: "calls.vcf.gz", indexes: ["tbi"])
        return try InspectionWindow(session: session) { _, _, choose in choose(calls) }
    }

    private func openMixedTrack(in viewer: InspectionWindow) async throws -> NSView {
        try await viewer.enterInterval("chr1:305-342")
        try await viewer.openVCF(expectingFilename: "calls.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView {
            viewer.hasLabel(Self.omission) && (try? blueColumns(track, in: viewer)) == Array(64..<80)
        }
        return track
    }

    @Test(arguments: Sources.allCases)
    func regionalVCFFailureKeepsTheOtherTracksUsable(sources: Sources) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession()
        if sources != .reference { try await files.openedSession(fixture: "indels", session: session) }
        if sources != .bam {
            let bases = String(repeating: "A", count: 100) + String(repeating: "C", count: 38)
                + String(repeating: "A", count: 29862)
            await session.openReference(try files.reference("assembly.bref", fasta: ">chr1\n" + bases))
        }
        let viewer = try failureWindow(files, session: session)
        defer { viewer.window.close() }
        let track = try await openMixedTrack(in: viewer)

        // A valid substitution at 110 precedes a record with an empty ALT at 111.
        try await viewer.enterInterval("chr1:101-138")
        try await waitForView("The partial regional read is reported in the variant track") {
            viewer.visibleViews(in: track).contains { ($0 as? NSTextField)?.stringValue == Self.variantFailure }
        }
        #expect(viewer.hasLabel("calls.vcf.gz") && !viewer.hasLabel(Self.omission))
        #expect(!viewer.hasLabel("No VCF records in view") && viewer.window.attachedSheet == nil)
        #expect(try blueColumns(track, in: viewer).isEmpty)
        #expect(try viewer.intervalField.stringValue == "chr1:101-138")
        if sources != .bam {
            let row = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" })
            let image = try renderTrackBitmap(in: row, window: viewer.window, height: 20)
            let base = try #require(image.colorAt(x: 2, y: 8)?.usingColorSpace(.deviceRGB))
            #expect(base.blueComponent > base.redComponent && base.blueComponent > base.greenComponent)
        }
        if sources != .reference {
            try viewer.click(108, in: viewer.coverageTrack())
            let locus = sources == .both ? "chr1:108 · Reference C" : "chr1:108"
            try await viewer.expectPanel(locus, "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)")
            try viewer.click(108, in: viewer.stack, y: 9)
            try await waitForView { viewer.hasLabel("Alignment") && viewer.hasLabel("one-base") }
        }
        try await viewer.enterInterval("chr1:201-238")
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(144..<160) }
        #expect(!viewer.hasLabel(Self.variantFailure) && !viewer.hasLabel(Self.omission))

        // ALT=C, has a supported allele followed by a missing allele in the same record.
        try await viewer.enterInterval("chr1:501-538")
        try await waitForView { viewer.hasLabel(Self.variantFailure) }
        #expect(try blueColumns(track, in: viewer).isEmpty)
        #expect(!viewer.hasLabel(Self.omission))
    }
}

extension NativeVCFOpenTests {
    enum NewerView: CaseIterable {
        case navigation, replacement, close
    }

    @Test(arguments: NewerView.allCases, [false, true])
    func supersededVCFReadCannotChangeTheDisplayedView(newer: NewerView, oldReadFails: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession()
        session.loadVariants = { file, interval in
            let result = await Task { try await file.variants(in: interval) }.result
            _ = await gate.pauseIfArmed(interval.start)
            return try result.get()
        }
        try await files.openedSession(fixture: "indels", session: session)
        var selection = try files.callset("regional-failure", named: "original.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        let start: Int64 = oldReadFails ? 101 : 305
        let oldInterval = "chr1:\(start)-\(start + 37)"
        try await viewer.enterInterval(oldInterval)
        await gate.arm(start)
        try await viewer.openVCF(expectingFilename: "original.vcf.gz")
        try await gate.waitUntilPaused(start)
        let oldRead = try #require(session.variantRead)
        defer { Task { await gate.release(start) } }
        let track = try viewer.variantTrack()
        let showsNewerResult: () throws -> Bool
        switch newer {
        case .navigation:
            try await viewer.enterInterval("chr1:201-238")
            showsNewerResult = { try blueColumns(track, in: viewer) == Array(144..<160) }
        case .replacement:
            selection = try files.callset("split-sites", named: "replacement.vcf.gz", indexes: ["csi"])
            try await viewer.openVCF(expectingFilename: "replacement.vcf.gz")
            showsNewerResult = {
                try viewer.hasLabel("No VCF records in view") && blueColumns(track, in: viewer).isEmpty
            }
        case .close:
            try viewer.fileCommand("Close VCF")
            showsNewerResult = {
                !viewer.visibleViews(in: viewer.workspace).contains { $0.accessibilityLabel() == "Variant track" }
            }
        }
        try await waitForView { (try? showsNewerResult()) == true }
        await gate.release(start)
        await oldRead.value
        #expect(try showsNewerResult())
        #expect(!viewer.hasLabel(Self.variantFailure) && !viewer.hasLabel(Self.omission))
        #expect(viewer.hasLabel("original.vcf.gz") == (newer == .navigation))
        #expect(viewer.hasLabel("replacement.vcf.gz") == (newer == .replacement))
        #expect(try viewer.intervalField.stringValue == (newer == .navigation ? "chr1:201-238" : oldInterval))
    }
}

extension NativeVCFOpenTests {
    @Test(arguments: [false, true])
    func requiredReadFailureRestoresVariantsAtTheRecoveredInterval(failReference: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let failure = failReference ? "Reference read failed" : "BAM read failed"
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { file, interval in
            let bases = try await file.read(interval)
            if failReference && interval.start == 25_001 {
                await gate.pause(25_001)
                throw RegionalLoadError(interval: interval, message: failure)
            }
            return bases
        }, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            if !failReference && interval.start > 20_000 {
                await gate.pause(25_001)
                throw RegionalLoadError(interval: interval, message: failure)
            }
            return records
        })
        try await files.openedSession(fixture: "indels", session: session)
        await session.openReference(try files.reference("assembly.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30000)))
        let viewer = try failureWindow(files, session: session)
        defer { viewer.window.close() }
        let track = try await openMixedTrack(in: viewer)
        try viewer.typeInterval("chr1:25001-25038")
        try await gate.waitUntilPaused(25_001)
        defer { Task { await gate.release(25_001) } }
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        await gate.release(25_001)
        let alert = try await viewer.dismissErrorAlert()
        #expect(alert.contains("Could not load chr1:25,001-25,038") && alert.contains(failure))
        #expect(try viewer.intervalField.stringValue == "chr1:305-342")
        try await waitForView {
            viewer.hasLabel(Self.omission) && (try? blueColumns(track, in: viewer)) == Array(64..<80)
        }
        #expect(viewer.hasLabel("calls.vcf.gz") && !viewer.hasLabel(Self.variantFailure))
    }
}
