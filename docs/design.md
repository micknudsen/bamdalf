# bamdalf MVP design

The next reference milestone has a separately confirmed
[product design](reference-milestone.md) and an
[engineering specification](reference-spec.md). It adds reference bundles and
mismatch highlighting; those features are not implemented by this record.
The original MVP contracts below remain the baseline except where the next
milestone explicitly revises them.

Updated 2026-11-11. This is the authoritative record of the current design, consolidated from the design interview. D1/D2 were finalized on 2026-11-07; D3/D4 were finalized in Q97–Q110 and confirmed by the user on 2026-11-08. On 2026-11-10, the user accepted the D1 revision below: bounded soft-tail visibility and rolling prefetch, including background refill during dragging and separate handling of speculative failures. Bounded visibility uses a measured provisional 250-base margin; adjacent loading, proactive rolling refill, and completion-driven drag previews implement that revision. The [2026-11-11 integrated measurements](performance/prefetch-qualification-2026-11-11.md) support these production defaults within the recorded protocol: all enabled targets pass, while the disabled dense 10 kb drag comparator misses its target. The report preserves the dense-pan tradeoff and delivery-gate status. [Native development](development.md) describes the delivered behavior.

Use US English in documentation and UI text. Terms are defined in [GLOSSARY.md](../GLOSSARY.md); deferred features are in [backlog.md](backlog.md). The [decision index](#decision-index) preserves the identifiers used in research notes without requiring the interview transcript.

## Scope and benchmark

The first milestone is a native macOS application for Apple Silicon that opens one local, coordinate-sorted, indexed BAM, navigates to an explicit genomic interval, and displays a ruler and correctly positioned alignments with pan and zoom controls. Target short-read DNA sequencing. Reference bases, mismatch highlighting, coverage, read inspection, and additional tracks are outside this milestone.

The representative benchmark is **100× WGS, paired-end reads around 150 bases per read (approximately 2 × 150 bp), aligned to hg38**. Include ordinary regions and locally much deeper pileups. These are benchmark characteristics, not input restrictions or a cap on local depth. The viewer does not require a reference FASTA or restrict accepted BAMs to hg38 or exact 150-base reads.

The accepted [qualification plan](performance/qualification-plan-2026-11-08.md) fixes the M4/16 GiB baseline, derived approximately 100× HG002 regional panel, provisional latency/memory targets, and evidence-based revision policy. Exact acquisition and measurement details are delegated to implementation, before qualification results are collected. Choose the numerical sampling budget and visibility threshold through representative measurement. The initial 10 kb cutoff has [early supporting measurements](performance/visibility-2026-11-07.md); the [sampling baseline](performance/sampling-2026-11-08.md) selects an initial 2,000-group budget. Final WGS qualification remains separate.

## Window and native controls

- Give alignments the full available content width, with no permanent file sidebar.
- Open files through native **File → Open BAM…**, without a permanent Open BAM toolbar button.
- Provide an interval field, a ruler, four toolbar navigation buttons, and vertically scrollable alignment rows.
- Provide **Go → Go to Interval**, without an ellipsis, with **Command-L (⌘L)**. It focuses the existing field and selects its current text, including drafts or rejected entries. It does not submit, format, clear an error, navigate, or interrupt loading. Disable it when interval entry is unavailable or a native modal control blocks the window.
- Use native text-field and dialog behavior for text cursor placement, selection, keyboard traversal, and focus restoration. Do not add custom selection after Enter or Esc, first-click/Tab overrides, pre-alert focus capture/fallback, or cursor positioning after error restoration. Command-L is an explicit focus/select command; successful BAM opening also focuses the field as specified below.
- Background results must not deliberately refocus the editor or reselect its text. Native alerts retain their normal modal behavior.

The native-behavior policy supersedes Q82–Q86, Q88, Q91, and Q92 under the user-authorized simplification of 2026-11-07. Q93's proposed Esc-to-cancel-drag gesture was withdrawn. Neither the superseded details nor that gesture are deferred feature commitments. Routine interaction details need no further interview round; exact visual styling and mockup dimensions are not requirements.

## Opening files and indexes

Discover supported indexes beside the selected BAM. For `sample.bam`, recognize:

| Format | Candidate filenames |
| --- | --- |
| BAI | `sample.bam.bai`, `sample.bai` |
| CSI | `sample.bam.csi`, `sample.csi` |

With no candidate, show a clear missing-index error. With one, select it automatically. With multiple candidates, show them and require the user to choose; do not apply a format or filename priority. Multiple indexes may indicate an input problem, but do not prove any particular index is invalid.

If the chosen index cannot be read or loaded, stop the open attempt and show an error identifying it, with a specific cause when known. Do not fall back automatically to another index. Index creation and browsing to an arbitrary index path are outside the milestone.

A failed or canceled open, including cancellation of the index chooser, preserves the existing BAM, genomic interval, zoom, and vertical scroll position. A successful open replaces the previous view with **Enter a genomic interval**, focuses the interval field, and waits for a valid interval before requesting alignments. Opening a BAM/index is distinct from successfully loading a region.

Validate the BAM header and selected index on opening and records as regions are read, without an upfront whole-file scan. A mapped record with unavailable CIGAR or a detected malformed/inconsistent record fails the affected query; do not invent geometry, silently omit the record, or claim complete coverage. Failures in required regional coverage restore the previous successful view; optional queries follow the separate [speculative-failure policy](#regional-loading-failures). Otherwise-valid missing sequence and all valid standard CIGAR operations remain supported. Preserve stored sequence = in neutral gray with a literal = when readable, without inferring a nucleotide. A detected corrupt, stale, or mismatched chosen index stops the affected open/load without automatic fallback; opening and required-load failures report the known problem and preserve/restore the appropriate previous view. An older timestamp alone proves no mismatch; successful opening/loading does not certify exhaustive index integrity or sorting. See the [index research](research/bam-index-discovery-2026-11-01.md).

## Interval input and editing

### Coordinates and formatting

Use 1-based, inclusive endpoints in input and display. Positions 100–200 cover 101 bases. Enter an explicit range as `reference:start-end`, including `chr1:100-100` for a one-base view. Entering `chr1:100` centers the view on base 100 and displays the resulting full interval. Match the contig name exactly against the selected reference dictionary, or the BAM header when browsing a BAM alone. The destination contig determines the zoom and inspection behavior in the [single-position navigation design](single-position-navigation-design.md).

Accept coordinate numbers with no commas or correctly grouped thousands commas. Trim whitespace surrounding the complete entry, but reject whitespace inside it. Accept only the regular hyphen (`-`, U+002D) between the numeric endpoints; do not convert other dash characters. Examples:

<!-- markdownlint-disable MD038 -- Spaces inside code spans in this table are inputs being tested. -->

| Entry | Result |
| --- | --- |
| `chr1:1000-2000` or `chr1:1,000-2,000` | Same interval, if valid for the BAM |
| `  chr1:1,000-2,000  ` | Accept surrounding whitespace |
| `chr1:10,00-20,000` | Reject malformed comma grouping |
| `chr1:1000 - 2000` | Reject internal whitespace |
| `chr1:1,000–2,000` | Reject the en dash |

<!-- markdownlint-enable MD038 -->

On Enter, require a known reference and `1 <= start <= end <= reference length`. Reject invalid input without silently correcting or clamping it. Immediately format a valid submission with thousands commas, a regular hyphen, and the exact reference name. Do not rewrite drafts or rejected input as a formatting side effect.

All app-generated full intervals use that same format. Ruler labels use full integer base coordinates with thousands commas at every zoom level, including wide views; use fewer labels to avoid crowding instead of kb/Mb abbreviations. Internal coordinate representation, conversion boundaries, rounding, and exact ruler spacing remain to be specified.

### Validation and draft preservation

- Retain rejected text for correction and show a short inline error directly below the field, such as **Start must be at or before end.** Preserve the current view and any valid load already running; an invalid submission does not supersede it.
- Clear the inline error when the text is actually edited, and validate again only on Enter. Merely moving focus or changing selection does not clear it. Editing does not navigate, establish validity, cancel loading, or dismiss a regional-load alert.
- Losing focus alone preserves the draft/rejected text and its inline error. Do not submit, validate, format, or discard on focus loss.
- A committed genomic pan/zoom to a changed interval replaces the preceding draft or rejected text with the target coordinates and clears its inline error, without submitting the discarded entry. During a drag preview retain the draft; replace it on release only if a changed interval is committed. Vertical row scrolling, unchanged navigation, and an uncommitted drag preserve it.
- **Esc in the active interval editor** discards the draft/rejected entry, restores the currently displayed target's formatted coordinates, and clears its inline error. If there is no target, clear the field. If the target is loading, use its coordinates, not the previous successful view. This action does not navigate, reload, repack, resample, reset scrolling, cancel loading, or alter request precedence. Do not override Esc in native dialogs or other controls.
- New edits made after navigation or an editor reset remain protected from delayed results. A field containing a deliberate draft need not match the displayed region; the ruler continues to identify the view. Error restoration follows the rules below.

## Navigation and alignment visibility

Mouse and trackpad gestures below apply in the alignment area.

| Control | Behavior |
| --- | --- |
| Left/right toolbar arrows | Pan by half the visible interval |
| Minus/plus toolbar buttons | Double/halve interval width around its center |
| Horizontal drag in alignment area | Pan along the current reference |
| Double-click | Halve interval width, centered on the clicked locus |
| Option + left-click | Double interval width, centered on the clicked locus; distinct from right-click |
| Mouse wheel / vertical trackpad scrolling | Scroll alignment rows vertically |

Keep navigation within the current reference. Clamp pans at its ends while preserving interval width. Toolbar pans use half the inclusive width, rounded up to the next whole base for odd widths: a 5-base interval moves 3 bases, and a one-base interval moves 1 base. Disable each arrow when its direction cannot change the target, and disable both before a target exists. A clamped no-op leaves drafts, errors, and pending loading unchanged. This deterministic rounding was delegated to implementation and specified with issue #8 on 2026-11-07.

Shift zoom targets as needed at boundaries; cap zoom-out at the full reference length and zoom-in at one base. Navigation does not cross into another reference. Typed out-of-range intervals are rejected rather than clamped. Ruler-drag selection, pinch zoom, and modifier-plus-wheel zoom are not selected controls.

For toolbar zoom, halve the inclusive width rounding an odd half up, or double it up to the reference length. Keep the old center as closely as whole-base coordinates permit; when two placements are equally near, choose the lower-coordinate one. Then shift the complete target inside the reference. For example, `101-110` zooms in to `103-107`, `101-105` zooms out to `98-107`, and `1996-2000` on a 2,000-base reference zooms out to `1991-2000`. Disable plus at one base and minus at the whole reference, and disable both before a target exists. A limit no-op preserves drafts, errors, and pending loading. This deterministic rounding/feedback resolves the delegated implementation choices for issue #9 on 2026-11-07.

Mouse zoom uses the base hit by the pointer: divide the alignment area's width into one cell per visible base, include the cell's left edge, and clamp an edge hit to the first/last base. Double-click halves width (rounding an odd half up); Option + left-click doubles width, with that hit base as the center. Use the lower-coordinate placement for an even-width center tie and shift the complete interval inside the reference. For example, clicking one-quarter across `101-140` hits base 111 and zooms in to `101-120`; Option-clicking halfway across it hits base 121 and zooms out to `81-160`. A width-limit no-op preserves input/loading. Right-click and text-field interaction do not invoke these gestures. The ruler-only alignment area remains available for mouse navigation.

A drag's displacement is measured from pointer-down, not accumulated between events. Moving right shifts the genomic target left. Ruler ticks and loaded geometry follow fractional-base pointer motion continuously; the displayed/committed interval rounds the displacement to the nearest whole base, with exact half-base ties away from zero. Clamp the displacement at reference ends without shrinking the span. For example, dragging right by 10% of a five-base viewport shifts the target one base left; an 8% drag previews a 0.4-base shift but releases at the unchanged target. Unchanged release retains the existing load and draft; changed release commits the rounded target and finishes any missing required coverage. Completed data may enter the cache during dragging, but an older request must not publish its target over the latest preview. Keep its committed success/failure presentation deferred until release: apply it only if its target remains current. Explicit valid navigation or successful BAM replacement retires the preview. The gesture rounding choices from issue #10 remain unchanged; the 2026-11-10 revision permits background refill during the gesture. There is no custom drag-cancel command.

Above the alignment-visibility threshold, retain the ruler and location field and show **Zoom in to see alignments**. Do not query or draw alignments, including already-cached or sampled ones. This is distinct from a loaded empty region. The threshold is independent of the maximum navigable interval and takes precedence over downsampling; sampling does not make arbitrarily wide views readable. The initial implementation cutoff is 10,000 bases, selected from the [2026-11-07 native baseline](performance/visibility-2026-11-07.md); wider views are suppressed. This is an initial readability tradeoff, not final WGS qualification. See the [navigation research](research/navigation-and-visibility-2026-11-01.md).

Submitting the same parsed reference/start/end as the current ready view or active target within the same BAM does not reload, repack, reset scrolling, resample, or duplicate/restart a pending load. Apply normal valid-input formatting and let any existing load finish under the usual rules. This does not prevent retry after a failed request has restored a different view or the empty state.

## Alignment eligibility and rendering

### Fixed eligibility filters

Include mapped primary and supplementary alignments. Exclude any record flagged unmapped (`0x4`), secondary (`0x100`), QC-failed (`0x200`), or duplicate (`0x400`). A record flagged both secondary and supplementary is excluded. Use the supplied duplicate/QC flags; do not detect duplicates. Apply no MAPQ cutoff: 0 and 255 remain eligible if the record passes the flags. These filters are fixed, with no configuration UI in the MVP, and apply before downsampling.

### Geometry and sequence

Draw and pack each selected alignment independently; do not deliberately group mates into rows or connect them. Reserve each alignment's full drawn extent, including soft-clipped tails, so neighboring alignments do not overlap on the same row. Additional rows are available through vertical scrolling. Sampling groups do not determine row placement.

Support all nine standard CIGAR operations and their format-defined query/reference consumption. An uncommon standard operation is not an unsupported-record error merely because it is unusual.

| Operation | Display |
| --- | --- |
| `M`, `=`, `X` | Aligned blocks, without reference-base display or mismatch highlighting |
| `I` | Small purple I marker at the insertion boundary, without adding reference bases or widening the genomic axis |
| `D` | True-width gap with a thin solid foreground-color connector (black in a light theme) |
| `N` | True-width gap with a thin solid blue-gray connector, distinct from a deletion |
| `S` | Full-length soft-clipped tail at the same base scale as the alignment |
| `H` | No extension, label, tick, or other hard-clipping indicator; retain the operation's information |
| `P` | Padding, advancing neither query nor reference coordinates |

Preserve operation lengths and aligned-block positions. Omit numeric insertion/deletion length labels and inserted-sequence inspection. A valid `H` operation is not grounds to discard the remaining alignment or its soft-clipped sequence. Standard `N` support does not add an RNA workflow or assert that every skip represents an intron or deletion. The stored sequence symbol `=` is distinct from CIGAR `=`: preserve it in neutral gray, with the literal symbol when readable, without inferring a reference nucleotide.

Show full soft-clipped sequence with **no vertical boundary ticks**. Tails extend the drawn extent, not the mapped reference span. Follow stored CIGAR order along increasing reference coordinates, including reverse-strand alignments. Use letters when readable and colored blocks otherwise, without a manual letters toggle:

| Stored base | Color |
| --- | --- |
| A | Green |
| C | Blue |
| G | Yellow |
| T | Red |
| Ambiguity codes, including N, and stored `=` | Neutral gray; retain the actual symbol when letters are readable |

Color indicates nucleotide identity, not a claim that a clipped base maps or mismatches at its drawn position. Exact shades, text contrast, and the readability threshold remain open.

If an otherwise valid mapped record has no stored sequence, draw its mapped geometry normally. Show known soft-clip lengths from valid CIGAR as full-length empty outlined tails at normal row height and base scale. Do not invent bases, substitute N, fetch sequence from another record, reconstruct it from a reference, or turn `S` into `H`. Missing sequence alone is not an exclusion. Outlines distinguish unavailable sequence from filled gray ambiguity bases. Omit quality-based fading for alignments and bases, without inventing missing quality scores.

Indicate strand with a small pointed end at the full drawn read end, including any soft-clipped tail: right for forward, left for reverse. Preserve nucleotide colors and readable letters within pointed tails; use a pointed outline when tail sequence is missing. Hard clipping adds no drawn extension. This endpoint rule was corrected on 2026-11-13, superseding the previous placement inside the mapped body. Clip drawings at viewport edges while preserving their full geometry and packing bounds. Add no continuation mark, moved strand point, or artificial closure of an outlined tail at the viewport edge. Marker dimensions, padding, crowding, and behavior for very narrow bodies remain open and must respect row continuity.

### Viewport eligibility and complete candidates

An alignment may be eligible when only its soft-clipped tail overlaps the viewport. Use a fixed internal search margin `M` in reference bases on both sides of the visible interval. Use the same margin for every BAM and zoom level where alignments are displayed, with no new user setting or opening-time read-length sample. Choose its numerical value through representative measurements. Read-length estimation is deferred; it can be compared later if measurements suggest a useful navigation benefit.

Define three intervals, all clamped to the selected reference's bounds:

| Interval | Definition | Purpose |
| --- | --- | --- |
| Visible interval `V`, inclusive width `W` | The selected coordinates | Position and clip the display |
| Required search interval `R` | `V` padded by `M` on both sides | Establish complete candidates for readiness and sampling |
| Desired prefetch interval `C` | `R` padded by an optional buffer `P` on both sides | Keep spare completed data for upcoming pans |

A candidate must have aligned-reference-span overlap with `R` and drawn-extent overlap with `V`, subject to the existing record filters. Then apply whole-view sampling. Deletion-only and reference-skip-only overlap remain eligible. POS 101 with 10S10M is eligible at 95–100 when the margin reaches its aligned span, and at 100–105; POS 101 with 10M100N10M remains eligible at 150–160. Selected records retain full tails and full-extent packing; the margin does not truncate drawings.

The same target-based rule applies to fresh, cached, and mixed data. Cached records whose aligned spans lie outside `R` cannot broaden the candidate set, even if their tails reach `V`. Offscreen buffer-only records do not consume the current sampling allowance. Preserve distinct records and deduplicate repeated retrievals. With the same session seed and settings, complete fresh and reused targets must agree on candidates and sample; fresh layout can differ under the existing continuity rules.

A target is ready only when all of `R` has completed query coverage and adequate unsampled candidates. Completed empty coverage is successful; drawn extensions or sampled survivors do not establish coverage. The 10,000-base alignment-display cutoff applies to `W`, not the expanded intervals. The accepted completeness limit is explicit: tails anchored beyond `R` can be missed even if they extend into `V`. A finite margin is not proof of a maximum clip length in the BAM.

This D1 revision was accepted on 2026-11-10 after panning exposed distracting sudden appearances under the 2026-11-07 aligned-span-only eligibility rule. It supersedes that exclusion and the earlier withdrawal of tail-only visibility. Query planning, coverage representation, and record deduplication remain engineering choices within this contract.

Format evidence is retained in the [CIGAR](research/cigar-errors-2026-11-02.md), [reference-skip](research/skipped-reference-2026-11-02.md), [missing-sequence](research/missing-sequence-2026-11-01.md), [hard-clipping](research/hard-clipping-2026-11-01.md), and [clipping/BWA](research/clipping-indicators-and-bwa-2026-11-01.md) research notes. The accepted future BWA preparation check concerns supplementary split-read alignments only and is recorded in the backlog; alignment execution is outside the viewer milestone.

## Loading and status

### Target presentation and request precedence

Keep navigation available during loading. A valid changed target supersedes the previous request; only the latest valid request may update the view, spinner, downsampling status, or error. Stale completions and failures must not publish obsolete presentation; useful completed results from the same open BAM may enter the cache. A wide ruler-only target also supersedes earlier loading, although it needs no alignment query. Same-target Enter is the exception described above. This does not promise immediately cancellable I/O or add a manual cancellation control.

On valid typed navigation, toolbar navigation, or click-to-zoom, immediately show target coordinates and ruler. Reuse applicable loaded data, drawing alignments selected for the target at the correct positions and scale. Keep missing data blank; an entirely unloaded target is blank while loading. Do not blank useful available data solely because more data is needed. A changed sample may omit previously displayed groups even when they are cached.

During horizontal dragging, move the ruler and already-loaded alignments immediately with the pointer, preserving relative genomic positions. Allow background refill while dragging, subject to the visibility threshold and resource budget. Completed data may update the preview using the latest pointer coordinates, current eligibility rule, and retained rows. It must not snap back to an older target, reset scrolling, compact retained rows, or replace the last successful committed view. The gesture still commits on release. If motion outruns coverage, keep useful loaded data visible and finish missing required loading on release under the normal spinner/error policy. Add no loading decoration during the preview. This explicitly supersedes the previous release-only loading rule.

A pending or drag-preview view is provisional. It becomes the last successful view only when the target is committed and ready; retain the previous successful view for failure restoration. Determine readiness from completed coverage of `R` and adequate candidate/sampling information, not from the presence or absence of drawn shapes. Loaded reads can extend into regions whose query is incomplete. An already-complete target needs no alignment-loading spinner. Successful empty queries and completed samples are valid results.

### Rolling prefetch and resource priority

Fetch missing required coverage before optional work and mark the target ready as soon as `R` is complete. On initial loads, jumps, and zoom changes, then fill missing parts of `C` in small background chunks. Fill both sides, prioritizing the direction of motion while preserving a trailing buffer for reversals. During ordinary rolling pans, refill an edge before its completed buffer runs out; do not chase every small shift by reloading the whole interval. Measure remaining contiguous completed coverage from the edge of `R`, not from `V`. Coalesce repeated motion requests and fetch only missing coverage.

Initial tuning candidates on 2026-11-10 were `M = 1,000` bases, `P = max(W, M)`, and refill when remaining buffer is at or below `P / 2`. For a 1 kb viewport at 10,001–11,000, those candidates give required coverage 9,001–12,000 (3 kb) and desired prefetched coverage 8,001–13,000 (5 kb). A 10 kb viewport gives 12 kb required and 32 kb desired coverage before reference-end clamping. These are width calculations, not latency predictions. The subsequent [bounded-query comparison](performance/bounded-tail-2026-11-10.md) selected provisional `M = 250`; it supersedes the 1,000-base candidate. The [adjacent-prefetch comparison](performance/adjacent-prefetch-2026-11-10.md) selected `P = max(W, 250)`, 1,000-base chunks, and explicit optional memory/work budgets. Rolling refill uses the half-P trigger, measured from completed R-edge coverage. The [focused rolling comparison](performance/rolling-prefetch-2026-11-10.md) and [integrated qualification measurements](performance/prefetch-qualification-2026-11-11.md) support these choices for the recorded workload, with higher dense 10 kb pan cost and additional retrieval work explicitly retained.

Every changed committed target takes priority over speculative work. Retire irrelevant prefetch on large jumps, reference changes, ruler-only targets, and successful BAM replacement. Bound speculative work and provide suitable interruption/yield boundaries so a large background query cannot monopolize the reader. Task priority alone does not establish this property; scheduling and reader ownership remain engineering choices.

Give optional data a memory/work budget. Evict distant speculative data before current required data or protected recovery state; shrink or stop prefetch under pressure. Never silently truncate required candidates or mark partial/canceled queries complete. The display group budget and a count of cached snapshots do not bound unsampled cache bytes. Prefetch costs additional I/O and memory and cannot guarantee smooth panning at every speed, depth, or storage latency.

Before selecting constants, compare fixed-margin loading with and without prefetch. Measure first-ready latency, sustained pans/drags, reversals, foreground jumps interrupting optional work, decoded-record/I/O work, and memory under ordinary and deep coverage. Check tail-only visibility, missing sequence, margin/reference boundaries, and fresh/reused candidate and sample equality independently of performance. Benchmark extracts must cover the full requested prefetch range. Use the existing qualification targets as starting criteria; the design decision itself establishes no measurement result. The later [integrated report](performance/prefetch-qualification-2026-11-11.md) records the completed paired protocol, source coverage, reader priority, memory traces, and unchanged-target assessment; its disabled-comparator failure remains explicit.

### One status spot beside the interval field

| State | Visible indicator |
| --- | --- |
| Loading missing required alignment data for the committed target | Spinner |
| Ready and downsampled | Small amber warning triangle |
| Ready without downsampling | Empty |

The spinner is the sole visible loading indicator: no Loading text or stripes, dots, tinted regions, outlines, or labels over unloaded areas. It takes precedence while loading, including when reusing sampled data. For a ready sampled view, keep the warning visible while eligible alignments are omitted. On hover or keyboard focus, show **Downsampled: some alignments are not shown.** Provide an equivalent accessible description. An already-ready sampled target shows the warning immediately.

Keep the sampling status with reused or restored views. Loading, intentional sampling omissions, the wide-view message, validation errors, and actual load failures are distinct states; the status spot remains dedicated to loading/sampling.

Optional prefetch alone never starts or prolongs the spinner or replaces a ready downsampling warning. It must not change a complete stationary target's sample or repack its rows. A changed viewport can change candidate membership and the sample under the normal rules.

## Downsampling

A **sampling group** contains eligible, loaded records from one query template, including mates and supplementary pieces. It is distinct from SAM/BAM `@RG` metadata and does not combine duplicate molecules or UMI families. For example, eligible loaded R1 primary, R1 supplementary, and R2 primary records can form one group of three records.

Keep or omit all eligible loaded members of a group together, including members in different parts of the interval; when a group leaves the sample, remove its retained members together. Apply the current target's `V`/`R` eligibility rule and record filters before grouping. Offscreen prefetched members do not become display candidates merely because another member is eligible. Do not fetch records outside the regional query just to complete groups, and continue to draw their members independently. The same identity rules apply across separately loaded and cached data.

D3 resolved 2026-11-08 (Q97–Q102): For named records, sampling identity is the exact pair (RG, QNAME). A missing RG uses a distinct no-read-group namespace; never infer it from other records. Each record with unavailable QNAME (*) is its own group with stable per-record identity across reloads. Reused (RG, QNAME) keys remain one group even for unrelated fragments; do not split by position or sequence. This is a limitation of available identity, not a guarantee of biological uniqueness. Different RGs never combine merely because QNAME matches.

Break equal pseudorandom priorities deterministically using stable group identities, independently of retrieval order and cache state. The implementing agent chooses and documents the exact hash, unambiguous identity encoding, and tie ordering, with independently expected identity/tie cases and repeatability tests. Preserve the existing session-seed, highest-priority, exact-budget, and equal-inclusion-intent contract.

Use one uniform whole-view sample, with **no bins or local quotas**. Let `N` be the number of eligible groups for the target and `B` the fixed internal group budget. Retain `min(B, N)` groups. Show all when `N <= B`; otherwise each group has inclusion probability `B/N`, uniformly without replacement. An empty candidate set is a successful empty view. The same rule covers cached data; the candidate set must represent the target, not merely an already-sampled cached subset.

Equal inclusion probability preserves relative density in expectation, including differences across duplications/deletions. It does not guarantee exact local fractions, unchanged depth ratios, independent selections, or retention of uncommon supporting alignments. This is display sampling, not coverage or copy-number analysis.

Give each group a stable pseudorandom priority derived reproducibly from one random seed for the current open-BAM session and a stable group identifier. Recompute priorities when needed; no inventory of every previously encountered group is required. Retain the groups with the **highest** priorities. Overlapping views intentionally share priorities, making nearby selections correlated. Returning to the same eligible candidates/settings reproduces the sample even after eviction and reload. A changed candidate set can change membership; reopening the BAM may choose a new seed. There is no manual Redo downsampling action in the MVP.

Choose one numerical `B` through representative testing and keep it fixed across views, without a user-facing setting. The retained fraction varies with `N`. Each group counts once, so `B` is not a cap on alignment records, rows, local depth, total memory, or query time, and downsampling does not guarantee faster BAM scanning. Hash, unambiguous encoding, and deterministic identity-based tie ordering are delegated within the resolved D3 contract. Selection structures, cache reconciliation, and resource mechanisms remain implementation choices; D1 defines complete target candidates and the qualification plan defines provisional resource targets. Stable priorities alone do not guarantee stable row placement.

See the [downsampling evidence](research/downsampling-2026-11-01.md), [navigation-stability research](research/navigation-stability-2026-11-05.md), and [priority/memory research](research/sampling-priorities-memory-2026-11-06.md) for source findings and illustrative mechanisms, rather than additional implementation requirements.

## Row and scroll continuity

| Navigation | Layout and vertical position |
| --- | --- |
| Horizontal pan at unchanged zoom | Keep rows of alignments still visible and selected; preserve scrolling |
| Zoom in or out, with alignments displayed before and after | Keep retained visible/selected rows; preserve scrolling |
| Changed typed interval overlapping the current interval on the same reference, with alignments displayed before and after | Same continuity, regardless of width change |
| Typed interval on another reference or with no genomic overlap | Fresh rows, start at top when entering alignment display |
| Return from a wide ruler-only view through zoom or typed coordinates | Fresh rows, start at top, including overlapping typed targets |
| Same parsed interval submitted again | Keep view and pending load unchanged |
| Failed regional load restores a previous view | Start at top of the restored alignment stack |

For continuity cases, place newcomers in non-overlapping spaces or new rows, reserve full drawn extents, and allow gaps. Do not compact or renumber retained rows because of navigation, additional loading, cache boundaries, newcomers, or hypothetical insertion-marker overlap. Q74 explicitly has no marker-overlap exception. Keep sufficient active row extent so trimming vacancies does not reset, recenter, or clamp the scrollbar. Honor newer manual scrolling through successful load completion.

For fresh-layout cases, initialize rows/scrolling once for the target, then honor newer scrolling rather than resetting again on completion. Reuse adequate loaded data and session priorities; a new layout does not require a new seed, cache eviction, or an unnecessary query. A disjoint typed target starts fresh even if a long alignment or soft-clipped tail spans both intervals.

Continuity protects records that remain visible and selected; sampling may still remove groups. It does not require a permanent inventory of historical row assignments or promise identical layout after revisiting evicted regions. Other large jumps, resizing constraints, historical recovery, and the row/cache mechanisms remain open.

## Regional loading failures

When loading required coverage for the latest valid committed target fails:

1. Stop its spinner and restore the current BAM's last successful view, with that view's coordinates and sampling status. This can be an alignment view, a successful empty/sampled result, or a wide ruler-only view. If none exists, restore the empty interval-entry state.
2. Start a restored alignment stack at the top; do not restore the prior vertical scroll offset. This does not require a new sample.
3. Restore the interval field to that view's coordinates, or clear it if there is no prior successful view, **unless the user has edited a new draft since the failed request began**. Preserve that newer draft. The ruler identifies the restored region even when the draft differs.
4. After restoration, present a native window-attached alert with one **OK** button, the failed interval, and a concise cause when known. For example: **Could not load chr1:2,001-2,600**. Omit narration about restoring the previous region, invented causes, and raw stack traces as the main message. The alert blocks that window until acknowledged; focus/selection use native behavior.

Recheck request identity before restoring or presenting a queued alert. Stale failures must not restore a view, change the field, or show an alert. If application state changes while an alert is open, an obsolete alert must not remain presented as current. New valid requests supersede old ones; editing alone and invalid submissions do not.

A speculative failure outside the currently required committed coverage leaves the successful view and status intact, shows no alert, and establishes no completed coverage for the failed query. Stop automatic speculative retries for that range. If it becomes required, attempt normal foreground loading and apply the failure policy above if that load fails. This separate speculative-error policy was accepted on 2026-11-10; it must never turn a failed or partial query into apparently complete data.

This regional-load policy is separate from inline validation and file-opening errors. The 2026-11-07 D2 contract still requires header/index validation on opening and record validation as regions are read, without an upfront whole-file scan. Unavailable CIGAR or detected malformed/inconsistent data fails the affected query, and a detected corrupt, stale, or mismatched chosen index stops the affected open/load without automatic fallback. The 2026-11-10 revision distinguishes required-load restoration and reporting from quiet speculative failure; neither path may invent geometry, silently omit bad records from a successful result, or claim partial coverage as complete. Otherwise-valid missing sequence and all valid standard CIGAR operations remain supported, with stored sequence = preserved in neutral gray and a literal = when readable. An older timestamp alone proves no index mismatch; successful opening/loading does not certify exhaustive index integrity or sorting.

## Remaining specification work

The following separates accepted contracts from remaining engineering and measurement work. Resolve material correctness gaps before treating a specification as implementation-ready; routine native interaction details need no separate interview.

| Area | Work remaining |
| --- | --- |
| Input and rendering correctness | Implement the accepted 2026-11-10 D1 revision: bounded tail-only candidates and complete required coverage; preserve the 2026-11-07 D2 validation contract |
| Coordinates and layout | Internal representation/conversion boundaries; integer rounding; ruler spacing; marker bounds/crowding; row packing consistent with continuity; narrow-body drawing |
| Sampling and resources | Preserve resolved D3 identity and stable selection under revised D1 candidates; implement rolling prefetch, foreground priority, drag refill, speculative failures, and resource budgets |
| File handling | Engineering detection mechanisms within the accepted incremental-validation and explicit-index contracts |
| Benchmark and validation | Apply the agreed D4 criteria to expanded retrieval/prefetch, with complete source coverage; choose numerical search margin, buffer, refill trigger, chunk sizes, and resource budgets from measurements |
| Native application and delivery | Toolchain and dependency choices; build/CI setup; effective repository protection and checks; ticket/tracker configuration |

Swift, SwiftUI/AppKit, a narrow HTSlib adapter, and native drawing are candidate architecture choices. No specific adapter, hash, streaming algorithm, cache design, or renderer is selected by this record. Introduce Metal or other specialized optimization only when measurements justify it. The installed tools and repository settings must be verified during setup; historical local tool observations are not a portable build guarantee.

## Delivery and validation workflow

Follow `grill-with-docs` → `to-spec` → `to-tickets` → `implement`, reading the installed skills when entering each phase. The design interview uses one focused question at a time and continues after an answer unless redirected. The benchmark profile and routine UI discussion are complete; specification work should synthesize the accepted behavior and surface any remaining material product choices.

Agree and record the public boundaries where tests exercise observable behavior, including what they cover and miss. Use TDD during implementation, small reproducible synthetic BAM fixtures, independently derived expected results, and integration tests that exercise real file reading/indexing. Add coordinate, CIGAR, filtering, and error cases as features are introduced. Validate asynchronous behavior deterministically; measure performance separately from correctness tests. Use focused UI/visual checks where useful and explain justified test-first exceptions.

Agree the ticket breakdown and tracker configuration before publishing tickets. Each ticket must deliver a complete, demonstrable or independently verifiable result without a later ticket finishing its integration. Implementation starts when the user requests an agreed ticket; this authorizes its branch, changes, tests, required review, and PR. Merging remains separately authorized. Report each ticket's result and CI before starting another unless a batch is authorized.

All contributions, including documentation and CI, use dedicated branches and PRs into protected `master`. Require all configured checks/tests to pass on the current revision before merge; skipped or unexecuted checks do not count and local checks do not replace CI. Enforce required checks, squash-only merging, linear history, and automatic deletion of merged branches. Configure and verify these settings, a macOS build, and relevant tests when repository setup is authorized; documenting the desired settings does not establish that they are enforced.

## Sources and retained evidence

The design originated in the project's November 2026 development start prompt (`CODEX-START-PROMPT.md`), October feasibility study (`FEASIBILITY-2026-10-30.md`), layout notes (`LAYOUT-NOTES.md`), and subsequent user decisions through Q96. This document incorporates the agreed scope and workflow; those source documents are not required to interpret it. Feasibility architecture proposals and simulated mockups were not implementation evidence.

Dated research notes retain primary-source links, inspection revisions, calculations, and verification limits. Their historical proposals do not override this current design. The full pre-consolidation notes, source context, and exploratory mockups are preserved locally and excluded from Git. No committed document depends on those local files or the generated preview wrappers.

## Decision index

These identifiers preserve traceability for research references. The topical sections above define current behavior; superseded requirements are not carried forward or automatically put in the backlog.

| Decisions | Current location or disposition |
| --- | --- |
| Q1–Q2 | Scope and benchmark |
| Q3 | Independent alignment display and row packing |
| Q4–Q6, Q5b | Alignment geometry, soft clips without ticks, and no hard-clipping indicator |
| Q7–Q11 | Fixed eligibility filters |
| Q12–Q15 | Coordinate convention, full interval syntax, exact reference names, validation |
| Q16–Q20 | Wide-view cutoff and toolbar/mouse navigation |
| Q21–Q26 | BAM/index discovery, selection, opening failures, initial empty view |
| Q27 | Restore the last successful view on regional failure |
| Q28–Q35 | Loading/reuse/request precedence and shared status spot |
| Q36 | Random selection, refined by Q70 to remain stable within a session |
| Q37 | Superseded by Q43/Q44; no per-bin sampling allowances |
| Q38–Q39 | Coordinated sampling groups and group counting |
| Q40 | Superseded by Q44; no group-to-bin assignment |
| Q41 | Total view group budget retained; bin allocation superseded |
| Q42 | Superseded by Q44; no bin boundaries |
| Q43–Q45 | Uniform whole-view sampling without bins, fixed internal budget |
| Q46–Q56 | Soft-clip letters/palette/missing sequence, strand, packing, clipping, indels, standard CIGAR |
| Q57–Q59 | Native regional-error alert, draft-safe field restoration, scroll reset on failure |
| Q60–Q62 | Retained rejected input and inline validation |
| Q63–Q69 | Commas, whitespace, regular hyphens, submission formatting, full ruler coordinates |
| Q70 | Recomputable session priorities; select highest priorities |
| Q71–Q74 | Retained rows and scrolling through pan/zoom; no overlap exception |
| Q75–Q79 | Fresh versus retained layout for ruler-only returns and typed navigation |
| Q80–Q81 | Pan/zoom draft replacement and editor Esc reset |
| Q82–Q86 | Superseded by native editing/focus behavior on 2026-11-07 |
| Q87 | Preserve draft and error on focus loss alone |
| Q88 | Superseded by native keyboard traversal on 2026-11-07 |
| Q89–Q90 | Command-L and native Go to Interval menu command |
| Q91–Q92 | Superseded by native alert/focus/selection behavior on 2026-11-07 |
| Q93 | Withdrawn; no custom Esc-to-cancel-drag requirement |
| Q94–Q96 | 100× WGS, approximately 2 × 150 bp, hg38 benchmark |
| Q97–Q102 | D3 fragment identity, absent metadata, reused names, deterministic priority ties, and delegated hash/encoding |
| Q103–Q110 | D4 hardware/data plan, provisional performance targets, evidence-based revisions, and delegated protocol |
| 2026-11-10 D1 revision | Bounded soft-tail-only visibility; fixed internal margin without estimation; rolling prefetch, drag refill, foreground priority, and speculative-error handling; measured defaults and limitations in the 2026-11-11 integrated report |
