#!/usr/bin/env python3
"""Installed-layout-safe entry point for coverage traceability tooling."""

from __future__ import annotations

import sys
from pathlib import Path


def _main() -> int:
    script_directory = Path(__file__).resolve().parent
    if str(script_directory) not in sys.path:
        sys.path.insert(0, str(script_directory))
    from coverage_traceability.cli import main

    return main()


if __name__ == "__main__":
    raise SystemExit(_main())

