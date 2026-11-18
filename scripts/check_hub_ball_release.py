#!/usr/bin/env python3
"""Validate the canonical Hub Ball release source and detect newer worktrees."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = ROOT / "config" / "hub-ball-release.json"
PROJECT_FILE = ROOT / "ios" / "Hub Ball" / "Hub Ball.xcodeproj" / "project.pbxproj"
RELEASE_PATHS = (
    "config/hub-ball-release.json",
    "ios/Hub Ball",
    "scripts/check_hub_ball_release.py",
    "scripts/install_hub_ball.sh",
)


def git(*args: str, cwd: Path = ROOT) -> str:
    result = subprocess.run(
        ["git", *args], cwd=cwd, check=True, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    return result.stdout.strip()


def setting(configurations: list[dict], name: str) -> str:
    values = sorted({str(config.get(name, "")).strip() for config in configurations})
    if len(values) != 1 or not values[0]:
        raise ValueError(f"Expected one {name} value; found {values or 'none'}.")
    return values[0].strip()


def project_configurations(project_file: Path) -> list[dict]:
    result = subprocess.run(
        ["plutil", "-convert", "json", "-o", "-", str(project_file)],
        capture_output=True, text=True, check=True,
    )
    project = json.loads(result.stdout)
    objects = project["objects"]
    apps = [
        objects[target] for target in objects[project["rootObject"]]["targets"]
        if objects[target].get("productType") == "com.apple.product-type.application"
    ]
    if len(apps) != 1:
        raise ValueError(f"Expected one application target; found {len(apps)}.")
    configuration_list = objects[apps[0]["buildConfigurationList"]]
    configurations = [
        objects[key]["buildSettings"] for key in configuration_list["buildConfigurations"]
    ]
    return configurations


def project_identity(project_file: Path) -> tuple[str, str, int]:
    configurations = project_configurations(project_file)
    return (
        setting(configurations, "PRODUCT_BUNDLE_IDENTIFIER"),
        setting(configurations, "MARKETING_VERSION"),
        int(setting(configurations, "CURRENT_PROJECT_VERSION")),
    )


def declared_device_families(manifest: dict) -> list[int]:
    families = manifest.get("device_families", [1, 2])
    if families not in ([1], [1, 2]) or any(type(value) is not int for value in families):
        raise ValueError("Expected declared iPhone or universal device families.")
    return families


def project_device_families(project_file: Path) -> list[int]:
    value = setting(project_configurations(project_file), "TARGETED_DEVICE_FAMILY")
    families = [int(part.strip()) for part in value.split(",")]
    return declared_device_families({"device_families": families})


def worktrees() -> list[Path]:
    output = git("worktree", "list", "--porcelain")
    return [
        Path(line.removeprefix("worktree "))
        for line in output.splitlines()
        if line.startswith("worktree ")
    ]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Validate the canonical Hub Ball release source."
    )
    parser.add_argument(
        "--allow-dirty",
        action="store_true",
        help="allow uncommitted release-sensitive files for a local development install",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    branch = git("branch", "--show-current")
    if branch != manifest["canonical_branch"]:
        print(
            f"FAIL: Hub Ball releases must come from {manifest['canonical_branch']}; "
            f"current branch is {branch or 'detached'}.",
            file=sys.stderr,
        )
        return 1

    bundle_id, version, build = project_identity(PROJECT_FILE)
    expected = (manifest["bundle_id"], manifest["version"], int(manifest["build"]))
    if (bundle_id, version, build) != expected:
        print(
            f"FAIL: release manifest expects {expected[0]} {expected[1]} ({expected[2]}), "
            f"but Xcode contains {bundle_id} {version} ({build}).",
            file=sys.stderr,
        )
        return 1

    try:
        families = project_device_families(PROJECT_FILE)
        declared_families = declared_device_families(manifest)
    except ValueError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    if families != declared_families:
        print("FAIL: Xcode device families differ from the release manifest.", file=sys.stderr)
        return 1

    dirty = git("status", "--porcelain", "--", *RELEASE_PATHS)
    if dirty and not args.allow_dirty:
        print("FAIL: release-sensitive files are not committed:\n" + dirty, file=sys.stderr)
        return 1
    if dirty:
        print(
            "WARNING: allowing uncommitted release-sensitive files for a local "
            "development install:\n" + dirty,
            file=sys.stderr,
        )

    newer: list[str] = []
    found: list[tuple[int, Path]] = []
    relative_project = PROJECT_FILE.relative_to(ROOT)
    for tree in worktrees():
        candidate = tree / relative_project
        if not candidate.is_file():
            continue
        try:
            candidate_bundle, _, candidate_build = project_identity(candidate)
        except (OSError, ValueError):
            continue
        if candidate_bundle != bundle_id:
            continue
        found.append((candidate_build, tree))
        if candidate_build > build:
            newer.append(f"build {candidate_build}: {tree}")

    if newer:
        print(
            "FAIL: a newer Hub Ball build exists outside the canonical source:\n"
            + "\n".join(newer),
            file=sys.stderr,
        )
        return 1

    scanned = ", ".join(str(number) for number, _ in sorted(found, reverse=True))
    print(
        f"PASS: Hub Ball {version} ({build}) on {branch} is canonical; "
        f"scanned worktree builds: {scanned}."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
