import AppKit
@testable import BamdalfKit
import Testing

@MainActor
@Suite(.serialized)
struct NativeCoverageOverviewTests {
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
            _ = await gate.pauseIfArmed(3)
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
            await gate.arm(3)
            let down = try viewer.event(.leftMouseDown, position: 17_000, in: track)
            let drag = try viewer.event(.leftMouseDragged, position: 17_005, in: track)
            let up = try viewer.event(.leftMouseUp, position: 17_000, in: track)
            track.mouseDown(with: down)
            track.mouseDragged(with: drag)
            // Give the native drag preview an opportunity to launch optional reads.
            try await Task.sleep(for: .milliseconds(100))
            #expect(await gate.count(3) == 0)
            await gate.release(3)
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
