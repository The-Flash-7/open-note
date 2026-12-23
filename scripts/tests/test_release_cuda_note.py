from __future__ import annotations

import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import release_cuda_note as note


class ReleaseCudaNoteTest(unittest.TestCase):
    def test_asset_name_carries_release_tag(self) -> None:
        self.assertEqual(
            note.asset_name_for_tag("v3.3.2"),
            "OpenNote-v3.3.2-whisper-cuda-win-x64.zip",
        )
        with self.assertRaises(ValueError):
            note.asset_name_for_tag("3.3.2")

    def test_previous_asset_uses_newest_published_non_draft_release(self) -> None:
        releases = [
            {
                "tag_name": "v3.2.32",
                "published_at": "2026-12-10T00:00:00Z",
                "html_url": "https://example.test/releases/tag/v3.2.32",
                "assets": [
                    {
                        "name": "OpenNote-v3.2.32-whisper-cuda-win-x64.zip",
                        "browser_download_url": "https://example.test/v3.2.32",
                    }
                ],
            },
            {
                "tag_name": "v3.3.0",
                "published_at": "2026-12-16T00:00:00Z",
                "html_url": "https://example.test/releases/tag/v3.3.0",
                "assets": [
                    {
                        "name": "OpenNote-v3.3.0-whisper-cuda-win-x64.zip",
                        "browser_download_url": "https://example.test/v3.3.0",
                    }
                ],
            },
            {
                "tag_name": "v3.3.1",
                "draft": True,
                "published_at": "2026-12-20T00:00:00Z",
                "html_url": "https://example.test/releases/tag/v3.3.1",
                "assets": [
                    {
                        "name": "OpenNote-v3.3.1-whisper-cuda-win-x64.zip",
                        "browser_download_url": "https://example.test/draft",
                    }
                ],
            },
            {
                "tag_name": "v3.3.2",
                "published_at": "2026-12-23T00:00:00Z",
                "html_url": "https://example.test/releases/tag/v3.3.2",
                "assets": [
                    {
                        "name": "OpenNote-v3.3.2-windows_x86_64_setup.exe",
                        "browser_download_url": "https://example.test/installer",
                    }
                ],
            },
        ]

        selected = note.find_previous_cuda_asset(releases, "v3.3.2")

        self.assertEqual(
            selected,
            {
                "tag": "v3.3.0",
                "asset_name": "OpenNote-v3.3.0-whisper-cuda-win-x64.zip",
                "url": "https://example.test/v3.3.0",
                "release_url": "https://example.test/releases/tag/v3.3.0",
            },
        )

    def test_no_previous_asset_returns_none(self) -> None:
        self.assertIsNone(
            note.find_previous_cuda_asset(
                [
                    {
                        "tag_name": "v3.3.2",
                        "published_at": "2026-12-23T00:00:00Z",
                        "assets": [
                            {
                                "name": "OpenNote-v3.3.2-windows_x86_64_setup.exe"
                            }
                        ],
                    }
                ],
                "v3.3.2",
            )
        )

    def test_next_page_url(self) -> None:
        header = (
            '<https://api.github.com/repos/a/b/releases?page=2>; '
            'rel="next", <https://api.github.com/repos/a/b/releases?page=9>; '
            'rel="last"'
        )
        self.assertEqual(
            note.next_page_url(header),
            "https://api.github.com/repos/a/b/releases?page=2",
        )
        self.assertIsNone(note.next_page_url(""))

    def test_main_links_built_asset_from_dist(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            dist = root / "dist"
            dist.mkdir()
            (dist / "OpenNote-v3.3.2-whisper-cuda-win-x64.zip").write_bytes(
                b"zip"
            )
            output = root / "release-cuda-note.md"

            result = note.main(
                [
                    "--repository",
                    "The-Flash-7/open-note",
                    "--tag",
                    "v3.3.2",
                    "--dist-dir",
                    str(dist),
                    "--output",
                    str(output),
                ]
            )

            self.assertEqual(result, 0)
            body = output.read_text(encoding="utf-8")
            self.assertIn("本次发布已重新构建", body)
            self.assertIn(
                "releases/download/v3.3.2/OpenNote-v3.3.2-whisper-cuda-win-x64.zip",
                body,
            )

    def test_main_reuses_previous_asset_and_fails_without_one(self) -> None:
        previous = {
            "tag": "v3.3.0",
            "asset_name": "OpenNote-v3.3.0-whisper-cuda-win-x64.zip",
            "url": "https://example.test/v3.3.0.zip",
            "release_url": "https://example.test/releases/tag/v3.3.0",
        }
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            dist = root / "dist"
            dist.mkdir()
            output = root / "release-cuda-note.md"
            args = [
                "--repository",
                "The-Flash-7/open-note",
                "--tag",
                "v3.3.2",
                "--dist-dir",
                str(dist),
                "--output",
                str(output),
            ]
            with mock.patch.object(
                note, "fetch_releases", return_value=[{"tag_name": "v3.3.0"}]
            ):
                with mock.patch.object(
                    note,
                    "find_previous_cuda_asset",
                    return_value=previous,
                ):
                    self.assertEqual(note.main(args), 0)
            self.assertIn("继续沿用", output.read_text(encoding="utf-8"))
            output.unlink()
            with mock.patch.object(note, "fetch_releases", return_value=[]):
                stderr = io.StringIO()
                with contextlib.redirect_stderr(stderr):
                    self.assertEqual(note.main(args), 1)
            self.assertIn("BUILD_WINDOWS_CUDA", stderr.getvalue())
            self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
