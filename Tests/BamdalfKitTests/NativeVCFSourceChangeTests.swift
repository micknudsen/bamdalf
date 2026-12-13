import AppKit
import BamdalfKit
import Testing

extension NativeVCFOpenTests {
    @Test(arguments: [false, true])
    func switchingBAMsKeepsTheVCFAndAnyLocusThatFits(withReference: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let tumor = try files.alignment("panel-reads", named: "tumor.bam")
        let normal = try files.alignment("normal", named: "normal.bam")
        let callset = try files.callset("panel", named: "tumor.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: ViewerSession()) { _, _, choose in choose(callset) }
        defer { viewer.window.close() }
        await viewer.controller.openBAM(at: tumor)
        if withReference { await viewer.session.openReference(try files.panelReference()) }
        try await viewer.openVCF(expectingFilename: "tumor.vcf.gz")
        try await viewer.enterInterval("chr1:91-128")
        await viewer.controller.openBAM(at: normal)
        #expect(viewer.window.title == "normal.bam — bamdalf")
        #expect(viewer.hasLabel("tumor.vcf.gz") && viewer.hasLabel("chr1:91-128"))

        await viewer.controller.openBAM(at: tumor)
        try await viewer.enterInterval("chr2:51-60")
        await viewer.controller.openBAM(at: normal)
        #expect(viewer.window.title == "normal.bam — bamdalf")
        #expect(viewer.hasLabel("tumor.vcf.gz"))
        #expect(viewer.hasLabel(withReference ? "chr2:51-60" : "Enter a genomic interval"))
    }

    @Test(arguments: [false, true])
    func aConflictingSourcePreservesTheInspectedWorkspace(replacingReference: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let tumor = try files.alignment("panel-reads", named: "tumor.bam")
        var selection = try files.callset("panel", named: "tumor.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: ViewerSession()) { _, _, choose in choose(selection) }
        defer { viewer.window.close() }
        await viewer.controller.openBAM(at: tumor)
        if replacingReference { await viewer.session.openReference(try files.panelReference()) }
        try await viewer.openVCF(expectingFilename: "tumor.vcf.gz")
        try await viewer.enterInterval("chr1:91-128")
        try viewer.click(102, in: viewer.stack)
        let referenceDetail = replacingReference ? " · Reference A" : ""
        let detail = "Primary · chr1:101–110 · Forward (+) · CIGAR 10M · MAPQ 60\nchr1:102 · Read C"
            + referenceDetail + " · Base quality 40"
        try await viewer.expectPanel("pair1", detail)

        if replacingReference {
            selection = try files.reference("other.bref", fasta: ">chr1\n" + String(repeating: "T", count: 2000)
                + "\n>chr2\n" + String(repeating: "C", count: 800))
            try viewer.fileCommand("Open Reference…")
        } else {
            selection = try files.alignment("opening", named: "other.bam")
            await viewer.controller.openBAM(at: selection)
        }
        let error = try await viewer.dismissErrorAlert()
        #expect(error.contains("Could not open \(selection.lastPathComponent)"))
        #expect(error.contains("tumor.vcf.gz") && error.contains(replacingReference ? "chr1" : "contig"))
        #expect(viewer.window.title == "tumor.bam — bamdalf")
        #expect(viewer.hasLabel(replacingReference ? "Assembly" : "No reference"))
        #expect(viewer.hasLabel("tumor.vcf.gz") && viewer.hasLabel("chr1:91-128"))
        try await viewer.expectPanel("pair1", detail)
    }

    @Test(arguments: [false, true])
    func closingARequiredReferenceOffersCancelAndCloseBoth(withBAM: Bool) async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let callset = try files.callset("chr2-only", named: "chr2.vcf.gz", indexes: ["csi"])
        let viewer = try InspectionWindow(session: ViewerSession()) { _, _, choose in choose(callset) }
        defer { viewer.window.close() }
        if withBAM { await viewer.controller.openBAM(at: try files.alignment("normal", named: "normal.bam")) }
        await viewer.session.openReference(try files.panelReference())
        try await viewer.openVCF(expectingFilename: "chr2.vcf.gz")
        try await viewer.enterInterval("chr2:51-60")
        let title = withBAM ? "normal.bam — bamdalf" : "bamdalf"

        for choice in ["Cancel", "Close Both"] {
            try viewer.fileCommand("Close Reference")
            let sheet = try await viewer.vcfSheet()
            let content = try #require(sheet.contentView)
            let buttons = viewer.visibleViews(in: content).compactMap { $0 as? NSButton }
            #expect(buttons.contains { $0.title == "Cancel" } && buttons.contains { $0.title == "Close Both" })
            let button = try #require(buttons.first { $0.title == choice })
            button.performClick(nil)
            try await viewer.waitForFileAction()
            #expect(viewer.window.title == title)
            if choice == "Cancel" {
                #expect(viewer.hasLabel("Assembly") && viewer.hasLabel("chr2.vcf.gz"))
                #expect(viewer.hasLabel("chr2:51-60"))
            } else {
                #expect(viewer.hasLabel("No reference") && !viewer.hasLabel("chr2.vcf.gz"))
                #expect(viewer.hasLabel(withBAM ? "Enter a genomic interval" : "No BAM file open"))
            }
        }
    }

    @Test func aVCFDeclarationKeepsTheTrackAfterItsOnlyCalledContigDisappears() async throws {
        let files = try FixtureFiles()
        defer { files.remove() }
        let callset = try files.callset("panel", named: "panel.vcf.gz", indexes: ["tbi"])
        let viewer = try InspectionWindow(session: ViewerSession()) { _, _, choose in choose(callset) }
        defer { viewer.window.close() }
        await viewer.controller.openBAM(at: try files.alignment("normal", named: "normal.bam"))
        await viewer.session.openReference(try files.panelReference())
        try await viewer.openVCF(expectingFilename: "panel.vcf.gz")
        try await viewer.enterInterval("chr2:51-60")
        try viewer.fileCommand("Close Reference")
        try await viewer.waitForFileAction()
        #expect(viewer.window.title == "normal.bam — bamdalf")
        #expect(viewer.hasLabel("No reference") && viewer.hasLabel("panel.vcf.gz"))
        #expect(viewer.hasLabel("Enter a genomic interval"))
        #expect(try viewer.intervalField.stringValue.isEmpty)
    }
}

extension InspectionWindow {
    func openVCF(expectingFilename filename: String) async throws {
        try fileCommand("Open VCF…")
        try await waitForView("Opened VCF filename \(filename) is visible") { hasLabel(filename) }
    }

    func fileCommand(_ title: String) throws {
        let menu = controller.makeFileMenu()
        let item = try #require(menu.item(withTitle: title))
        menu.update()
        try #require(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }
}

private extension FixtureFiles {
    func alignment(_ fixture: String, named name: String) throws -> URL {
        let source = sources.appendingPathComponent("\(fixture).bam")
        let destination = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: destination)
        try FileManager.default.copyItem(at: source.appendingPathExtension("bai"), to: destination.appendingPathExtension("bai"))
        return destination
    }

    func panelReference() throws -> URL {
        try reference("panel.bref", name: "Assembly", fasta: ">chr1\n" + String(repeating: "A", count: 2000)
            + "\n>chr2\n" + String(repeating: "C", count: 800))
    }
}
