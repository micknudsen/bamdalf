import AppKit
@testable import BamdalfKit
import Testing

@MainActor
@Suite(.serialized)
struct NativePileupInspectionTests {
    private func inspectionReference(_ base: String) -> String {
        ">tiny\n" + String(repeating: base, count: 2_000) + "\n>other_reference\n" + String(repeating: "A", count: 800)
    }

    @Test
    func offscreenStoredEqualsTracksTheSelectedReference() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = try await files.openedSession(fixture: "inspection")
        let canonical = try files.reference("canonical.bref", fasta: inspectionReference("C"))
        let ambiguous = try files.reference("ambiguous.bref", fasta: inspectionReference("N"))
        var chosen = canonical
        let viewer = try InspectionWindow(session: session) { _, _, complete in complete(chosen) }
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:291-328")
        let row = try #require(session.presentation.alignments.first { $0.name == "equals" }?.row)
        try viewer.click(302, in: viewer.stack, y: CGFloat(row * 18 + 9))
        let summary = "Primary · tiny:300–302 · Forward (+) · CIGAR 3M · MAPQ 0\ntiny:302 · "
        let unresolved = summary + "Read = (matches reference)"
        let quality = " · Base quality unavailable"
        try await viewer.expectPanel("equals", unresolved + quality)

        try await viewer.enterInterval("other_reference:191-228")
        viewer.controller.openReference(nil)
        try await viewer.expectPanel("equals", summary + "Read C (stored as =) · Reference C" + quality)
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.waitForFileAction()
        chosen = ambiguous
        viewer.controller.openReference(nil)
        try await viewer.expectPanel("equals", unresolved + " · Reference N" + quality)
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.waitForFileAction()
        viewer.controller.closeReference(nil)
        try await viewer.expectPanel("equals", unresolved + quality)
        #expect(viewer.hasLabel("outside current view"))
    }

    @Test
    func delayedReferenceBasesBelongToTheCurrentRecordAndSources() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { bundle, interval in
            let bases = try await bundle.read(interval)
            if interval.start == interval.end { _ = await gate.pauseIfArmed(interval.start) }
            return bases
        })
        try await files.openedSession(session: session)
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        let canonical = try files.reference("canonical.bref", fasta: inspectionReference("C"))
        let ambiguous = try files.reference("ambiguous.bref", fasta: inspectionReference("N"))
        try await viewer.enterInterval("tiny:91-128")
        try viewer.click(102, in: viewer.stack)
        let summary = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\n"
        try await viewer.expectPanel("pair1", summary + "tiny:102 · Read C · Base quality 40")

        func holdBase(_ position: Int64, opening reference: URL) async throws -> Task<Void, Never> {
            await gate.arm(position)
            await session.openReference(reference)
            let read = try #require(session.inspectionTask)
            await gate.waitFor(position)
            return read
        }
        let oldReference = try await holdBase(102, opening: canonical)
        await session.openReference(ambiguous)
        await gate.release(102)
        await oldReference.value
        try await viewer.expectPanel("pair1", summary + "tiny:102 · Read C · Reference N · Base quality 40")

        let oldBase = try await holdBase(102, opening: canonical)
        try viewer.click(103, in: viewer.stack)
        let current = summary + "tiny:103 · Read G · Reference C · Base quality 40"
        try await viewer.expectPanel("pair1", current)
        await gate.release(102)
        await oldBase.value
        try await viewer.expectPanel("pair1", current)

        let oldBAM = try await holdBase(103, opening: ambiguous)
        let replacement = files.directory.appendingPathComponent("replacement.bam")
        for ext in ["bam", "bam.bai"] {
            try FileManager.default.copyItem(at: files.sources.appendingPathComponent("opening." + ext),
                                             to: files.directory.appendingPathComponent("replacement." + ext))
        }
        await viewer.controller.openBAM(at: replacement)
        await gate.release(103)
        await oldBAM.value
        #expect(viewer.window.title == "replacement.bam — bamdalf")
        #expect(!viewer.hasLabel("Alignment"))
        try viewer.click(103, in: viewer.stack)
        try await viewer.expectPanel("pair1", summary + "tiny:103 · Read G · Reference N · Base quality 40")
    }

    @Test
    func canceledAndFailedBAMOpensKeepTheInspectedAlignment() async throws {
        if try await runInFilePanelHost("canceledAndFailedBAMOpensKeepTheInspectedAlignment") { return }
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:91-128")
        try viewer.click(102, in: viewer.stack)
        let detail = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\ntiny:102 · Read C · Base quality 40"
        try await viewer.expectPanel("pair1", detail)
        viewer.controller.openBAM(nil)
        let chooser = try #require(viewer.window.attachedSheet as? NSOpenPanel)
        chooser.cancel(nil)
        try await viewer.waitForFileAction()
        try await viewer.expectPanel("pair1", detail)
        await viewer.controller.openBAM(at: files.directory.appendingPathComponent("missing.bam"))
        let error = try #require(viewer.window.attachedSheet)
        let content = try #require(error.contentView)
        #expect(viewer.visibleViews(in: content).contains { ($0 as? NSTextField)?.stringValue == "Could not open missing.bam" })
        viewer.window.endSheet(error, returnCode: .alertFirstButtonReturn)
        #expect(viewer.window.title == "opening.bam — bamdalf")
        try await viewer.expectPanel("pair1", detail)
    }

    @Test
    func inspectedBaseFollowsItsRecordAcrossPansZoomAndContigChanges() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        let locus = "tiny:91-128"
        let detail = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\ntiny:102 · Read C · Base quality 40"
        try await viewer.enterInterval(locus)
        try viewer.click(102, in: viewer.stack)
        try await viewer.expectPanel("pair1", detail)
        func image() throws -> NSBitmapImageRep { try renderAlignmentBitmap(in: viewer.stack, window: viewer.window) }
        let selected = try image()
        // Each base spans 16 points. The marker above base 102 and the record outline are distinct.
        let marker = selected.colorAt(x: 184, y: 0)
        let background = selected.colorAt(x: 200, y: 0)
        let outline = selected.colorAt(x: 200, y: 2)
        try #require(marker != background && outline != background)
        try viewer.drag(from: 120, to: 108) // tiny:103-140, eight aligned bases remain on screen.
        #expect(viewer.hasLabel("Selected base outside current view"))
        try await viewer.expectPanel("pair1", detail)
        let partial = try image()
        #expect(partial.colorAt(x: 40, y: 2) == outline)
        #expect(partial.colorAt(x: 40, y: 0) == background)
        try viewer.drag(from: 125, to: 110)
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.enterInterval("other_reference:191-228")
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.expectPanel("pair1", detail)
        try await viewer.enterInterval(locus)
        #expect(!viewer.hasLabel("outside current view"))
        #expect(try image().colorAt(x: 184, y: 0) == marker)

        try await viewer.enterInterval("tiny:1-380")
        try viewer.click(102, in: viewer.stack, modifiers: .option) // 760 bases in 608 points.
        try await viewer.expectPanel("pair1", detail)
        let wide = try image()
        #expect(wide.colorAt(x: 81, y: 0) == background)
        #expect(wide.colorAt(x: 83, y: 2) == outline)
        try viewer.click(102, in: viewer.stack, count: 2) // Back to 380 bases.
        #expect(try image().colorAt(x: 162, y: 0) != background)
        try await viewer.enterInterval("other_reference:191-228")
        try viewer.click(201, in: viewer.stack)
        try await viewer.expectPanel("pair2", "Primary · other_reference:201–206 · Reverse (−) · CIGAR 6M · MAPQ 30\nother_reference:201 · Read G · Base quality 40")
        #expect(!viewer.hasLabel("outside current view"))
    }

    @Test
    func selectedBaseAndRecordImmediatelyBeyondTheRightEdgeAreOffscreen() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:801-838")
        try viewer.click(813, in: viewer.stack)
        let detail = "Primary · tiny:810–813 · Forward (+) · CIGAR 2M1I2M · MAPQ unavailable (255)\ntiny:813 · Read A · Base quality 35"
        let name = String(repeating: "template-", count: 18) + "mates"
        try await viewer.expectPanel(name, detail)
        try await viewer.enterInterval("tiny:550-812") // 263 bases in 608 points.
        #expect(viewer.hasLabel("Selected base outside current view"))
        try await viewer.enterInterval("tiny:547-809")
        #expect(viewer.hasLabel("outside current view"))
        try await viewer.expectPanel(name, detail)
    }

    @Test
    func downsamplingRestoresOnlyTheSelectedSameNameRecord() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        // The shared template in read group b outranks its same-name counterpart in group a.
        let session = ViewerSession(prefetch: .disabled, samplingGroupBudget: 1, samplingPriority: { _, key in
            key.contains(UInt8(ascii: "b")) ? 1 : 0
        })
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "sampling", session: session))
        defer { viewer.window.close() }
        func rows() throws -> NSBitmapImageRep { try renderTrackBitmap(in: viewer.stack, window: viewer.window, height: 54) }
        try await viewer.enterInterval("tiny:104-105")
        let groupB = try rows()
        try await viewer.enterInterval("tiny:101-103")
        let before = try rows()
        try viewer.click(103, in: viewer.stack, y: 45) // Supplementary placement in group a, row 2.
        let detail = "Supplementary · tiny:103–112 · Forward (+) · CIGAR 10M · MAPQ 0\ntiny:103 · Read A · Base quality unavailable"
        try await viewer.expectPanel("shared", detail)
        let marked = try rows()
        #expect(before.colorAt(x: 500, y: 38) != marked.colorAt(x: 500, y: 38))
        for y in [2, 20] { #expect(before.colorAt(x: 500, y: y) == marked.colorAt(x: 500, y: y)) }
        try await viewer.enterInterval("tiny:104-105")
        try await viewer.expectPanel("shared", detail)
        #expect(viewer.hasLabel("Hidden by downsampling"))
        #expect(!viewer.hasLabel("Selected base outside current view"))
        #expect(try rows().representation(using: .png, properties: [:]) == groupB.representation(using: .png, properties: [:]))
        try await viewer.enterInterval("tiny:101-103")
        #expect(!viewer.hasLabel("Hidden by downsampling"))
        #expect(try rows().representation(using: .png, properties: [:]) == marked.representation(using: .png, properties: [:]))
    }

    @Test
    func scrollingAnInspectedRowOutAndBackKeepsTheUserAtTheirChosenOffset() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "rows"))
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:91-128")
        func rows() throws -> NSBitmapImageRep { try renderAlignmentBitmap(in: viewer.stack, window: viewer.window) }
        let before = try rows()
        try viewer.click(102, in: viewer.stack, y: 27) // Second of several identical BAM records.
        let detail = "Primary · tiny:101–250 · Forward (+) · CIGAR 10S150M10S · MAPQ 60\ntiny:102 · Read A · Base quality unavailable"
        try await viewer.expectPanel("identical", detail)
        let marked = try rows()
        #expect(before.colorAt(x: 184, y: 18) != marked.colorAt(x: 184, y: 18))
        #expect(before.colorAt(x: 184, y: 0) == marked.colorAt(x: 184, y: 0))
        for offset: CGFloat in [26, 34, 36, 120, 0] {
            viewer.scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            #expect(viewer.hasLabel("Selected row outside view") == (offset >= 36))
            #expect(viewer.stack.visibleRect.minY == offset)
            try await viewer.expectPanel("identical", detail)
        }
        #expect(try rows().representation(using: .png, properties: [:]) == marked.representation(using: .png, properties: [:]))
    }

    @Test
    func longInsertionSequenceCanBeScrolledToItsLastBaseWithTheAlignmentStillVisible() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "inspection-events"))
        defer { viewer.window.close() }
        await viewer.navigate("tiny:291-328")
        try viewer.click(302, in: viewer.stack, xOffset: -8)
        let sequence = String(repeating: "A", count: 2_047) + "G"
        let detail = "Primary · tiny:301–302 · Forward (+) · CIGAR 1M2048I1M · MAPQ 60\n2048 bp insertion after tiny:301 · Inserted sequence " + sequence
        try await viewer.expectPanel("long-insert", detail)
        viewer.workspace.layoutSubtreeIfNeeded()
        let label = try #require(viewer.visibleViews(in: viewer.workspace).compactMap { $0 as? NSTextField }.first { $0.stringValue == detail })
        let scroll = try #require(label.enclosingScrollView)
        #expect(viewer.scroll.contentSize.height >= 18)
        #expect(label.bounds.height > scroll.contentSize.height)
        let endY = label.isFlipped ? label.bounds.maxY - 1 : label.bounds.minY
        let finalLine = NSRect(x: 1, y: endY, width: 1, height: 1)
        #expect(!label.visibleRect.intersects(finalLine))
        label.scrollToVisible(finalLine)
        #expect(label.visibleRect.intersects(finalLine))
    }

    @Test
    func leadingAndMissingSequenceInsertionsKeepTheirBoundaryAndLength() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "inspection-events"))
        defer { viewer.window.close() }
        await viewer.navigate("tiny:1-38")
        // The leading cap is clipped at the left edge. Click its visible right half at x=1.
        try viewer.click(1, in: viewer.stack, xOffset: -7, y: 3)
        try await viewer.expectPanel("leading", "Primary · tiny:1–3 · Forward (+) · CIGAR 3I3M · MAPQ 60\n3 bp insertion before tiny:1 · Inserted sequence TGA")
        await viewer.navigate("tiny:191-228")
        let original = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        try viewer.click(203, in: viewer.stack, xOffset: -8)
        try await viewer.expectPanel("missing", "Primary · tiny:201–204 · Forward (+) · CIGAR 2S2M5I2M1S · MAPQ 60\n5 bp insertion after tiny:202 · Sequence unavailable")
        let selected = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(selected.colorAt(x: 192, y: 9) != original.colorAt(x: 192, y: 9))
        #expect(selected.colorAt(x: 156, y: 2) != original.colorAt(x: 156, y: 2))
    }

    @Test
    func clippedBasesShowDistanceFromTheAdjacentBoundaryAndKeepTheirPileupColors() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "inspection-events"))
        defer { viewer.window.close() }
        await viewer.session.openReference(try files.reference("same.bref", fasta: ">tiny\n" + String(repeating: "A", count: 2_000)))
        await viewer.navigate("tiny:91-128")
        let original = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        let summary = "Primary · tiny:101–112 · Reverse (−) · CIGAR 2S2M3I2M3D4N1M3S · MAPQ 60"
        try viewer.click(100, in: viewer.stack)
        try await viewer.expectPanel("reverse-events", summary + "\n1 base before the alignment start at tiny:101 · Read C · Base quality 33")
        let left = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(left.colorAt(x: 152, y: 1) != original.colorAt(x: 152, y: 1))
        #expect(left.colorAt(x: 148, y: 5) == original.colorAt(x: 148, y: 5))
        try viewer.click(114, in: viewer.stack)
        try await viewer.expectPanel("reverse-events", summary + "\n2 bases after the alignment end at tiny:112 · Read T · Base quality 43")
        let right = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(right.colorAt(x: 152, y: 1) == original.colorAt(x: 152, y: 1))
        #expect(right.colorAt(x: 376, y: 1) != original.colorAt(x: 376, y: 1))
        #expect(right.colorAt(x: 372, y: 5) == original.colorAt(x: 372, y: 5))
        await viewer.navigate("tiny:191-228")
        try viewer.click(200, in: viewer.stack)
        try await viewer.expectPanel("missing", "Primary · tiny:201–204 · Forward (+) · CIGAR 2S2M5I2M1S · MAPQ 60\n1 base before the alignment start at tiny:201 · Read sequence unavailable")
    }

    @Test
    func deletionAndReferenceSkipHighlightTheirWholeConnectorAndReportTheClickedCoordinate() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "inspection-events"))
        defer { viewer.window.close() }
        await viewer.navigate("tiny:91-128")
        let summary = "Primary · tiny:101–112 · Reverse (−) · CIGAR 2S2M3I2M3D4N1M3S · MAPQ 60"
        let original = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        try viewer.click(106, in: viewer.stack, y: 9)
        try await viewer.expectPanel("reverse-events", summary + "\nDeletion · tiny:105–107 · 3 bp · Clicked tiny:106")
        let deletion = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        try viewer.click(110, in: viewer.stack, y: 9)
        try await viewer.expectPanel("reverse-events", summary + "\nReference skip · tiny:108–111 · 4 bp · Clicked tiny:110")
        let skip = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        // The three deleted columns occupy x=224..<272 and the four skipped columns x=272..<336.
        for x in [224, 250, 271] {
            #expect(deletion.colorAt(x: x, y: 1) != original.colorAt(x: x, y: 1))
            #expect(skip.colorAt(x: x, y: 1) == original.colorAt(x: x, y: 1))
        }
        for x in [272, 302, 335] {
            #expect(deletion.colorAt(x: x, y: 1) == original.colorAt(x: x, y: 1))
            #expect(skip.colorAt(x: x, y: 1) != original.colorAt(x: x, y: 1))
        }
    }

    @Test(arguments: ["bai", "csi"])
    func insertionMarkerAndExposedBasesHaveDistinctHitsAndHighlights(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "inspection-events", indexFormat: index))
        defer { viewer.window.close() }
        await viewer.navigate("tiny:91-128")
        let summary = "Primary · tiny:101–112 · Reverse (−) · CIGAR 2S2M3I2M3D4N1M3S · MAPQ 60"
        let marker = summary + "\n3 bp insertion after tiny:102 · Inserted sequence GTA"
        let original = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        // At 16 points per base the insertion stem is at x=192. Its caps extend two points to either side.
        try viewer.click(103, in: viewer.stack, xOffset: -8)
        try await viewer.expectPanel("reverse-events", marker)
        let insertion = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(insertion.colorAt(x: 192, y: 9) != original.colorAt(x: 192, y: 9))
        #expect(insertion.colorAt(x: 160, y: 2) != original.colorAt(x: 160, y: 2))
        try viewer.click(102, in: viewer.stack, xOffset: 6, y: 8)
        try await viewer.expectPanel("reverse-events", summary + "\ntiny:102 · Read A · Base quality 35")
        let left = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        try viewer.click(102, in: viewer.stack, xOffset: 6.5, y: 3)
        try await viewer.expectPanel("reverse-events", marker)
        try viewer.click(103, in: viewer.stack, xOffset: -6, y: 8)
        try await viewer.expectPanel("reverse-events", summary + "\ntiny:103 · Read C · Base quality 39")
        let right = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(left.colorAt(x: 184, y: 1) != right.colorAt(x: 184, y: 1))
        #expect(left.colorAt(x: 200, y: 1) != right.colorAt(x: 200, y: 1))
        try viewer.click(103, in: viewer.stack, xOffset: -6.5, y: 15)
        try await viewer.expectPanel("reverse-events", marker)
    }

    @Test(arguments: ["bai", "csi"], [false, true])
    func coverageAndDisplayedAlignmentShareOnePanel(index: String, withReference: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession(prefetch: .disabled, samplingGroupBudget: 20, samplingSeed: { 42 },
                                    samplingPriority: { _, identity in identity.suffix(8).elementsEqual("sample91".utf8) ? 1 : 0 })
        let viewer = try await InspectionWindow(files: files, index: index, session: session)
        defer { viewer.window.close() }
        if withReference {
            await session.openReference(try files.reference("known.bref", fasta: inspectionReference("C")))
        }
        try await viewer.enterInterval("tiny:81-120")
        let displayed = session.presentation.alignments
        try #require(displayed.count == 20)
        let alignment = try #require(displayed.first { $0.name == "sample91" })
        let top = alignment.row * 18
        let original = try renderTrackBitmap(in: viewer.stack, window: viewer.window, height: top + 18)
        let coverage = try viewer.coverageTrack()
        try viewer.click(100, in: coverage)
        let coordinate = withReference ? "tiny:100 · Reference C" : "tiny:100"
        let readBase = withReference ? "Read T · Reference C" : "Read T"
        let depth = "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)"
        try await viewer.expectPanel(coordinate, depth)
        viewer.scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(alignment.row) * 18))
        try viewer.click(100, in: viewer.stack, y: CGFloat(alignment.row) * 18 + 8 - viewer.stack.visibleRect.minY)
        try await viewer.expectPanel("sample91", "Primary · tiny:100–100 · Reverse (−) · CIGAR 1M · MAPQ 0\ntiny:100 · \(readBase) · Base quality 0")
        let selected = try renderTrackBitmap(in: viewer.stack, window: viewer.window, height: top + 18)
        // Compare the record's left outline and the inspected base's top marker separately.
        let scale = viewer.stack.bounds.width / 40
        let left = Int(19 * scale) - 1
        let center = Int(19.5 * scale)
        #expect(selected.colorAt(x: left, y: top + 8) != original.colorAt(x: left, y: top + 8))
        #expect(selected.colorAt(x: center, y: top + 1) != original.colorAt(x: center, y: top + 1))
        #expect(viewer.hasLabel("Alignment"))
        #expect(!viewer.hasLabel(depth))
        try viewer.click(100, in: coverage)
        try await viewer.expectPanel(coordinate, depth)
        #expect(viewer.hasLabel("Depth"))
        #expect(!viewer.hasLabel("sample91"))
        let close = try viewer.closeButton()
        close.sendAction(close.action, to: close.target)
        #expect(!viewer.visibleViews(in: viewer.workspace).contains(close))
    }

    @Test
    func selectedAlignmentOutlinesOneRowAndMarksTheClickedMismatch() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        await viewer.session.openReference(try files.reference("reference.bref", fasta: inspectionReference("t")))
        await viewer.navigate("tiny:91-128")
        let original = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        let summary = "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60"
        try viewer.click(102, in: viewer.stack)
        try viewer.click(120, in: viewer.stack) // A separate empty-space click during the recognition delay.
        try await viewer.expectPanel("pair1", summary + "\ntiny:102 · Read C · Reference t · Base quality 40")
        let selected = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        // At 16 points per base, the body spans x = 160..<320, and C spans 176..<192.
        #expect((0...3).contains { selected.colorAt(x: 220, y: $0) != original.colorAt(x: 220, y: $0) })
        #expect((0...15).contains { selected.colorAt(x: 184, y: $0) != selected.colorAt(x: 200, y: $0)
            && selected.colorAt(x: 184, y: $0) != original.colorAt(x: 184, y: $0) })
        for y in 4...13 {
            #expect((178...189).allSatisfy { selected.colorAt(x: $0, y: y) == original.colorAt(x: $0, y: y) })
        }
        try viewer.click(103, in: viewer.stack)
        let updated = summary + "\ntiny:103 · Read G · Reference t · Base quality 40"
        try await viewer.expectPanel("pair1", updated)
        let moved = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(moved.representation(using: .png, properties: [:]) != selected.representation(using: .png, properties: [:]))
        try viewer.click(102, in: viewer.stack, y: 17)
        try await viewer.finishGesture()
        try viewer.click(120, in: viewer.stack)
        try await viewer.finishGesture()
        let reference = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" })
        try viewer.click(101, in: reference)
        try await viewer.expectPanel("pair1", updated)
        let close = try viewer.closeButton()
        close.sendAction(close.action, to: close.target)
        let cleared = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        #expect(cleared.representation(using: .png, properties: [:]) == original.representation(using: .png, properties: [:]))
    }

    @Test
    func sameNameRecordsReportTheirOwnQualitiesAtTheZoomThreshold() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        await viewer.session.openReference(try files.reference("known.bref", fasta: inspectionReference("C")))
        let width = Int(viewer.stack.bounds.width)
        await viewer.navigate("tiny:801-\(800 + width)")
        func clickAlignment(start: Int64, base: Int64, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) throws {
            let row = try #require(viewer.session.presentation.alignments.first { $0.referenceStart == start }?.row)
            try viewer.click(base, in: viewer.stack, y: CGFloat(row * 18 + 9), count: count, modifiers: modifiers)
        }
        try clickAlignment(start: 810, base: 812)
        let name = String(repeating: "template-", count: 18) + "mates"
        let first = "Primary · tiny:810–813 · Forward (+) · CIGAR 2M1I2M · MAPQ unavailable (255)"
        try await viewer.expectPanel(name, first + "\n1 bp insertion after tiny:811 · Inserted sequence T")
        try clickAlignment(start: 810, base: 813)
        try await viewer.expectPanel(name, first + "\ntiny:813 · Read A · Reference C · Base quality 35")
        let mate = try #require(viewer.visibleViews(in: viewer.workspace).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Read 1" })
        #expect(mate.frame.width >= mate.intrinsicContentSize.width)
        try clickAlignment(start: 812, base: 813)
        let second = "Supplementary · tiny:812–815 · Reverse (−) · CIGAR 4M · MAPQ 0"
        let base = second + "\ntiny:813 · Read T · Reference C · Base quality unavailable"
        try await viewer.expectPanel(name, base)
        #expect(viewer.hasLabel("Read 2"))
        try clickAlignment(start: 810, base: 812)
        try clickAlignment(start: 810, base: 812, count: 2)
        try await viewer.finishGesture()
        try await viewer.expectPanel(name, base)
        try clickAlignment(start: 810, base: 812, modifiers: .option)
        try await viewer.finishGesture()
        try await viewer.expectPanel(name, base)
        try viewer.drag(from: 812, to: 814, in: viewer.stack)
        try await viewer.finishGesture()
        try await viewer.expectPanel(name, base)
        try clickAlignment(start: 820, base: 820)
        try await viewer.expectPanel("unknown-mate", "Primary · tiny:820–821 · Forward (+) · CIGAR 2M · MAPQ 60\ntiny:820 · Read sequence unavailable · Reference C")
        await viewer.navigate("tiny:801-\(801 + width)")
        try clickAlignment(start: 812, base: 813)
        try await viewer.expectPanel(name, second)
    }

    @Test
    func clickedAlignmentGetsItsReferenceBaseWhileTheViewportIsLoading() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { bundle, interval in
            if interval.start == 92 && interval.end == 129 { await gate.pause(92) }
            return try await bundle.read(interval)
        })
        let viewer = try InspectionWindow(session: await files.openedSession(session: session))
        defer { viewer.window.close() }
        await session.openReference(try files.reference("reference.bref", fasta: inspectionReference("c")))
        await viewer.navigate("tiny:91-128")
        session.editInterval("tiny:92-129")
        let loading = session.submitInterval()
        await gate.waitFor(92)
        try viewer.click(102, in: viewer.stack)
        try await viewer.expectPanel("pair1", "Primary · tiny:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\ntiny:102 · Read C · Reference c · Base quality 40")
        await gate.release(92)
        await loading?.value
    }

    @Test
    func navigationDuringHeldClickDiscardsTheOldAlignmentHit() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        await viewer.navigate("tiny:91-128")
        viewer.stack.mouseDown(with: try viewer.event(.leftMouseDown, position: 102))
        await viewer.navigate("other_reference:191-228")
        viewer.stack.mouseUp(with: try viewer.event(.leftMouseUp, position: 202))
        try await viewer.finishGesture()
        #expect(!viewer.hasLabel("Alignment"))
    }

    @Test(arguments: ["bai", "csi"])
    func coverageShowsCompleteDepthAboveScrolledAlignments(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:81-120")
        #expect(viewer.session.presentation.alignments.count == 20)
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "100×")
        let bitmap = try renderTrackBitmap(in: track, window: viewer.window, height: Int(track.bounds.height))
        let scale = track.bounds.width / 40
        let x100 = Int(19.5 * scale)
        let xEmpty = Int(18.5 * scale)
        #expect((14..<54).allSatisfy { bitmap.colorAt(x: x100, y: $0) != bitmap.colorAt(x: xEmpty, y: $0) })
        let original = track.frame
        viewer.scroll.contentView.scroll(to: NSPoint(x: 0, y: 40))
        #expect(track.frame == original)
        #expect(track.frame.minY >= viewer.scroll.frame.maxY)
        try viewer.click(100, in: track, y: 1)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
    }

    @Test
    func coverageNavigationUsesPointerGesturesAndOnlyWaitsForVisibleBases() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.start == 371 { await gate.pause(371) }
            return try await file.alignments(in: interval)
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:81-120")
        let track = try viewer.coverageTrack()
        try viewer.click(100, in: track)
        let counts = "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)"
        try await viewer.expectPanel("tiny:100", counts)

        try viewer.drag(from: 111, to: 101, in: track)
        let pan = session.submitInterval()
        await gate.waitFor(371)
        #expect(session.presentation.target?.formatted == "tiny:91-130")
        // The alignment tail search is still reading outside the complete visible interval.
        #expect(track.accessibilityValue() as? String == "100×")
        await gate.release(371)
        await pan?.value
        try viewer.click(115, in: track)
        try viewer.click(115, in: track, count: 2)
        #expect(session.presentation.target?.formatted == "tiny:105-124")
        try viewer.click(118, in: track, modifiers: .option)
        #expect(session.presentation.target?.formatted == "tiny:98-137")
        await session.submitInterval()?.value
        try await viewer.finishGesture()
        try await viewer.expectPanel("tiny:100", counts)
    }

    @Test
    func overlappingReadMeasuresTheNewVisibleIntervalBeforeItsTailSearchFinishes() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            await gate.pause(interval.end)
            return records
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        session.editInterval("tiny:81-120")
        let opening = session.submitInterval()
        await gate.waitFor(370)
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try viewer.drag(from: 115, to: 95, in: track)
        let pan = session.submitInterval()
        await gate.waitFor(390)
        #expect(session.presentation.target?.formatted == "tiny:101-140")
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        await gate.release(370)
        await opening?.value
        #expect(track.accessibilityValue() as? String == "0×")
        await gate.release(390)
        await pan?.value
        #expect(track.accessibilityValue() as? String == "0×")
    }

    @Test
    func pointReadCompletesCoverageForTheOnlyVisibleBase() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.end == 350 { await gate.pause(350) }
            return try await file.alignments(in: interval)
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        session.editInterval("tiny:100-100")
        let region = session.submitInterval()
        await gate.waitFor(350)
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try viewer.click(100, in: track)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
        #expect(track.accessibilityValue() as? String == "100×")
        await gate.release(350)
        await region?.value
    }

    @Test
    func activeIntervalAndPositionWinWhenOlderCoverageReadsFinishLast() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            // Hold the actual data after reading, even if the caller later cancels.
            if [660, 770, 401, 411].contains(interval.end) { await gate.pause(interval.end) }
            return records
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:1-100")
        session.editInterval("tiny:291-410")
        let oldRegion = session.submitInterval()
        await gate.waitFor(660)
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        // The cached peak at 300 must stay blank while the right edge is unknown.
        func pixel(_ image: NSBitmapImageRep, base: Int, start: Int) -> NSColor? {
            image.colorAt(x: Int((Double(base - start) + 0.5) * track.bounds.width / 120), y: 53)
        }
        let partial = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(pixel(partial, base: 300, start: 291) == pixel(partial, base: 310, start: 291))
        try viewer.click(400, in: track)
        try await viewer.expectPanel("tiny:400", "Loading…")
        let oldPosition = session.inspectionTask
        await gate.waitFor(401)
        try viewer.drag(from: 405, to: 295, in: track)
        let newRegion = session.submitInterval()
        await gate.waitFor(770)
        #expect(session.presentation.target?.formatted == "tiny:401-520")
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try viewer.click(410, in: track)
        try await viewer.expectPanel("tiny:410", "Loading…")
        let newPosition = session.inspectionTask
        await gate.waitFor(411)
        await gate.release(770)
        await newRegion?.value
        let counts = "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Insertion after this base 2"
        #expect(viewer.hasLabel(counts), "The interval completed the counts while the point read is still held")
        await gate.release(411)
        await newPosition?.value
        await gate.release(401)
        await oldPosition?.value
        await gate.release(660)
        await oldRegion?.value
        try await viewer.expectPanel("tiny:410", counts)
        #expect(track.accessibilityValue() as? String == "10×")
        let ready = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(pixel(ready, base: 500, start: 401) != pixel(ready, base: 499, start: 401))
        #expect(viewer.window.attachedSheet == nil)
    }

    @Test
    func failedCoverageReadRestoresTheMeasuredTrackAndShowsOneRegionAlert() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.start == 16_751 { await gate.pause(16_751) }
            return try await file.alignments(in: interval)
        })
        try await files.openedSession(fixture: "missing-cigar", session: session)
        let viewer = try InspectionWindow(session: session)
        defer {
            if let sheet = viewer.window.attachedSheet { viewer.window.endSheet(sheet) }
            viewer.window.close()
        }
        await viewer.navigate("tiny:101-110")
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "1×")
        session.editInterval("tiny:17001-17010")
        let region = session.submitInterval()
        await gate.waitFor(16_751)
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try viewer.click(17_001, in: track)
        try await viewer.expectPanel("tiny:17,001", "Counts unavailable")
        #expect(viewer.window.attachedSheet == nil)
        await gate.release(16_751)
        await region?.value
        #expect(session.presentation.regionalError?.interval.formatted == "tiny:17,001-17,010")
        #expect(session.presentation.target?.formatted == "tiny:101-110")
        #expect(track.accessibilityValue() as? String == "1×")
        let alert = try #require(viewer.window.attachedSheet)
        #expect(viewer.window.sheets.count == 1)
        viewer.window.endSheet(alert, returnCode: .alertFirstButtonReturn)
        await viewer.navigate("tiny:120-129")
        #expect(viewer.window.attachedSheet == nil)
        #expect(track.accessibilityValue() as? String == "0×")
        try await viewer.expectPanel("tiny:17,001", "Counts unavailable")
    }

    @Test
    func coverageScaleFollowsTheVisiblePeak() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        // Three isolated columns with independently specified absolute depths.
        var records: [Alignment] = []
        for (position, count) in [(100 as Int64, 80), (101, 40), (120, 400)] {
            for _ in 0..<count {
                let id = UInt64(records.count)
                records.append(Alignment(id: id, name: "scale-\(id)", readGroup: nil, cigar: "1M", flags: 0, mappingQuality: 60,
                    referenceStart: position, referenceEnd: position,
                    segments: [AlignmentSegment(kind: .aligned, start: position, end: position + 1, sequence: "A")]))
            }
        }
        let fixture = records
        let session = ViewerSession(prefetch: .disabled, loadRegion: { _, interval in
            fixture.filter { $0.overlapsQuery(interval) }
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        for (interval, start, maximum, fraction) in [("tiny:90-110", 90, 80, 0.5), ("tiny:100-120", 100, 400, 0.1)] {
            await viewer.navigate(interval)
            let track = try viewer.coverageTrack()
            #expect(track.accessibilityValue() as? String == "\(maximum)×")
            let height = Int(track.bounds.height)
            let image = try renderTrackBitmap(in: track, window: viewer.window, height: height)
            let x = Int((Double(101 - start) + 0.5) * track.bounds.width / 21)
            let emptyX = Int((Double(105 - start) + 0.5) * track.bounds.width / 21)
            let barHeight = (0..<height).filter { image.colorAt(x: x, y: $0) != image.colorAt(x: emptyX, y: $0) }.count
            #expect(barHeight == Int(40 * fraction))
        }
        // With one point per base, the 400× peak falls directly below the legend.
        await viewer.navigate("tiny:115-722")
        let track = try viewer.coverageTrack()
        let unit = try renderTrackBitmap(in: track, window: viewer.window, height: Int(track.bounds.height))
        #expect((14..<54).allSatisfy { unit.colorAt(x: 5, y: $0) != unit.colorAt(x: 6, y: $0) })
    }

    @Test
    func coveredAndAbsentReferenceContigsHaveDistinctTracks() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        let reference = try files.reference("extra.bref", fasta: inspectionReference("C") + "\n>extra\nACGT")
        await viewer.session.openReference(reference)
        await viewer.navigate("tiny:391-410")
        let track = try viewer.coverageTrack()
        let ruler = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Genomic ruler" })
        let referenceRow = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" })
        #expect(ruler.frame.minY == referenceRow.frame.maxY)
        #expect(referenceRow.frame.minY == track.frame.maxY)
        #expect(track.frame.minY >= viewer.scroll.frame.maxY)
        #expect(track.frame.minX == ruler.frame.minX && track.bounds.width == viewer.stack.bounds.width)
        let height = Int(track.bounds.height)
        let before = try renderTrackBitmap(in: track, window: viewer.window, height: height)
        let scale = track.bounds.width / 20
        func x(_ base: Int) -> Int { Int((Double(base - 391) + 0.5) * scale) }
        let backgroundX = x(395)
        func barHeight(_ base: Int) -> Int {
            (0..<height).filter { before.colorAt(x: x(base), y: $0) != before.colorAt(x: backgroundX, y: $0) }.count
        }
        // At 399 one record lacks sequence. At 402 both records span the base with deletions.
        #expect(track.accessibilityValue() as? String == "8×")
        #expect(barHeight(399) == 20)
        #expect(barHeight(400) == 40)
        #expect(barHeight(402) == 0)
        try viewer.click(399, in: track, y: CGFloat(height - 1))
        try await viewer.expectPanel("tiny:399 · Reference C", "Base depth 4   A 4 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Sequence unavailable 1")
        try viewer.click(402, in: track, y: 1)
        try await viewer.expectPanel("tiny:402 · Reference C", "Base depth 0   A 0   C 0   G 0   T 0   Deletions 2")
        let marked = try renderTrackBitmap(in: track, window: viewer.window, height: height)
        let pileup = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        let marker = try viewer.rulerMarkerPixels()
        #expect(marker.contains(x(402)))
        let edge = Int(11 * scale)
        #expect((0..<height).allSatisfy { marked.colorAt(x: edge, y: $0) != before.colorAt(x: edge, y: $0) })
        #expect(marked.colorAt(x: edge, y: 1) == pileup.colorAt(x: edge, y: 1))

        await viewer.navigate("tiny:600-610")
        #expect(track.accessibilityValue() as? String == "0×")
        let width = Int(track.bounds.width)
        await viewer.navigate("tiny:1-\(width)")
        #expect(!track.isHidden)
        await viewer.navigate("tiny:1-\(width + 1)")
        #expect(!track.isHidden && track.accessibilityValue() as? String == "50×")
        await viewer.navigate("extra:1-4")
        #expect(track.isHidden && track.frame.height == 0)
    }

    @Test(arguments: ["bai", "csi"])
    func activeSourcesOwnTheCountsThroughoutInspection(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:81-120")
        try #require(viewer.session.presentation.alignments.count == 20)
        try viewer.click(100)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
        await viewer.navigate("tiny:390-510")
        try viewer.click(400)
        try await viewer.expectPanel("tiny:400", "Base depth 8   A 8 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Deletions 2   Reference skips 3")
        try viewer.click(500)
        let unresolved = "Base depth 10   A 0 (0%)   C 8 (80%)   G 0 (0%)   T 0 (0%)   Unresolved = 2 (20%)"
        try await viewer.expectPanel("tiny:500", unresolved)
        await viewer.navigate("other_reference:1-40")
        let lower = try files.reference("lower.bref", fasta: inspectionReference("c"))
        let ambiguous = try files.reference("ambiguous.bref", fasta: inspectionReference("R"))
        await viewer.session.openReference(lower)
        try await viewer.expectPanel("tiny:500 · Reference c", "Base depth 10   A 0 (0%)   C 10 (100%)   G 0 (0%)   T 0 (0%)")
        #expect(viewer.hasLabel("outside current view"))
        await viewer.session.openReference(ambiguous)
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        #expect(viewer.hasLabel("outside current view"))
        viewer.controller.closeReference(nil)
        try await viewer.expectPanel("tiny:500", unresolved)
        #expect(viewer.hasLabel("outside current view"))
        await viewer.navigate("tiny:481-520")
        #expect(!viewer.hasLabel("outside current view"))

        // With a paired reference, switching BAMs keeps this viewport. Only the selection disappears.
        await viewer.session.openReference(ambiguous)
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        let replacement = files.sources.appendingPathComponent("opening.bam")
        await viewer.session.openBAM(replacement)
        await viewer.session.chooseIndex(nil)
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        #expect(try !viewer.rulerMarkerPixels().isEmpty)
        await viewer.session.openBAM(files.directory.appendingPathComponent("missing.bam"))
        try #require(viewer.session.presentation.openError != nil)
        viewer.session.dismissOpenError()
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        #expect(try !viewer.rulerMarkerPixels().isEmpty)
        // A press that began on the outgoing BAM cannot finish as a selection on its replacement.
        viewer.stack.mouseDown(with: try viewer.event(.leftMouseDown, position: 501))
        try await files.openedSession(fixture: "opening", indexFormat: index, session: viewer.session)
        viewer.stack.mouseUp(with: try viewer.event(.leftMouseUp, position: 501))
        let stack = try #require(viewer.stack as? GenomicAlignmentView)
        await stack.pendingClick?.value
        #expect(viewer.session.presentation.target?.formatted == "tiny:481-520")
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSButton)?.title == "Close" })
        #expect(try viewer.rulerMarkerPixels().isEmpty)
    }

    @Test
    func pendingOffscreenCountsCannotOutliveTheirReferenceOrBAM() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let lower = try files.reference("lower.bref", fasta: inspectionReference("c"))
        let ambiguous = try files.reference("ambiguous.bref", fasta: inspectionReference("R"))
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadReferenceRegion: { bundle, interval in
            let bases = try await bundle.read(interval)
            if interval.start == 500 && interval.end == 500 {
                _ = await gate.pauseIfArmed(500)
            }
            return bases
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:481-520")
        try viewer.click(500)
        let unresolved = "Base depth 10   A 0 (0%)   C 8 (80%)   G 0 (0%)   T 0 (0%)   Unresolved = 2 (20%)"
        try await viewer.expectPanel("tiny:500", unresolved)
        await viewer.navigate("other_reference:1-40")

        await gate.arm(500)
        await session.openReference(lower)
        try await viewer.expectPanel("tiny:500", "Loading…")
        await gate.waitFor(500)
        let oldReference = try #require(session.inspectionTask)
        await session.openReference(ambiguous)
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        await gate.release(500)
        await oldReference.value
        try await viewer.expectPanel("tiny:500 · Reference R", unresolved)
        #expect(viewer.hasLabel("outside current view"))

        await gate.arm(500)
        await session.openReference(lower)
        try await viewer.expectPanel("tiny:500", "Loading…")
        await gate.waitFor(500)
        let oldBAM = try #require(session.inspectionTask)
        try await files.openedSession(fixture: "opening", session: session)
        await gate.release(500)
        await oldBAM.value
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSButton)?.title == "Close" })
        await viewer.navigate("tiny:481-520")
        try viewer.click(500)
        try await viewer.expectPanel("tiny:500 · Reference c", "Base depth 0   A 0   C 0   G 0   T 0")
    }

    @Test(arguments: [false, true])
    func selectedColumnMarksTheRulerAndOutlinesReadableTracks(withReference: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = try await files.openedSession()
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        if withReference {
            let reference = try files.reference("two.bref", fasta: ">tiny\n" + String(repeating: "c", count: 2000)
                                                + "\n>other_reference\n" + String(repeating: "a", count: 800))
            await session.openReference(reference)
        }
        await viewer.navigate("tiny:91-128")
        try #require(viewer.stack.bounds.width == 608) // 16 points per base; base 101 spans x = 160..<176.
        let ruler = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Genomic ruler" })
        var tracks = [viewer.stack]
        if withReference {
            tracks.append(try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" }))
        }
        let before = try tracks.map { try renderAlignmentBitmap(in: $0, window: viewer.window) }
        let rulerBefore = try renderTrackBitmap(in: ruler, window: viewer.window, height: 20)
        try viewer.click(101)
        try await viewer.expectPanel(withReference ? "tiny:101 · Reference c" : "tiny:101",
                                     "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)")
        let rulerAfter = try renderTrackBitmap(in: ruler, window: viewer.window, height: 20)
        // The region beneath the ruler baseline contains only the selection marker.
        let marker = (0..<608).filter { rulerBefore.colorAt(x: $0, y: 11) != rulerAfter.colorAt(x: $0, y: 11) }
        #expect(marker.contains(168) && marker.allSatisfy { (162...174).contains($0) })
        for (track, original) in zip(tracks, before) {
            let marked = try renderAlignmentBitmap(in: track, window: viewer.window)
            for y in [1, 8, track === viewer.stack ? 35 : 16] {
                let changes = (0..<608).filter { original.colorAt(x: $0, y: y) != marked.colorAt(x: $0, y: y) }
                #expect(changes.contains { (159...161).contains($0) } && changes.contains { (174...176).contains($0) })
                #expect(changes.allSatisfy { (159...161).contains($0) || (174...176).contains($0) })
            }
            // Every interior pixel, including the base glyph and mismatch color, survives selection.
            for y in 3..<15 {
                #expect((162..<174).allSatisfy { original.colorAt(x: $0, y: y) == marked.colorAt(x: $0, y: y) })
            }
        }
        let close = try viewer.closeButton()
        close.sendAction(close.action, to: close.target)
        for (track, original) in zip(tracks, before) {
            let restored = try renderAlignmentBitmap(in: track, window: viewer.window)
            #expect(restored.representation(using: .png, properties: [:]) == original.representation(using: .png, properties: [:]))
        }
    }

    @Test
    func onePointColumnsKeepConsecutiveMismatchAndReferenceColors() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = try await files.openedSession()
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        let reference = try files.reference("threshold.bref", fasta: ">tiny\n" + String(repeating: "t", count: 2000)
                                            + "\n>other_reference\n" + String(repeating: "a", count: 800))
        await session.openReference(reference)
        await viewer.navigate("tiny:1-608")
        try #require(viewer.stack.bounds.width == 608)
        let referenceRow = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Reference sequence" })
        let tracks = [viewer.stack, referenceRow]
        let before = try tracks.map { try renderAlignmentBitmap(in: $0, window: viewer.window) }
        // Positions 101–103 are consecutive A, C and G mismatches against reference t.
        try #require(before[0].colorAt(x: 100, y: 8) != before[0].colorAt(x: 101, y: 8))
        try #require(before[0].colorAt(x: 101, y: 8) != before[0].colorAt(x: 102, y: 8))
        try viewer.click(102)
        try await viewer.expectPanel("tiny:102 · Reference t", "Base depth 1   A 0 (0%)   C 1 (100%)   G 0 (0%)   T 0 (0%)")
        for (track, original) in zip(tracks, before) {
            let marked = try renderAlignmentBitmap(in: track, window: viewer.window)
            #expect((100...102).allSatisfy { marked.colorAt(x: $0, y: 8) == original.colorAt(x: $0, y: 8) })
            #expect((100...102).contains { marked.colorAt(x: $0, y: 1) != original.colorAt(x: $0, y: 1) })
        }
    }

    @Test
    func selectedColumnTracksTheClipWidthWhenAppKitTilesTheScroller() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:81-120")
        try viewer.click(100)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
        let ruler = try #require(viewer.visibleViews(in: viewer.workspace).first { $0.accessibilityLabel() == "Genomic ruler" })
        let originalWidth = viewer.scroll.contentView.bounds.width
        viewer.scroll.scrollerStyle = .legacy
        viewer.workspace.layoutSubtreeIfNeeded()
        let width = viewer.scroll.contentView.bounds.width
        try #require(width < originalWidth)
        #expect(viewer.stack.bounds.width == width)
        #expect(ruler.bounds.width == width)
        // Base 100 spans fractions 19/40 to 20/40 of the tiled viewport.
        let stack = try renderAlignmentBitmap(in: viewer.stack, window: viewer.window)
        let edge = Int(ceil(width * 19 / 40))
        #expect(stack.colorAt(x: edge, y: 1) != stack.colorAt(x: edge - 2, y: 1))
    }

    @Test
    func markerFollowsNavigationAndThePanelRetainsItsBAMCoordinate() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession())
        defer { viewer.window.close() }
        let first = "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)"
        let second = "Base depth 1   A 0 (0%)   C 0 (0%)   G 1 (100%)   T 0 (0%)"
        await viewer.navigate("tiny:91-128")
        try #require(viewer.stack.bounds.width == 608)
        func expectMarker(at center: Int?) throws {
            let pixels = try viewer.rulerMarkerPixels()
            if let center {
                #expect(pixels.contains(center) && pixels.allSatisfy { abs($0 - center) <= 5 })
            } else {
                #expect(pixels.isEmpty)
            }
        }
        func isOutside() -> Bool {
            viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSTextField)?.stringValue == "outside current view" }
        }
        try viewer.click(101)
        try await viewer.expectPanel("tiny:101", first)
        try expectMarker(at: 168)
        // While the pointer is held four points from mouse-down, the integral target
        // remains unchanged but the selected column has moved a quarter of a base.
        viewer.stack.mouseDown(with: try viewer.event(.leftMouseDown, position: 120))
        viewer.stack.mouseDragged(with: try viewer.event(.leftMouseDragged, position: 120, xOffset: 4))
        try expectMarker(at: 172)
        viewer.stack.mouseUp(with: try viewer.event(.leftMouseUp, position: 120, xOffset: 4))
        try expectMarker(at: 168)
        try viewer.drag(from: 120, to: 117) // The viewport advances three bases.
        try expectMarker(at: 120)
        try viewer.drag(from: 120, to: 100)
        try expectMarker(at: nil)
        #expect(isOutside())
        try await viewer.expectPanel("tiny:101", first)
        try viewer.drag(from: 120, to: 140)
        try expectMarker(at: 120)
        #expect(!isOutside())

        try viewer.click(102, in: viewer.stack)
        let firstClick = try #require((viewer.stack as? GenomicAlignmentView)?.pendingClick)
        try viewer.click(102, in: viewer.stack, count: 2)
        await firstClick.value
        try expectMarker(at: 272) // tiny:93-111, 32 points per base.
        try viewer.click(102, modifiers: .option)
        try expectMarker(at: 296) // tiny:83-120, 16 points per base.
        try await viewer.expectPanel("tiny:101", first)

        await viewer.navigate("other_reference:1-500")
        try await viewer.expectPanel("tiny:101", first)
        try expectMarker(at: nil)
        #expect(isOutside())
        await viewer.navigate("tiny:91-128")
        try expectMarker(at: 168)
        #expect(!isOutside())

        await viewer.navigate("other_reference:191-228")
        try viewer.click(201)
        try await viewer.expectPanel("other_reference:201", second)
        try expectMarker(at: 168)
        #expect(!isOutside())
        let close = try viewer.closeButton()
        close.sendAction(close.action, to: close.target)
        try expectMarker(at: nil)
        #expect(!viewer.visibleViews(in: viewer.workspace).contains(close))
        try viewer.click(202)
        try await viewer.expectPanel("other_reference:202", first)
        try expectMarker(at: 184)
    }

    @Test(arguments: ["bai", "csi"])
    func panelUsesCompleteDepthBeforeSampling(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:81-120")
        try #require(viewer.session.presentation.alignments.count == 20)
        viewer.scroll.contentView.scroll(to: NSPoint(x: 0, y: 40))
        let offset = viewer.scroll.contentView.bounds.origin.y
        try #require(offset == 40)
        let original = viewer.scroll.frame
        try viewer.click(100)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
        #expect(viewer.scroll.frame.width == original.width)
        #expect(viewer.scroll.frame.height < original.height)
        let button = try viewer.closeButton()
        #expect(button.convert(button.bounds, to: viewer.workspace).maxY <= viewer.scroll.frame.minY)
        // Closing the panel also cancels a click still awaiting double-click recognition.
        try viewer.click(101)
        button.sendAction(button.action, to: button.target)
        try await viewer.finishGesture()
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSButton)?.title == "Close" })
        #expect(viewer.scroll.frame == original)
        #expect(viewer.scroll.contentView.bounds.origin.y == offset)
        #expect(viewer.session.presentation.target?.formatted == "tiny:81-120")
    }

    @Test(arguments: ["bai", "csi"])
    func independentAlignmentsContributeOnlyTheirStoredAlignedBase(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:195-310")
        try viewer.click(200)
        try await viewer.expectPanel("tiny:200", "Base depth 10   A 8 (80%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Ambiguous 2 (20%)")
        try viewer.click(300)
        try await viewer.expectPanel("tiny:300", "Base depth 5   A 1 (20%)   C 1 (20%)   G 1 (20%)   T 1 (20%)   Unresolved = 1 (20%)")
        let reference = try files.reference("counts.bref", fasta: inspectionReference("c"))
        await viewer.session.openReference(reference)
        // The legend, plot, and baseline of the coverage track reach the same base.
        for y in [CGFloat(1), 26, 52] {
            try viewer.click(299)
            try await viewer.expectPanel("tiny:299 · Reference c", "Base depth 0   A 0   C 0   G 0   T 0")
            try viewer.click(300, y: y)
            try await viewer.expectPanel("tiny:300 · Reference c", "Base depth 5   A 1 (20%)   C 2 (40%)   G 1 (20%)   T 1 (20%)")
        }
        // At 302 only '=' is aligned. A deletion, reference skip and drawn clip span it.
        try viewer.click(302)
        try await viewer.expectPanel("tiny:302 · Reference c", "Base depth 1   A 0 (0%)   C 1 (100%)   G 0 (0%)   T 0 (0%)   Deletions 1   Reference skips 1")
        // At 303 four stored bases accompany missing SEQ and an insertion.
        try viewer.click(303)
        try await viewer.expectPanel("tiny:303 · Reference c", "Base depth 4   A 1 (25%)   C 1 (25%)   G 1 (25%)   T 1 (25%)   Sequence unavailable 1   Insertion after this base 1")
    }

    @Test(arguments: ["bai", "csi"])
    func gapsAndMissingSequenceStayOutsideBaseDepth(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:390-410")
        // A missing sequence still supplies its CIGAR deletion. A clipped T also crosses 400.
        try viewer.click(400)
        try await viewer.expectPanel("tiny:400", "Base depth 8   A 8 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Deletions 2   Reference skips 3")
        try viewer.click(402)
        try await viewer.expectPanel("tiny:402", "Base depth 0   A 0   C 0   G 0   T 0   Deletions 2")
        try viewer.click(399)
        try await viewer.expectPanel("tiny:399", "Base depth 4   A 4 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Sequence unavailable 1")
    }

    @Test(arguments: ["bai", "csi"])
    func insertionsCountSupportingAlignmentsAtTheFollowingBoundary(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            _ = await gate.pauseIfArmed(1)
            return try await file.alignments(in: interval)
        })
        let viewer = try await InspectionWindow(files: files, index: index, session: session)
        defer { viewer.window.close() }
        // The 250-base tail margin fills the cache through 410. Hold the next viewport load
        // so inspection must find the alignment that starts with an insertion at 411.
        await viewer.navigate("tiny:120-160")
        await gate.arm(1)
        session.editInterval("tiny:390-425")
        let viewport = session.submitInterval()
        await gate.waitFor(1)
        defer { Task { await gate.release(1) } }
        let at410 = "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Insertion after this base 2"
        try viewer.click(410)
        try await viewer.expectPanel("tiny:410", at410)
        await gate.release(1)
        await viewport?.value
        try viewer.click(409)
        try await viewer.expectPanel("tiny:409", "Base depth 0   A 0   C 0   G 0   T 0")
        try viewer.click(410)
        try await viewer.expectPanel("tiny:410", at410)
        try viewer.click(411)
        try await viewer.expectPanel("tiny:411", "Base depth 2   A 0 (0%)   C 1 (50%)   G 1 (50%)   T 0 (0%)")
        // A mapped insertion-only CIGAR supports its boundary without supplying a base on either side.
        try viewer.click(420)
        try await viewer.expectPanel("tiny:420", "Base depth 0   A 0   C 0   G 0   T 0   Insertion after this base 1")
        try viewer.click(421)
        try await viewer.expectPanel("tiny:421", "Base depth 0   A 0   C 0   G 0   T 0")
        await viewer.navigate("tiny:1,990-2,000")
        try viewer.click(2_000)
        try await viewer.expectPanel("tiny:2,000", "Base depth 1   A 1 (100%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Insertion after this base 1")
    }

    @Test
    func selectionRequiresAnUnmodifiedClickAtOnePointPerBaseOnABAMContig() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        let reference = try files.reference("extra.bref", fasta: inspectionReference("R") + "\n>extra\nACGT")
        await viewer.session.openReference(reference)
        let width = Int(viewer.stack.bounds.width)
        await viewer.navigate("tiny:1-\(width)")
        try viewer.click(302)
        let heading = "tiny:302 · Reference R"
        let detail = "Base depth 1   A 0 (0%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Unresolved = 1 (100%)   Deletions 1   Reference skips 1"
        try await viewer.expectPanel(heading, detail)
        await viewer.navigate("tiny:1-\(width + 1)")
        try viewer.click(100, in: viewer.stack, y: 17)
        try await viewer.finishGesture()
        try await viewer.expectPanel(heading, detail)
        await viewer.navigate("extra:1-4")
        try viewer.click(1, in: viewer.stack)
        try await viewer.finishGesture()
        try await viewer.expectPanel(heading, detail)
        await viewer.navigate("tiny:80-130")
        try viewer.click(100, modifiers: .shift)
        try await viewer.finishGesture()
        try await viewer.expectPanel(heading, detail)
        try viewer.click(100)
        try viewer.click(100, count: 2)
        try await viewer.finishGesture()
        #expect(viewer.session.presentation.target?.formatted != "tiny:80-130")
        try await viewer.expectPanel(heading, detail)
        try viewer.click(100, modifiers: .option)
        try await viewer.finishGesture()
        try await viewer.expectPanel(heading, detail)
        let target = viewer.session.presentation.target
        try viewer.drag(from: 100, to: 106)
        try await viewer.finishGesture()
        #expect(viewer.session.presentation.target != target)
        try await viewer.expectPanel(heading, detail)
        let menu = viewer.controller.makeGoMenu()
        let go = try #require(menu.item(withTitle: "Go to Interval"))
        #expect(go.keyEquivalent == "l")
        menu.performActionForItem(at: menu.index(of: go))
        try await viewer.expectPanel(heading, detail)
    }

    @Test
    func referenceOnlySessionLeavesThePanelClosed() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession()
        let reference = try files.reference("standalone.bref", fasta: ">tiny\nACGT")
        await session.openReference(reference)
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        await viewer.navigate("tiny:1-4")
        try viewer.click(2, in: viewer.stack)
        try await viewer.finishGesture()
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSButton)?.title == "Close" })
    }

    @Test
    func pendingAndFailedQueriesDoNotReplaceNewerCountsOrReopenThePanel() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            if [1, 100, 300].contains(interval.start) {
                await gate.pause(interval.start)
            }
            if interval.start == 299 { throw RegionalLoadError(interval: interval, message: "Controlled failure") }
            // Model the same virtual offsets retrieved by overlapping reads.
            return records + records
        })
        let viewer = try await InspectionWindow(files: files, session: session)
        defer { viewer.window.close() }
        session.editInterval("tiny:81-310")
        let viewport = session.submitInterval()
        await gate.waitFor(1)
        try viewer.click(100)
        try await viewer.expectPanel("tiny:100", "Loading…")
        await gate.waitFor(100)
        let older = try #require(session.inspectionTask)
        try viewer.click(200)
        let amb = "Base depth 10   A 8 (80%)   C 0 (0%)   G 0 (0%)   T 0 (0%)   Ambiguous 2 (20%)"
        try await viewer.expectPanel("tiny:200", amb)
        await gate.release(100)
        await older.value
        try await viewer.expectPanel("tiny:200", amb)
        try viewer.click(299)
        try await viewer.expectPanel("tiny:299", "Counts unavailable")
        try viewer.click(298)
        try await viewer.expectPanel("tiny:298", "Base depth 0   A 0   C 0   G 0   T 0")
        try viewer.click(300)
        try await viewer.expectPanel("tiny:300", "Loading…")
        await gate.waitFor(300)
        let closing = try #require(session.inspectionTask)
        let close = try viewer.closeButton()
        close.sendAction(close.action, to: close.target)
        await gate.release(300)
        await closing.value
        await gate.release(1)
        await viewport?.value
        #expect(!viewer.visibleViews(in: viewer.workspace).contains { ($0 as? NSButton)?.title == "Close" })
    }

}

@MainActor
struct InspectionWindow {
    let session: ViewerSession
    let controller: ViewerWindowController
    let window: NSWindow
    let workspace: NSView
    let scroll: NSScrollView
    let stack: NSView

    init(files: FixtureFiles, index: String = "bai", session: ViewerSession? = nil) async throws {
        let opened = try await files.openedSession(fixture: "inspection", indexFormat: index,
                                                  session: session ?? ViewerSession(prefetch: .disabled, samplingGroupBudget: 20))
        try self.init(session: opened)
    }

    init(session: ViewerSession, presentReferencePanel: ViewerWindowController.PresentReferencePanel? = nil) throws {
        _ = NSApplication.shared
        self.session = session
        if let presentReferencePanel {
            controller = ViewerWindowController(session: session, presentReferencePanel: presentReferencePanel)
        } else {
            controller = ViewerWindowController(session: session)
        }
        controller.showWindow(nil)
        window = try #require(controller.window)
        window.setContentSize(NSSize(width: 640, height: 400))
        workspace = try #require(window.contentView)
        scroll = try #require(workspace.subviews.compactMap { $0 as? NSScrollView }.first)
        scroll.scrollerStyle = .overlay
        workspace.layoutSubtreeIfNeeded()
        stack = try #require(scroll.documentView)
    }

    func navigate(_ interval: String) async {
        session.editInterval(interval)
        await session.submitInterval()?.value
    }

    func waitForFileAction() async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while (session.presentation.isOpening || window.attachedSheet != nil) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!session.presentation.isOpening && window.attachedSheet == nil)
    }

    var intervalField: NSTextField {
        get throws { try #require(workspace.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }) }
    }

    func typeInterval(_ text: String, submit: Bool = true) throws {
        let field = try intervalField
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        if submit { editor.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    }

    func waitForRegion() async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while session.presentation.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!session.presentation.isLoading)
    }

    func enterInterval(_ interval: String) async throws {
        try typeInterval(interval)
        try await waitForRegion()
        try #require(session.presentation.target?.formatted.replacingOccurrences(of: ",", with: "") == interval)
    }

    func click(_ position: Int64, in view: NSView? = nil, xOffset: CGFloat = 0, y: CGFloat = 8, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let track = try view ?? coverageTrack()
            let event = try event(type, position: position, in: track, xOffset: xOffset, y: y, count: count, modifiers: modifiers)
            if type == .leftMouseDown { track.mouseDown(with: event) } else { track.mouseUp(with: event) }
        }
    }

    func coverageTrack() throws -> NSView {
        try #require(visibleViews(in: workspace).first { $0.accessibilityLabel() == "Coverage" })
    }

    func drag(from start: Int64, to end: Int64, in view: NSView? = nil) throws {
        let track = view ?? stack
        let down = try event(.leftMouseDown, position: start, in: track)
        let drag = try event(.leftMouseDragged, position: end, in: track)
        let up = try event(.leftMouseUp, position: end, in: track)
        track.mouseDown(with: down)
        track.mouseDragged(with: drag)
        track.mouseUp(with: up)
    }

    func event(_ type: NSEvent.EventType, position: Int64, in view: NSView? = nil, xOffset: CGFloat = 0, y: CGFloat = 8, count: Int = 1,
               modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let target = try #require(session.presentation.target)
        let track = view ?? stack
        let x = (CGFloat(position - target.start) + 0.5) * track.bounds.width / CGFloat(target.end - target.start + 1)
        let point = track.convert(NSPoint(x: x + xOffset, y: track.visibleRect.minY + y), to: nil)
        return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: count, pressure: 1))
    }

    func finishGesture() async throws {
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
    }

    func closeButton() throws -> NSButton {
        try #require(visibleViews(in: workspace).compactMap { $0 as? NSButton }.first { $0.title == "Close" })
    }

    func visibleViews(in view: NSView) -> [NSView] {
        guard !view.isHidden else { return [] }
        return [view] + view.subviews.flatMap { visibleViews(in: $0) }
    }

    func rulerMarkerPixels() throws -> [Int] {
        let ruler = try #require(visibleViews(in: workspace).first { $0.accessibilityLabel() == "Genomic ruler" })
        let image = try renderTrackBitmap(in: ruler, window: window, height: 20)
        return (0..<image.pixelsWide).filter { (image.colorAt(x: $0, y: 11)?.alphaComponent ?? 0) > 0.1 }
    }

    func hasLabel(_ text: String) -> Bool {
        visibleViews(in: workspace).contains { ($0 as? NSTextField)?.stringValue == text }
    }

    func expectPanel(_ heading: String, _ detail: String) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        var labels: [String] = []
        repeat {
            labels = visibleViews(in: workspace).compactMap { ($0 as? NSTextField)?.stringValue }
            if labels.contains(heading), labels.contains(detail) { return }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        try #require(labels.contains(heading) && labels.contains(detail), "Expected \(heading), \(detail); visible labels: \(labels)")
    }
}
