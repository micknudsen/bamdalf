# Future functionality

Updated 2026-12-12. The items below describe planned and deferred development.
Their order does not imply priority or approval for implementation. Decision
identifiers refer to the [first milestone design](design.md).

The viewer already displays reference bases and highlights mismatches in
aligned reads. The [reference viewer qualification](performance/reference-qualification-2026-11-18.md)
records the results. The [creation acceptance record](reference-creation-acceptance.md)
documents the subsequent delivery of named bundles and background FASTA import.

The superseded cursor, selection, and focus rules and the withdrawn drag-cancellation proposal are not deferred features or backlog commitments.

## Confirmed product design

The [coverage and base counts design](coverage-and-base-counts-design.md)
describes the single-position inspector delivered in v0.3.0, including event
counts, the selected-column marker, and updates across source changes.

The [coverage track and alignment inspection design](coverage-track-and-alignment-inspection-design.md)
describes the features delivered in v0.4.0. At base-level zoom the coverage track provides
access to exact depth. Clicking a displayed alignment inspects that record.

The [single-position navigation design](single-position-navigation-design.md)
describes interval-field navigation to a base. Entering a contig and position
centers the view at a zoom appropriate to that destination. Clicking a coverage column opens depth inspection.

The [wider coverage design](wider-coverage-design.md) describes the overview
through 10,000 visible bases. Each bar shows mean depth across its bases,
including those with zero depth. The [pan benchmark](performance/overview-pan-2026-12-08.md)
compares the overview with v0.4.1.

The [VCF import MVP design](vcf-import-design.md) was confirmed on
2026-12-12. It covers one indexed VCF alongside a BAM, a reference bundle,
or both. The viewer will display a single variant track. Clicking a marker
will show a site summary and selected fields from each original record.

## Deferred features

### Data and sequencing workflows

- Additional tracks beyond the single VCF track remain deferred.
- Per-sample genotypes, INFO annotations, symbolic structural variants and
  breakends are deferred beyond the VCF import MVP.
- Reference-associated annotations, potentially imported from GTF, are a future
  extension of the reference bundle; loading/rendering them is outside the
  reference milestone.
- Dedicated RNA-seq and long-read workflows (Q2).

### Alignment display and filtering

- Linked paired-end display with deliberate mate grouping and connecting lines (Q3).
- Configurable alignment filters. The first milestone uses the fixed rules in Q7–Q11.
- Fading alignments based on mapping quality or soft-clipped bases based on base quality (Q49).
- Numeric insertion and deletion length labels. The first MVP retains insertion markers and true-width deletion connectors without numeric size labels (Q55).

### Navigation and index handling

- Gene-name search and bare-reference-name entry remain deferred (Q13).
- Browsing to an arbitrary BAM index file, including indexes stored outside the BAM's folder. Choosing among automatically discovered sibling indexes is already included in the first milestone (Q21/Q23).
- Creating a BAM index from within the viewer. The first milestone requires an existing index and discovers it beside the BAM (Q21).

## Possible later enhancements

- Vertical ticks at the junction between soft-clipped sequence and the aligned portion. The first milestone uses full-length colored soft-clipped tails without these ticks (Q5b).
- Region-specific indicators for newly exposed areas whose alignments have not finished loading. Stripes, dots, a plain tint, an outline, and a text label were explored; none is selected or committed for implementation. The spinner beside the interval field remains the sole visible loading indicator in the first MVP (Q31).
- A manual **Redo downsampling** action to generate another random sample (Q36). Sampling priorities remain stable throughout an open-BAM session in the first MVP (Q70). Any future redo control's scope and effect on session priorities would need separate design.

## Future input preparation — requested 2026-11-01

- Ensure that BWA soft-clips **supplementary split-read alignments** when preparing the relevant input data or fixtures. This requirement concerns supplementary split-read alignments, not ordinary secondary alternative mappings. BWA-MEM documents `-Y` for this purpose; check the actual tool/version, CIGAR, and sequence availability on the output. This is a future input-preparation requirement, not an alignment-execution feature or pipeline change in the current viewer milestone. See [research](research/clipping-indicators-and-bwa-2026-11-01.md).
