#!/usr/bin/env python3
"""Fail if any file in apps/admin/src contains Devanagari outside an explicit allow-list."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent / "apps" / "admin" / "src"
DEVANAGARI_RE = re.compile(r"[\u0900-\u097F]")

# Exact (relative-path, line-substring) allow-list with a reason for each entry.
ALLOWLIST = [
    (
        "app/people/page.tsx",
        "DEFAULT_LAST_NAME_NE = 'अधिकारी'",
        "Default Nepali surname form data value for Adhikari family records (not UI chrome).",
    ),
    (
        "app/people/[id]/page.tsx",
        "DEFAULT_LAST_NAME_NE = 'अधिकारी'",
        "Fallback Nepali surname form data value for Adhikari family records (not UI chrome).",
    ),
]


def is_allowed(rel_path: str, line: str) -> bool:
    for allowed_path, snippet, _reason in ALLOWLIST:
        if rel_path == allowed_path and snippet in line:
            return True
    return False


def main() -> int:
    if not ROOT.is_dir():
        print(f"ERROR: directory not found: {ROOT}", file=sys.stderr)
        return 2

    violations: list[tuple[str, int, str]] = []
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        if path.suffix not in {".ts", ".tsx", ".js", ".jsx", ".css", ".mjs", ".cjs"}:
            continue
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8")
        for lineno, line in enumerate(text.splitlines(), start=1):
            if DEVANAGARI_RE.search(line) and not is_allowed(rel, line):
                violations.append((rel, lineno, line.strip()))

    if violations:
        print(f"FAIL: Found {len(violations)} disallowed Devanagari line(s) in apps/admin/src:")
        for rel, lineno, line in violations:
            print(f"  {rel}:{lineno}: {line}")
        return 1

    print(
        f"OK: No disallowed Devanagari found in apps/admin/src "
        f"({len(ALLOWLIST)} allow-listed data entries)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
