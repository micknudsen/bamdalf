import AppKit
import BamdalfKit
import Testing

extension NativeVCFOpenTests {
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
        let track = try viewer.variantTrack()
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
    @Test(arguments: Sources.allCases)
    func multisampleSubstitutionsAlignWithTheNativeTracks(sources: Sources) async throws {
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
            try await waitForView("Coverage click shows the depth inspector") { viewer.hasLabel("Depth") }
            let close = try viewer.closeButton()
            #expect(close.convert(close.bounds, to: viewer.workspace).maxY <= viewer.scroll.frame.minY)
            #expect(track.frame.minY == coverage.frame.maxY && coverage.frame.minY >= viewer.scroll.frame.maxY)
        }
        // 38 bases in 608 points. PASS at 100, LowQual at 104–105 (shared padding),
        // and an unfiltered call at 118 occupy these three solid spans.
        let expected = Array(144..<160) + Array(208..<240) + Array(432..<448)
        try await waitForView("The three substitution bars cover bases 100, 104–105 and 118") {
            (try? blueColumns(track, in: viewer)) == expected
        }
        try viewer.drag(from: 120, to: 106)
        // The padded record starts before the new left edge at 105.
        let afterPan = Array(0..<16) + Array(208..<224)
        try await waitForView("After the drag, the first visible bar starts at the left edge on base 105") {
            (try? blueColumns(track, in: viewer)) == afterPan
        }
        try viewer.fileCommand("Close VCF")
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { $0.accessibilityLabel() == "Variant track" })
    }

    private func selectionWindow(_ files: FixtureFiles) async throws -> InspectionWindow {
        let session = ViewerSession()
        let bases = String(repeating: "A", count: 30000)
        let reference = try files.reference("assembly.bref", fasta: ">chr1\n" + bases + "\n>chr2\n" + bases)
        await session.openReference(reference)
        let selection = try files.callset("site-selection", named: "selection.vcf.gz", indexes: ["tbi"])
        return try InspectionWindow(session: session) { _, _, choose in choose(selection) }
    }

    @Test func overlappingDeletionAndSubstitutionShowTheirOwnOriginalRows() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await selectionWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr2:91-128")
        try await viewer.openVCF(expectingFilename: "selection.vcf.gz")
        let track = try viewer.variantTrack()
        try #require(track.bounds.width == 608)
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(160..<192) }
        try viewer.click(101, in: track)
        let deletion = "chr2:100 · ATG → A\nALT A · ID del · QUAL 30 · FILTER PASS"
        let subHeading = "chr2:101 · T → C, G"
        let substitution = subHeading + "\nALT C · ID sub · QUAL 20 · FILTER PASS\nALT G · ID sub2 · QUAL 10 · FILTER ."
        try await waitForView("Both original rows appear under their respective sites") {
            viewer.visibleText.contains(deletion) && viewer.visibleText.contains(substitution)
        }
        #expect(viewer.hasLabel("2 sites"))
        // One point below the fills, each right outline is distinct.
        #expect(try outlinePixels(track, in: viewer, x: [177, 193], y: 5) == [177, 193])
        let offscreen = " · outside current view"
        try await viewer.enterInterval("chr2:102-139")
        #expect(viewer.visibleText.contains(deletion) && viewer.visibleText.contains(subHeading + offscreen))
        try await viewer.enterInterval("chr2:103-140")
        #expect(viewer.visibleText.contains("chr2:100 · ATG → A" + offscreen))
        #expect(viewer.visibleText.contains(subHeading + offscreen))
        try await viewer.enterInterval("chr2:101-138")
        #expect(viewer.visibleText.contains(deletion) && viewer.visibleText.contains(substitution))
        try await waitForView { (try? blueColumns(track, in: viewer).contains(24)) == true }
        try viewer.click(102, in: track)
        try await viewer.expectPanel("chr2:100 · ATG → A", "ALT A · ID del · QUAL 30 · FILTER PASS")
        #expect(!viewer.visibleText.contains(subHeading))
        // From a left edge of 101, only the deletion's outer right edge remains.
        #expect(try outlinePixels(track, in: viewer, x: [17, 33], y: 5) == [33])
        try await viewer.enterInterval("chr1:101-138")
        #expect(viewer.hasLabel("outside current view"))
    }

    @Test func sharedScreenPointRetainsOnlyTheOriginallySelectedSites() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await selectionWindow(files)
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1032, height: 480))
        try await viewer.enterInterval("chr1:1-10000")
        try await viewer.openVCF(expectingFilename: "selection.vcf.gz")
        let track = try viewer.variantTrack()
        try #require(track.bounds.width == 1000)
        try await waitForView { (try? blueColumns(track, in: viewer)) == [10, 11] }
        try viewer.click(106, in: track) // x = 10.55, the point covering 101–110.
        let left = "chr1:103 · C → T"
        let right = "chr1:108 · G → A"
        try await waitForView { viewer.visibleText.contains(left) && viewer.visibleText.contains(right) }
        #expect(try outlinePixels(track, in: viewer, x: [10], y: 15) == [10])

        viewer.window.setContentSize(NSSize(width: 640, height: 480))
        viewer.workspace.layoutSubtreeIfNeeded()
        try #require(track.bounds.width == 608)
        // The unselected call at 111 joins 103 and 108 in point 6.
        #expect(viewer.hasLabel("2 sites"))
        #expect(!viewer.visibleText.contains("chr1:111"))
        try await viewer.enterInterval("chr1:101-110")
        func highlights() throws -> [Int] {
            // The outline crosses above the center of each selected base at this zoom.
            try outlinePixels(track, in: viewer, x: [152, 456], y: 15)
        }
        try await waitForView { (try? highlights()) == [152, 456] }
        #expect(viewer.visibleText.contains(left) && viewer.visibleText.contains(right))
        try viewer.drag(from: 107, to: 104, in: track)
        try await waitForView {
            viewer.visibleText.contains(left + " · outside current view")
                && viewer.visibleText.contains(right + "\nALT A · ID right")
        }
        try await viewer.enterInterval("chr1:101-110")
        try await waitForView { (try? highlights()) == [152, 456] }
        #expect(!viewer.visibleText.contains("outside current view"))
        try viewer.click(103, in: track)
        try await viewer.expectPanel(left, "ALT T · ID left · QUAL 60 · FILTER PASS")
        #expect(!viewer.visibleText.contains(right))
        #expect(try highlights() == [152])
        try await viewer.enterInterval("chr1:1-10000")
        try await waitForView { (try? blueColumns(track, in: viewer).contains(6)) == true }
        #expect(viewer.hasLabel(left) && !viewer.visibleText.contains(right))
        try viewer.click(106, in: track)
        try await waitForView { viewer.hasLabel("3 sites") && viewer.visibleText.contains("chr1:111 · T → A") }
    }

    private func outlinePixels(_ track: NSView, in viewer: InspectionWindow, x: [Int], y: Int) throws -> [Int] {
        let image = try renderTrackBitmap(in: track, window: viewer.window, height: 20)
        return x.filter { (image.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.5 }
    }

    private func indelWindow(_ files: FixtureFiles) async throws -> InspectionWindow {
        let vcf = try files.callset("indels", named: "indels.vcf.gz", indexes: ["tbi"])
        let session = try await files.openedSession(fixture: "indels")
        return try InspectionWindow(session: session) { _, _, choose in choose(vcf) }
    }

    @Test func clickingDeletedBasesShowsTheOriginalVCFRecord() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:91-128")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer).contains(168)) == true }
        for base: Int64 in [101, 102] {
            try viewer.click(base, in: track)
            try await viewer.expectPanel("chr1:100 · ATG → A", "ALT A · ID . · QUAL 50 · FILTER PASS")
            #expect(viewer.hasLabel("Variant"))
            let close = try viewer.closeButton()
            _ = close.sendAction(close.action!, to: close.target)
        }
    }

    @Test func splitAndMultiallelicRecordsShareOneSiteSummary() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        var selection = try files.callset("substitutions", named: "multi.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "indels")) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:91-128")
        try await viewer.openVCF(expectingFilename: "multi.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer).contains(152)) == true }
        try viewer.click(100, in: track)
        let summary = "chr1:100 · C → T, G"
        try await viewer.expectPanel(summary, "ALT T,G · ID multi · QUAL 60 · FILTER PASS")
        selection = try files.callset("split-sites", named: "split.vcf.gz", indexes: ["csi"])
        try await viewer.openVCF(expectingFilename: "split.vcf.gz")
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(144..<160) }
        try viewer.click(100, in: track)
        try await viewer.expectPanel(summary, "ALT T · ID first · QUAL 60 · FILTER PASS\nALT G · ID second · QUAL 12 · FILTER LowQual")
    }

    @Test func selectingAnInsertionHighlightsItAndSwitchesTheSharedInspector() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:305-342")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer)) == [79, 80] }
        // The insertion occupies the boundary after 309. Its padding base is eight points left.
        try viewer.click(309, in: track)
        try await viewer.finishGesture()
        #expect(!viewer.hasLabel("Variant"))
        try viewer.click(309, in: track, xOffset: 8)
        try await viewer.expectPanel("chr1:309 · A → AT", "ALT AT,<DEL> · ID . · QUAL 4 · FILTER LowQual")
        func hasHighlight() throws -> Bool {
            let image = try renderTrackBitmap(in: track, window: viewer.window, height: 20)
            // The highlight extends beyond the blue stem and caps.
            return (0..<4).contains { (image.colorAt(x: 80, y: $0)?.alphaComponent ?? 0) > 0.9 }
        }
        #expect(try hasHighlight())
        try viewer.click(309, in: viewer.coverageTrack())
        try await waitForView { viewer.hasLabel("Depth") && viewer.hasLabel("chr1:309") }
        #expect(try !hasHighlight())
        try await viewer.enterInterval("chr1:105-142")
        try await waitForView { (try? blueColumns(track, in: viewer).contains(79)) == true }
        try viewer.click(115, in: track)
        try await viewer.expectPanel("chr1:114 · TC → T", "ALT T · ID . · QUAL . · FILTER .")
        try viewer.click(115, in: viewer.stack, y: 9)
        try await waitForView { viewer.hasLabel("Alignment") && viewer.hasLabel("one-base") }
        try viewer.click(109, in: track, xOffset: 8)
        try await viewer.expectPanel("chr1:109 · A → AT", "ALT AT · ID . · QUAL 5 · FILTER LowQual")
        #expect(!viewer.hasLabel("Alignment"))
    }

    @Test func variantInspectionBelongsToTheSuccessfullyOpenedVCF() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        var selection = try files.callset("substitutions", named: "original.vcf.gz", indexes: ["tbi"])
        let session = ViewerSession()
        let reference = try files.reference("assembly.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30000))
        await session.openReference(reference)
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:91-128")
        try await viewer.openVCF(expectingFilename: "original.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer).contains(152)) == true }
        try viewer.click(100, in: track)
        let summary = "chr1:100 · C → T, G"
        let original = "ALT T,G · ID multi · QUAL 60 · FILTER PASS"
        try await viewer.expectPanel(summary, original)
        selection = try files.callset("panel-length", named: "conflict.vcf.gz", indexes: ["tbi"])
        try viewer.fileCommand("Open VCF…")
        #expect(try await viewer.dismissErrorAlert().contains("chr1"))
        #expect(viewer.hasLabel("original.vcf.gz"))
        try await viewer.expectPanel(summary, original)
        selection = try files.callset("split-sites", named: "replacement.vcf.gz", indexes: ["csi"])
        try viewer.click(100, in: track)
        try await viewer.openVCF(expectingFilename: "replacement.vcf.gz")
        try await viewer.finishGesture()
        #expect(!viewer.hasLabel("Variant"))
        try viewer.click(100, in: track)
        try await viewer.expectPanel(summary, "ALT T · ID first · QUAL 60 · FILTER PASS\nALT G · ID second · QUAL 12 · FILTER LowQual")
        try viewer.click(100, in: track)
        try viewer.fileCommand("Close VCF")
        try await viewer.finishGesture()
        #expect(!viewer.hasLabel("Variant"))
        #expect(!viewer.hasLabel("replacement.vcf.gz"))
        #expect(try viewer.intervalField.stringValue == "chr1:91-128")
    }

    @Test func deletionsMatchTheAlignmentAndExcludeUnchangedPadding() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:111-148")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        // 16 points per base. A deletion of base 115 has the same solid mark as an SNV.
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(64..<80) }
        try viewer.click(115, in: viewer.stack, y: 9)
        try await viewer.expectPanel("one-base", "Primary · chr1:101–118 · Forward (+) · CIGAR 9M1I5M1D3M · MAPQ 60\nDeletion · chr1:115–115 · 1 bp · Clicked chr1:115")
        try await viewer.enterInterval("chr1:211-248")
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(64..<112) }
        try viewer.click(216, in: viewer.stack, y: 9)
        try await viewer.expectPanel("three-base", "Primary · chr1:201–220 · Forward (+) · CIGAR 9M3I5M3D3M · MAPQ 60\nDeletion · chr1:215–217 · 3 bp · Clicked chr1:216")
        try await viewer.enterInterval("chr1:102-103")
        // The deletion at 100 affects 101–102; its visible half and the SNV at 103 fill this view.
        try await waitForView { (try? blueColumns(track, in: viewer)) == Array(0..<608) }
    }

    @Test func insertionsStayOnTheAlignmentBoundaryAtBothLengths() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:105-142")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        for (start, name, sequence) in [(105, "one-base", "T"), (205, "three-base", "GCG")] {
            try await viewer.enterInterval("chr1:\(start)-\(start + 37)")
            // The first five bases occupy 80 points. The insertion stem straddles their right edge.
            try await waitForView { (try? blueColumns(track, in: viewer).filter { $0 < 128 }) == [79, 80] }
            for cap in [5, 14] {
                let pixels = try blueColumns(track, in: viewer, y: cap).filter { $0 < 128 }
                #expect(pixels.count > 2 && pixels.first! + pixels.last! == 159)
            }
            try viewer.click(Int64(start + 4), in: viewer.stack, xOffset: 8)
            let summary = name == "one-base" ? "chr1:101–118 · Forward (+) · CIGAR 9M1I5M1D3M"
                : "chr1:201–220 · Forward (+) · CIGAR 9M3I5M3D3M"
            try await viewer.expectPanel(name, "Primary · " + summary + " · MAPQ 60\n\(sequence.count) bp insertion after chr1:\(start + 4) · Inserted sequence \(sequence)")
        }
    }

    @Test func insertionAtTheLeftEdgeRemainsVisibleWithoutNeighboringCalls() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:110-113")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0] }
        try viewer.click(110, in: viewer.stack, xOffset: -76)
        try await viewer.expectPanel("one-base", "Primary · chr1:101–118 · Forward (+) · CIGAR 9M1I5M1D3M · MAPQ 60\n1 bp insertion after chr1:109 · Inserted sequence T")
        try await viewer.enterInterval("chr1:410-413")
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0] }
        #expect(!viewer.hasLabel("Unsupported variants omitted"))
        // A neighboring SNV or breakend has no marker on the shared boundary.
        for interval in ["chr1:204-206", "chr1:510-513"] {
            try await viewer.enterInterval(interval)
            try await waitForView { viewer.hasLabel("No VCF records in view") }
            #expect(try blueColumns(track, in: viewer).isEmpty)
        }
    }

    @Test func fractionalPanPastAnInsertionShowsTheEmptyInterval() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:110-112")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        try await waitForView { (try? blueColumns(track, in: viewer)) == [0] }
        let down = try viewer.event(.leftMouseDown, position: 111)
        let drag = try viewer.event(.leftMouseDragged, position: 111, xOffset: -50)
        let up = try viewer.event(.leftMouseUp, position: 111, xOffset: -50)
        viewer.stack.mouseDown(with: down)
        viewer.stack.mouseDragged(with: drag)
        defer { viewer.stack.mouseUp(with: up) }
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        #expect(try blueColumns(track, in: viewer).isEmpty)
    }

    @Test func omittedAllelesAreExplainedAtTheCurrentLocus() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await indelWindow(files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:305-342")
        try await viewer.openVCF(expectingFilename: "indels.vcf.gz")
        let track = try viewer.variantTrack()
        let notice = "Unsupported variants omitted"
        let unsupported = "Only unsupported variants in view"
        // A → AT,<DEL> at 309 and two separate records at 409 have identical results.
        for start in [305, 405] {
            try await viewer.enterInterval("chr1:\(start)-\(start + 37)")
            try await waitForView { viewer.hasLabel(notice) && (try? blueColumns(track, in: viewer)) == [79, 80] }
            let labels = viewer.visibleViews(in: viewer.workspace).compactMap { $0 as? NSTextField }
            let notices = labels.filter { $0.stringValue == notice }
            try #require(notices.count == 1)
            let filename = try #require(labels.first { $0.stringValue == "indels.vcf.gz" })
            let note = notices[0]
            #expect(note.frame.midY == filename.frame.midY && !note.frame.intersects(filename.frame))
            #expect(note.frame.width >= note.intrinsicContentSize.width)
            #expect(note.frame.height >= note.intrinsicContentSize.height)
            #expect(viewer.workspace.bounds.contains(note.frame))
            #expect(filename.frame.height >= filename.intrinsicContentSize.height && filename.frame.width > 0)
        }
        try await viewer.enterInterval("chr1:300-10299")
        // The two insertion boundaries project near points 0.6 and 6.7 at marker zoom's limit.
        try await waitForView {
            guard let pixels = try? blueColumns(track, in: viewer) else { return false }
            return pixels.contains(0) && pixels.contains(6)
        }
        try await viewer.enterInterval("chr1:205-242")
        try await waitForView { (try? blueColumns(track, in: viewer).filter { $0 < 128 }) == [79, 80] }
        #expect(!viewer.hasLabel(notice))
        try await viewer.enterInterval("chr1:505-542")
        try await waitForView { viewer.hasLabel(unsupported) }
        #expect(!viewer.hasLabel(notice))
        #expect(try blueColumns(track, in: viewer).isEmpty)
        // The symbolic deletion still overlaps via INFO/END; the explicit insertion at 709 is offscreen.
        try await viewer.enterInterval("chr1:714-718")
        try await waitForView { viewer.hasLabel(unsupported) }
        #expect(!viewer.hasLabel(notice))
        try await viewer.enterInterval("chr1:721-730")
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        try await viewer.enterInterval("chr1:605-642")
        try await waitForView { viewer.hasLabel("No VCF records in view") }
        #expect(!viewer.hasLabel(unsupported) && !viewer.hasLabel(notice))
    }

    private func substitutionWindow(_ files: FixtureFiles, sources: Sources) async throws -> InspectionWindow {
        let session = ViewerSession()
        if sources != .reference { try await files.openedSession(fixture: "overview-navigation", session: session) }
        if sources != .bam {
            let reference = try files.reference("assembly.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30000))
            await session.openReference(reference)
        }
        let selection = try files.callset("substitutions", named: "calls.vcf.gz", indexes: [sources == .bam ? "csi" : "tbi"])
        return try InspectionWindow(session: session) { _, _, choose in choose(selection) }
    }

    func blueColumns(_ track: NSView, in viewer: InspectionWindow, y: Int? = nil) throws -> [Int] {
        let image = try renderTrackBitmap(in: track, window: viewer.window, height: Int(track.bounds.height))
        return (0..<image.pixelsWide).filter { x in
            guard let color = image.colorAt(x: x, y: y ?? image.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return false }
            return color.alphaComponent > 0.9 && color.blueComponent > color.redComponent + 0.2
                && color.blueComponent > color.greenComponent + 0.1
        }
    }
    @Test(arguments: Sources.allCases)
    func overviewMarkersFollowTheZoomLimitPanAndResize(sources: Sources) async throws {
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
    @Test func fractionalPanKeepsMarkersAtTheInclusiveZoomLimit() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await substitutionWindow(files, sources: .both)
        defer { viewer.window.close() }
        try await viewer.enterInterval("chr1:1-10000")
        try await viewer.openVCF(expectingFilename: "calls.vcf.gz")
        let track = try viewer.variantTrack()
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

private extension InspectionWindow {
    var visibleText: String {
        visibleViews(in: workspace).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
    }
}

extension InspectionWindow {
    func variantTrack() throws -> NSView {
        try #require(visibleViews(in: workspace).first { $0.accessibilityLabel() == "Variant track" })
    }
}
