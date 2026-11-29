# Coverage track and alignment inspection

Product design confirmed on 2026-11-29. Q1–Q49 define the milestone.
The [published specification](https://github.com/micknudsen/bamdalf/issues/94)
includes the agreed native-viewer acceptance tests.
Clicking the coverage track inspects depth. Clicking a displayed alignment
inspects that BAM record. Both interactions work with a BAM alone and will
ship together. The [single-position inspector design](coverage-and-base-counts-design.md)
describes the depth panel delivered in v0.3.0.

## Q1. Inspect depth from a dedicated coverage track

Accepted 2026-11-24. Clicking a genomic position in the coverage track opens
the existing depth panel for that position. This works with a BAM alone.
Opening a reference adds the reference base to the panel and preserves the
same interaction.

## Q2. Inspect the clicked alignment record

Accepted 2026-11-24. A single click on a displayed alignment selects that
specific BAM record for inspection. For example, clicking a supplementary
alignment shows its own position, CIGAR, and mapping quality, even when its
primary alignment has the same read name.

## Q3. Inspect the clicked aligned base

Accepted 2026-11-25. Clicking an aligned base shows its genomic position,
the base carried by the selected record, and its base quality when available,
alongside the record details. Clicking another aligned base in the same
record updates those position-specific details and keeps the record selected.
This works with a BAM alone.

## Q4. Inspect a deletion at the clicked position

Accepted 2026-11-25. Clicking a deletion connector selects its alignment and
shows the deletion length, its full genomic interval, and the clicked genomic
position. For example, clicking the middle base of a deletion spanning
`chr1:100–102` shows a 3 bp deletion and identifies `chr1:101` as the clicked
position. The inspector omits base and base quality for a deletion.

## Q5. Inspect a reference skip at the clicked position

Accepted 2026-11-25. Clicking a reference skip (CIGAR `N`) selects its
alignment and shows **Reference skip**, the full skipped interval, its length,
and the clicked genomic position. For example, clicking `chr1:150` in a
`100N` spanning `chr1:101–200` identifies the 100 bp skip and the clicked
position. The inspector omits base and base quality for a reference skip.

## Q6. Inspect an insertion marker

Accepted 2026-11-25. Clicking an insertion marker selects its alignment and
shows the insertion location, length, and inserted sequence when available.
For example, an insertion of `GTA` between `chr1:100` and `chr1:101` appears
as a 3 bp insertion after `chr1:100`, with inserted sequence `GTA`. If the
record lacks sequence, show the location and length with **Sequence unavailable**.

## Q7. Inspect a soft-clipped base relative to the aligned portion

Accepted 2026-11-25. Clicking a soft-clipped base identifies it by its
distance from the adjacent alignment boundary and shows the base and its
quality when available. For example, clicking the nearest clipped T to the
left of an alignment starting at `chr1:101` shows T, its available quality,
and **1 base before the alignment start at `chr1:101`**. The boundary
coordinate anchors the description without assigning the clipped base a
genomic coordinate.

## Q8. Share one panel for depth and alignment inspection

Accepted 2026-11-25. The latest inspection click determines what the panel
shows. Clicking the coverage track displays **Depth**. Clicking an alignment
displays **Alignment** in the same panel. Only one set of details is visible
at a time, preserving vertical space for the alignment rows.

## Q9. Keep an inspected alignment selected while panning

Accepted 2026-11-25. Panning away from the selected alignment keeps its
details in the panel and marks it **outside current view**. When the user
returns to the locus, the selected alignment is identifiable again.

## Q10. Highlight the alignment and the inspected base or event

Accepted 2026-11-25. Outline the selected alignment and emphasize the
specific base or event the user clicked. For example, selecting an insertion
outlines its alignment and highlights its marker. Preserve the existing base
and mismatch colors.

## Q11. Inspect a position across the full height of the coverage track

Accepted 2026-11-25. The horizontal click position selects the base anywhere
within the track's height, including above a short bar or at zero depth.
For example, at a position spanned only by deletions, clicking the track
shows **Base depth 0** and the deletion count.

## Q12. Show exact base depth before display downsampling

Accepted 2026-11-25. Each coverage bar represents the same base depth that
the depth panel reports for its position. For example, if 100 eligible
alignments contribute a base and 20 of them are displayed, the bar represents
100 and clicking it shows **Base depth 100**.

## Q13. Show the coverage track at one screen point per base or closer

Accepted 2026-11-25. In the first milestone, the coverage track appears at
one screen point per base or closer. Each bar represents one genomic position.
At wider zoom levels the track is hidden. Summarizing coverage across multiple
bases for a wider overview is deferred.

## Q14. Inspect a visible alignment at wider zoom levels

Accepted 2026-11-25. When several bases share one screen point, clicking a
visible alignment opens its record details, including read name, mapped
interval, CIGAR, and mapping quality. Selecting a specific base or event
within the alignment requires one screen point per base or closer.

## Q15. Preserve selection when clicking empty alignment space

Accepted 2026-11-25. Clicking empty space between or below the alignment rows
keeps the current selection, highlight, and panel details. Clicking another
alignment or the coverage track switches the selection. The panel's **Close**
button clears it.

## Q16. Preserve inspection during alignment-area navigation gestures

Accepted 2026-11-26. Dragging to pan, double-clicking to zoom in, and
Option-clicking to zoom out preserve the current inspection even when the
gesture starts on another alignment. For example, double-clicking alignment B
while inspecting alignment A zooms around the pointer and keeps A selected.

## Q17. Support pan and zoom gestures in the coverage track

Accepted 2026-11-26. Dragging in the coverage track pans the view.
Double-clicking zooms in around the pointer, and Option-clicking zooms out.
These gestures preserve the current inspection. A single unmodified click
inspects depth at the clicked position.

## Q18. Scale coverage bars to the visible maximum

Accepted 2026-11-26. Use a linear scale from zero to the highest base depth
in the visible interval and label that maximum. For example, a 40× bar fills
half the track height when the maximum is 80×. Panning a 400× peak into view
changes the label to **400×** and the same 40× bar fills one-tenth of the height.

## Q19. Use a single neutral color for coverage bars

Accepted 2026-11-26. In the first milestone, coverage bars use one neutral
color with or without a reference. Clicking a bar shows base composition in
the depth panel. For example, 30 A and 10 T observations produce one 40× bar,
with A 30 (75%) and T 10 (25%) in the panel.

## Q20. Distinguish loading coverage from measured zero depth

Accepted 2026-11-27. While depth for a newly opened interval is being
calculated, show **Loading coverage…** in the track. Show an empty track
labeled **0×** once the calculation confirms zero base depth at every
visible position.

## Q21. Allow depth inspection while coverage is loading

Accepted 2026-11-27. Clicking a position while the track shows **Loading
coverage…** immediately opens the depth panel at the clicked coordinate.
Show counts as pending until the exact counts for that position are ready,
then display them without requiring another click.

## Q22. Report a failed BAM read through region-loading error handling

Accepted 2026-11-27. If a BAM read needed for coverage fails, report the
failure once through the viewer's existing region-loading error handling.
Coverage remains unknown for the affected bases. Reserve **0×** for measured
zero depth. The coverage track has no separate retry control for this error.

## Q23. Place coverage immediately above the alignment rows

Accepted 2026-11-27. With a BAM alone, the vertical order is ruler, coverage,
then alignments. With a reference open, place the reference row between the
ruler and coverage. In both layouts, each coverage bar lines up with the same
genomic position in the reads below.

## Q24. Keep coverage visible during vertical scrolling

Accepted 2026-11-27. Scrolling vertically through alignment rows keeps the
coverage track fixed above them. At any scroll depth, a user can click the
coverage bar above a base in a visible alignment to inspect that position.

## Q25. Mark the inspected depth column throughout the coverage track

Accepted 2026-11-27. During depth inspection, a thin outline spans the full
height of the coverage track at the selected position and lines up with the
ruler marker and pileup column outline. It remains visible at zero depth.

## Q26. Preserve inspection on a reference-base click

Accepted 2026-11-28. A single click on a reference base leaves the current
inspection unchanged. The coverage track is the click target for depth
inspection both with a reference open and when browsing a BAM alone.

## Q27. Show the reference base beside the clicked aligned read base

Accepted 2026-11-28. When a reference is open, the alignment panel labels
the read base and reference base separately and associates base quality with
the read. For example, show **Read T · Reference C · Base quality 34**.
With the BAM alone, show **Read T · Base quality 34**.

## Q28. Explain and resolve a stored equals sign

Accepted 2026-11-28. If the BAM stores `=` at the clicked aligned base,
show **Read = (matches reference)** when browsing the BAM alone. Resolve
the symbol when the reference base is unambiguous and retain its origin,
for example **Read C (stored as =) · Reference C**. For an ambiguous
reference base, show the stored symbol alongside the reference, for example
**Read = (matches reference) · Reference N**.

## Q29. Update alignment inspection in place when the reference changes

Accepted 2026-11-28. Opening, replacing, or closing the reference keeps
the same alignment record and base selected, including when offscreen.
Update the reference-dependent fields in place. For example, opening a
reference carrying C at a selected stored `=` changes the display to
**Read C (stored as =) · Reference C**. Closing it restores
**Read = (matches reference)** without another click.

## Q30. Clear alignment inspection after a successful BAM replacement

Accepted 2026-11-28. Opening a different BAM successfully clears the alignment
selection and inspector, even if a record in the new BAM has the same read
name and coordinates. Canceling the file chooser or failing to open the new
BAM preserves the original BAM and its selection.

## Q31. Identify Read 1 or Read 2 for paired-end records

Accepted 2026-11-28. Show **Read 1** or **Read 2** beside the read name when
the paired-end record's BAM flags unambiguously identify the mate. Otherwise,
omit the label.

## Q32. Identify primary and supplementary alignments

Accepted 2026-11-28. Label the selected alignment as **Primary** or
**Supplementary**. For example, **Read 1 · Supplementary** identifies the
placement whose CIGAR and mapping quality appear in the panel, even when
the primary record shares its read name and mate label.

## Q33. Show alignment strand alongside the mapped interval

Accepted 2026-11-28. Display the selected alignment's strand alongside its
mapped interval. Keep coordinates in increasing genomic order on both
strands, for example **chr1:100–249 · Reverse (−)**.

## Q34. Explain unavailable mapping quality

Accepted 2026-11-28. Display a stored mapping quality of 255 as
**MAPQ unavailable (255)**. Display a reported score of zero as **MAPQ 0**.

## Q35. Identify unavailable base quality

Accepted 2026-11-28. When the clicked base has a sequence letter but the
record lacks base qualities, show **Base quality unavailable** alongside
the letter. Show a reported quality of zero as **Base quality 0**.

## Q36. Identify an unavailable read sequence

Accepted 2026-11-28. When the CIGAR places a query base at the clicked
position but the record omits its sequence, show **Read sequence unavailable**
and omit base quality. If a reference is open, label its base separately,
for example **Read sequence unavailable · Reference C**.

## Q37. Keep copying the read name outside this milestone

Decided 2026-11-28. The panel displays the read name as agreed in Q14.
The proposed **Copy read name** action is outside this development step.

## Q38. Hide coverage on a contig absent from the BAM

Accepted 2026-11-28. When the current reference contig is absent from the
open BAM's header, hide the coverage track. If the contig is present and a
completed query finds zero base depth throughout the visible interval, show
the track with **0×** at coverage-visible zoom levels.

## Q39. Give the visible insertion marker priority over an adjacent base

Accepted 2026-11-28. At base-level zoom, clicking the visible insertion
marker selects the insertion wherever the marker overlaps an adjacent
base. Clicking the exposed part of either neighboring base selects that base.

## Q40. Preserve inspection when downsampling hides the selected alignment

Accepted 2026-11-28. If the selected alignment still overlaps the visible
interval but downsampling omits its row, keep its details in the panel and
show **Hidden by downsampling**. Restore the highlight automatically when
the same record is displayed again.

## Q41. Preserve inspected base details across the zoom threshold

Accepted 2026-11-29. When zooming out below one screen point per base,
keep the inspected base and its details in the panel. Hide its individual
marker and retain the outline on the displayed alignment. Restore the base
marker when the selected base is visible at one screen point per base or closer.

## Q42. Describe an insertion before the first contig base

Accepted 2026-11-29. For an insertion before position 1, describe its
location relative to the first base, for example **3 bp insertion before
`chr1:1`**. Show the inserted sequence when available.

## Q43. Identify an offscreen base within a partly visible alignment

Accepted 2026-11-29. When panning takes the inspected base offscreen but
part of its alignment remains visible, keep the visible portion outlined.
Retain the inspected base's details and show **Selected base outside current
view** in the panel.

## Q44. Show sequence in pileup orientation on both strands

Accepted 2026-11-29. Show aligned bases and inserted sequences in the same
orientation as the pileup, including on reverse-strand alignments. For example,
a clicked T appears as **Read T**, and an insertion stored as `GTA` appears as
`GTA`. The strand label identifies the alignment's orientation.

## Q45. Deliver the coverage track and alignment-click change together

Accepted 2026-11-29. The coverage track can be built and tested first.
Ship both click behaviors in the same release so that depth inspection is
available from the track when clicking a read begins inspecting its alignment.

## Q46. Draw coverage once the full visible interval is ready

Accepted 2026-11-29. After a pan, if coverage is ready for only part of
the visible interval, show **Loading coverage…** across the track. Once all
visible depths are known, draw the bars and their scale label together.
Position clicks continue to inspect depth while the track loads.

## Q47. Measure pan response and coverage readiness separately

Accepted 2026-11-29. During release qualification, measure two elapsed times
from the same pan: when the view moves and when the complete coverage track
appears. Use the existing ordinary and dense regions at coverage-visible zoom,
both with a BAM alone and with a reference open. Use the measurements to
inform a numerical coverage-readiness limit.

## Q48. Preserve alignment inspection across contig changes in the same BAM

Accepted 2026-11-29. Navigating to a different contig in the same BAM keeps
the selected alignment and its details in the panel, marked **outside current
view**. Selecting an alignment on the new contig replaces the selection.
Returning to the original locus restores the highlight when the selected
record is visible.

## Q49. Preserve inspection when the selected row scrolls offscreen

Accepted 2026-11-29. When vertical scrolling takes the selected alignment's
row offscreen, retain its details and show **Selected row outside view**.
Leave the scroll position under the user's control. When the row comes back
into view, its highlight is visible again.
