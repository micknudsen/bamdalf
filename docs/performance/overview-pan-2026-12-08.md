# Native 10 kb overview pan, 2026-12-08

On original dense HG002 with a reference, first visible movement took **23.7 ms p95 on v0.4.1** and **20.7 ms p95 with the overview**. The first complete overview frame took **99.1 ms p95** from the same pan action. The slowest complete frame across all panels took **127.9 ms**, on dense HG002 with the BAM alone. The numerical release target remains open. [Qualification issue](https://github.com/micknudsen/bamdalf/issues/124) · [Accepted measurement design](../wider-coverage-design.md#q14-measure-the-effect-of-the-overview-on-10-kb-pans)

## Measurements

Each row represents 20 fresh viewer sessions. Times are milliseconds. First is the first pan in that process, p95 is the 19th sorted observation, and max is the slowest. A dash indicates that v0.4.1 hides coverage at this zoom. All 80 first moved frames in the overview build showed the loading track. Each of the 160 pans issued one required BAM query. [Individual observations](data/overview-pan-2026-12-08/samples.csv)

| HG002 region | Source | Viewer | First movement, first / p95 / max (ms) | Complete overview, first / p95 / max (ms) |
| --- | --- | --- | ---: | ---: |
| Ordinary A | BAM | v0.4.1 | 13.3 / 11.8 / 13.3 | — |
| Ordinary A | BAM | Overview | 12.7 / 11.8 / 12.7 | 52.2 / 52.2 / 65.1 |
| Ordinary A | BAM + reference | v0.4.1 | 13.0 / 12.0 / 13.0 | — |
| Ordinary A | BAM + reference | Overview | 13.1 / 13.1 / 13.2 | 50.1 / 43.0 / 50.1 |
| Original dense | BAM | v0.4.1 | 23.9 / 23.6 / 23.9 | — |
| Original dense | BAM | Overview | 22.5 / 22.5 / 24.1 | 127.9 / 100.5 / 127.9 |
| Original dense | BAM + reference | v0.4.1 | 23.7 / 23.7 / 24.2 | — |
| Original dense | BAM + reference | Overview | 21.3 / 20.7 / 21.3 | 121.1 / 99.1 / 121.1 |

Across these four region/source pairs, the change in first-movement p95 ranged from −3.0 to +1.1 ms. These are whole-viewer observations on one machine. With 20 pans per cell, only one observation exceeds the nearest-rank p95. The first trial also took the longest to show the complete chart in three of four overview cells.

## Native frame and coverage checks

Both versions used a 10,000-base starting view on chr20. The starts are five bases to the right of the established 10 kb panels so the 5,000-base pan exposes two clipped edge groups. On the 1,068-point track each full group spans ten bases. The destination contains 999 wholly visible groups and five bases from each of the two edge groups. [Established panel coordinates](../../Benchmarks/prefetch-qualification-v1.json)

| Region | Starting interval | Destination interval | First / last full group mean | Visible scale |
| --- | --- | --- | ---: | ---: |
| Ordinary A | 10,020,006–10,030,005 | 10,025,006–10,035,005 | 128.5× / 74.4× | 145.5× |
| Original dense | 29,887,606–29,897,605 | 29,892,606–29,902,605 | 1,135.9× / 290.3× | 2043.8× |

The [independent decoder](../../Benchmarks/ReferenceQualification/oracle.py) reads BAM, BAI and CIGAR data to count eligible aligned query bases across all 10,010 positions, including five beyond each edge. Every overview trial compared the numeric scale and checked for visible legend ink. At an interior device-pixel column of **each of the 1,001 rendered groups**, the bitmap had to show bar ink below its expected height and background above, allowing one device pixel at the antialiased boundary. This checks the newly exposed half and both clipped bars at the display's available resolution. For example, the last dense group contains depths 285, 289, 288, 291, 292, 291, 289, 291, 293 and 294. Its complete mean is 290.3×. A negative-control run substituting zero for the last ordinary bar's mean failed at the final device-pixel column.

The [native observer](../../Benchmarks/PrefetchQualification/main.swift) waited for the initial view to draw, checked its ruler and confirmed hidden baseline coverage or completed starting overview coverage. Time began immediately before dispatching the configured **Pan right** button action. The observer synchronously laid out and displayed the window, rasterized the alignment viewport, ruler with its labels, selected reference row and any visible coverage, and timestamped the frame. It checked the drawn ruler's destination interval on that first frame. If the track showed loading, the observer polled the native coverage label at 1 ms intervals and rasterized the complete chart before taking the second timestamp. A chart already complete on the first frame shares that frame's timestamp. The pixel comparison ran afterward. Times exclude OS input-queue delivery, compositor presentation and physical display latency. Polling is subject to scheduler delay.

## Conditions and reproduction

- Apple M4, 16 GiB, internal APFS storage, macOS 27.2.1 (26B131), Xcode 27.2 (27B52), Swift 6.4.2, release builds linked to the same static HTSlib 1.25. Light appearance, 1,100 × 720-point content, 1,068-point track at 2× backing scale. The overview used 54 vertical points of the window. The alignment viewport was 584 points high on the baseline and 530 with the overview for BAM alone, or 566 and 512 with the reference.
- Viewer sources were [v0.4.1 at 9346d67](https://github.com/micknudsen/bamdalf/commit/9346d67aceefe2ab58695cd40eca59b8a4c425fa) and [overview revision d6e295e](https://github.com/micknudsen/bamdalf/commit/d6e295e06fe31e780df32701a420460c9ef41c33). Both used the same measurement driver source, SHA-256 `46b14ac182460bac2681662b693f658a1a763f8ba03f8f211b505b63bb139dad`. The release executable digests were `fecce04318f3de9cfac2155f8dfe555d5aaee740263a0e49c0e25c49e5557bf2` (baseline) and `9fad06fa4d5be1a93e10378b173098a4b1b65606a47780a8047f681993fc5190` (overview).
- Ordinary A used the derived nominal 100× HG002 regional BAM. Original dense used the nominal 300× source. Before the matrix, the native storage probe checked the dictionary and 102 sequence intervals against the pinned FASTA expectations. Before each cell the runner read and verified the BAM, BAI and named GRCh38 creation-trial-1 bundle, including the bundle warm-up in BAM-only cells. The OS file cache remained uncontrolled. The bundle SHA-256 was `3ec1b30d17aba361e9ebf44770420ed566c988ca53b1fbeea06c117ed2c6eade`. [Pinned BAM and BAI digests](../../Benchmarks/prefetch-qualification-v1.json) · [Reference bundle provenance](reference-creation-protocol-2026-11-21.md)
- One process per row, run in sequence. The first version in each pair alternated by region and source. Each trial opened a new native window and viewer session. Production prefetch and the production sampling budget were enabled, with sampling seed 42. The pan followed the initial required draw without waiting for optional prefetch. Builds and tests ran separately from the eight measured cells. [Earlier pan protocol](coverage-pan-2026-11-29.md#measurement-conditions)

Prepare the [pinned regional BAMs](../../Benchmarks/Data/qualification-README.md) and the [qualification FASTA and FAI](reference-qualification-protocol-2026-11-18.md). From the revision of this report, set `fasta` and `fai` to those files, `bundle` to a named bundle generated from that FASTA, and `oracle` to a fresh directory for the independent expectations. Each regenerated bundle stores its creation time. The runner records its file digest in the protocol, verifies its dictionary and sequence against the pinned oracle, and checks its file digest again before every cell. The following builds the tagged viewer with the same observer and links both versions to the same HTSlib.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash scripts/build-htslib.sh
swift build -c release --product PrefetchQualification
swift build -c release --product ReferenceStorageQualification
python3 Benchmarks/ReferenceQualification/storage.py prepare "$fasta" "$fai" "$oracle"
baseline=$(mktemp -d)
git archive v0.4.1 | tar -x -C "$baseline"
cp Benchmarks/PrefetchQualification/main.swift "$baseline/Benchmarks/PrefetchQualification/"
mkdir -p "$baseline/.build"
ln -s "$PWD/.build/htslib" "$baseline/.build/htslib"
swift build -c release --package-path "$baseline" --product PrefetchQualification
python3 Benchmarks/ReferenceQualification/overview-pan.py \
  "$baseline/.build/release/PrefetchQualification" .build/release/PrefetchQualification \
  "$bundle" "$oracle" .local/measurements/overview-pan-reproduction
```

The [route generator](../../Benchmarks/ReferenceQualification/overview-pan.py) writes the expanded protocol, reference probe output, all samples, native environment and completion records, memory traces and per-session query logs. The archived CSV SHA-256 is `118655501bec63c7c4e612b6923a4c4c636dd1a57709ed52ad9c99e9fa9093a6`.
