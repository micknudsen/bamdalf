# IGV Desktop genomes and data tracks

Research date 2026-12-12. This review covers the [IGV Desktop 2.19.9](https://igv.org/doc/desktop/DownloadPage/) guide and tagged source. The example below is an inference from the loaders. No GUI test was run.

## A BAM on chr1 and a VCF on chr2

Assume the active genome contains both contigs, the BAM header lists only `chr1`, and the VCF header and index list only `chr2`. With otherwise valid indexed files, **both tracks can stay open**. On `chr2`, IGV returns an [empty alignment interval](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/sam/AlignmentDataManager.java#L327-L342) and [queries the VCF](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/track/TribbleFeatureSource.java#L210-L231) for variants in the visible region.

The [BAM loader](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/track/TrackLoader.java#L898-L926) warns if none of the available sequence names match the genome through its alias lookup. It continues after that warning but stops if the BAM index is missing. The [VCF loader](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/track/TrackLoader.java#L360-L385) creates a feature source using the genome and builds the track from the VCF header. Neither loader requires the BAM and VCF to share a contig.

## Changing genomes and hiding tracks

The [active genome](https://igv.org/doc/desktop/UserGuide/reference_genome/) defines coordinates. **Remove Genomes** [excludes the active genome](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/ui/commandbar/RemoveGenomesDialog.java#L89-L95). [Switching genomes](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/feature/genome/GenomeManager.java#L169-L220) [clears all tracks](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/ui/IGV.java#L930-L955) and restores the new genome’s own tracks. [File → New Session](https://igv.org/doc/desktop/UserGuide/sessions/) clears data tracks and keeps the current genome.

Loading [`.chrom.sizes`](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/feature/genome/load/GenomeLoader.java#L38-L51) also follows the genome switch path. Its [loader](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/feature/genome/load/ChromsizesLoader.java#L17-L28) constructs a [genome with `sequence = null`](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/feature/genome/Genome.java#L241-L263). Even matching chromosome names and sizes trigger the session reset on a successful file load.

Zooming out [hides the sequence row](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/track/SequenceTrack.java#L292-L309) while the genome remains active. Turning off [Show Alignment Track](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/sam/AlignmentTrackMenu.java#L973-L985) changes visibility. [Remove Track](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/track/TrackMenuUtils.java#L961-L987) [unloads the selected track](https://github.com/igvteam/igv/blob/v2.19.9/src/main/java/org/broad/igv/ui/IGV.java#L1674-L1697).

## Existing bamdalf rules

When both files are open, every BAM contig must match the reference by exact name and length, with [available checksums](../reference-milestone.md#r17-compare-available-bam-sequence-checksums) also checked. [Extra reference contigs are allowed](../reference-milestone.md#r5-basic-bamreference-compatibility). Under [R14](../reference-milestone.md#r14-the-selected-reference-defines-navigation), `chr2` remains navigable without alignments. Under [R15](../reference-milestone.md#r15-close-reference-on-a-contig-absent-from-the-bam), closing the reference there keeps the BAM and clears the interval.

The [accepted VCF design for Close Reference](../vcf-import-design.md#q23-closing-a-reference-that-the-vcf-depends-on) adds a choice in this example. The user can close the reference and the dependent VCF together or cancel and keep the current view.
