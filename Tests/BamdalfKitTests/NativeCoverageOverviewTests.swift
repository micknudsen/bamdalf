import AppKit
@testable import BamdalfKit
import Testing

@MainActor
@Suite(.serialized)
struct NativeCoverageOverviewTests {
    private func overviewWindow(_ files: FixtureFiles, session: ViewerSession, index: String = "bai") async throws -> InspectionWindow {
        let opened = try await files.openedSession(fixture: "overview-navigation", indexFormat: index, session: session)
        let viewer = try InspectionWindow(session: opened)
        viewer.window.setContentSize(NSSize(width: 1_032, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        return viewer
    }

    @Test
    func clippedGroupBecomesMeasuredWhileTheChartIsStillLoading() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.start <= 10_000 && interval.end >= 10_000 {
                return try await file.heldAlignments(in: interval, gate: gate, key: 10_000)
            }
            let records = try await file.alignments(in: interval)
            if interval.start <= 101 && interval.end >= 101 { _ = await gate.pauseIfArmed(101) }
            return records
        })
        let viewer = try await overviewWindow(files, session: session)
        defer { viewer.window.close() }
        await gate.arm(101)
        try viewer.typeInterval("chr1:105-10104")
        try await gate.waitUntilPaused(10_000)
        let track = try viewer.coverageTrack()
        func reportGeometry(_ stage: String) {
            print("[coverage-geometry]", stage, "window", viewer.window.frame, "screen", viewer.window.screen?.visibleFrame as Any,
                  "track", track.bounds, "clip", viewer.scroll.contentView.bounds, "scroll", viewer.scroll.bounds,
                  "style", viewer.scroll.scrollerStyle.rawValue, "bar", session.presentation.coverage?.inspection(at: 105) as Any)
        }
        reportGeometry("initial")
        try #require(track.bounds.width == 1_000)
        let empty = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try viewer.click(105, in: track, y: 1)
        try await viewer.expectPanel("chr1:101-110", "Loading coverage…")
        try await gate.waitUntilPaused(101)
        let pending = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(pending.colorAt(x: 0, y: 30) != empty.colorAt(x: 0, y: 30))
        #expect(pending.colorAt(x: 1, y: 30) == empty.colorAt(x: 1, y: 30))
        await gate.release(101)
        // 250 alignments each cover eight bases in the group, including bases left of the viewport.
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        reportGeometry("inspected")
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        let measured = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(measured.representation(using: .png, properties: [:]) == pending.representation(using: .png, properties: [:]))
        await gate.release(10_000)
        try await viewer.waitForRegion()
        reportGeometry("complete")
        #expect(track.accessibilityValue() as? String == "200×")
        let complete = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        // Group 1001–1010 spans x=89.6..<90.6. Check its full pixel footprint
        // since AppKit can rasterize a fractional one-point bar into either column.
        let peakRows = (14..<54).filter { y in
            (89...90).contains { x in complete.colorAt(x: x, y: y) != complete.colorAt(x: 10, y: y) }
        }
        #expect(peakRows.count == 8)
    }

    @Test
    func cachedZeroSurvivesEarlierGroupAndViewReads() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            for base: Int64 in [1_000, 101] where interval.start <= base && base <= interval.end {
                _ = await gate.pauseIfArmed(base)
            }
            return records
        })
        let viewer = try await overviewWindow(files, session: session, index: "csi")
        defer { viewer.window.close() }
        await session.openReference(try files.reference("paired.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30_000)))
        try await viewer.enterInterval("chr1:1700-1800")
        await gate.arm(1_000)
        await gate.arm(101)
        try viewer.typeInterval("chr1:105-10104")
        try await gate.waitUntilPaused(1_000)
        let oldView = session.submitInterval()
        let track = try viewer.coverageTrack()
        try viewer.click(105, in: track)
        try await viewer.expectPanel("chr1:101-110", "Loading coverage…")
        try await gate.waitUntilPaused(101)
        let oldGroup = session.inspectionTask
        let first = try renderTrackBitmap(in: track, window: viewer.window, height: 54)

        // The first successful viewport already measured this empty group.
        let render = session.onPresentationChange
        var sawPendingZero = false
        session.onPresentationChange = {
            render?()
            if viewer.hasLabel("chr1:1,651-1,660") && viewer.hasLabel("Loading coverage…") { sawPendingZero = true }
        }
        try viewer.click(1_655, in: track)
        try await viewer.expectPanel("chr1:1,651-1,660", "Mean depth 0×")
        session.onPresentationChange = render
        #expect(!sawPendingZero)
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        let second = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(first.colorAt(x: 0, y: 30) != second.colorAt(x: 0, y: 30))
        #expect(first.colorAt(x: 155, y: 30) != second.colorAt(x: 155, y: 30))
        await gate.release(101)
        await oldGroup?.value
        try await viewer.expectPanel("chr1:1,651-1,660", "Mean depth 0×")
        let lateGroup = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(lateGroup.representation(using: .png, properties: [:]) == second.representation(using: .png, properties: [:]))

        try await viewer.enterInterval("chr1:15001-20000")
        await gate.release(1_000)
        await oldView?.value
        #expect(viewer.hasLabel("chr1:15,001-20,000"))
        #expect(track.accessibilityValue() as? String == "0×")
        try await viewer.expectPanel("chr1:1,651-1,660", "Mean depth 0×")
        #expect(viewer.window.attachedSheet == nil)
    }

    @Test(arguments: [false, true])
    func regionalDataMeasuresTheSelectionEvenIfItsOwnReadFails(groupFailsFirst: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            if interval.start <= 10_000 && interval.end >= 10_000 {
                _ = await gate.pauseIfArmed(10_000)
            } else if interval.start <= 101 && interval.end >= 101, await gate.pauseIfArmed(101) {
                throw RegionalLoadError(interval: interval, message: "Selected group read failed")
            }
            return records
        })
        let viewer = try await overviewWindow(files, session: session)
        defer { viewer.window.close() }
        await gate.arm(10_000)
        await gate.arm(101)
        try viewer.typeInterval("chr1:105-10104")
        try await gate.waitUntilPaused(10_000)
        let track = try viewer.coverageTrack()
        try viewer.click(105, in: track)
        try await viewer.expectPanel("chr1:101-110", "Loading coverage…")
        try await gate.waitUntilPaused(101)
        let selection = session.inspectionTask
        if groupFailsFirst {
            await gate.release(101)
            await selection?.value
            #expect(viewer.hasLabel("Loading coverage…"))
            #expect(track.accessibilityValue() as? String == "Loading coverage…")
        }
        await gate.release(10_000)
        try await viewer.waitForRegion()
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        if !groupFailsFirst {
            await gate.release(101)
            await selection?.value
        }
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        #expect(track.accessibilityValue() as? String == "200×")
        #expect(viewer.window.attachedSheet == nil)
    }

    @Test
    func malformedGroupStaysUnknownWhenTheRequiredReadRestoresTheView() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.start <= 17_200 && interval.end >= 17_200 { _ = await gate.pauseIfArmed(17_200) }
            return try await file.alignments(in: interval)
        })
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "missing-cigar", session: session))
        defer {
            if let sheet = viewer.window.attachedSheet { viewer.window.endSheet(sheet) }
            viewer.window.close()
        }
        try await viewer.enterInterval("tiny:101-110")
        let track = try viewer.coverageTrack()
        await gate.arm(17_200)
        try viewer.typeInterval("tiny:16601-18200")
        try await gate.waitUntilPaused(17_200)
        try viewer.click(17_001, in: track)
        try await viewer.expectPanel("tiny:16,999-17,001", "Loading coverage…")
        await session.inspectionTask?.value
        #expect(viewer.hasLabel("Loading coverage…"))
        #expect(viewer.window.attachedSheet == nil)
        await gate.release(17_200)
        try await viewer.waitForRegion()
        #expect(viewer.hasLabel("tiny:101-110"))
        #expect(track.accessibilityValue() as? String == "1×")
        #expect(viewer.window.sheets.count == 1)
        try await viewer.expectPanel("tiny:16,999-17,001", "Coverage unavailable")
    }

    @Test(arguments: [false, true])
    func replacingSourceFilesCannotChangeTheSelectedGroupInTheOpenBAM(indexOnly: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let bam = files.directory.appendingPathComponent("source.bam")
        let index = bam.appendingPathExtension("bai")
        func install(_ name: String) throws {
            for (url, suffix) in [(bam, ".bam"), (index, ".bam.bai")] {
                try Data(contentsOf: files.sources.appendingPathComponent(name + suffix)).write(to: url, options: .atomic)
            }
        }
        try install("inspection")
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            if interval.start <= 1_000 && interval.end >= 1_000 { _ = await gate.pauseIfArmed(1_000) }
            return try await file.alignments(in: interval)
        })
        await session.openBAM(bam)
        let viewer = try InspectionWindow(session: session)
        defer { viewer.window.close() }
        await gate.arm(1_000)
        try viewer.typeInterval("tiny:101-1700")
        try await gate.waitUntilPaused(1_000)
        if indexOnly {
            // A valid BAI with the same two references but no indexed chunks.
            let emptyIndex = Data([66, 65, 73, 1, 2, 0, 0, 0] + Array(repeating: 0, count: 16))
            try emptyIndex.write(to: index, options: .atomic)
        } else {
            try install("opening")
        }
        let track = try viewer.coverageTrack()
        try viewer.click(101, in: track)
        // The original gives 100/3. The replacement pair gives 2/3 and the empty index gives zero.
        try await viewer.expectPanel("tiny:100-102", "Mean depth 33.33×")
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        await gate.release(1_000)
        try await viewer.waitForRegion()
        #expect(track.accessibilityValue() as? String == "33.33×")
    }

    @Test(arguments: ["bai", "csi"])
    func measuredColumnsInspectFullGroupsBeforeDisplaySampling(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:101-1700")
        let track = try viewer.coverageTrack()
        try #require(track.bounds.width == 608)
        #expect(viewer.visibleViews(in: viewer.workspace).contains { $0.toolTip == "Downsampled: some alignments are not shown." })
        // Only bases 101 and 102 are visible. All 100 observations are at base 100.
        try viewer.click(101, in: track, y: 1)
        try await viewer.expectPanel("tiny:100-102", "Mean depth 33.33×")
        #expect(viewer.hasLabel("tiny:101-1,700"))
        let beforeZero = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        try viewer.click(105, in: track, y: 52)
        try await viewer.expectPanel("tiny:103-105", "Mean depth 0×")
        let zero = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(zero.colorAt(x: 1, y: 30) != beforeZero.colorAt(x: 1, y: 30))
        // Exactly one point per base. Replace the inspected group with a single position.
        try await viewer.enterInterval("tiny:1-608")
        try viewer.click(100, in: track)
        try await viewer.expectPanel("tiny:100", "Base depth 100   A 90 (90%)   C 0 (0%)   G 0 (0%)   T 10 (10%)")
    }

    @Test
    func groupOutlineKeepsItsOriginalBordersAcrossZoomResizeAndPan() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "overview-navigation"))
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1_032, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await viewer.enterInterval("chr1:108-10107")
        let track = try viewer.coverageTrack()
        try #require(track.bounds.width == 1_000)
        // Of 250 reads, each covers eight positions in 101–110. The viewport starts at 108.
        try viewer.click(109, in: track)
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        try viewer.click(2_000, in: track)
        try viewer.click(2_000, in: track, count: 2)
        try await viewer.waitForRegion()
        try await viewer.finishGesture()
        #expect(viewer.hasLabel("chr1:1-5,000"))
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        // Five bases per bar at 1,000 points. Resize to seven bases per bar.
        viewer.window.setContentSize(NSSize(width: 832, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await viewer.waitForRegion()
        try #require(track.bounds.width == 800)
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        let regrouped = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        try await viewer.enterInterval("chr1:65-164")
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        // At eight points per base, the selection spans x=288..<368.
        let whole = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        let border = whole.colorAt(x: 288, y: 30)
        #expect(border != whole.colorAt(x: 289, y: 30))
        #expect(border != whole.colorAt(x: 287, y: 30))
        #expect(border == whole.colorAt(x: 367, y: 30))
        // Check the straight horizontal edges between the antialiased corner joins.
        #expect((289..<367).allSatisfy { whole.colorAt(x: $0, y: 14) == border && whole.colorAt(x: $0, y: 53) == border })
        try viewer.drag(from: 150, to: 107, in: track)
        try await viewer.waitForRegion()
        #expect(viewer.hasLabel("chr1:108-207"))
        try await viewer.expectPanel("chr1:101-110", "Mean depth 200×")
        let clipped = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(clipped.colorAt(x: 0, y: 30) != border)
        #expect(clipped.colorAt(x: 23, y: 30) == border)
        #expect(clipped.colorAt(x: 24, y: 30) != border)
        #expect((0..<23).allSatisfy { clipped.colorAt(x: $0, y: 14) == border && clipped.colorAt(x: $0, y: 53) == border })
        try await viewer.enterInterval("chr1:1-5000")
        try viewer.closeButton().performClick(nil)
        let unselected = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        // The original ten-base group still occupied x=16..<17.6 after regrouping.
        let marked = (0..<800).filter { regrouped.colorAt(x: $0, y: 30) != unselected.colorAt(x: $0, y: 30) }
        #expect(marked == [16, 17])
    }

    @Test
    func sharedColumnBoundarySelectsTheGroupStartingAtThePointer() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files)
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:1-904")
        let track = try viewer.coverageTrack()
        try #require(track.bounds.width == 608)
        // A quarter of 904 bases is exactly 226 bases, or 152 screen points.
        // Start from base 1's center so both clicks land at exact point coordinates.
        let firstCenter = 0.5 * 608 / 904
        try viewer.click(1, in: track, xOffset: 151.5 - firstCenter)
        try await viewer.expectPanel("tiny:225-226", "Mean depth 0×")
        try viewer.click(1, in: track, xOffset: 152 - firstCenter)
        try await viewer.expectPanel("tiny:227-228", "Mean depth 0×")
    }

    @Test(arguments: ["bai", "csi"])
    func panRevealsTheCompleteEdgeGroupAndItsFinalScale(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            if interval.start <= 101, interval.end >= 101 { _ = await gate.pauseIfArmed(101) }
            return records
        })
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "overview-navigation", indexFormat: index, session: session))
        defer { viewer.window.close() }
        if index == "csi" {
            await session.openReference(try files.reference("paired.bref", fasta: ">chr1\n" + String(repeating: "A", count: 30_000)))
        }
        viewer.window.setContentSize(NSSize(width: 1_032, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await viewer.enterInterval("chr1:352-10351")
        let track = try viewer.coverageTrack()
        try #require(track.bounds.width == 1_000 && track.accessibilityValue() as? String == "40×")
        // The original read covers 102 onward. After dragging 250 bases, the
        // destination's visible bases are measured, but group 101–110 still lacks 101.
        await gate.arm(101)
        try viewer.drag(from: 2_352, to: 2_602, in: track)
        try await gate.waitUntilPaused(101)
        #expect(viewer.hasLabel("chr1:102-10,101"))
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        func height(at x: Int) throws -> Int {
            let frame = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
            return (14..<54).filter { frame.colorAt(x: x, y: $0) != frame.colorAt(x: 10, y: $0) }.count
        }
        #expect(try height(at: 0) == 0)
        #expect(try height(at: 90) == 0)
        // Capture each distinct chart state presented in the window from this point,
        // including the very first frame with any bars.
        let render = session.onPresentationChange
        var labels: [String] = []
        var firstChart: [Int]?
        session.onPresentationChange = {
            render?()
            guard let label = track.accessibilityValue() as? String else { return }
            if labels.last != label { labels.append(label) }
            if label != "Loading coverage…", firstChart == nil {
                firstChart = try? [height(at: 0), height(at: 90)]
            }
        }
        await gate.release(101)
        try await viewer.waitForRegion()
        session.onPresentationChange = render
        // 250 reads cover eight of ten bases. The other peak is 40 throughout its group.
        #expect(labels.filter { $0 != "Loading coverage…" } == ["200×"])
        #expect(firstChart == [40, 8])
        try viewer.drag(from: 2_000, to: 1_999, in: track)
        try await viewer.waitForRegion()
        #expect(viewer.hasLabel("chr1:103-10,102"))
        #expect(track.accessibilityValue() as? String == "200×")
        #expect(try height(at: 0) == 40)
        #expect(try height(at: 90) == 8)
        try viewer.click(2_000, in: track, count: 2)
        try await viewer.waitForRegion()
        #expect(viewer.hasLabel("chr1:1-5,000"))
        #expect(track.accessibilityValue() as? String == "250×")
        try viewer.click(2_000, in: track, modifiers: .option)
        try await viewer.waitForRegion()
        #expect(viewer.hasLabel("chr1:1-10,000"))
        #expect(track.accessibilityValue() as? String == "200×")
        try await viewer.enterInterval("chr1:1-5000")
        try viewer.typeInterval("chr1:20000")
        try await viewer.waitForRegion()
        #expect(try viewer.intervalField.stringValue == "chr1:19,938-20,062")
        #expect(viewer.hasLabel("chr1:19,938-20,062"))
        #expect(track.accessibilityValue() as? String == "0×")
    }

    @Test
    func newerOverviewSurvivesALateReadAndResizesToExactDepth() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(prefetch: .disabled, loadRegion: { file, interval in
            let records = try await file.alignments(in: interval)
            if interval.start > 10_000 { await gate.pause(1) }
            return records
        })
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "overview-navigation", session: session))
        defer { viewer.window.close() }
        try viewer.typeInterval("chr1:15001-20000")
        try await gate.waitUntilPaused(1)
        let superseded = session.submitInterval()
        let track = try viewer.coverageTrack()
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        try await viewer.enterInterval("chr1:110-1109")
        #expect(track.bounds.width == 608)
        // Base 109 is uncovered and base 110 is 250×. Their group is 125×.
        #expect(track.accessibilityValue() as? String == "125×")
        let before = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(before.colorAt(x: 0, y: 14) != before.colorAt(x: 4, y: 14))
        await gate.release(1)
        await superseded?.value
        #expect(viewer.hasLabel("chr1:110-1,109"))
        #expect(track.accessibilityValue() as? String == "125×")
        let after = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(before.representation(using: .png, properties: [:]) == after.representation(using: .png, properties: [:]))
        viewer.window.setContentSize(NSSize(width: 1_032, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await viewer.waitForRegion()
        #expect(track.bounds.width == 1_000 && track.accessibilityValue() as? String == "250×")
        let exact = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(exact.colorAt(x: 0, y: 14) != exact.colorAt(x: 1, y: 14))
        #expect(viewer.window.attachedSheet == nil)
    }

    @Test(arguments: [false, true])
    func requiredReadFailureRestoresTheOverviewAtTheCurrentWidth(widenDuringRecovery: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let gate = RegionGate()
        let session = ViewerSession(loadRegion: { file, interval in
            if interval.start > 15_000 { await gate.pause(1) }
            let records = try await file.alignments(in: interval)
            if interval.start <= 109, interval.end >= 109, await gate.pauseIfArmed(109) {
                throw RegionalLoadError(interval: interval, message: "Recovery edge read failed")
            }
            return records
        }, alignmentVisibilityLimit: 500, loadPrefetchRegion: { file, interval, budget in
            Issue.record("Optional BAM read during required recovery")
            return try await file.alignments(in: interval, budget: budget)
        })
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "missing-cigar", session: session))
        defer {
            if let sheet = viewer.window.attachedSheet { viewer.window.endSheet(sheet) }
            viewer.window.close()
        }
        viewer.window.setContentSize(NSSize(width: 1_232, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        try await viewer.enterInterval("tiny:110-1309")
        let track = try viewer.coverageTrack()
        try #require(track.bounds.width == 1_200 && track.accessibilityValue() as? String == "1×")
        try viewer.typeInterval("tiny:16801-17200")
        try await gate.waitUntilPaused(1)
        #expect(track.accessibilityValue() as? String == "Loading coverage…")
        // The destination still has individual columns, but restoring at this width
        // now needs the offscreen base 109 in the first two-base group.
        viewer.window.setContentSize(NSSize(width: 640, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        if widenDuringRecovery { await gate.arm(109) }
        await gate.release(1)
        if widenDuringRecovery {
            try await gate.waitUntilPaused(109)
            let down = try viewer.event(.leftMouseDown, position: 17_000, in: track)
            let drag = try viewer.event(.leftMouseDragged, position: 17_005, in: track)
            let up = try viewer.event(.leftMouseUp, position: 17_000, in: track)
            track.mouseDown(with: down)
            track.mouseDragged(with: drag)
            // Drain any work this drag scheduled before releasing required recovery.
            await session.prefetchTask?.value
            track.mouseUp(with: up)
            viewer.window.setContentSize(NSSize(width: 1_232, height: 400))
            viewer.workspace.layoutSubtreeIfNeeded()
            await gate.release(109)
        }
        try await viewer.waitForRegion()
        #expect(viewer.window.attachedSheet != nil)
        #expect(viewer.hasLabel("tiny:110-1,309"))
        #expect(track.accessibilityValue() as? String == "1×")
        let image = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
        #expect(image.colorAt(x: 0, y: 14) != image.colorAt(x: 4, y: 14))
    }

    @Test(arguments: ["bai", "csi"])
    func coverageFollowsTheLogicalWidthAndTenKilobaseLimit(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "zoom", indexFormat: index))
        defer { viewer.window.close() }
        viewer.window.setContentSize(NSSize(width: 1_100, height: 400))
        viewer.workspace.layoutSubtreeIfNeeded()
        for paired in [false, true] {
            if paired {
                await viewer.session.openReference(try files.reference("paired.bref", fasta: ">tiny\n" + String(repeating: "A", count: 20_000)))
            }
            try #require((viewer.session.presentation.referenceURL != nil) == paired)
            try await viewer.enterInterval("tiny:1-1068")
            let track = try viewer.coverageTrack()
            #expect(track.bounds.width == 1_068)
            #expect(track.accessibilityValue() as? String == "2×")
            try await viewer.enterInterval("tiny:1-1069")
            #expect(!track.isHidden && track.accessibilityValue() as? String == "2×")
            try await viewer.enterInterval("tiny:1-10000")
            // zoom.sam places 14 aligned bases in 1001–1010, including four overlapping bases.
            #expect(!track.isHidden && track.accessibilityValue() as? String == "1.4×")
            try await viewer.enterInterval("tiny:2-10002")
            #expect(track.isHidden && track.frame.height == 0)
            try await viewer.enterInterval("tiny:10001-20000")
            #expect(!track.isHidden && track.accessibilityValue() as? String == "0×")
            let empty = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
            #expect((0..<empty.pixelsWide).allSatisfy { empty.colorAt(x: $0, y: 53) == empty.colorAt(x: 0, y: 14) })
        }
    }

    @Test(arguments: [1_000, 20_000])
    func overviewLimitIsIndependentOfTheAlignmentLimit(alignmentLimit: Int64) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession(alignmentVisibilityLimit: alignmentLimit)
        let viewer = try InspectionWindow(session: await files.openedSession(fixture: "zoom", session: session))
        defer { viewer.window.close() }
        try await viewer.enterInterval("tiny:1-10000")
        let track = try viewer.coverageTrack()
        // 608 points give 17-base groups. Groups 987–1003 and 1004–1020 contain five and nine observations.
        #expect(track.accessibilityValue() as? String == "0.53×")
        try await viewer.enterInterval("tiny:1-10001")
        #expect(track.isHidden)
    }

    @Test(arguments: ["bai", "csi"])
    func renderedMeansIncludeClippedBasesAndTheShortFinalGroup(index: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let viewer = try await InspectionWindow(files: files, index: index)
        defer { viewer.window.close() }
        for paired in [false, true] {
            if paired {
                let fasta = ">tiny\n" + String(repeating: "A", count: 2_000) + "\n>other_reference\n" + String(repeating: "A", count: 800)
                await viewer.session.openReference(try files.reference("paired.bref", fasta: fasta))
            }
            try #require((viewer.session.presentation.referenceURL != nil) == paired)
            try await viewer.enterInterval("tiny:101-1700")
            let track = try viewer.coverageTrack()
            #expect(track.bounds.width == 608)
            // inspection.sam has 100 one-base alignments at 100. Only bases 101–102
            // of that group are onscreen. Ten eligible alignments at 200 give one tenth its height.
            #expect(track.accessibilityValue() as? String == "33.33×")
            func plottedHeights(at columns: [Int]) throws -> [Int] {
                let image = try renderTrackBitmap(in: track, window: viewer.window, height: 54)
                return columns.map { x in
                    (14..<54).filter { image.colorAt(x: x, y: $0) != image.colorAt(x: 10, y: $0) }.count
                }
            }
            #expect(try plottedHeights(at: [0, 37]) == [40, 4])
            try await viewer.enterInterval("tiny:784-2000")
            // Depths at 811–813 are 1, 2, 2. At 1999–2000 they are 0, 1.
            // Their means are 5/3 and 1/2, so the final bar is 12 of 40 points tall.
            #expect(track.accessibilityValue() as? String == "1.67×")
            #expect(try plottedHeights(at: [14, 607]) == [40, 12])
        }
    }
}

private extension BAMFile {
    /// Keep the native reader occupied until the window releases the viewport read.
    func heldAlignments(in interval: GenomicInterval, gate: RegionGate, key: Int64) throws -> [Alignment] {
        let resume = DispatchSemaphore(value: 0)
        Task.detached {
            await gate.pause(key)
            resume.signal()
        }
        guard resume.wait(timeout: .now() + 10) == .success else {
            throw RegionalLoadError(interval: interval, message: "Timed out waiting to release the viewport reader")
        }
        return try alignments(in: interval)
    }
}
