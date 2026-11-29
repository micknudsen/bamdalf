"""The next release follows the most recently published normal release."""

from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_release_version import check_release_version, latest_normal_tag


class ReleaseSequenceTests(unittest.TestCase):
    def test_patch_minor_and_major_successors(self):
        for tag in ("v0.12.10", "v0.13.0", "v1.0.0"):
            with self.subTest(tag=tag):
                check_release_version("v0.12.9", tag)

    def test_rejected_versions_report_valid_successors(self):
        for tag in ("v0.12.8", "v0.12.9", "v0.12.11", "v0.13.1", "v0.14.0",
                    "v1.0.1", "v1.1.0", "v2.0.0"):
            with self.subTest(tag=tag), self.assertRaisesRegex(
                ValueError, r"cannot follow v0\.12\.9\. Choose one of v0\.12\.10, v0\.13\.0, v1\.0\.0"
            ):
                check_release_version("v0.12.9", tag)

    def test_canonical_tags_required_even_for_first_release(self):
        check_release_version(None, "v0.1.0")
        for latest, requested in [(None, "v0.1.0rc1"), ("v0.01.0", "v0.1.1"),
                                  ("v0.1.0", "v0.01.1")]:
            with self.subTest(latest=latest, requested=requested), self.assertRaises(ValueError):
                check_release_version(latest, requested)

    def test_select_by_publication_date_across_pages(self):
        older = dict(tag_name="v0.1.0", published_at="2026-11-01T00:00:00Z",
                     draft=False, prerelease=False)
        newer = dict(older, tag_name="v0.2.0", published_at="2026-11-08T00:00:00Z")
        prerelease = dict(newer, prerelease=True, tag_name="v0.3.0", published_at="2026-11-09T00:00:00Z")
        draft = dict(newer, draft=True, tag_name="v0.2.1", published_at=None)
        self.assertEqual(latest_normal_tag([[older, prerelease], [newer, draft]]), "v0.2.0")
        self.assertIsNone(latest_normal_tag([[draft, prerelease]]))
