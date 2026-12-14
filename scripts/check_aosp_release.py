#!/usr/bin/env python3
"""Verify the official AOSP GKI release mapping before syncing sources."""

from __future__ import annotations

import html
import json
import re
import sys
import time
import urllib.error
import urllib.request


MANIFEST_URL = (
    "https://source.android.com/docs/core/architecture/kernel/"
    "gki-android14-6_1-release-builds.json"
)
BRANCH = "android14-6.1-2025-12"
EXPECTED_TAG = "android14-6.1-2025-12_r29"
EXPECTED_COMMIT = "14047afecd8bfcb7685edf2d88bb65bbffa31f25"
EXPECTED_BUILD_ID = "16012876"
EXPECTED_KERNEL_VERSION = "6.1.157"


def fetch(url: str) -> str:
    request = urllib.request.Request(
        url,
        headers={"User-Agent": "android-gki-houji-ci/1.0"},
    )
    last_error: Exception | None = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return response.read().decode("utf-8", errors="strict")
        except (urllib.error.URLError, TimeoutError) as error:
            last_error = error
            if attempt < 2:
                time.sleep(2**attempt)
    raise RuntimeError(f"failed to fetch {url}: {last_error}")


def extract_manifest(document: str) -> dict:
    match = re.search(
        r'<code[^>]*>\s*(\{\s*"name"\s*:\s*"android14-6\.1".*?\})\s*</code>',
        document,
        re.DOTALL,
    )
    if match:
        return json.loads(html.unescape(match.group(1)))

    start = document.find('{"name": "android14-6.1"')
    if start < 0:
        raise RuntimeError("embedded android14-6.1 release JSON not found")
    return json.loads(html.unescape(document[start:]))


def main() -> int:
    document = fetch(MANIFEST_URL)
    manifest = extract_manifest(document)
    branch = next(
        (item for item in manifest.get("branches", []) if item.get("name") == BRANCH),
        None,
    )
    if branch is None:
        raise RuntimeError(f"manifest branch {BRANCH} not found")
    if branch.get("kernel_version") != EXPECTED_KERNEL_VERSION:
        raise RuntimeError(
            f"unexpected kernel version {branch.get('kernel_version')}; "
            f"expected {EXPECTED_KERNEL_VERSION}"
        )

    matches = [
        release
        for release in branch.get("releases", [])
        if str(release.get("kernel_bid")) == EXPECTED_BUILD_ID
        and release.get("sha1") == EXPECTED_COMMIT
    ]
    if len(matches) != 1:
        raise RuntimeError(
            f"expected exactly one release for build {EXPECTED_BUILD_ID}/"
            f"{EXPECTED_COMMIT}, found {len(matches)}"
        )
    release = matches[0]
    if release.get("tag") != EXPECTED_TAG:
        raise RuntimeError(
            f"unexpected release tag {release.get('tag')}; expected {EXPECTED_TAG}"
        )

    print("Verified AOSP GKI release mapping:")
    print(f"  manifest_branch={BRANCH}")
    print(f"  release_tag={release['tag']}")
    print(f"  commit={release['sha1']}")
    print(f"  kernel_bid={release['kernel_bid']}")
    print(f"  kernel_version={branch['kernel_version']}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
