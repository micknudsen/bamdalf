# bamdalf

A native macOS BAM alignment viewer for Apple Silicon, under development.

Use **File → Open BAM…** to open a local, coordinate-sorted BAM. Bamdalf finds
BAI and CSI indexes beside the BAM and asks you to choose if it finds several.
Enter a genomic interval such as `chr1:10,001-10,500` using a contig name from
your file. To center the view on a base, enter a position such as
`chr1:10,250` and press Return. The field shows the resulting interval.
The jump keeps your zoom when the destination can show exact per-base coverage,
or readable letters with a reference alone. Otherwise it starts at readable nucleotide zoom.

The viewer draws alignments with standard CIGAR geometry and full
soft clips. Scroll vertically to see more reads. If a region fails to load,
the viewer restores the previous successful view.

Use the toolbar arrows to pan and the **+** and **−** buttons to zoom. In the
alignment area or coverage track, drag horizontally to pan, double-click to zoom in around a
base, or Option-click to zoom out. Nearby pans reuse loaded data and preserve
retained rows and vertical scrolling. Views wider than 10,000 bases show the
ruler and prompt you to zoom in to see alignments.

At one screen point per base or closer, the coverage track above the alignments
shows exact base depth. The tallest bar sets the labeled maximum. Click anywhere
in a column, including one with zero depth, to see its base depth and A, C, G, T
counts below the alignments. Counts include all eligible records before display
downsampling. The panel also shows ambiguous bases and
unresolved `=` observations when present. A ruler marker and thin outline
follow the selected base as you pan or zoom. If you leave the interval or
visit another contig, the panel keeps the coordinate and counts and shows
**outside current view**. Click another base to inspect it, or use **Close**
to clear the selection and return the space to the pileup.

Click a displayed alignment to switch the panel to its read name, mate when
known, primary or supplementary status, mapped interval, strand, CIGAR, and
mapping quality. At one screen point per base or closer, clicking an aligned
base also shows its position, stored read base, and base quality when
available. An open reference adds its base beside the read base. The outline
identifies the selected record and the marker follows the clicked base.
Click an insertion marker to inspect its boundary, length, and available
sequence in pileup orientation. Click a deletion or reference skip connector
to see its full interval and the clicked coordinate. Click a soft-clipped
base to see its distance from the alignment boundary, letter, and available
base quality.
Click coverage to return to depth, or use **Close** to clear the selection.

Panning or changing contigs keeps the selected alignment and its details in
the panel. **outside current view** means the whole alignment is offscreen.
**Selected base outside current view** means part of the alignment is still
visible and outlined. At wider zoom levels, the panel keeps the base details
and the individual base marker returns when the scale reaches one point per
base. **Hidden by downsampling** and **Selected row outside view** identify
an omitted record and a vertically scrolled-off row, respectively. The
highlight returns when the same record comes back into view.

At wider zoom through 10,000 visible bases, each coverage bar shows the mean
depth across a group of neighboring bases, including uncovered positions.
Groups start at contig base 1. Partly visible groups keep their full mean, and
the tallest visible mean sets the scale. This overview works with a BAM alone
or with a compatible reference. Click anywhere in a column, including an empty
one, to inspect its full interval and **Mean depth**. A thin outline
follows those bases as you zoom, resize, or pan. At individual-base zoom,
click a column to replace the group's mean with that base's exact counts.

While the track shows **Loading coverage…**, click the coverage track below a
ruler coordinate to select its group or base. The inspector shows the location immediately. A group
shows **Loading coverage…** until its full mean is ready, including any bases
outside the viewport. A measured empty group shows **Mean depth 0×**. At
individual-base zoom, the panel fills in the counts when that position is ready.
The bars and scale appear together once all visible columns are measured.
A maximum of **0×** means every visible column has zero depth.

Opening, replacing, or closing a reference updates the selected depth or
alignment in place, even offscreen. For a read base stored as `=`, the
alignment panel shows **Read = (matches reference)**. With an unambiguous
reference base it shows, for example, **Read C (stored as =) · Reference C**.
An ambiguous reference keeps the stored symbol beside the reference base.
The depth panel counts resolved observations toward A, C, G, or T while
preserving base depth. Opening a different BAM clears the selection.
Canceling or failing to open it keeps the original inspection.

Use **File → Open Reference…** to browse a `.bref` reference bundle on its own
or alongside a compatible BAM. Zoom in to see reference bases below the ruler
and mismatches highlighted in aligned reads. On `master`, **File → Create
Reference…** builds a named bundle from a local, uncompressed FASTA in a
separate window while you continue browsing.

- [Build, test, and launch](docs/development.md)
- [Prepare releases](docs/releases.md)
- [Design](docs/design.md)
- [Domain glossary](GLOSSARY.md)
- [Future functionality](docs/backlog.md)
- [MVP specification and implementation tickets](https://github.com/micknudsen/bamdalf/issues/1)
- [Contributing and documentation checks](CONTRIBUTING.md)
