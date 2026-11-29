"""Check a requested bamdalf tag against the most recently published normal release."""

import json
import subprocess
import sys

from release_metadata import parse_release_tag


def latest_normal_tag(pages):
    releases = (
        release
        for page in pages
        for release in page
        if not release["draft"] and not release["prerelease"]
    )
    latest = max(releases, key=lambda release: release["published_at"], default=None)
    return latest["tag_name"] if latest is not None else None


def check_release_version(latest, requested):
    parse_release_tag(requested)
    if latest is None:
        return
    major, minor, patch = parse_release_tag(latest)
    allowed = (
        f"v{major}.{minor}.{patch + 1}",
        f"v{major}.{minor + 1}.0",
        f"v{major + 1}.0.0",
    )
    if requested not in allowed:
        raise ValueError(f"{requested} cannot follow {latest}. Choose one of {', '.join(allowed)}.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 scripts/check_release_version.py vMAJOR.MINOR.PATCH")
    try:
        result = subprocess.run(
            ["gh", "api", "--paginate", "--slurp", "repos/{owner}/{repo}/releases?per_page=100"],
            check=True, stdout=subprocess.PIPE, text=True,
        )
        check_release_version(latest_normal_tag(json.loads(result.stdout)), sys.argv[1])
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
