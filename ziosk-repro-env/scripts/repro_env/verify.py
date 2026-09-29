"""Check a pulled tree against the manifest's SHA-256 for every listed file."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

from .manifest import Manifest
from .serialization import jetstream_hash


@dataclass
class VerifyReport:
    manifest_id: str
    expected: int = 0
    matched: int = 0
    checked_bytes: int = 0
    localized: list[str] = field(default_factory=list)
    missing: list[str] = field(default_factory=list)
    mismatched: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return self.expected > 0 and self.matched + len(self.localized) == self.expected

    def to_json(self, *, limit: int = 20) -> dict[str, Any]:
        return {
            "manifest_id": self.manifest_id,
            "ok": self.ok,
            "expected": self.expected,
            "matched": self.matched,
            "checked_bytes": self.checked_bytes,
            "localized": self.localized,
            "missing_count": len(self.missing),
            "mismatched_count": len(self.mismatched),
            "missing": self.missing[:limit],
            "mismatched": self.mismatched[:limit],
        }


def verify_tree(root: Path, manifest: Manifest, *, localized_paths: Iterable[str] = ()) -> VerifyReport:
    """Localized paths are rewritten by the Agent with tablet values, so only their presence is checked."""

    localized = frozenset(localized_paths)
    report = VerifyReport(manifest_id=manifest.manifest_id, expected=len(manifest.files))
    for entry in manifest.files:
        local = root.joinpath(*entry.path.split("/"))
        if not local.is_file():
            report.missing.append(entry.path)
        elif entry.path in localized:
            if local.stat().st_size > 0:
                report.localized.append(entry.path)
            else:
                report.mismatched.append(entry.path)
        elif jetstream_hash(local) != entry.file_hash:
            report.mismatched.append(entry.path)
        else:
            report.matched += 1
            report.checked_bytes += local.stat().st_size
    return report
