# VCF import

Design started 2026-12-10. The complete MVP was confirmed on 2026-12-12
after review of all 35 decisions and the revised marker mockups.

## MVP at a glance

With a BAM, a reference bundle, or both open, choose **File → Open VCF…**.
The viewer accepts one coordinate-sorted, BGZF-compressed `.vcf.gz` with
a TBI or CSI index and keeps the current interval and zoom. The reference
defines the available contigs when open. Otherwise the BAM header defines
them. A contig can match even when it has no reads or calls.

The [variant track](images/vcf-snv-indels-1bp.png) shows one row of sites
through 10,000 visible bases. Solid bars cover substituted or deleted
bases. An I-shaped marker sits between bases for an insertion. Click a
marker to inspect all sites under it. The inspector groups alternate
alleles at each site and shows selected fields from each original record.

The MVP includes filtered calls. It flags unsupported variants and reports
VCF read errors in the track so browsing can continue. Per-sample genotypes,
INFO annotations, symbolic structural variants and breakends are deferred.

## Q1. Primary workflow

Accepted 2026-12-10. Show VCF calls in a variant track aligned with the
pileup. As the user browses to another genomic interval, the track shows the
calls in that region. IGV is the point of reference for this workflow.

## Q2. Sample genotypes in the track

Accepted 2026-12-10. Show a single row of variant sites for a VCF, including
when it contains several samples. For example, a site reported in a tumor/normal
VCF appears in that row. Per-sample genotype rows are deferred.
[IGV Desktop VCF display modes](https://igv.org/doc/desktop/UserGuide/tracks/vcf/#display-mode)

## Q3. Opening a second VCF

Accepted 2026-12-10. Display one VCF at a time. Successfully opening a second
VCF replaces the current variant track.

## Q4. What must be open before adding a VCF

Accepted 2026-12-10. A VCF can be added when a BAM, a reference bundle, or
both are open. Either source supplies the contig names and lengths used for
navigation. In an empty viewer, open a BAM or reference bundle first.

## Q5. Required VCF index

Accepted 2026-12-10. Opening a VCF requires an existing index, as opening a
BAM does. This applies to small callsets too.

## Q6. Finding the VCF index

Accepted 2026-12-10. Follow bamdalf's BAM index discovery rule. For a
coordinate-sorted, BGZF-compressed `panel.vcf.gz`, look beside it for
`panel.vcf.gz.tbi` and `panel.vcf.gz.csi`. Use the index automatically when
one is present, let the user choose when both are present, and name both
expected index files in the error when neither is present.
[HTSlib tabix documentation](https://www.htslib.org/doc/tabix.html#DESCRIPTION)

## Q7. Variant types drawn in the track

Accepted 2026-12-10. Draw substitutions, insertions, and deletions whose
reference and alternate sequences are written out in the VCF. For example,
`ATG → A` specifies the deleted bases `TG`. Symbolic structural variants such
as `<DEL>` and breakend records are deferred.
[VCF specification, section 1.6.1](https://samtools.github.io/hts-specs/VCFv4.5.pdf)

## Q8. Records with a mixture of alternate allele types

Accepted 2026-12-10. Apply Q7 to each alternate allele independently.
For `REF=A` and `ALT=AT,<DEL>`, show the insertion of `T` and omit the
symbolic deletion. A record with only `<DEL>` has no marker.

## Q9. Placement of simple variant markers

Accepted 2026-12-10 after review of the three mockups below. Mark the changed
reference bases or the insertion boundary. At VCF `POS=100`, a `C → T`
substitution marks base 100, an
`A → ATG` insertion marks the boundary between 100 and 101, and an
`ATG → A` deletion spans bases 101–102. The shared `A` in the indel examples
anchors the VCF record. The marker lines up with the corresponding
event in an alignment when the read represents it at the same coordinates.

The three mockups below illustrate Q9 at base-level zoom. Each is an
independent synthetic example with VCF `POS=100`. The top and bottom BAM
alignments show the alternate allele. The middle alignment matches the
reference. Dashed guides help compare coordinates across rows. Q29 defines
the track order and Q35 defines the marker shapes.

![Reviewed VCF marker placements above aligned reads. The substitution covers base 100, the insertion sits between 100 and 101, and the deletion spans bases 101 and 102.](images/vcf-marker-placement-mockups.png)

## Q10. Inspecting a variant marker

Accepted 2026-12-10. Clicking a variant marker shows its VCF record in the
existing inspector below the pileup. Clicking a read or a coverage column
switches that panel to the corresponding alignment or depth details.
Q13 defines how the inspector groups records for the same site.

## Q11. VCF fields in the inspector

Accepted 2026-12-10. Show the record's original locus (`CHROM` and `POS`),
`REF`, the full `ALT` list in file order, `ID`, `QUAL`, and `FILTER`.
For example, the deletion marker over bases 101–102 opens a record at
`chr1:100` with `REF=ATG` and `ALT=A`. INFO annotations and per-sample
fields are deferred.

## Q12. Visibility of filtered calls

Accepted 2026-12-10. Show all supported calls regardless of the record's
`FILTER` value. A site marked `PASS`, one marked `LowQual`, and one marked
`.` (filters were not applied) are all visible. Clicking a marker shows the
recorded filter status in the inspector.
[VCF specification, section 1.6.1](https://samtools.github.io/hts-specs/VCFv4.5.pdf)

## Q13. Inspecting alternate alleles at the same site

Revised proposal, 2026-12-10. The “1 of 2” record navigation proposal was
rejected because splitting the same alternatives across VCF records changed
how the user inspected the site.

Accepted 2026-12-11 after review of the mockups. Group supported alternate
alleles that share the same `CHROM`, `POS`, and `REF` into one site summary.
At `chr1:100` with `REF=C`, both a single `ALT=T,G` record and separate
`ALT=T` and `ALT=G` records produce the summary **C → T, G**. Show that
summary with one click. The original fields from Q11 remain attached
to their source records. For example, if the two records have different
filter statuses, each status belongs to the record that supplied it.

The two reviewed examples show the same pileup opened with different
VCFs. Each inspector is open on the marker at
base 100. The site heading is identical, and each row underneath retains the
ALT, ID, QUAL, and FILTER values from one original record.

![One multiallelic record and two biallelic records give the same site heading, chr1:100 · C → T, G. The tables below show the original records.](images/vcf-site-inspection-mockups.png)

In the [example with different filter values](images/vcf-site-inspection-mixed-filters.png),
the split VCF reports T as PASS with QUAL 60 and G as LowQual with QUAL 12.

## Q14. Inspecting distinct sites whose markers overlap

Accepted 2026-12-11 after review of the mockup. A click in the variant track
shows one summary for each distinct site whose marker covers the clicked base.
At base-level zoom, a deletion `chr1:100 ATG → A` spans
bases 101–102. A substitution `chr1:101 T → C` marks base 101. Clicking
base 101 in the variant track shows both site summaries together in the
inspector, each with its own records. Clicking base 102 shows only the
deletion.

The [mockup with 101 selected](images/vcf-overlapping-sites-101.png) shows
the two site summaries together. In the [same view with 102 selected](images/vcf-overlapping-sites-102.png),
the deletion keeps its original VCF position, 100, and its record fields.
Both mockups use the solid bars confirmed in Q35.

## How the viewer decides whether a VCF fits

The viewer has one set of navigable contigs. The open reference supplies
that set when present. Otherwise the BAM header supplies it. The VCF adds
markers to those coordinates. For any change of files, apply the same
compatibility checks to the contigs the viewer would have after the change.
Q15–Q23 give the details.
[Existing navigation rule](reference-milestone.md#r14-the-selected-reference-defines-navigation)
· [Comparison with IGV Desktop 2.19.9](research/igv-genome-and-track-lifecycle-2026-12-12.md)

## Q15. Matching VCF contig names

Accepted 2026-12-11. Match VCF `CHROM` values to viewer contigs by exact,
case-sensitive name, following the [BAM and reference naming rule](reference-spec.md#implementation-decisions).
A VCF record on `chr1` maps to the viewer's `chr1`. A record on `1`
requires a viewer contig named `1`.

## Q16. Partial overlap between VCF and viewer contig names

Accepted 2026-12-11. For a nonempty VCF, one shared contig name suffices
for the name check. With no names in common, report the mismatch when
opening the VCF. Q17 defines which names enter the comparison.

## Q17. Which contig names enter the comparison

Accepted 2026-12-11. A *shared contig name* is an exact, case-sensitive name
known to both the viewer and the VCF. A contig counts even when it has zero
reads or zero calls.

- The viewer already uses the BAM header's reference dictionary when a BAM
  is open alone, including targets with zero alignments. With an open
  reference bundle, the viewer can navigate every contig in the bundle.
- For the VCF, use the union of the IDs declared in `##contig` header lines
  and the sequence names in its selected TBI or CSI index. A declared contig with no
  records counts. A name supplied only by the index also counts because VCF
  contig declarations are optional.

For example, suppose both headers list `chr1` and `chr2`, the BAM has
alignments only on `chr1`, and the VCF has calls only on `chr2`. Both names
are shared. On `chr2`, the viewer can show the calls above an empty
pileup.

A local check with HTSlib 1.25 on 2026-12-11 used a BGZF VCF declaring
`chr1` and `chr2` with a single record on `chr2`. The header listed both
names. TBI and CSI each listed only `chr2`. Removing the declarations left
no contig names in the header text, and both indexes still listed `chr2`.
On reopening this file with an adjacent index, HTSlib also reported `chr2`
in its in-memory header. The index supplied that name.
[BAM dictionary](../Sources/BamdalfKit/BAMFile.swift) ·
[VCF specification, section 1.4.7](https://samtools.github.io/hts-specs/VCFv4.5.pdf) ·
[Tabix index sequence names](https://www.htslib.org/doc/tabix.html)

## Q18. Conflicting lengths on a shared contig

Accepted 2026-12-11. Reject the VCF if its declared length for any shared
contig differs from the viewer's length. Identify the contig and both lengths
in the error. An omitted VCF length leaves that contig's length unverified
and allows the remaining checks to proceed.

## Q19. Sequence checksums on shared contigs

Accepted 2026-12-11. For each shared contig, compare the VCF `md5` with the
checksum available from the reference bundle or the BAM header's `M5` field.
If the checksums differ, reject the VCF and identify the contig. If either
checksum is missing, continue with the other checks.
[VCF specification, section 1.4.7](https://samtools.github.io/hts-specs/VCFv4.5.pdf#page=8)

## Q20. Opening a VCF with zero records

Accepted 2026-12-11. Open a valid, indexed VCF containing only a header and
show **No records in this VCF** in the track. Apply the usual name, length,
and checksum checks when the header declares contigs. If the file contains
zero records and declares no contigs, allow it to open without a name
comparison.

A local check on 2026-12-11 used HTSlib 1.25 to build and open both TBI and
CSI indexes for two header-only VCFs, one with contig declarations and one
without. All four indexes listed zero sequence names. Each VCF header was
readable and the first record read reached normal end of file.

## Q21. Switching to a different compatible BAM

Accepted 2026-12-11. Keep the VCF track open when the user replaces the BAM
and the VCF still passes the compatibility checks. For example, the user can
keep the tumor VCF open while switching from the tumor BAM to its matched
normal.

Q30 covers how to identify the source of the calls after a BAM switch.

## Q22. Opening an incompatible file

Accepted 2026-12-12. Check the resulting combination of files before accepting
a new BAM, reference bundle, or VCF. If the combination fails a compatibility
check, reject the incoming file, report the conflict, and preserve the current
files, interval, and inspection. For example, if a new BAM conflicts with the
open VCF, the user can close the VCF and then open that BAM.
[Existing BAM and reference behavior](reference-spec.md#accepted-behavior)

## Q23. Closing a reference that the VCF depends on

Accepted 2026-12-12. If closing the reference would leave the VCF without
a compatible BAM, offer **Close Both** and **Cancel**. Close Both closes
the reference and VCF, keeping any BAM open. Cancel preserves the workspace.
If the remaining BAM supports the VCF, close just the reference.

For example, the reference contains `chr1` and `chr2`, the BAM header lists
only `chr1`, and the VCF header and index list only `chr2`. Closing the
reference would leave only `chr1` available for navigation. The VCF would
lose its only match, `chr2`.

If the VCF header also declares `chr1`, the track can stay open even when
all the calls are on `chr2`. Q17 counts that header declaration. If the
viewer was showing `chr2`, closing the reference clears the interval under
the [existing Close Reference rule](reference-milestone.md#r15-close-reference-on-a-contig-absent-from-the-bam).

## Q24. Keeping the locus when switching BAMs with a VCF open

Accepted 2026-12-12. When the VCF stays open across a BAM switch, preserve
the current interval if it fits the resulting coordinate system. This also
applies when the new BAM supplies the coordinates. For example, switching
from tumor to normal at `chr1:100–250` keeps that interval if it fits.
Otherwise, return to **Enter a genomic interval**.

## Q25. Visibility of the variant track when zooming out

Accepted 2026-12-12. Show variant markers through 10,000 visible bases,
inclusive, with or without a BAM. For wider intervals, show **Zoom in to see
variants** in the track. This cutoff follows the [existing coverage
and alignment window](wider-coverage-design.md#q1-maximum-span-of-the-coverage-overview).
It is a display choice for the MVP. VCF performance at wider spans has yet
to be measured.

## Q26. Inspecting markers at overview zoom

Accepted 2026-12-12 after review of the mockups. Give each marker at least
one screen point of visible width. If several markers occupy the same screen
point, clicking there shows all the distinct sites together, following Q13
and Q14. In a view of `chr1:1–10,000` on a 1,000-point track, substitutions
at 103 and 108 share one screen point. The inspector shows a separate
summary for each position.

The [overview mockup](images/vcf-overview-both-sites.png) uses a 1,000-point
track. One point spans bases 101–110. The blue mark at that point represents
both substitutions. The label next to it is a guide for this example.

At base level the same ten bases fill the view. Clicking [the marker at
103](images/vcf-overview-base-103.png) selects `C → T`. Clicking [the marker
at 108](images/vcf-overview-base-108.png) selects `G → A`. These mockups
use synthetic calls and alignments and show the result of a click at each
scale.

## Q27. Keeping the selection when the view changes

Accepted 2026-12-12. Keep the sites selected by the original click when the
user pans, zooms, or resizes the window. For example, after a click selects
103 and 108 together, zooming in shows two highlighted markers and keeps
both summaries in the inspector. Clicking the marker at 103 then selects
just that site.

## Q28. Identifying selected sites outside the current view

Accepted 2026-12-12. Show **outside current view** beside each selected site
whose markers all lie outside the visible genomic interval. Remove the
label when any part of a marker for that site returns. For example, the
deletion `chr1:100 ATG → A` still overlaps a view starting at 102 because
its marker spans 101–102. It becomes offscreen when the view starts at 103.

## Q29. Position of the variant track

Accepted 2026-12-12. From top to bottom, show the genomic ruler, reference
bases when visible, variant track, coverage, alignments, and the inspector
when open. When the reference bases are hidden, the variant track sits
directly below the ruler. As in the
[base-level mockup](images/vcf-overview-base-103.png), coverage stays
directly above the alignments.

## Q30. Identifying the open VCF

Accepted 2026-12-12. Show the VCF filename at the right of the viewer
header whenever a VCF is open, as in the [mockup](images/vcf-overview-base-103.png).
For example, when the user switches from `tumor.bam` to `normal.bam`, the
window title changes and the header still shows `tumor.mutect2.vcf.gz`.

## Q31. Opening and closing a VCF

Accepted 2026-12-12. Add **Open VCF…** and **Close VCF** to the File menu.
The MVP adds no toolbar buttons or keyboard shortcuts. Enable **Open VCF…**
when a BAM or reference is open, including when replacing an existing VCF.
Enable **Close VCF** when a VCF is open. Closing it
removes the variant track and any variant inspection while keeping the
BAM, reference, and current interval in place.

## Q32. Empty intervals and unsupported variants

Accepted 2026-12-12 after adding the mixed case. When a region loads
successfully at a zoom level that shows markers, distinguish these cases
in a nonempty VCF.

- If no records overlap the interval, show **No VCF records in view**.
- If all variants are supported, draw the markers without a notice.
- If the overlapping records contain only unsupported alleles, such as a
  symbolic `<DEL>`, show **Only unsupported variants in view**.
- If the interval contains both supported and unsupported alleles, draw the
  supported markers and show **Unsupported variants omitted** once beside
  the VCF filename, without counts or extra controls. Remove the note when
  the interval no longer contains a mixture.

The same rule applies whether the alleles occur in separate records or in
one record. For `REF=A` and `ALT=AT,<DEL>`, draw the insertion and show
the note. Clicking the marker shows the full original `ALT` field, including
`<DEL>`, as agreed in Q8 and Q11. Q20 covers a VCF with zero records in the
entire file.

## Q33. When only the VCF fails to load for an interval

Accepted 2026-12-12. If the VCF is already open and only its regional read
fails, keep the requested interval and the successfully loaded BAM or
reference visible. Show **Could not load variants for this interval** in
the variant track. Clear any partial or previous markers and the Q32
notice. Keep the VCF open so the user can continue browsing.

The [existing recovery rule](design.md#regional-loading-failures) still
applies when a required BAM or reference read fails.

## Q34. Where the viewer stays when opening a VCF

Accepted 2026-12-12. When opening or replacing a VCF, keep the current
interval and zoom. Load the variant track for that interval under the usual
visibility rules. For example, opening a VCF while viewing `chr7:100–250`
keeps those bases in view even if the first call is on `chr1`. If no
interval is set, keep **Enter a genomic interval**.

## Q35. Marker shapes for simple variants

Accepted 2026-12-12 after review of the revised mockups. Draw the same
solid blue bar over the reference bases affected by a substitution or
deletion. The width shows the span. Clicking the bar reveals the change
in the inspector. Keep the blue I-shaped marker for insertions because
they fall between reference bases. Q14 and Q26 still apply when markers
overlap. This replaces the earlier proposal for outlined deletion markers.

The two mockups use synthetic calls and alignments at `chr1:101–118`.
The comparison panels and indel length switch are for reviewing the
examples. The viewer below them shows all three variants in one track.

- [SNV and 1 bp indels](images/vcf-snv-indels-1bp.png). The substitution
  at 103 and the deletion of base 115 have identical bars. Clicking the
  bar at 115 shows the original deletion record at 114, `TC → T`.
- [SNV and 3 bp indels](images/vcf-snv-indels-3bp.png). The deletion spans
  bases 115–117. The insertion stays between 109 and 110. Its inspector
  shows the inserted sequence in the original record, `A → AGCG`.
