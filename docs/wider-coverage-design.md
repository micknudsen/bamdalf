# Coverage at wider zoom levels

Design started 2026-12-05 and confirmed 2026-12-08. The next bamdalf feature
extends the coverage track to 10,000 visible bases. At wider zoom levels
each bar shows the mean depth across a group of genomic positions. Clicking
the bar shows the group's interval and mean depth in the inspector.
The [published specification](https://github.com/micknudsen/bamdalf/issues/118)
uses the native bamdalf viewer window as its acceptance boundary.

## Starting point

In v0.4.1 the coverage track shows one depth bar per base when each base has
at least one screen point. On a 1,068-point track that gives a 1,068-base
coverage window. Individual alignments remain visible through 10,000 bases.
[Existing coverage design](coverage-track-and-alignment-inspection-design.md#q13-show-the-coverage-track-at-one-screen-point-per-base-or-closer)

## Q1. Maximum span of the coverage overview

Accepted 2026-12-05. Show the overview when several bases share a screen point
and the visible interval spans up to 10,000 bases, inclusive. For example, on
the 1,068-point track the overview appears at 1,069–10,000 bases. This
extends coverage across the range where bamdalf already retrieves reads
for the alignment display.

In the dense HG002 region, calculating depth from loaded records took a median
of 0.29 ms at 10 kb. At 30 kb the indexed query and construction of alignment
records took 190 ms. Both measurements exclude drawing.
[Measurement method and results](research/coverage-zoom-bamdalf-igv-2026-12-05.md#regional-bam-reads-and-depth-calculation-measured-on-2026-12-05)

## Q2. Depth represented by an overview bar

Accepted 2026-12-05. Use the arithmetic mean of the per-base depths across
the positions represented by a bar, including positions with zero depth.
For example, nine bases at 100× and one at 0× give a bar height of 90×.
The reduced height shows a dip, while zooming in reveals the uncovered base.

Each position contributes its existing base depth, counted before display
downsampling. At the end of a contig, average only the bases that exist in
the group. [Base depth counting rules](coverage-and-base-counts-design.md#q2-count-before-display-downsampling)

## Q3. Keep overview bars aligned to the same bases when panning

Accepted 2026-12-05. Anchor the groups of bases to contig coordinates. At a
zoom where each bar spans ten bases, a bar covering positions 101–110 still
covers 101–110 after a one-base pan. While fully visible, it keeps the same mean depth.
Its drawn height also depends on the vertical scale. The existing per-base
track rescales when a higher peak enters the view.
[Current scaling rule](coverage-track-and-alignment-inspection-design.md#q18-scale-coverage-bars-to-the-visible-maximum)

A fixed boundary can split a short feature. Against a 100× background, a gap
at bases 108–113 leaves the 101–110 and 111–120 bars at 70× each. If all six
uncovered bases fell within one ten-base bar, that bar would show 40×. With
anchored bars, panning at the same zoom keeps that split; zooming in reveals
the gap.

## Q4. Mean depth of a partially visible overview bar

Accepted 2026-12-05. Average all bases in the anchored group and draw only
the portion inside the viewport. For a bar spanning 101–110, suppose bases
101–107 have depth 100× and bases 108–110 have depth 0×. When the viewport
starts at 108, the visible sliver still represents the full group's 70× mean.

## Q5. Number of bases per overview bar

Accepted 2026-12-06. Divide the visible interval length by the track width in
screen points and round up to a whole number of bases per bar. This gives
the smallest group whose full bar is at least one screen point wide.
On a 1,068-point track, a 5,000-base view uses five bases per bar
and a 10,000-base view uses ten. Crossing a whole-number boundary while
zooming or resizing regroups the bases.

## Q6. Vertical scale of the coverage overview

Accepted 2026-12-06. Use a linear scale from zero to the highest mean depth
among the bars visible in the overview. For example, if the highest visible
bar averages 40×, it fills the track height and a 20× bar fills half the
height, even if a single base within one of the groups reaches 200×.

## Q7. Single-click inspection of an overview bar

Accepted 2026-12-06. A single click on an overview bar opens the existing
inspection panel at the current zoom and shows the bar's full genomic
interval and mean depth. For example, clicking the partially visible bar
from Q4 shows **chr1:101–110 · Mean depth 70×**. Double-clicking the
track already zooms in around the pointer.
[Existing coverage gestures](coverage-track-and-alignment-inspection-design.md#q17-support-pan-and-zoom-gestures-in-the-coverage-track)

## Q8. Keep the inspected interval when zoom or window size changes

Accepted 2026-12-06. Keep the selected genomic interval and its mean depth
in the panel when zooming or resizing changes the bar width. For example,
after inspecting **chr1:101–110 · Mean depth 70×**, zooming until individual
bases are visible leaves that ten-base mean in the panel. Clicking the
coverage column at position 108 then selects that base and shows its
exact depth of 0× in the Q4 example.

## Q9. Single-position navigation from the overview

Accepted 2026-12-07. When the coverage overview is visible and the user
enters a single position on a BAM contig, center on the destination at
readable nucleotide zoom. For example, on a 1,000-point track showing
5,000 bases, entering `chr1:20,000` shows `chr1:19,938–20,062`. Each of
the 125 bases occupies eight screen points.
[Existing single-position zoom rule](single-position-navigation-design.md#q3-start-at-readable-nucleotide-zoom-from-an-empty-or-wide-view)

## Q10. Outline the inspected interval in the coverage track

Accepted 2026-12-07 after review of the three mockups below. Draw a thin outline around the horizontal span of the
inspected interval in the coverage track, clipped to the visible portion.
For example, after selecting the bar for positions 101–110, zooming to
per-base coverage shows one outline spanning all ten columns. This
identifies the bases that contributed to the mean still shown in the panel.

These mockups use illustrative depths for the same selected interval. At
overview scale the outline occupies one screen point. At eight points per
base it spans 80 points. Panning until the view starts at 108 leaves 24
points of the original outline visible. Its left border scrolls offscreen.

![Accepted coverage-track outline for chr1:101–110 in the overview, at per-base zoom, and partly offscreen after a pan](images/wider-coverage-outline-mockups.png)

## Q11. Inspect an overview interval while coverage is loading

Accepted 2026-12-07. A click in the loading overview selects the group at
that location immediately. If its mean is pending, show the full interval
with **Loading coverage…** in the inspector. Fill in the mean as soon as all
bases in that group have been measured, including any offscreen members.
The ruler and zoom already determine which group lies under each horizontal
position in the track. For example, clicking in the coverage track below
base 105 selects the 101–110 group at ten bases per bar. The panel shows
the interval immediately. It shows **Mean depth 70×** if the group is ready
or fills in that value once its depth is known.
[Existing single-base loading behavior](coverage-track-and-alignment-inspection-design.md#q21-allow-depth-inspection-while-coverage-is-loading)

## Q12. Draw the overview bars and scale together

Accepted 2026-12-08 after review of the loading mockups. While any visible bar is awaiting its full-group mean,
show **Loading coverage…** in the track. Draw all visible bars and their
scale together once those means are ready. For example, after a pan, groups
already loaded might peak at 40× while a newly exposed group averages 200×.
The first chart for that view uses the 200× scale. Under Q11, the
inspector can show a completed group's mean sooner. During loading a user
can select a group by genomic location. Choosing a group by the shape of
a peak or dip requires the bars to be visible.
[Existing per-base track behavior](coverage-track-and-alignment-inspection-design.md#q46-draw-coverage-once-the-full-visible-interval-is-ready)

The four mockups show one click near the middle of a 6,400-base view.
The blue mark identifies the selected ten-base interval. Its illustrative
mean of 70× becomes available before the overview can draw all 640 bars
at the final 200× scale. The sequence illustrates event order only.

![Accepted loading sequence. An empty track accepts a click, the inspector identifies the interval, its mean appears, then the overview and scale appear together.](images/wider-coverage-loading-mockups.png)

## Q13. Display precision for mean depth

Accepted 2026-12-08. Show up to two decimal places for mean depth in the
inspector and on the overview scale. Omit trailing zeros. For example, a
group with base depths of 1×, 0× and 0× has a mean of one third and
displays **0.33×**. An all-zero group displays **0×**. For a positive
mean that would round to zero, show **<0.01×**. Calculate bar heights using
the unrounded means.

## Q14. Measure the effect of the overview on 10 kb pans

Accepted 2026-12-08. Compare the same 5,000-base pan in a 10,000-base view
in v0.4.1 and the viewer with the overview. Use the existing ordinary and
dense HG002 regions, with BAM alone and with a reference, on the same
machine and track width. Time the first visible movement in both versions.
In the new viewer, also time the first frame with the complete overview,
from that same pan action.

Use the existing protocol's 20 fresh sessions per case. Its nearest-rank
95th percentile is the 19th sorted observation, so report the slowest pan
alongside it. The earlier component measurements excluded drawing. These
native timings would inform any numerical release target.
[Coverage pan protocol](performance/coverage-pan-2026-11-29.md#same-pan-timings)
· [Component measurements](research/coverage-zoom-bamdalf-igv-2026-12-05.md#regional-bam-reads-and-depth-calculation-measured-on-2026-12-05)

The [2026-12-08 native pan measurements](performance/overview-pan-2026-12-08.md) record all 160 observations, the two viewer revisions and the independent checks of the completed chart.

## Q15. Label the overview scale as a mean

Rejected 2026-12-08. The proposed prefix **Max mean depth** was declined.
The confirmed design uses the numeric scale label
from the reviewed mockups, for example **200×**. The inspector identifies
the selected group's value explicitly, for example **Mean depth 70×**.
