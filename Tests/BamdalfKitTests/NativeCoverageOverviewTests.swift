import AppKit
@testable import BamdalfKit
import Testing

@MainActor
@Suite(.serialized)
struct NativeCoverageOverviewTests {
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
