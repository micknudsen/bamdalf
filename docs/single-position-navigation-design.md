# Single-position navigation

Design confirmed 2026-12-04. Entering a position such as `chr1:123,456`
centers the view on that base. Clicking the coverage track opens depth
inspection.

## Q1. Open depth inspection by clicking the coverage track

Revised 2026-12-04. Entering a single position navigates the view. A closed
inspection panel stays closed. Only clicking the coverage track opens depth
inspection. This supersedes the 2026-12-02 decision to open depth inspection
automatically at the entered position.

## Q2. Preserve zoom when the coverage track is visible

Accepted 2026-12-02. If the coverage track is already visible, entering a
single position preserves the current zoom. For example, a 200-base view
still spans 200 bases after navigating to another position on a contig
long enough to show that span.

Clarified 2026-12-07 for the wider coverage design. In Q2, Q3 and Q15,
coverage at individual-base resolution allows the jump to preserve zoom.
From the coverage overview, entering one position on a BAM contig uses the
readable zoom in Q3. [Wider coverage Q9](wider-coverage-design.md#q9-single-position-navigation-from-the-overview)

## Q3. Start at readable nucleotide zoom from an empty or wide view

Accepted 2026-12-02. When a BAM is open and there is no current interval,
or the current view is too wide to show coverage, use the widest interval
that gives each base at least eight screen points. This is the viewer's
threshold for drawing nucleotide letters. A 1,000-point-wide pileup can
therefore show 125 bases.

## Q4. Center the entered position even when it is already visible

Accepted 2026-12-02. Center the view on the entered position using the
existing mouse-zoom centering rule. If the window would extend beyond a
contig end, shift it inside the contig while keeping the entered base
visible. For a 125-base view on chr1, entering `chr1:1,000` shows
`chr1:938-1,062`; entering `chr1:3` shows `chr1:1-125`.

## Q5. Show the resulting interval in the interval field

Accepted 2026-12-02. After single-position navigation, the interval field
shows the full visible interval in the usual format. For example, entering
`chr1:1,000` with a 125-base view displays `chr1:938-1,062` in the field.

## Q6. Support single-position entry with a reference alone

Accepted 2026-12-03. With a reference open on its own, entering a valid
position navigates to that base so the user can inspect the surrounding
reference sequence. The depth panel stays closed.

## Q7. Preserve readable zoom when browsing a reference alone

Accepted 2026-12-03. With only a reference open, preserve the current zoom
if nucleotide letters are already readable. From a wider view or on the
first jump, use the widest interval that gives each base at least eight
screen points, as in Q3.

## Q8. Use reference-only navigation for a contig absent from the BAM

Accepted 2026-12-03. If the reference contains the entered contig and the
open BAM header omits it, center on the entered position using the Q7 zoom
rule. Close the previous inspection panel and keep the coverage track hidden.
If the contig is present in the BAM header and measured depth at the entered
position is zero, clicking its coverage column shows its measured depth of
**0×** (revised 2026-12-04 under Q1).

## Q9. Require the contig name for every single-position jump

Accepted 2026-12-03. Enter the contig and position together. Both
`chr1:123456` and `chr1:123,456` identify the same base. A bare
`123456` prompts the user to include the contig name.

## Q10. Keep equal-endpoint ranges as explicit intervals

Accepted 2026-12-03. Entering `chr1:100-100` displays an interval exactly
one base wide and follows the existing inspection behavior for explicit
interval navigation. Entering `chr1:100` invokes single-position navigation.

## Q11. Automatic pending depth inspection (superseded)

Superseded 2026-12-04 by the revised Q1. The 2026-12-03 decision to open
the panel with pending counts on a jump applied to automatic inspection.
Clicking a coverage column during loading follows the existing coverage
inspection behavior.

## Q12. Restore the previous inspection when a jump fails to load

Accepted 2026-12-03. When a failed jump triggers restoration of the last
successful view, restore its previous inspection as well. If the panel
showed a read or depth at a base, restore that selection. If the panel
was closed, return it to the closed state.

## Q13. Omit the proposed reference-only jump marker

Decided 2026-12-04. A reference-only jump draws no triangle above the
entered base. The [marker mockup](images/single-position-reference-marker-mockup.png)
records the rejected proposal.

## Q14. Preserve an existing inspection on a jump to a BAM locus

Accepted 2026-12-04. A typed jump to a contig in the open BAM preserves
the inspected read or coverage position, following ordinary navigation.
For example, after inspecting depth at `chr1:100`, entering `chr2:500`
keeps the panel on `chr1:100` with **outside current view**. Clicking the
coverage column at `chr2:500` then selects that base. Q8 governs jumps
to a reference contig absent from the open BAM.

## Q15. Choose the zoom rule using the destination contig

Accepted 2026-12-04. When jumping from a reference contig absent from the
BAM to one in the BAM, preserve the current zoom if coverage can appear at
that scale on the destination contig. For example, a jump from `chrM` at
two screen points per base to `chr1:500` keeps that scale and shows the
coverage track. The closed inspection panel stays closed. If the view is
too wide for coverage, use the readable zoom from Q3.
