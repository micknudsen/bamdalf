# Coverage and alignment inspection qualification, 2026-11-29

The coverage and alignment click targets are ready to ship together on the tested viewer revision `aca3cc6af790a858c85cf18f3fd27634fc95db85`. A coverage click reports the full depth. An alignment click at the same coordinate identifies the displayed record and its base. The combined native case exercised both index formats and both reference modes. The timing experiment exercised 160 half-window pans. The numerical coverage-readiness limit remains a product decision. [Qualification issue](https://github.com/micknudsen/bamdalf/issues/103) · [Accepted behavior](https://github.com/micknudsen/bamdalf/issues/94)

## Native acceptance

| Native viewer observation | Fixture and result |
| --- | --- |
| Two clicks at `tiny:100` | With BAI and CSI, each with BAM alone and with a C reference, the window displayed 20 of 100 records. Clicking coverage reported 90 A and 10 T. Clicking the displayed T selected `sample91`, a reverse primary 1M record with base quality 0. The selected row outline and base marker were visible. With the reference, both inspectors also identified C. Switching back restored Depth, and Close dismissed the panel. |
| CIGAR events and identity | Primary and supplementary placements sharing a name showed their own coordinates and qualities. Clicks distinguished insertion caps and adjacent bases, leading insertions, deletions, skips and left/right clipped bases, including reverse-strand sequence and unavailable values. |
| Navigation | Native pan, zoom, contig changes, scrolling and downsampling retained the selected record. Tests checked the offscreen or hidden status and the returning highlight, including a partly visible record and the one-point-per-base threshold. |
| Source ownership | Opening, replacing and closing the reference updated an offscreen stored equals sign. Delayed reads respected newer selections. Canceling or failing a BAM open kept the selection. Successfully replacing the BAM cleared it even for a matching record in the new file. |
| Coverage readiness and failure | Delayed real reads showed loading over incomplete coverage. A click opened pending counts and then displayed exact counts. Older reads left the new interval and selection intact. A malformed required read restored the previous successful track and produced one region alert. A completed empty interval showed 0×. |

All 38 tests in the [native inspection suite](../../Tests/BamdalfKitTests/NativePileupInspectionTests.swift) passed locally in 79.208 seconds. They exercise the AppKit window with indexed [inspection](../../Tests/BamdalfKitTests/Fixtures/inspection.sam) and [event](../../Tests/BamdalfKitTests/Fixtures/inspection-events.sam) fixtures, plus `sampling`, `rows`, `alignments`, `opening` and `missing-cigar` for their respective cases. The two-click fixture pins the display sample to include the known T. Independent bitmap checks exercise bar scaling, record outlines and base/event markers. Real indexed reads with controlled completion order cover loading and stale-result transitions.

## Same-pan timings

Each row contains **20 fresh sessions**. Times are milliseconds from dispatch of the same Pan right action. First is the first trial in the process. The nearest-rank p95 is the 19th sorted observation. Max retains the slowest trial. The sample count follows the [existing fresh-session protocol](reference-qualification-protocol-2026-11-18.md) and gives one observation above p95 in each cell. [All 160 paired observations](data/coverage-pan-2026-11-29/samples.csv)

| Region | Bases | Source | Scale | Movement first / p95 / max (ms) | Complete coverage first / p95 / max (ms) | Complete on first moved frame |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| Ordinary A | 100 | BAM | 85× | 6.0 / 6.0 / 6.1 | 6.0 / 6.0 / 6.1 | 20/20 |
| Ordinary A | 100 | BAM + reference | 85× | 5.7 / 5.7 / 5.7 | 5.7 / 5.7 / 5.7 | 20/20 |
| Ordinary A | 1,000 | BAM | 148× | 7.2 / 7.2 / 7.2 | 45.3 / 28.3 / 45.3 | 0/20 |
| Ordinary A | 1,000 | BAM + reference | 148× | 7.4 / 7.4 / 7.4 | 51.9 / 28.3 / 51.9 | 0/20 |
| Original dense | 100 | BAM | 1,007× | 9.1 / 7.9 / 9.1 | 9.1 / 7.9 / 9.1 | 20/20 |
| Original dense | 100 | BAM + reference | 1,007× | 8.5 / 7.9 / 8.5 | 8.5 / 7.9 / 8.5 | 20/20 |
| Original dense | 1,000 | BAM | 2,053× | 16.2 / 16.2 / 16.2 | 111.0 / 67.1 / 111.0 | 0/20 |
| Original dense | 1,000 | BAM + reference | 2,053× | 16.5 / 17.0 / 17.1 | 116.4 / 70.2 / 116.4 | 0/20 |

The dense 1,000-base paired sessions had a complete-coverage p95 of 70.2 ms. The first paired trial took 116.4 ms, and the first BAM-only trial took 111.0 ms. The distinction between p95 and a per-pan maximum matters when choosing a limit. These observations describe the specified machine, regions and toolbar route.

## Measurement conditions

- Apple M4, 16 GiB, internal APFS storage, macOS 27.2.1 (26B131), Xcode 27.2 (27B52), Swift 6.4.2, release build, static HTSlib 1.25. Light appearance, 1,100 × 720-point window, 1,068-point track at 2× backing scale. The 100- and 1,000-base spans gave 10.68 and 1.068 screen points per base.
- The ordinary A panels start at chr20:10,000,001 (100 bases) and chr20:10,024,501 (1,000 bases) in the derived nominal 100× HG002 BAM. Both original dense panels start at chr20:29,892,101 in the nominal 300× source. Pan right advances 50 or 500 bases. BAM and BAI hashes matched the [pinned inputs](../../Benchmarks/prefetch-qualification-v1.json). Paired sessions used the named GRCh38 [creation trial 1 bundle](reference-creation-protocol-2026-11-21.md), SHA-256 `3ec1b30d17aba361e9ebf44770420ed566c988ca53b1fbeea06c117ed2c6eade`.
- One process per region, width and source mode, in sequence. Each trial opens a fresh session, enters the starting interval and waits for the initial native draw before panning. Production prefetch runs normally with no wait for optional retrieval. The production sampling budget uses seed 42. Input checksums warmed the uncontrolled OS file cache. Builds, tests and other benchmarks ran separately.
- The timer starts immediately before dispatch to the native toolbar control. The first frame ends after synchronous window layout/display and rasterization of the alignment viewport, ruler and its labels, selected reference row and coverage track. The observer verifies that the drawn ruler changed. If the complete scale appears in that frame, both endpoints share its timestamp. Otherwise the observer waits for the loading label to change, then rasters the complete frame and timestamps it against the original start. Polling uses a 1 ms sleep, subject to scheduler delay. Input-queue delivery, compositor and physical display latency are outside this measurement.
- The [independent decoder](../../Benchmarks/ReferenceQualification/oracle.py) supplies eligible aligned query bases. Each pan verifies its destination interval, numeric maximum and visible scale legend. After both timestamps, the driver checks the coverage bitmap against independently decoded depths for every destination base, including the newly exposed half. Each central device-pixel column must show bar ink below the expected height and background above it, allowing one device pixel at the antialiased boundary. Every trial issued one required BAM query. At 100 bases the already available records covered the visible interval while the larger required search could finish.
- Measured driver SHA-256 `9448fd7840c81c145c76d909bac771cc9b8e9a729c5b0af584f1931a666fa79b`. The [route generator](../../Benchmarks/ReferenceQualification/coverage-pan.py) records the expanded protocol, per-case completion, environment, native samples and query logs in a fresh output directory.

## Reproduction

Prepare the [two regional BAMs and indexes](../../Benchmarks/Data/qualification-README.md) and a compatible named GRCh38 bundle using the [creation protocol](reference-creation-protocol-2026-11-21.md). From the repository root, substitute its location for `$bundle` and choose a new output directory.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash scripts/build-htslib.sh
bash scripts/test.sh --filter NativePileupInspectionTests
swift build -c release --product PrefetchQualification
python3 Benchmarks/ReferenceQualification/coverage-pan.py \
  .build/release/PrefetchQualification "$bundle" .local/measurements/coverage-pan-reproduction
```
