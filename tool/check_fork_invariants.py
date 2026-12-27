#!/usr/bin/env python3
"""Check fork-specific invariants that upstream merges must not silently drop."""

from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_FILES = (
    "AGENTS.md",
    "doc/release-policy.md",
    "tool/check_translation.py",
    "tool/check_fork_invariants.py",
    "tool/check_version.py",
    "tool/sync-upstream.ps1",
    "tool/test_sync_upstream.ps1",
    "tool/test.ps1",
    "tool/release.ps1",
)

WORKFLOW_MARKERS = (
    "Quality:",
    "flutter analyze --no-pub",
    "flutter build windows --debug --no-pub",
    'PRIME_NATIVE_ZIP_TEST: "1"',
    "flutter test --no-pub --reporter compact",
    "python tool/check_translation.py",
    "python tool/check_fork_invariants.py",
    "pwsh -NoProfile -File tool/test_sync_upstream.ps1",
)


def fail(message: str, errors: list[str]) -> None:
    errors.append(message)


def main() -> int:
    errors: list[str] = []

    for relative in REQUIRED_FILES:
        path = ROOT / relative
        if not path.is_file():
            fail(f"Missing fork file: {relative}", errors)

    analysis_options = ROOT / "analysis_options.yaml"
    if analysis_options.is_file():
        lines = analysis_options.read_text(encoding="utf-8").splitlines()
        enabled = any(
            line.strip() == "use_build_context_synchronously: true"
            for line in lines
        )
        if not enabled:
            fail(
                "analysis_options.yaml must keep use_build_context_synchronously: true",
                errors,
            )
    else:
        fail("Missing analysis_options.yaml", errors)

    workflow = ROOT / ".github" / "workflows" / "main.yml"
    if workflow.is_file():
        content = workflow.read_text(encoding="utf-8")
        for marker in WORKFLOW_MARKERS:
            if marker not in content:
                fail(f"Quality workflow is missing expected check: {marker}", errors)
    else:
        fail("Missing .github/workflows/main.yml", errors)

    if errors:
        for error in errors:
            print(f"::error::{error}", file=sys.stderr)
        return 1

    print(
        "Fork invariants OK: "
        f"{len(REQUIRED_FILES)} required files, lint setting, and Quality workflow markers"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())