#!/usr/bin/env python3
"""Render the Windows CUDA section prepended to a GitHub Release body.

When the workflow skips rebuilding the optional CUDA pack, the section links
the newest published release that still has the asset. This keeps the release
note useful without copying or rebuilding the large archive.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any, Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

CUDA_ASSET_SUFFIX = "-whisper-cuda-win-x64.zip"
DEFAULT_API_URL = "https://api.github.com"
REQUEST_TIMEOUT_SECONDS = 30


def asset_name_for_tag(tag: str) -> str:
    """Return the CUDA asset filename produced by build_whisper_cuda.ps1."""
    if not tag.startswith("v") or len(tag) == 1:
        raise ValueError(f"release tag must start with 'v': {tag!r}")
    return f"OpenNote-{tag}{CUDA_ASSET_SUFFIX}"


def download_url_for_tag(repository: str, tag: str, asset_name: str) -> str:
    return (
        f"https://github.com/{quote(repository, safe='/')}/releases/download/"
        f"{quote(tag, safe='')}/{quote(asset_name, safe='')}"
    )


def find_previous_cuda_asset(
    releases: list[Mapping[str, Any]], current_tag: str
) -> dict[str, str] | None:
    """Pick the newest published, non-current release with a CUDA zip."""
    candidates = [
        release
        for release in releases
        if not release.get("draft")
        and release.get("published_at")
        and release.get("tag_name") != current_tag
    ]
    candidates.sort(
        key=lambda release: str(release.get("published_at") or ""),
        reverse=True,
    )
    for release in candidates:
        for asset in release.get("assets") or []:
            if not isinstance(asset, Mapping):
                continue
            name = str(asset.get("name") or "")
            url = str(asset.get("browser_download_url") or "")
            if name.startswith("OpenNote-v") and name.endswith(
                CUDA_ASSET_SUFFIX
            ) and url:
                return {
                    "tag": str(release.get("tag_name") or ""),
                    "asset_name": name,
                    "url": url,
                    "release_url": str(release.get("html_url") or ""),
                }
    return None


def next_page_url(link_header: str) -> str | None:
    """Extract rel=next from a GitHub API Link response header."""
    for part in link_header.split(","):
        if 'rel="next"' in part:
            return part.split(";", 1)[0].strip().strip("<>") or None
    return None


def fetch_releases(
    repository: str,
    token: str | None = None,
    api_url: str | None = None,
    opener: Callable[..., Any] = urlopen,
) -> list[dict[str, Any]]:
    base = (
        api_url
        or os.environ.get("GITHUB_API_URL")
        or DEFAULT_API_URL
    ).rstrip("/")
    url = f"{base}/repos/{repository}/releases?per_page=100"
    releases: list[dict[str, Any]] = []
    seen: set[str] = set()
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "OpenNote release workflow",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    while url and url not in seen:
        seen.add(url)
        request = Request(url, headers=headers)
        try:
            with opener(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
                payload = json.load(response)
                link_header = response.headers.get("Link", "")
        except HTTPError as error:
            raise RuntimeError(
                f"GitHub Releases API returned HTTP {error.code}"
            ) from error
        except URLError as error:
            raise RuntimeError(
                f"Could not reach GitHub Releases API: {error.reason}"
            ) from error
        if not isinstance(payload, list):
            raise RuntimeError("GitHub Releases API returned an unexpected body")
        releases.extend(item for item in payload if isinstance(item, dict))
        url = next_page_url(link_header)
    return releases


def render_built_note(repository: str, tag: str) -> str:
    asset = asset_name_for_tag(tag)
    url = download_url_for_tag(repository, tag, asset)
    return (
        "### Windows CUDA 加速包（可选）\n\n"
        f"本次发布已重新构建 CUDA 加速包：[下载 `{asset}`]({url})。\n\n"
        "不需要 NVIDIA 显卡加速时无需下载；安装方式见发布说明。\n"
    )


def render_reused_note(asset: Mapping[str, str]) -> str:
    return (
        "### Windows CUDA 加速包（可选）\n\n"
        "本次发布未包含新构建的 CUDA 加速包，继续沿用 "
        f"[{asset['tag']} 的 CUDA 加速包]({asset['url']})"
        f"（`{asset['asset_name']}`）。\n\n"
        "CUDA 加速包与主程序分开安装，无需与本次版本号一致。安装方式与显卡支持范围"
        f"见 [{asset['tag']} 发布说明]({asset['release_url']})；"
        "初始化失败时会自动回退到内置 CPU 运行时。\n"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repository", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--dist-dir", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args(argv)

    try:
        asset = asset_name_for_tag(args.tag)
        if (args.dist_dir / asset).is_file():
            note = render_built_note(args.repository, args.tag)
        else:
            releases = fetch_releases(
                args.repository,
                token=os.environ.get("GITHUB_TOKEN"),
            )
            previous = find_previous_cuda_asset(releases, args.tag)
            if previous is None:
                raise RuntimeError(
                    "No earlier release has a CUDA pack. Set the "
                    "BUILD_WINDOWS_CUDA Actions variable to 'true' or run the "
                    "workflow manually with build_cuda enabled and retry."
                )
            note = render_reused_note(previous)
        args.output.write_text(note, encoding="utf-8")
    except (RuntimeError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
