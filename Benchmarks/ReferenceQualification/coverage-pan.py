"""Time both visible milestones of a half-window toolbar pan on the established HG002 panels."""
import argparse
import csv
import json
import subprocess
from pathlib import Path

from oracle import reference_dictionary, region_records


def peak_depth(bam, start, width):
    """Count aligned query bases from the independent BAM decoder for the destination."""
    references, _ = reference_dictionary(bam)
    depths = [0] * width
    for _, pos, _, cigar, _ in region_records(bam, list(references).index("chr20"), start, start + width - 1):
        for encoded in cigar:
            op, length = encoded & 15, encoded >> 4
            if op in (0, 7, 8):  # M, =, X carry aligned query bases.
                for coordinate in range(max(pos, start), min(pos + length, start + width)):
                    depths[coordinate - start] += 1
            if op in (0, 2, 3, 7, 8):
                pos += length
    maximum = max(depths)
    return dict(maximum=maximum, peak_offset=depths.index(maximum))


def cases(bundle):
    historical = json.loads((Path(__file__).resolve().parents[1] / "prefetch-qualification-v1.json").read_text())
    routes = {case["id"]: case for case in historical["cases"]}
    for region in ("ordinary_a", "original_dense"):
        source = routes[f"uncached_{region}_1000_enabled"]
        for width in (100, 1000):
            start = 29_892_101 if region == "original_dense" else {100: 10_000_001, 1000: 10_024_501}[width]
            destination = start + width // 2
            peak = peak_depth(Path(source["bam"]), destination, width)
            interval = f"chr20:{start}-{start + width - 1}"
            for mode in ("bam", "paired"):
                case = dict(id=f"{region}_{width}_{mode}", bam=source["bam"], complete_regions=source["complete_regions"],
                            repetitions=20, fresh_session=True, prefetch_enabled=True,
                            setup=[dict(id="load", action="type", interval=interval, expected_interval=interval)],
                            steps=[dict(id="pan", action="pan_right", expected_coverage=peak,
                                        expected_interval=f"chr20:{destination}-{destination + width - 1}")])
                if mode == "paired":
                    case["reference_bundle"] = str(bundle)
                yield case


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("bundle", type=Path, help="Named GRCh38 bundle built from the qualification FASTA")
    parser.add_argument("output", type=Path, help="New results directory")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    plan = list(cases(args.bundle))
    protocol = args.output / "protocol.json"
    protocol.write_text(json.dumps(dict(schema_version=1, cases=plan), indent=2) + "\n")
    columns = ["case", "iteration", "interval", "viewport_width_points", "backing_scale", "required_query_calls",
               "coverage_scale", "first_movement_ms", "complete_coverage_ms"]
    with (args.output / "samples.csv").open("x", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore", lineterminator="\n")
        writer.writeheader()
        for case in plan:
            output = args.output / case["id"]
            subprocess.run([args.driver.resolve(), protocol, output, case["id"]], check=True)
            rows = (output / case["id"] / "samples.jsonl").read_text().splitlines()
            pans = [row for row in map(json.loads, rows) if row["measured"]]
            if len(pans) != case["repetitions"]:
                raise ValueError(f"Incomplete pan observations for {case['id']}")
            writer.writerows(pans)
            stream.flush()


if __name__ == "__main__":
    main()
