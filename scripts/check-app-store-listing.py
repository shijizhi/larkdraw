#!/usr/bin/env python3
"""Validate local App Store listing field limits; this is not Apple's submission check."""

from __future__ import annotations

import argparse
import re
import sys
import unicodedata
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DRAFT = ROOT / "design/app-store-listing-draft.md"


def field(text: str, section: str, heading: str) -> str:
    locale = re.search(
        rf"^## {re.escape(section)}\s*$\n(.*?)(?=^## |\Z)",
        text,
        re.MULTILINE | re.DOTALL,
    )
    if not locale:
        raise ValueError(f"Missing locale section: {section}")
    match = re.search(
        rf"^### {re.escape(heading)}\s*$\n(.*?)(?=^### |^## |\Z)",
        locale.group(1),
        re.MULTILINE | re.DOTALL,
    )
    if not match:
        raise ValueError(f"Missing {heading} for {section}")
    return match.group(1).strip()


def shared_value(text: str, label: str) -> str:
    match = re.search(rf"^- {re.escape(label)}:\s*(.+?)\s*$", text, re.MULTILINE)
    if not match:
        raise ValueError(f"Missing shared field: {label}")
    return match.group(1)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("draft", nargs="?", type=Path, default=DEFAULT_DRAFT)
    parser.add_argument(
        "--require-publisher-fields",
        action="store_true",
        help="fail unless public policy/support URLs and final copyright identity are supplied",
    )
    args = parser.parse_args()

    try:
        text = args.draft.read_text(encoding="utf-8")
        name = shared_value(text, "Name").strip("`")
        fields_by_locale = {
            "English (U.S.)": {
                "Subtitle": "Subtitle",
                "Promotional text": "Promotional text",
                "Description": "Description",
                "Keywords": "Keywords",
            },
            "简体中文": {
                "Subtitle": "副标题",
                "Promotional text": "推广文本",
                "Description": "描述",
                "Keywords": "关键词",
            },
        }
        limits = {"Subtitle": 30, "Promotional text": 170, "Description": 4000}
        errors: list[str] = []
        for locale, localized_labels in fields_by_locale.items():
            print(locale)
            for label, maximum in limits.items():
                value = field(text, locale, localized_labels[label])
                if unicodedata.normalize("NFC", value) != value:
                    errors.append(f"{locale} {label}: normalize text to NFC before counting")
                count = len(value)
                print(f"  {label}: {count}/{maximum} characters")
                if not value or count > maximum:
                    errors.append(f"{locale} {label}: {count} exceeds the {maximum}-character limit")

            raw_keywords = field(text, locale, localized_labels["Keywords"]).splitlines()[0]
            keywords = [item.strip() for item in raw_keywords.split(",")]
            keyword_bytes = len(raw_keywords.encode("utf-8"))
            print(f"  Keywords: {keyword_bytes}/100 UTF-8 bytes")
            if not raw_keywords or keyword_bytes > 100:
                errors.append(f"{locale} Keywords: {keyword_bytes} exceeds the 100-byte limit")
            if any(len(item) <= 2 for item in keywords):
                errors.append(f"{locale} Keywords: each keyword must contain more than two characters")
            if any(item.casefold() == name.casefold() for item in keywords):
                errors.append(f"{locale} Keywords: do not repeat the app name")

        if len(name) < 2 or len(name) > 30:
            errors.append(f"App name: {len(name)} is outside the 2–30 character range")
        print(f"Shared app name: {len(name)}/30 characters")

        publisher_fields = {
            "Privacy Policy URL": shared_value(text, "Privacy Policy URL"),
            "Support URL": shared_value(text, "Support URL"),
            "Copyright field": shared_value(text, "Copyright field draft"),
        }
        incomplete = [
            label
            for label, value in publisher_fields.items()
            if "pending" in value.casefold()
            or (label.endswith("URL") and not value.startswith("https://"))
        ]
        if incomplete:
            print("Publisher fields pending: " + ", ".join(incomplete))
        if args.require_publisher_fields and incomplete:
            errors.append("Publisher fields are still placeholders or are not public HTTPS URLs")

        if errors:
            print("Listing check failed:", file=sys.stderr)
            for error in errors:
                print(f"- {error}", file=sys.stderr)
            return 1
        print("Listing field checks passed. This does not verify feature accuracy or App Store Connect acceptance.")
        return 0
    except (OSError, UnicodeError, ValueError) as exc:
        print(f"Listing check failed: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
