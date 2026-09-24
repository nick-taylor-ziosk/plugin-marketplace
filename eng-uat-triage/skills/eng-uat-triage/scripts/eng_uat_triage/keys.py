"""Strict issue-key and build-version matching plus JQL escaping."""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Iterable, Sequence

from .errors import UsageError

_KEY_BODY = r"[A-Z][A-Z0-9]{0,9}-[1-9]\d*"
_KEY_FULL = re.compile(rf"^{_KEY_BODY}$")
_KEY_IN_TEXT = re.compile(rf"(?<![A-Za-z0-9])({_KEY_BODY})(?!\d)")
_PROJECT_FULL = re.compile(r"^[A-Z][A-Z0-9]{0,9}$")
_VERSION_CORE = re.compile(r"\d+(?:\.\d+)+")
_JQL_UNSAFE = re.compile(r'["\\\r\n]')
_PRODUCT_GAP = r"[^\n]{0,12}?"


def is_issue_key(value: object) -> bool:
    return isinstance(value, str) and _KEY_FULL.match(value) is not None


def is_project_key(value: object) -> bool:
    return isinstance(value, str) and _PROJECT_FULL.match(value) is not None


def project_of(key: str) -> str:
    return key.rsplit("-", 1)[0]


def natural_key(key: str) -> tuple[str, int, str]:
    project, _, number = key.rpartition("-")
    if project and number.isdigit():
        return (project, int(number), "")
    return ("~", 0, key)


def sort_keys(keys: Iterable[str]) -> list[str]:
    return sorted(set(keys), key=natural_key)


def find_keys(text: str) -> list[str]:
    if not text:
        return []
    return sort_keys(match.group(1) for match in _KEY_IN_TEXT.finditer(text))


def key_pattern(key: str) -> re.Pattern[str]:
    if not is_issue_key(key):
        raise UsageError(f"not an issue key: {key!r}")
    return re.compile(rf"(?<![A-Za-z0-9]){re.escape(key)}(?!\d)")


def mentions_key(text: str, key: str) -> bool:
    return bool(text) and key_pattern(key).search(text) is not None


@dataclass(frozen=True)
class VersionMatcher:
    """Boundary-safe matcher for one build version name."""

    name: str
    core: str | None
    product: str | None
    pattern: re.Pattern[str] | None

    @property
    def enabled(self) -> bool:
        return self.pattern is not None

    def search(self, text: str) -> bool:
        return self.pattern is not None and bool(text) and self.pattern.search(text) is not None


def version_matcher(name: str, product_hints: Sequence[str] = ()) -> VersionMatcher:
    core_match = _VERSION_CORE.search(name or "")
    if core_match is None:
        return VersionMatcher(name=name, core=None, product=None, pattern=None)
    core = core_match.group(0)
    head = re.sub(r"(?:^|[\s_\-:]+)[vV]$", "", name[: core_match.start()])
    product = head.strip(" _-:") or None
    core_regex = rf"(?<![0-9.]){re.escape(core)}(?!\.?\d)"
    if core.count(".") >= 2:
        return VersionMatcher(name=name, core=core, product=product, pattern=re.compile(core_regex))
    products = [token for token in [product, *product_hints] if token]
    if not products:
        return VersionMatcher(name=name, core=core, product=None, pattern=None)
    alternatives = "|".join(re.escape(token) for token in dict.fromkeys(products))
    pattern = re.compile(rf"(?i:(?<![A-Za-z0-9])(?:{alternatives})){_PRODUCT_GAP}{core_regex}")
    return VersionMatcher(name=name, core=core, product=product, pattern=pattern)


def jql_text_phrase(term: str) -> str:
    if not term or _JQL_UNSAFE.search(term):
        raise UsageError(f"unsafe JQL text term: {term!r}")
    return f'text ~ "\\"{term}\\""'


def jql_key_list(keys: Iterable[str]) -> str:
    ordered = sort_keys(keys)
    for key in ordered:
        if not is_issue_key(key):
            raise UsageError(f"not an issue key: {key!r}")
    if not ordered:
        raise UsageError("empty key list")
    return ", ".join(ordered)


def jql_project_list(projects: Iterable[str]) -> str:
    ordered = sorted(set(projects))
    for project in ordered:
        if not is_project_key(project):
            raise UsageError(f"not a project key: {project!r}")
    if not ordered:
        raise UsageError("empty project list")
    return ", ".join(ordered)


def jql_or(clauses: Sequence[str]) -> str:
    if not clauses:
        raise UsageError("empty OR clause list")
    return "(" + " OR ".join(clauses) + ")"


def parse_key_list(raw: str) -> list[str]:
    keys = [part.strip().upper() for part in re.split(r"[\s,]+", raw or "") if part.strip()]
    invalid = [key for key in keys if not is_issue_key(key)]
    if invalid:
        raise UsageError(f"invalid issue keys: {', '.join(invalid)}")
    if not keys:
        raise UsageError("--keys needs at least one issue key")
    return sort_keys(keys)


def batched(items: Sequence[str], size: int) -> list[list[str]]:
    if size < 1:
        raise UsageError("batch size must be positive")
    return [list(items[index : index + size]) for index in range(0, len(items), size)]
