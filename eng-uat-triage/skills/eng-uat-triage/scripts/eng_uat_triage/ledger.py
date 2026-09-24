"""Human decision log (decisions.jsonl) with evidence fingerprints."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from datetime import date, datetime
from pathlib import Path
from typing import Sequence

from .errors import OperationalError, UsageError
from .keys import is_issue_key
from .models import Evidence, FixAssessment
from .normalize import parse_date, parse_datetime
from .serialization import digest_json, format_datetime, stable_json_text

VERDICT_DECISIONS = ("close", "keep")
_SCOPE_CODES = re.compile(r"^[A-Z]{2,6}(?:,[A-Z]{2,6})*$")


def parse_decision(value: str) -> tuple[str, str | None]:
    text = (value or "").strip()
    if text in VERDICT_DECISIONS:
        return text, None
    kind, _, argument = text.partition(":")
    if kind == "ignore-evidence" and is_issue_key(argument):
        return kind, argument
    if kind == "scope" and _SCOPE_CODES.match(argument.replace(" ", "")):
        return kind, argument.replace(" ", "")
    raise UsageError(
        f"invalid decision {value!r}; use close, keep, ignore-evidence:<KEY>, or scope:<CODE,CODE>"
    )


@dataclass(frozen=True)
class DecisionEntry:
    key: str
    decision: str
    by: str
    at: date
    rationale: str
    fingerprint: str | None = None
    recorded_at: datetime | None = None

    @property
    def kind(self) -> str:
        return parse_decision(self.decision)[0]

    @property
    def argument(self) -> str | None:
        return parse_decision(self.decision)[1]

    def to_json(self) -> dict[str, object]:
        return {
            "at": self.at.isoformat(),
            "by": self.by,
            "decision": self.decision,
            "fingerprint": self.fingerprint,
            "key": self.key,
            "rationale": self.rationale,
            "recorded_at": format_datetime(self.recorded_at) if self.recorded_at else None,
        }


def entry_from_json(value: object, *, where: str) -> DecisionEntry:
    if not isinstance(value, dict):
        raise UsageError(f"{where}: each decision must be a JSON object")
    key = value.get("key")
    if not is_issue_key(key):
        raise UsageError(f"{where}: invalid key {key!r}")
    decision = str(value.get("decision", ""))
    try:
        parse_decision(decision)
    except UsageError as exc:
        raise UsageError(f"{where}: {exc}") from None
    at = parse_date(value.get("at"))
    if at is None:
        raise UsageError(f"{where}: 'at' must be a YYYY-MM-DD date")
    by = str(value.get("by", "")).strip()
    rationale = str(value.get("rationale", "")).strip()
    if not by or not rationale:
        raise UsageError(f"{where}: 'by' and 'rationale' are required")
    fingerprint = value.get("fingerprint")
    return DecisionEntry(
        key=key,
        decision=decision,
        by=by,
        at=at,
        rationale=rationale,
        fingerprint=str(fingerprint) if fingerprint else None,
        recorded_at=parse_datetime(value.get("recorded_at")),
    )


class Ledger:
    """Append-only decisions; the latest entry of each kind wins per escalation."""

    def __init__(self, entries: Sequence[DecisionEntry] = ()):
        self.entries = tuple(entries)

    def __len__(self) -> int:
        return len(self.entries)

    @classmethod
    def load(cls, path: Path | None) -> "Ledger":
        if path is None or not path.is_file():
            return cls()
        try:
            lines = path.read_text(encoding="utf-8-sig").splitlines()
        except OSError as exc:
            raise OperationalError(f"cannot read decision log {path}: {exc}") from exc
        entries = []
        for number, line in enumerate(lines, start=1):
            if not line.strip():
                continue
            try:
                value = json.loads(line)
            except json.JSONDecodeError as exc:
                raise UsageError(f"{path.name}:{number}: invalid JSON: {exc}") from exc
            entries.append(entry_from_json(value, where=f"{path.name}:{number}"))
        return cls(entries)

    def for_key(self, key: str) -> list[DecisionEntry]:
        return [entry for entry in self.entries if entry.key == key]

    def verdict_decision(self, key: str) -> DecisionEntry | None:
        matches = [entry for entry in self.for_key(key) if entry.kind in VERDICT_DECISIONS]
        return matches[-1] if matches else None

    def ignored_evidence(self, key: str) -> frozenset[str]:
        return frozenset(
            entry.argument for entry in self.for_key(key) if entry.kind == "ignore-evidence" and entry.argument
        )

    def scope_override(self, key: str) -> tuple[str, ...] | None:
        matches = [entry for entry in self.for_key(key) if entry.kind == "scope" and entry.argument]
        return tuple(matches[-1].argument.split(",")) if matches else None


def append_entry(path: Path, entry: DecisionEntry) -> None:
    line = stable_json_text(entry.to_json(), compact=True) + "\n"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a", encoding="utf-8", newline="\n") as stream:
            stream.write(line)
    except OSError as exc:
        raise OperationalError(f"cannot append to decision log {path}: {exc}") from exc


def evidence_fingerprint(fixes: Sequence[FixAssessment], evidence: Sequence[Evidence]) -> str:
    payload = {
        "evidence": sorted([item.key, item.status, item.state, item.gates] for item in evidence),
        "fixes": sorted(
            [fix.key, fix.status, fix.resolution or "", fix.version or "", bool(fix.version_released)]
            for fix in fixes
        ),
    }
    return digest_json(payload)


def is_stale(entry: DecisionEntry, fingerprint: str, newest_evidence: date | None) -> bool:
    if entry.fingerprint:
        return entry.fingerprint != fingerprint
    return newest_evidence is not None and newest_evidence > entry.at
