#!/usr/bin/env python3
"""Check Mac App Store screenshot count, dimensions, format and alpha channel."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path


ALLOWED_SIZES = {(1280, 800), (1440, 900), (2560, 1600), (2880, 1800)}
ALLOWED_SUFFIXES = {".jpg", ".jpeg", ".png"}


def inspect(path: Path) -> tuple[int, int, bool, str]:
    result = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", "-g", "format", str(path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        raise ValueError(result.stderr.strip() or "sips could not decode the image")
    values = dict(re.findall(r"^\s*(pixelWidth|pixelHeight|hasAlpha|format):\s*(\S+)\s*$", result.stdout, re.MULTILINE))
    try:
        width = int(values["pixelWidth"])
        height = int(values["pixelHeight"])
        has_alpha = values["hasAlpha"].casefold() == "yes"
        image_format = values["format"].casefold()
    except (KeyError, ValueError) as exc:
        raise ValueError("sips did not return complete image metadata") from exc
    return width, height, has_alpha, image_format


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=Path(".build/store-materials/screenshots"))
    args = parser.parse_args()

    directory = args.directory
    if not directory.is_dir():
        print(f"Screenshot directory does not exist: {directory}", file=sys.stderr)
        return 1
    entries = sorted(path for path in directory.iterdir() if path.name != ".DS_Store")
    unsupported = [
        path.name for path in entries
        if path.is_symlink() or not path.is_file() or path.suffix.casefold() not in ALLOWED_SUFFIXES
    ]
    if unsupported:
        print("Screenshot directory contains unsupported entries: " + ", ".join(unsupported), file=sys.stderr)
        return 1
    files = entries
    if not 1 <= len(files) <= 10:
        print(f"Expected 1–10 Mac screenshots; found {len(files)} in {directory}", file=sys.stderr)
        return 1

    errors: list[str] = []
    for path in files:
        try:
            width, height, has_alpha, image_format = inspect(path)
        except (OSError, ValueError) as exc:
            errors.append(f"{path.name}: {exc}")
            continue
        print(f"{path.name}: {width}×{height}, {image_format}, alpha={'yes' if has_alpha else 'no'}")
        if (width, height) not in ALLOWED_SIZES:
            errors.append(f"{path.name}: unsupported Mac screenshot size {width}×{height}")
        if image_format not in {"jpeg", "png"}:
            errors.append(f"{path.name}: expected JPEG or PNG, got {image_format}")
        if has_alpha:
            errors.append(f"{path.name}: screenshots must not contain an alpha channel")

    if errors:
        print("Screenshot check failed:", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    print(f"{len(files)} Mac screenshot(s) passed technical checks. Verify they show the submitted build and accurately represent the app.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
