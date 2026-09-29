"""Site-code candidates, versions, and group hints from a Jira ticket saved as JSON."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterator

from .serialization import read_json

_CODE_TOKEN = re.compile(r"\b([A-Z]{3,6}(?:LABC?)?\d{2,6})\b")
_SITE_CODE = re.compile(r"^(?P<brand>[A-Z]+?)(?P<lab>LABC?)?(?P<number>\d+)$")
_LAB_PHRASE = re.compile(r"\b(?P<brand>[A-Za-z][A-Za-z'&]*(?:\s+[A-Za-z][A-Za-z'&]*){0,3}?)\s*Lab\s*#?\s*(?P<number>\d{2,6})\b", re.IGNORECASE)
_FE_VERSION = re.compile(r"\b(\d+\.\d+\.\d+\.\d+)\b")
_GROUP_WORDS = ("dining", "togo", "zmini", "ziosk", "pro", "uat", "ssp", "bar", "test")
_SKIPPED_KEYS = {"url", "browse_url", "self", "avatar_url", "account_id", "email", "id", "field_id", "Rank", "Global Rank"}


@dataclass(frozen=True)
class SiteCode:
    brand: str
    lab: bool
    number: int


def parse_site_code(code: str) -> SiteCode | None:
    match = _SITE_CODE.match(code.strip().upper())
    if not match:
        return None
    return SiteCode(match["brand"], bool(match["lab"]), int(match["number"]))


@dataclass
class SiteCandidate:
    brand: str
    lab: bool
    number: int
    evidence: list[dict[str, str]] = field(default_factory=list)

    @property
    def query(self) -> str:
        return f"{self.brand}LAB" if self.lab else f"{self.brand}{self.number:04d}"

    def matches(self, code: str) -> bool:
        parsed = parse_site_code(code)
        return parsed == SiteCode(self.brand, self.lab, self.number)

    def to_json(self) -> dict[str, Any]:
        return {"brand": self.brand, "lab": self.lab, "number": self.number, "query": self.query, "evidence": self.evidence[:5]}


@dataclass
class TicketFacts:
    key: str | None
    brand: str | None
    site_candidates: list[SiteCandidate]
    versions: list[str]
    group_hints: list[str]

    def to_json(self) -> dict[str, Any]:
        return {
            "key": self.key,
            "brand": self.brand,
            "site_candidates": [candidate.to_json() for candidate in self.site_candidates],
            "versions": self.versions,
            "group_hints": self.group_hints,
        }


def load_brands(plugin_root: Path) -> dict[str, str]:
    """Maps a lower-cased brand name or code to its JetStream site-code prefix."""

    document = read_json(plugin_root / "config" / "brands.json")
    return {name.lower(): brand["code"] for brand in document["brands"] for name in [brand["code"], *brand["names"]]}


def ticket_texts(document: Any, path: str = "") -> Iterator[tuple[str, str]]:
    if isinstance(document, str):
        yield path or "(root)", document
    elif isinstance(document, dict):
        for key, value in document.items():
            if key in _SKIPPED_KEYS:
                continue
            yield from ticket_texts(value, f"{path}.{key}" if path else key)
    elif isinstance(document, list):
        for index, value in enumerate(document):
            yield from ticket_texts(value, f"{path}[{index}]")


def _brand_value(document: dict[str, Any]) -> str | None:
    value = document.get("Brand & Franchise")
    if isinstance(value, dict):
        value = value.get("value")
    return value if isinstance(value, str) and value else None


def _brand_code(words: str, brands: dict[str, str]) -> str | None:
    lowered = " ".join(words.lower().split())
    if lowered in brands:
        return brands[lowered]
    for name, code in sorted(brands.items(), key=lambda item: -len(item[0])):
        if lowered.endswith(name):
            return code
    return None


def _version_priority(source: str) -> int:
    if source.startswith(("Customer Config Version", "versions", "fields.customfield_10300", "fields.versions")):
        return 0
    if source in ("summary", "description", "fields.summary", "fields.description"):
        return 1
    return 2


def ticket_facts(document: dict[str, Any], brands: dict[str, str]) -> TicketFacts:
    known_prefixes = set(brands.values())
    candidates: dict[SiteCode, SiteCandidate] = {}
    versions: dict[str, int] = {}
    hints: set[str] = set()

    def add(code: SiteCode, source: str, text: str) -> None:
        candidate = candidates.setdefault(code, SiteCandidate(code.brand, code.lab, code.number))
        candidate.evidence.append({"source": source, "text": text})

    for source, text in ticket_texts(document):
        for token in _CODE_TOKEN.findall(text):
            parsed = parse_site_code(token)
            if parsed and parsed.brand in known_prefixes:
                add(parsed, source, token)
        for match in _LAB_PHRASE.finditer(text):
            words = match["brand"]
            code = _brand_code(words, brands) or (words.upper() if words.upper() in known_prefixes else None)
            if code is None and words.upper().endswith("LAB"):
                code = _brand_code(words[:-3], brands)
            if code:
                add(SiteCode(code, True, int(match["number"])), source, match.group(0).strip())
        for version in _FE_VERSION.findall(text):
            if version.split(".")[0] in ("7", "8"):
                versions[version] = min(versions.get(version, 9), _version_priority(source))
        lowered = text.lower().replace("_", " ").replace("-", " ")
        hints.update(word for word in _GROUP_WORDS if re.search(rf"\b{word}\b", lowered))

    lab_numbers = {(code.brand, code.number) for code in candidates if code.lab}
    shorthand = [code for code in candidates if not code.lab and (code.brand, code.number) in lab_numbers]
    for code in shorthand:
        del candidates[code]
    first_seen = {version: index for index, version in enumerate(versions)}
    return TicketFacts(
        key=document.get("key") if isinstance(document.get("key"), str) else None,
        brand=_brand_value(document),
        site_candidates=sorted(candidates.values(), key=lambda c: (-len(c.evidence), c.brand, c.number)),
        versions=sorted(versions, key=lambda version: (versions[version], first_seen[version])),
        group_hints=sorted(hints),
    )


def rank_groups(groups: list[str], hints: list[str]) -> list[dict[str, Any]]:
    def words(name: str) -> set[str]:
        return {part.lower() for part in re.split(r"[_\W]+", name) if part}

    scored = [{"group": group, "score": len(words(group) & set(hints))} for group in groups]
    return sorted(scored, key=lambda item: -item["score"])


def suggested_group(ranked: list[dict[str, Any]]) -> str | None:
    if len(ranked) == 1:
        return ranked[0]["group"]
    if len(ranked) > 1 and ranked[0]["score"] > ranked[1]["score"]:
        return ranked[0]["group"]
    return None
