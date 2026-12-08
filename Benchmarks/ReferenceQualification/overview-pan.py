"""Compare the native 10 kb pan on v0.4.1 and the overview viewer."""
import argparse
import csv
import json
import subprocess
from pathlib import Path

from oracle import base_depths
from routes import BASE
from storage import sha256, verify


def require_digest(path, expected):
    if sha256(Path(path)) != expected:
        raise ValueError(f"Unexpected input digest for {path}")


def validate_reference(bundle, oracle, probe, output):
    digest = sha256(bundle)
    for name in ("dictionary.tsv", "route.tsv"):
        verify(oracle / name, name)
    with (output / "reference-probe.json").open("x") as stream:
        subprocess.run([probe, "probe", bundle, oracle], stdout=stream, check=True)
    return digest


def cases(bundle, pinned):
    routes = {route["id"]: route for route in pinned["cases"]}
    # A 10 kb view on a 1,068-point track has ten bases per group.
    span, size = 10_000, 10
    for i, region in enumerate(("ordinary_a", "original_dense")):
        route = routes[f"uncached_{region}_10000_enabled"]
        bam = route["bam"]
        interval = route["steps"][0]["interval"]
        start = int(interval.split(":")[1].split("-")[0]) + 5
        destination = start + span // 2
        end = destination + span - 1
        first = destination - (destination - 1) % size
        last = end + (size - end % size) % size
        depths = base_depths(Path(bam), first, last - first + 1)
        means = [sum(depths[j:j + size]) / size for j in range(0, len(depths), size)]
        profile = dict(group_start=first, group_size=size, means=means,
                       scale_label=f"{max(means):g}×")
        for j, mode in enumerate(("bam", "paired")):
            # Alternate the version measured first across region/source pairs.
            versions = ("baseline", "overview") if (i + j) % 2 == 0 else ("overview", "baseline")
            for version in versions:
                case = dict(id=f"{region}_{mode}_{version}", bam=bam,
                            complete_regions=route["complete_regions"], repetitions=20,
                            fresh_session=True, prefetch_enabled=True,
                            setup=[dict(id="load", action="type", interval=f"chr20:{start}-{start + span - 1}",
                                        expected_interval=f"chr20:{start}-{start + span - 1}")],
                            steps=[dict(id="pan", action="pan_right", expected_interval=f"chr20:{destination}-{end}",
                                        pan_track_width=1068)])
                if version == "overview":
                    case["steps"][0]["expected_overview"] = profile
                if mode == "paired":
                    case["reference_bundle"] = str(bundle)
                yield version, case


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("overview", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("oracle", type=Path, help="Pinned GRCh38 dictionary.tsv and route.tsv from storage.py prepare")
    parser.add_argument("output", type=Path, help="New results directory")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    pinned = json.loads(BASE.read_text())
    bundle_digest = validate_reference(args.bundle, args.oracle,
                                       args.overview.resolve().with_name("ReferenceStorageQualification"), args.output)
    plan = list(cases(args.bundle, pinned))
    protocol = args.output / "protocol.json"
    protocol.write_text(json.dumps(dict(schema_version=1, reference_bundle_sha256=bundle_digest,
                                        cases=[case for _, case in plan]), indent=2) + "\n")
    columns = ["case", "iteration", "interval", "viewport_width_points", "backing_scale",
               "coverage_scale", "first_movement_ms", "complete_coverage_ms", "required_query_calls"]
    with (args.output / "samples.csv").open("x", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore", lineterminator="\n")
        writer.writeheader()
        for version, case in plan:
            # Give every process the same file-cache warm-up, including the reference.
            bam = case["bam"]
            require_digest(bam, pinned["inputs"][bam])
            require_digest(bam + ".bai", pinned["indexes"][bam + ".bai"])
            require_digest(args.bundle, bundle_digest)
            output = args.output / case["id"]
            driver = args.baseline if version == "baseline" else args.overview
            subprocess.run([driver.resolve(), protocol, output, case["id"]], check=True)
            rows = (output / case["id"] / "samples.jsonl").read_text().splitlines()
            pans = [row for row in map(json.loads, rows) if row["measured"]]
            if [r["iteration"] for r in pans] != list(range(20)):
                raise ValueError(f"Incomplete pan observations for {case['id']}")
            for row in pans:
                if not row.get("first_movement_ms", 0) > 0:
                    raise ValueError("Missing native first movement timing")
                if version == "overview" and row.get("complete_coverage_ms", 0) < row["first_movement_ms"]:
                    raise ValueError("Missing or inconsistent complete overview timing")
                if version == "baseline" and "complete_coverage_ms" in row:
                    raise ValueError("Baseline unexpectedly reports complete coverage")
            writer.writerows(pans)
            stream.flush()


if __name__ == "__main__":
    main()
