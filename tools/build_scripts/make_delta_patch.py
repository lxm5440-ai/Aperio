#!/usr/bin/env python3
"""Build a bsdiff (BSDIFF40) delta patch for Aperio in-app updates.

Finds the newest previous Aperio GitHub Release (tag ``vX.Y.Z+N`` strictly
older than ``--version``), downloads its APK asset, diffs it against the
just-built APK with bsdiff4, and writes into ``--out-dir``:

* ``aperio-<fromLabel>-to-<toLabel>.patch`` (labels like ``2.3.43+129``)
* ``aperio-update.json`` manifest consumed by the app:
  ``{fromVersion, fromBuild, toVersion, toBuild, apkName, apkSha256,
  patchName, patchSha256}``

Best effort by design: any failure (no previous release, network, missing
bsdiff4, ...) prints the reason and exits 0 without leaving partial outputs,
so a delta problem never breaks the release build. The app falls back to a
full APK download whenever the patch/manifest is absent or does not match
the installed version.

Usage:
    python tools/build_scripts/make_delta_patch.py \
        --new-apk tools/release/dist/operit2-app-android-arm64-v8a-....apk \
        --version 2.3.44+130 --out-dir tools/release/dist
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

TAG_RE = re.compile(r"^v(\d+\.\d+\.\d+)\+(\d+)$")
VERSION_RE = re.compile(r"^(\d+\.\d+\.\d+)\+(\d+)$")


def parse_label(text: str, pattern: re.Pattern[str]) -> tuple[str, int] | None:
    match = pattern.match(text.strip())
    if match is None:
        return None
    return match.group(1), int(match.group(2))


def version_key(version: str, build: int) -> tuple[int, int, int, int]:
    major, minor, patch = (int(part) for part in version.split("."))
    return major, minor, patch, build


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def gh_api_json(path: str) -> object:
    result = subprocess.run(
        ["gh", "api", path],
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(f"gh api {path} failed: {result.stderr.strip()[:300]}")
    return json.loads(result.stdout)


def find_previous_release(repo: str, current: tuple[str, int]) -> dict | None:
    """Newest non-draft release older than current that carries an APK."""
    releases = gh_api_json(f"repos/{repo}/releases?per_page=30")
    if not isinstance(releases, list):
        raise RuntimeError("unexpected releases payload")
    best: tuple[tuple[int, int, int, int], dict] | None = None
    for item in releases:
        if not isinstance(item, dict) or item.get("draft"):
            continue
        parsed = parse_label(str(item.get("tag_name", "")), TAG_RE)
        if parsed is None:
            continue
        key = version_key(*parsed)
        if key >= version_key(*current):
            continue
        assets = item.get("assets") or []
        apk_assets = [
            asset
            for asset in assets
            if isinstance(asset, dict)
            and str(asset.get("name", "")).endswith(".apk")
            and asset.get("id")
        ]
        if not apk_assets:
            continue
        if best is None or key > best[0]:
            best = (key, {"version": parsed[0], "build": parsed[1],
                          "asset": apk_assets[0]})
    return best[1] if best else None


def download_asset(repo: str, asset_id: int, destination: Path) -> None:
    """Download a release asset through gh so auth/redirects are handled."""
    with destination.open("wb") as handle:
        result = subprocess.run(
            [
                "gh", "api",
                "-H", "Accept: application/octet-stream",
                f"repos/{repo}/releases/assets/{asset_id}",
            ],
            stdout=handle,
            stderr=subprocess.PIPE,
            text=True,
            timeout=900,
            check=False,
        )
    if result.returncode != 0 or destination.stat().st_size == 0:
        raise RuntimeError(
            f"asset download failed: {(result.stderr or '').strip()[:300]}"
        )


def build_patch(args: argparse.Namespace) -> None:
    current = parse_label(args.version, VERSION_RE)
    if current is None:
        raise RuntimeError(f"bad --version: {args.version!r} (want X.Y.Z+N)")
    new_apk = Path(args.new_apk)
    if not new_apk.is_file():
        raise RuntimeError(f"new APK not found: {new_apk}")
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    previous = find_previous_release(args.repo, current)
    if previous is None:
        print("delta: no previous Aperio release with an APK; skipping")
        return

    import bsdiff4  # deferred so a missing wheel is a soft failure

    from_label = f"{previous['version']}+{previous['build']}"
    to_label = f"{current[0]}+{current[1]}"
    patch_name = f"aperio-{from_label}-to-{to_label}.patch"
    patch_path = out_dir / patch_name
    manifest_path = out_dir / "aperio-update.json"
    try:
        with tempfile.TemporaryDirectory(prefix="aperio-delta-") as tmp:
            old_apk = Path(tmp) / "previous.apk"
            download_asset(args.repo, int(previous["asset"]["id"]), old_apk)
            old_bytes = old_apk.read_bytes()
            new_bytes = new_apk.read_bytes()
            patch_bytes = bsdiff4.diff(old_bytes, new_bytes)
            # Cheap insurance: never publish a patch that does not
            # reproduce the new APK byte for byte.
            if bsdiff4.patch(old_bytes, patch_bytes) != new_bytes:
                raise RuntimeError("generated patch does not reproduce new APK")
        patch_path.write_bytes(patch_bytes)
        manifest = {
            "fromVersion": previous["version"],
            "fromBuild": previous["build"],
            "toVersion": current[0],
            "toBuild": current[1],
            "apkName": new_apk.name,
            "apkSha256": sha256_hex(new_bytes),
            "patchName": patch_name,
            "patchSha256": sha256_hex(patch_bytes),
        }
        manifest_path.write_text(
            json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
        )
    except Exception:
        # No half-finished delta assets in the release.
        patch_path.unlink(missing_ok=True)
        manifest_path.unlink(missing_ok=True)
        raise
    print(
        f"delta: {patch_name} "
        f"({len(patch_bytes) / 1048576:.1f} MiB patch for "
        f"{len(new_bytes) / 1048576:.1f} MiB APK, from {from_label})"
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--new-apk", required=True)
    parser.add_argument("--version", required=True, help="e.g. 2.3.44+130")
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--repo", default="lxm5440-ai/Aperio")
    args = parser.parse_args()
    try:
        build_patch(args)
    except Exception as error:  # best effort: never break the build
        print(f"delta: skipped ({error})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
