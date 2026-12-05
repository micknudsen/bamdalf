import AppKit
import BamdalfKit
import Testing

@MainActor
struct NativePositionNavigationTests {
    @Test(arguments: [false, true])
    func supersededReferenceOnlyJumpCannotChangeTheNewerBAMView(failLate: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let reference = try files.reference("extra.bref", fasta: ">tiny\n" + String(repeating: "A", count: 2000)
            + "\n>other_reference\n" + String(repeating: "G", count: 800)
            + "\n>extra\n" + String(repeating: "C", count: 800))
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { bundle, region in
            let bases = try await bundle.read(region)
            if region.reference == "extra" {
                await gate.pause(1)
                if failLate { throw RegionalLoadError(interval: region, message: "Earlier jump failed") }
            }
            return bases
        })
        let viewer = try InspectionWindow(session: await files.openedSession(session: session))
        defer { viewer.window.close() }
        await session.openReference(reference)
        try await viewer.enterInterval("tiny:91-128")
        try viewer.click(101)
        try await viewer.expectPanel("tiny:101 · Reference A", "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)")
        try viewer.typeInterval("extra:500")
        try #require(try viewer.intervalField.stringValue == "extra:481-518")
        await gate.waitFor(1)
        #expect(!viewer.panelIsOpen)
        // Same-target submission returns the running task so the assertion can wait for its late result.
        let earlier = session.submitInterval()
        try await viewer.expectJump("other_reference:201", displays: "other_reference:182-219")
        try viewer.click(201)
        let detail = "Base depth 1   A 0 (0%)   C 0 (0%)   G 1 (100%)   T 0 (0%)"
        try await viewer.expectPanel("other_reference:201 · Reference G", detail)
        try viewer.typeInterval("newer draft", submit: false)
        await gate.release(1)
        await earlier?.value
        #expect(try viewer.intervalField.stringValue == "newer draft")
        #expect(viewer.hasLabel("other_reference:182-219"))
        #expect(try viewer.coverageTrack().accessibilityValue() as? String == "1×")
        #expect(viewer.window.attachedSheet == nil)
        try await viewer.expectPanel("other_reference:201 · Reference G", detail)
    }

    @Test(arguments: [false, true])
    func failedReferenceOnlyJumpRestoresCompletedOffscreenDetails(inspectAlignment: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let reference = try files.reference("extra.bref", fasta: ">tiny\n" + String(repeating: "A", count: 2000)
            + "\n>other_reference\n" + String(repeating: "G", count: 800) + "\n>extra\nACGT")
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { bundle, region in
            if region.reference == "extra" || region.start == region.end {
                throw RegionalLoadError(interval: region, message: "Reference read failed")
            }
            return try await bundle.read(region)
        })
        let viewer = try InspectionWindow(session: await files.openedSession(session: session))
        defer {
            if let sheet = viewer.window.attachedSheet { viewer.window.endSheet(sheet) }
            viewer.window.close()
        }
        await session.openReference(reference)
        try await viewer.enterInterval("tiny:91-128")
        let heading: String
        let detail: String
        if inspectAlignment {
            try viewer.click(102, in: viewer.stack)
            heading = "pair1"
            detail = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\ntiny:102 · Read C · Reference A · Base quality 40"
        } else {
            try viewer.click(101)
            heading = "tiny:101 · Reference A"
            detail = "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)"
        }
        try await viewer.expectPanel(heading, detail)
        try await viewer.expectJump("other_reference:201", displays: "other_reference:182-219")
        try viewer.typeInterval("extra:2")
        try #require(!viewer.panelIsOpen)
        try await viewer.waitForRegion()
        #expect(viewer.window.attachedSheet != nil)
        #expect(try viewer.intervalField.stringValue == "other_reference:182-219")
        try await viewer.expectPanel(heading, detail)
        #expect(viewer.hasLabel("outside current view"))
    }

    enum InitialPanel: CaseIterable { case closed, depth, alignment }

    @Test(arguments: InitialPanel.allCases)
    func failedJumpRestoresTheSuccessfulViewAndItsInspection(panel: InitialPanel) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.end == 1268 {
                await gate.pause(1268)
                throw RegionalLoadError(interval: interval, message: "Controlled read failure")
            }
            if interval.end == 1001 { await gate.pause(1001) }
            return try await file.alignments(in: interval)
        })
        let viewer = try InspectionWindow(session: await files.openedSession(session: session))
        defer {
            if let sheet = viewer.window.attachedSheet { viewer.window.endSheet(sheet) }
            viewer.window.close()
        }
        let original = "tiny:91-128"
        try await viewer.enterInterval(original)
        let depth = "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)"
        let alignment = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\ntiny:102 · Read C · Base quality 40"
        func checkPanel() async throws {
            switch panel {
            case .closed: #expect(!viewer.panelIsOpen)
            case .depth: try await viewer.expectPanel("tiny:101", depth)
            case .alignment: try await viewer.expectPanel("pair1", alignment)
            }
        }
        switch panel {
        case .closed: break
        case .depth: try viewer.click(101)
        case .alignment: try viewer.click(102, in: viewer.stack)
        }
        try await checkPanel()
        try viewer.typeInterval("tiny:1000")
        try #require(try viewer.intervalField.stringValue == "tiny:981-1,018")
        await gate.waitFor(1268)
        try await checkPanel()
        #expect(viewer.hasLabel("outside current view") == (panel != .closed))
        try viewer.click(1000)
        try await viewer.expectPanel("tiny:1,000", "Loading…")
        await gate.waitFor(1001)
        if panel == .depth { try viewer.typeInterval("newer draft", submit: false) }
        await gate.release(1268)
        try await viewer.waitForRegion()
        await gate.release(1001)
        try #require(viewer.window.attachedSheet != nil)
        #expect(try viewer.intervalField.stringValue == (panel == .depth ? "newer draft" : original))
        let ruler = try #require(viewer.workspace.subviews.first { $0.accessibilityLabel() == "Genomic ruler" })
        #expect(ruler.subviews.contains { ($0 as? NSTextField)?.stringValue == original })
        try await checkPanel()
        #expect(!viewer.hasLabel("outside current view"))
    }

    @Test
    func zoomAndInspectionFollowTheDestinationContig() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let reference = try files.reference("paired.bref", fasta:
            ">tiny\n" + String(repeating: "A", count: 2000)
            + "\n>other_reference\n" + String(repeating: "G", count: 800)
            + "\n>extra\n" + String(repeating: "AC", count: 1000) + "\n>short\nGATTACA")
        let session = ViewerSession(prefetch: .disabled)
        await session.openReference(reference)
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1032, height: 480))
        viewer.workspace.layoutSubtreeIfNeeded()
        try #require(viewer.stack.bounds.width == 1000)
        try await viewer.expectJump("extra:500", displays: "extra:438-562")
        try await viewer.enterInterval("extra:1-124")
        try await viewer.expectJump("extra:500", displays: "extra:438-561")
        try await viewer.enterInterval("extra:1-126")
        try await viewer.expectJump("extra:500", displays: "extra:438-562")
        try await viewer.expectJump("short:4", displays: "short:1-7")
        let row = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" })
        let rendered = try renderTrackBitmap(in: row, window: viewer.window, height: 18)
        #expect(rendered.colorAt(x: 10, y: 7) != rendered.colorAt(x: 150, y: 7))
        #expect(try viewer.rulerMarkerPixels().isEmpty)

        try await files.openedSession(session: session)
        try await viewer.enterInterval("tiny:1-1001")
        try await viewer.expectJump("tiny:1000", displays: "tiny:938-1,062")
        try await viewer.enterInterval("tiny:1-1000")
        try await viewer.expectJump("tiny:1000", displays: "tiny:500-1,499")
        try await viewer.enterInterval("extra:1-500")
        try await viewer.expectJump("tiny:1000", displays: "tiny:750-1,249")
        let coverage = try viewer.coverageTrack()
        #expect(coverage.accessibilityValue() as? String == "0×")
        #expect(!viewer.panelIsOpen)
        try viewer.click(1000)
        try await viewer.expectPanel("tiny:1,000 · Reference A", "Base depth 0   A 0   C 0   G 0   T 0")
        try await viewer.expectJump("other_reference:500", displays: "other_reference:250-749")
        #expect(viewer.hasLabel("tiny:1,000 · Reference A"))
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.expectJump("extra:500", displays: "extra:438-562")
        #expect(coverage.isHidden)
        #expect(!viewer.panelIsOpen)
        #expect(try viewer.rulerMarkerPixels().isEmpty)
    }

    @Test
    func invalidPositionsKeepTheDraftAndTheExplicitOneBaseView() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        try await viewer.expectJump("tiny:100-100", displays: "tiny:100-100")
        let ruler = try #require(viewer.workspace.subviews.first { $0.accessibilityLabel() == "Genomic ruler" })
        for (text, error) in [
            ("1,234", "Include the contig name, for example chr1:1,234."),
            ("Tiny:1", "Reference name must exactly match a contig in the selected file."),
            ("tiny:0", "Position must be at least 1."),
            ("tiny:2,001", "Position must not exceed 2,000 for tiny."),
            ("tiny:1,00", "Use whole base coordinates, optional thousands commas, and a regular hyphen."),
            ("tiny: 100", "Use reference:position or reference:start-end with no internal spaces.")
        ] {
            try viewer.typeInterval(text)
            #expect(try viewer.intervalField.stringValue == text)
            #expect(viewer.hasLabel(error))
            #expect(ruler.subviews.contains { ($0 as? NSTextField)?.stringValue == "tiny:100-100" })
        }
        try await viewer.expectJump("  tiny:101  ", displays: "tiny:101-101")
    }

    @Test
    func firstPositionUsesReadableZoomAndCentersEvenInsideTheCurrentView() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1032, height: 480))
        viewer.workspace.layoutSubtreeIfNeeded()
        try #require(viewer.stack.bounds.width == 1000)
        try await viewer.expectJump("tiny:1,000", displays: "tiny:938-1,062")
        try await viewer.expectJump("tiny:1010", displays: "tiny:948-1,072")
        try await viewer.expectJump("tiny:3", displays: "tiny:1-125")
        try await viewer.expectJump("tiny:2000", displays: "tiny:1,876-2,000")
    }
}

private extension InspectionWindow {
    var panelIsOpen: Bool {
        visibleViews(in: workspace).contains { ($0 as? NSButton)?.title == "Close" }
    }

    func expectJump(_ text: String, displays interval: String) async throws {
        try typeInterval(text)
        try await waitForRegion()
        try #require(try intervalField.stringValue == interval)
        let ruler = try #require(visibleViews(in: workspace).first { $0.accessibilityLabel() == "Genomic ruler" })
        #expect(ruler.subviews.contains { ($0 as? NSTextField)?.stringValue == interval })
    }
}
