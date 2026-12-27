#!/usr/bin/env python3
"""Check that literal `.tl` keys used by lib/ exist in both translation maps."""

import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
TRANSLATION_PATH = ROOT / "assets" / "translation.json"
TL_PATTERN = re.compile(r'''(["'])((?:(?!\1).){1,160})\1\s*\.tl\b''')


def fail(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    translations = json.loads(TRANSLATION_PATH.read_text(encoding="utf-8"))
    for locale in ("zh_CN", "zh_TW"):
        if not isinstance(translations.get(locale), dict):
            fail(f"Missing translation map: {locale}")

    referenced = set()
    for source in sorted((ROOT / "lib").rglob("*.dart")):
        text = source.read_text(encoding="utf-8")
        for match in TL_PATTERN.finditer(text):
            key = match.group(2)
            if "\\" in key or "$" in key:
                continue
            referenced.add(key)

    zh_cn = translations["zh_CN"]
    zh_tw = translations["zh_TW"]
    missing_zh_cn = sorted(referenced - set(zh_cn))
    missing_zh_tw = sorted(referenced - set(zh_tw))
    untranslated_zh_tw = sorted(set(zh_cn) - set(zh_tw))

    errors = []
    if missing_zh_cn:
        errors.append(
            "Literal .tl keys missing from zh_CN: " + ", ".join(missing_zh_cn)
        )
    if missing_zh_tw:
        errors.append(
            "Literal .tl keys missing from zh_TW: " + ", ".join(missing_zh_tw)
        )
    if untranslated_zh_tw:
        errors.append(
            "zh_CN keys missing from zh_TW: " + ", ".join(untranslated_zh_tw)
        )
    if errors:
        for error in errors:
            print(f"::error::{error}", file=sys.stderr)
        raise SystemExit(1)

    print(
        "Translation coverage OK: "
        f"{len(referenced)} referenced literal keys, "
        f"{len(zh_cn)} zh_CN keys, {len(zh_tw)} zh_TW keys"
    )


if __name__ == "__main__":
    main()