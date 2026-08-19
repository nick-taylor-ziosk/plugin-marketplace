"""Exact class-line Cobertura inventory and explicit path mapping."""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

from .errors import InputError
from .serialization import is_canonical_relative_path, path_in_scope


LocatorKey = tuple[str, str, int]
_DRIVE_ABSOLUTE = re.compile(r"^[A-Za-z]:/")
_COUNT_SUFFIX = re.compile(r"\(\s*([0-9]+)\s*/\s*([0-9]+)\s*\)\s*$")


@dataclass(frozen=True, order=True)
class InventoryDiagnostic:
    severity: str
    code: str
    message: str
    locator: LocatorKey | None = None


@dataclass(frozen=True)
class LineRecord:
    hits: int | None
    raw_condition_coverage: str | None
    covered: int | None
    total: int | None
    nested_conditions: tuple[tuple[str | None, str | None, str | None], ...]
    is_branch: bool
    malformed_reason: str | None
    xml_filename: str

    def observation_signature(self) -> tuple[Any, ...]:
        # xml_filename is deliberately excluded: two class records that map to the
        # same physical line are duplicates based on their observations.
        return (
            self.hits,
            self.raw_condition_coverage,
            self.covered,
            self.total,
            self.nested_conditions,
            self.is_branch,
            self.malformed_reason,
        )


def _conflict_summary(record: LineRecord) -> str:
    nested = ",".join(
        f"({number!r},{kind!r},{coverage!r})"
        for number, kind, coverage in record.nested_conditions
    )
    return (
        f"hits={record.hits!r}, condition-coverage="
        f"{record.raw_condition_coverage!r}, covered={record.covered!r}, "
        f"total={record.total!r}, nested=[{nested}], "
        f"malformed={record.malformed_reason!r}"
    )


@dataclass
class InventoryEntry:
    locator: LocatorKey
    status: str
    occurrences: int
    record: LineRecord | None
    diagnostic_keys: list[InventoryDiagnostic] = field(default_factory=list)

    @property
    def usable_for_inventory(self) -> bool:
        return self.status == "canonical" and self.record is not None


@dataclass
class CoberturaInventory:
    entries: dict[LocatorKey, InventoryEntry]
    diagnostics: list[InventoryDiagnostic]
    incomplete_without_locator: bool
    scope_repository_id: str
    scope_root: str

    def scoped_entries(self) -> dict[LocatorKey, InventoryEntry]:
        return {
            locator: entry
            for locator, entry in self.entries.items()
            if locator[0] == self.scope_repository_id
            and path_in_scope(locator[1], self.scope_root)
        }

    def scoped_problem_diagnostics(self) -> list[InventoryDiagnostic]:
        diagnostics = [
            diagnostic
            for diagnostic in self.diagnostics
            if diagnostic.locator is None
            or (
                diagnostic.locator[0] == self.scope_repository_id
                and path_in_scope(diagnostic.locator[1], self.scope_root)
            )
        ]
        return sorted(set(diagnostics))

    @property
    def scope_complete(self) -> bool:
        if self.incomplete_without_locator:
            return False
        return all(
            entry.usable_for_inventory for entry in self.scoped_entries().values()
        )


def _local_name(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def _direct_children(element: ET.Element, name: str) -> Iterable[ET.Element]:
    return (child for child in list(element) if _local_name(child.tag) == name)


def _normalize_xml_path(value: str) -> str:
    return value.replace("\\", "/")


def _is_absolute_xml_path(value: str) -> bool:
    return value.startswith("/") or bool(_DRIVE_ABSOLUTE.match(value))


def _valid_candidate(candidate: str) -> bool:
    return is_canonical_relative_path(candidate)


@dataclass(frozen=True)
class _MappingResult:
    locator_prefix: tuple[str, str]
    mapping_id: str


def _candidate_paths(filename: str, sources: list[str]) -> tuple[list[str], str | None]:
    normalized = _normalize_xml_path(filename)
    if not _is_absolute_xml_path(normalized):
        if _valid_candidate(normalized):
            return [normalized], None
        return [], "relative class filename contains an empty, dot, or traversal segment"

    candidates: set[str] = set()
    for source in sorted(set(_normalize_xml_path(item) for item in sources if item)):
        if not _is_absolute_xml_path(source):
            continue
        ancestor = source.rstrip("/")
        if not ancestor:
            prefix = "/"
        else:
            prefix = ancestor + "/"
        if normalized.startswith(prefix):
            candidate = normalized[len(prefix) :]
            if _valid_candidate(candidate):
                candidates.add(candidate)
    if not candidates:
        return [], "absolute class filename has no exact XML source ancestor"
    if len(candidates) > 1:
        return sorted(candidates), "absolute class filename has multiple XML source candidates"
    return sorted(candidates), None


def _apply_mapping(
    candidate: str,
    mappings: list[dict[str, Any]],
) -> tuple[list[tuple[str, str, str]], str | None]:
    results: list[tuple[str, str, str]] = []
    for mapping in mappings:
        prefix = mapping["coberturaPrefix"]
        if prefix == ".":
            remainder = candidate
        elif candidate == prefix:
            remainder = ""
        elif candidate.startswith(prefix + "/"):
            remainder = candidate[len(prefix) + 1 :]
        else:
            continue

        repository_prefix = mapping["repositoryPrefix"]
        pieces = []
        if repository_prefix != ".":
            pieces.append(repository_prefix)
        if remainder:
            pieces.append(remainder)
        mapped_file = "/".join(pieces)
        if not _valid_candidate(mapped_file):
            continue
        results.append((mapping["repositoryId"], mapped_file, mapping["id"]))

    if not results:
        return [], "no declared path mapping applies"
    if len(results) != 1:
        return sorted(results), "multiple declared path mappings apply"
    return results, None


def _parse_nonnegative_integer(value: str | None) -> int | None:
    if value is None or re.fullmatch(r"[0-9]+", value) is None:
        return None
    return int(value)


def _parse_line(line: ET.Element, filename: str) -> LineRecord:
    hits = _parse_nonnegative_integer(line.get("hits"))
    raw = line.get("condition-coverage")
    is_branch = line.get("branch", "").lower() == "true" or raw is not None
    covered: int | None = None
    total: int | None = None
    malformed: str | None = None

    if hits is None:
        malformed = "line hits is missing or is not a nonnegative integer"

    if is_branch:
        match = _COUNT_SUFFIX.search(raw or "")
        if match is None:
            malformed = malformed or "condition-coverage lacks an exact (covered/total) suffix"
        else:
            covered = int(match.group(1))
            total = int(match.group(2))
            if total <= 0:
                malformed = malformed or "condition total must be greater than zero"
            elif covered > total:
                malformed = malformed or "condition covered count exceeds total"
            if malformed is not None:
                covered = None
                total = None

    nested: list[tuple[str | None, str | None, str | None]] = []
    for conditions in _direct_children(line, "conditions"):
        for condition in _direct_children(conditions, "condition"):
            nested.append(
                (
                    condition.get("number"),
                    condition.get("type"),
                    condition.get("coverage"),
                )
            )
    nested.sort(key=lambda item: tuple("" if part is None else part for part in item))

    return LineRecord(
        hits=hits,
        raw_condition_coverage=raw,
        covered=covered,
        total=total,
        nested_conditions=tuple(nested),
        is_branch=is_branch,
        malformed_reason=malformed,
        xml_filename=filename,
    )


def parse_cobertura(
    path: Path,
    manifest: dict[str, Any],
) -> CoberturaInventory:
    try:
        root = ET.parse(path).getroot()
    except OSError as exc:
        raise InputError(f"cannot read Cobertura XML {path}: {exc}") from exc
    except ET.ParseError as exc:
        raise InputError(f"{path} is not valid Cobertura XML: {exc}") from exc

    sources: list[str] = []
    for sources_element in _direct_children(root, "sources"):
        for element in _direct_children(sources_element, "source"):
            if element.text:
                sources.append(element.text.strip())

    mappings = sorted(manifest["pathMappings"], key=lambda item: item["id"])
    grouped: dict[LocatorKey, list[LineRecord]] = {}
    collisions: dict[LocatorKey, int] = {}
    diagnostics: list[InventoryDiagnostic] = []
    incomplete_without_locator = False

    classes = [
        element for element in root.iter() if _local_name(element.tag) == "class"
    ]
    classes.sort(key=lambda element: element.get("filename", ""))

    for class_element in classes:
        filename = class_element.get("filename")
        if not filename:
            diagnostics.append(
                InventoryDiagnostic(
                    "error",
                    "CLASS_FILENAME_MISSING",
                    "Cobertura class has no filename",
                    None,
                )
            )
            incomplete_without_locator = True
            continue

        candidates, candidate_error = _candidate_paths(filename, sources)
        mapping_results: list[tuple[str, str, str]] = []
        mapping_errors: list[str] = []
        for candidate in candidates:
            candidate_results, mapping_error = _apply_mapping(candidate, mappings)
            mapping_results.extend(candidate_results)
            if mapping_error:
                mapping_errors.append(mapping_error)

        # Multiple source candidates or mappings are ambiguous even when they happen
        # to yield the same locator.
        ambiguous = candidate_error is not None or len(mapping_results) != 1
        if not mapping_results:
            reason = candidate_error or (mapping_errors[0] if mapping_errors else "path mapping failed")
            diagnostics.append(
                InventoryDiagnostic(
                    "error",
                    "PATH_MAPPING_FAILED",
                    f"a Cobertura class filename could not be mapped: {reason}",
                    None,
                )
            )
            incomplete_without_locator = True
            continue

        lines_containers = list(_direct_children(class_element, "lines"))
        for lines_element in lines_containers:
            line_elements = list(_direct_children(lines_element, "line"))
            line_elements.sort(key=lambda item: item.get("number", ""))
            for line_element in line_elements:
                number = _parse_nonnegative_integer(line_element.get("number"))
                if number is None or number < 1:
                    diagnostics.append(
                        InventoryDiagnostic(
                            "error",
                            "LINE_NUMBER_MALFORMED",
                            "a class-level Cobertura line has a missing or invalid line number",
                            None,
                        )
                    )
                    incomplete_without_locator = True
                    continue
                record = _parse_line(line_element, filename)
                unique_locations = sorted(
                    set((repository_id, mapped_file, number) for repository_id, mapped_file, _ in mapping_results)
                )
                if ambiguous:
                    for locator in unique_locations:
                        collisions[locator] = collisions.get(locator, 0) + 1
                    diagnostics.append(
                        InventoryDiagnostic(
                            "error",
                            "PATH_MAPPING_COLLISION",
                            "a Cobertura class filename maps ambiguously",
                            unique_locations[0] if len(unique_locations) == 1 else None,
                        )
                    )
                    if len(unique_locations) != 1:
                        incomplete_without_locator = True
                    continue
                locator = unique_locations[0]
                grouped.setdefault(locator, []).append(record)

    entries: dict[LocatorKey, InventoryEntry] = {}
    for locator in sorted(set(grouped) | set(collisions)):
        records = grouped.get(locator, [])
        collision_count = collisions.get(locator, 0)
        entry_diagnostics: list[InventoryDiagnostic] = []
        if collision_count:
            diagnostic = InventoryDiagnostic(
                "error",
                "PATH_MAPPING_COLLISION",
                "one or more Cobertura records have ambiguous path mappings",
                locator,
            )
            diagnostics.append(diagnostic)
            entry_diagnostics.append(diagnostic)
            entries[locator] = InventoryEntry(
                locator=locator,
                status="mapping-collision",
                occurrences=max(1, collision_count + len(records)),
                record=None,
                diagnostic_keys=entry_diagnostics,
            )
            continue

        signatures = {record.observation_signature() for record in records}
        if len(signatures) > 1:
            conflicting_values = "; ".join(
                sorted({_conflict_summary(record) for record in records})
            )
            diagnostic = InventoryDiagnostic(
                "error",
                "CONFLICTING_DUPLICATE",
                f"{len(records)} class-level records disagree: {conflicting_values}",
                locator,
            )
            diagnostics.append(diagnostic)
            entry_diagnostics.append(diagnostic)
            entries[locator] = InventoryEntry(
                locator=locator,
                status="conflicting-duplicate",
                occurrences=len(records),
                record=None,
                diagnostic_keys=entry_diagnostics,
            )
            continue

        record = records[0]
        if len(records) > 1:
            diagnostic = InventoryDiagnostic(
                "info",
                "IDENTICAL_DUPLICATE",
                f"{len(records)} equivalent class-level records were counted once",
                locator,
            )
            diagnostics.append(diagnostic)
            entry_diagnostics.append(diagnostic)
        if record.malformed_reason is not None:
            diagnostic = InventoryDiagnostic(
                "error",
                "MALFORMED_OBSERVATION",
                record.malformed_reason,
                locator,
            )
            diagnostics.append(diagnostic)
            entry_diagnostics.append(diagnostic)
            status = "malformed"
        else:
            status = "canonical"
        entries[locator] = InventoryEntry(
            locator=locator,
            status=status,
            occurrences=len(records),
            record=record,
            diagnostic_keys=entry_diagnostics,
        )

    scope = manifest["scope"]
    return CoberturaInventory(
        entries=entries,
        diagnostics=sorted(set(diagnostics)),
        incomplete_without_locator=incomplete_without_locator,
        scope_repository_id=scope["repositoryId"],
        scope_root=scope["root"],
    )

