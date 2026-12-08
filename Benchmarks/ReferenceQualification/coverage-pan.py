"""Time both visible milestones of a half-window toolbar pan on the established HG002 panels."""
import argparse
import csv
import json
import subprocess
from pathlib import Path

from oracle import base_depths
from routes import build as reference_routes


def cases(bundle):
    routes = {case["id"]: case for case in reference_routes()["cases"]}
    for region in ("ordinary_a", "original_dense"):
        for width in (100, 1000):
            source = routes[f"uncached_{region}_{width}_bam"]
            interval = source["steps"][0]["interval"]
            start = int(interval.split(":")[1].split("-")[0])
            destination = start + width // 2
            depths = base_depths(Path(source["bam"]), destination, width)
            for mode in ("bam", "paired"):
                case = dict(id=f"{region}_{width}_{mode}", bam=source["bam"], complete_regions=source["complete_regions"],
                            repetitions=20, fresh_session=True, prefetch_enabled=True,
                            setup=[dict(id="load", action="type", interval=interval, expected_interval=interval)],
                            steps=[dict(id="pan", action="pan_right", expected_depths=depths,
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
