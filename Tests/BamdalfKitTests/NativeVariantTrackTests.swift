import AppKit
import BamdalfKit
import Testing

@MainActor
@Suite(.serialized)
struct NativeVariantTrackTests {
    @Test func openingAndReplacingQueriesTheCurrentInterval() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let calls = try files.callset("calls", named: "tumor.vcf.gz", indexes: ["csi"])
        var selection = calls
        let viewer = try InspectionWindow(session: await files.openedSession()) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:91-128")
        try await viewer.openVCF(expectingFilename: "tumor.vcf.gz")
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        try await viewer.enterInterval("tiny:891-928")
        let track = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Variant track" })
        let expected = Array(144..<160) // Base 900, nine bases in from the left.
        try await waitForView { (try? blueColumns(track, in: viewer)) == expected }
        selection = try files.callset("empty-declared", named: "empty.vcf.gz", indexes: ["tbi"])
        try await viewer.openVCF(expectingFilename: "empty.vcf.gz")
        #expect(viewer.hasLabel("No records in this VCF"))
        #expect(try blueColumns(track, in: viewer).isEmpty)
        selection = calls
        try await viewer.openVCF(expectingFilename: "tumor.vcf.gz")
        try await waitForView { (try? blueColumns(track, in: viewer)) == expected }
        try viewer.fileCommand("Close VCF")
        #expect(!viewer.hasLabel("No records in this VCF"))
    }
}

extension NativeVariantTrackTests {
    @Test(arguments: NativeVCFOpenTests.Sources.allCases)
    func multisampleSubstitutionsAlignWithTheNativeTracks(sources: NativeVCFOpenTests.Sources) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await substitutionWindow(files, sources: sources)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:91-128")
        try await viewer.openVCF(expectingFilename: "calls.vcf.gz")
        let rows = viewer.visibleViews(in: viewer.workspace)
        let tracks = rows.filter { $0.accessibilityLabel() == "Variant track" }
        try #require(tracks.count == 1)
        let track = tracks[0]
        let ruler = try #require(rows.first { $0.accessibilityLabel() == "Genomic ruler" })
        let above = try sources == .bam ? ruler : #require(rows.first { $0.accessibilityLabel() == "Reference sequence" })
        #expect(track.frame.maxY == above.frame.minY)
        #expect(track.frame.minX == ruler.frame.minX && track.frame.width == 608)
        if sources != .reference {
            let coverage = try viewer.coverageTrack()
            try viewer.click(104, in: coverage)
            try await waitForView { viewer.hasLabel("Depth") }
            let close = try viewer.closeButton()
            #expect(close.convert(close.bounds, to: viewer.workspace).maxY <= viewer.scroll.frame.minY)
            #expect(track.frame.minY == coverage.frame.maxY && coverage.frame.minY >= viewer.scroll.frame.maxY)
        }
        // 38 bases in 608 points. PASS at 100, LowQual at 104–105 (shared padding),
        // and an unfiltered call at 118 occupy these three solid spans.
        let expected = Array(144..<160) + Array(208..<240) + Array(432..<448)
        try await waitForView { (try? blueColumns(track, in: viewer)) == expected }
        try viewer.drag(from: 120, to: 106)
        // The padded record starts before the new left edge at 105.
        let afterPan = Array(0..<16) + Array(208..<224)
        try await waitForView { (try? blueColumns(track, in: viewer)) == afterPan }
        try viewer.fileCommand("Close VCF")
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { $0.accessibilityLabel() == "Variant track" })
    }

    private func substitutionWindow(_ files: FixtureFiles, sources: NativeVCFOpenTests.Sources) async throws -> InspectionWindow {
        let session = ViewerSession()
        if sources != .reference { try await files.openedSession(fixture: "overview-navigation", session: session) }
        if sources != .bam {
            let reference = try files.reference("assembly.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30000))
            await session.openReference(reference)
        }
        let selection = try files.callset("substitutions", named: "calls.vcf.gz", indexes: [sources == .bam ? "csi" : "tbi"])
        return try InspectionWindow(session: session) { _, _, choose in choose(selection) }
    }

    private func blueColumns(_ track: NSView, in viewer: InspectionWindow) throws -> [Int] {
        let image = try renderTrackBitmap(in: track, window: viewer.window, height: Int(track.bounds.height))
        return (0..<image.pixelsWide).filter { x in
            guard let color = image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return false }
            return color.alphaComponent > 0.9 && color.blueComponent > color.redComponent + 0.2
                && color.blueComponent > color.greenComponent + 0.1
        }
    }
}

extension NativeVariantTrackTests {
    @Test(arguments: NativeVCFOpenTests.Sources.allCases)
    func overviewMarkersFollowTheZoomLimitPanAndResize(sources: NativeVCFOpenTests.Sources) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await substitutionWindow(files, sources: sources)
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1032, height: 480))
        try await viewer.enterInterval("chr1:1-10000")
        try await viewer.openVCF(expectingFilename: "calls.vcf.gz")
        let rows = viewer.visibleViews(in: viewer.workspace)
        let track = try #require(rows.first { $0.accessibilityLabel() == "Variant track" })
        let ruler = try #require(rows.first { $0.accessibilityLabel() == "Genomic ruler" })
        #expect(track.frame.maxY == ruler.frame.minY)
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0, 9, 10, 11, 999] }
        viewer.window.setContentSize(NSSize(width: 640, height: 480))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0, 6, 7, 607] }
        try await viewer.enterInterval("chr1:5000-15000")
        #expect(viewer.hasLabel("Zoom in to see variants"))
        #expect(try blueColumns(track, in: viewer).isEmpty)
        let buttons = rows.compactMap { $0 as? NSButton }
        let zoom = try #require(buttons.first { $0.accessibilityLabel() == "Zoom in" })
        _ = zoom.sendAction(zoom.action!, to: zoom.target) // 7,500–12,500, with position 10,000 at the center.
        try await waitForView { (try? blueColumns(track, in: viewer)) == [303] }
        #expect(!viewer.hasLabel("Zoom in to see variants"))
        let pan = try #require(buttons.first { $0.accessibilityLabel() == "Pan right" })
        _ = pan.sendAction(pan.action!, to: pan.target) // 10,001–15,001, beyond the last record.
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        #expect(try blueColumns(track, in: viewer).isEmpty)
    }
}

extension NativeVariantTrackTests {
    @Test func fractionalPanKeepsMarkersAtTheInclusiveZoomLimit() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await substitutionWindow(files, sources: .both)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:1-10000")
        try await viewer.openVCF(expectingFilename: "calls.vcf.gz")
        let track = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Variant track" })
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0, 6, 7, 607] }
        let down = try viewer.event(.leftMouseDown, position: 5000)
        let drag = try viewer.event(.leftMouseDragged, position: 5000, xOffset: -8)
        let up = try viewer.event(.leftMouseUp, position: 5000, xOffset: -8)
        viewer.stack.mouseDown(with: down)
        viewer.stack.mouseDragged(with: drag)
        defer { viewer.stack.mouseUp(with: up) }
        // Eight points in this 608-point viewport shift the axis by 131.58 bases.
        // The call at 10,000 moves left by eight points while the pointer is held.
        try await waitForView { (try? blueColumns(track, in: viewer)) == [599] }
    }
}
