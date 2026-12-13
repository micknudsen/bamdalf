import AppKit
import BamdalfKit
import Testing

extension NativeVCFOpenTests {
    @Test(arguments: ["Chr1", "1"], ["panel", "panel-length"])
    func disjointNamesAreRejected(spelling: String, fixture: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession()
        let reference = try files.reference("assembly.bref", fasta: ">\(spelling)\nACGT")
        await session.openReference(reference)
        let panel = try files.callset(fixture, named: "panel.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(panel) }
        defer { viewer.window.close() }
        try viewer.chooseVCF()
        let message = try await viewer.dismissErrorAlert()
        #expect(message.contains("panel.vcf.gz") && message.contains("contig"))
        #expect(!viewer.hasLabel("panel.vcf.gz"))
        #expect(viewer.hasLabel("Enter a genomic interval"))
    }

    @Test func anOversizedDeclaredLengthReportsBothValues() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession()
        let reference = try files.reference("assembly.bref", fasta: ">oversized\nACGT")
        await session.openReference(reference)
        let panel = try files.callset("panel-length", named: "long.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(panel) }
        defer { viewer.window.close() }
        try viewer.chooseVCF()
        let message = try await viewer.dismissErrorAlert()
        #expect(message.contains("oversized") && message.contains("9223372036854775808"))
        #expect(message.contains("4 in the viewer"))
    }

    @Test func conflictOnASecondSharedContigPreservesTheWorkspace() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = try await files.openedSession(fixture: "panel-reads")
        let reference = try files.reference("assembly.bref", name: "Assembly", fasta: ">chr1\n"
            + String(repeating: "A", count: 2000) + "\n>chr2\n" + String(repeating: "C", count: 800))
        await session.openReference(reference)
        var selection = try files.callset("panel", named: "original.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        try viewer.chooseVCF()
        try await waitForView { viewer.hasLabel("original.vcf.gz") }
        try await viewer.enterInterval("chr1:91-128")
        try viewer.click(102, in: viewer.stack)
        let detail = "Primary · chr1:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\nchr1:102 · Read C · Reference A · Base quality 40"
        try await viewer.expectPanel("pair1", detail)

        selection = try files.callset("panel-length", named: "conflict.vcf.gz", indexes: ["csi"])
        try viewer.chooseVCF()
        let message = try await viewer.dismissErrorAlert()
        for value in ["conflict.vcf.gz", "chr2", "800", "801"] { #expect(message.contains(value)) }
        #expect(viewer.hasLabel("original.vcf.gz") && viewer.hasLabel("Assembly"))
        #expect(viewer.window.title == "panel-reads.bam — bamdalf")
        #expect(try viewer.intervalField.stringValue == "chr1:91-128")
        try await viewer.expectPanel("pair1", detail)
    }

    @Test(arguments: [Sources.bam, .reference])
    func checksumsAreComparedEvenWhenTheVCFLengthIsAbsent(source: Sources) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = ViewerSession()
        if source == .bam {
            try await files.openedSession(fixture: "panel-reads", session: session)
        } else {
            let reference = try files.reference("assembly.bref", fasta: ">chr1\n" + String(repeating: "A", count: 2000)
                + "\n>chr2\n" + String(repeating: "C", count: 800))
            await session.openReference(reference)
        }
        var selection = try files.callset("panel", named: "matching.vcf.gz", indexes: ["csi"])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        try viewer.chooseVCF()
        try await waitForView { viewer.hasLabel("matching.vcf.gz") }

        selection = try files.callset("panel-md5", named: "conflict.vcf.gz", indexes: ["tbi"])
        try viewer.chooseVCF()
        let message = try await viewer.dismissErrorAlert()
        #expect(message.contains("chr2") && message.contains("conflict.vcf.gz"))
        #expect(message.lowercased().contains("checksum") || message.lowercased().contains("md5"))
        #expect(viewer.hasLabel("matching.vcf.gz"))
    }

    @Test(arguments: ["tbi", "csi"], ["chr1", "chr2"])
    func aDeclaredOrIndexOnlyNameOnAnExtraReferenceContigSuffices(index: String, shared: String) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let session = try await files.openedSession()
        let bases = shared == "chr1" ? String(repeating: "A", count: 2000) : String(repeating: "C", count: 800)
        let reference = try files.reference("extra.bref", fasta: ">tiny\n" + String(repeating: "A", count: 2000)
            + "\n>other_reference\n" + String(repeating: "C", count: 800) + "\n>\(shared)\n" + bases)
        await session.openReference(reference)
        // The panel declares chr1 without calls. The other VCF omits declarations
        // and chr2 appears in the index after a record on an unrelated contig.
        let fixture = shared == "chr1" ? "panel" : "panel-index"
        let incoming = try files.callset(fixture, named: "targeted.vcf.gz", indexes: [index])
        let viewer = try InspectionWindow(session: session) { _, _, choose in choose(incoming) }
        defer { viewer.window.close() }
        try viewer.chooseVCF()
        try await waitForView { viewer.hasLabel("targeted.vcf.gz") }
        #expect(viewer.hasLabel("extra") && viewer.window.title == "opening.bam — bamdalf")
        #expect(!viewer.hasLabel("No records in this VCF"))
    }
}

private extension InspectionWindow {
    func chooseVCF() throws {
        let menu = controller.makeFileMenu()
        let open = try #require(menu.item(withTitle: "Open VCF…"))
        menu.performActionForItem(at: menu.index(of: open))
    }
}
