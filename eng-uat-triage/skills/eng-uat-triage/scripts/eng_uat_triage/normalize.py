"""Turn raw Jira REST v2 payloads into IssueRecords with UTC times."""

from __future__ import annotations

import re
from datetime import date, datetime, timedelta, timezone
from typing import Any, Mapping

from .config import Config
from .keys import is_issue_key, natural_key, project_of
from .models import CommentRef, IssueRecord, LinkRef, VersionRef

_JIRA_DATETIME = re.compile(
    r"^(\d{4})-(\d{2})-(\d{2})"
    r"(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,9})?)?)?"
    r"\s*(Z|[+-]\d{2}:?\d{2})?$"
)
_VERSION_NUMBERS = re.compile(r"\d+")
_CATEGORY = {
    "new": "todo",
    "to do": "todo",
    "undefined": "todo",
    "indeterminate": "in-progress",
    "in progress": "in-progress",
    "done": "done",
}


def parse_datetime(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value.strip():
        return None
    match = _JIRA_DATETIME.match(value.strip())
    if match is None:
        return None
    year, month, day, hour, minute, second, zone = match.groups()
    parsed = datetime(
        int(year), int(month), int(day), int(hour or 0), int(minute or 0), int(second or 0),
        tzinfo=timezone.utc,
    )
    if zone and zone != "Z":
        digits = zone[1:].replace(":", "")
        offset = timedelta(hours=int(digits[:2]), minutes=int(digits[2:4]))
        parsed = parsed.replace(tzinfo=timezone(offset if zone[0] == "+" else -offset))
    return parsed.astimezone(timezone.utc)


def parse_date(value: Any) -> date | None:
    if isinstance(value, str) and len(value.strip()) == 10:
        parsed = parse_datetime(value.strip())
        return parsed.date() if parsed else None
    parsed = parse_datetime(value)
    return parsed.date() if parsed else None


def status_category(status: Mapping[str, Any]) -> str:
    category = status.get("statusCategory") or {}
    for candidate in (category.get("key"), category.get("name")):
        if isinstance(candidate, str) and candidate.casefold() in _CATEGORY:
            return _CATEGORY[candidate.casefold()]
    return "unknown"


def _adf_text(node: Any) -> str:
    if isinstance(node, dict):
        if node.get("type") == "text":
            return str(node.get("text", ""))
        children = [_adf_text(child) for child in node.get("content", [])]
        separator = "\n" if node.get("type") in ("doc", "bulletList", "orderedList") else ""
        return separator.join(child for child in children if child)
    if isinstance(node, list):
        return "\n".join(_adf_text(child) for child in node)
    return ""


def text_of(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, str):
        return value
    if isinstance(value, bool):
        return "Yes" if value else "No"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return ", ".join(text for text in (text_of(item) for item in value) if text)
    if isinstance(value, dict):
        if value.get("type") == "doc":
            return _adf_text(value)
        for key in ("value", "name", "displayName"):
            if key in value:
                text = text_of(value[key])
                child = value.get("child")
                return f"{text} - {text_of(child)}" if child else text
    return ""


def version_sort_key(name: str) -> tuple[tuple[int, ...], str]:
    return (tuple(int(part) for part in _VERSION_NUMBERS.findall(name)), name)


def normalize_version(raw: Mapping[str, Any]) -> VersionRef:
    released = raw.get("released")
    return VersionRef(
        name=str(raw.get("name", "")).strip(),
        released=released if isinstance(released, bool) else None,
        release_date=parse_date(raw.get("releaseDate")),
        archived=bool(raw.get("archived", False)),
    )


def normalize_link(raw: Mapping[str, Any]) -> LinkRef | None:
    link_type = raw.get("type") or {}
    type_name = str(link_type.get("name", ""))
    if isinstance(raw.get("outwardIssue"), dict):
        other, direction = raw["outwardIssue"], "outward"
        phrase = str(link_type.get("outward") or type_name)
    elif isinstance(raw.get("inwardIssue"), dict):
        other, direction = raw["inwardIssue"], "inward"
        phrase = str(link_type.get("inward") or type_name)
    else:
        return None
    key = other.get("key")
    if not is_issue_key(key):
        return None
    fields = other.get("fields") or {}
    status = fields.get("status") or {}
    return LinkRef(
        key=key,
        type_name=type_name,
        direction=direction,
        phrase=phrase,
        status=status.get("name"),
        status_category=status_category(status) if status else None,
        summary=fields.get("summary"),
        issue_type=(fields.get("issuetype") or {}).get("name"),
    )


def normalize_comment(raw: Mapping[str, Any]) -> CommentRef:
    return CommentRef(
        author=text_of(raw.get("author")) or None,
        created=parse_datetime(raw.get("created")),
        body=text_of(raw.get("body")),
    )


def normalize_issue(
    raw: Mapping[str, Any],
    config: Config,
    *,
    comments: list[Mapping[str, Any]] | None = None,
    version_catalog: Mapping[str, VersionRef] | None = None,
) -> IssueRecord:
    key = str(raw["key"])
    fields = raw.get("fields") or {}
    status = fields.get("status") or {}
    issue_type = fields.get("issuetype") or {}
    links: dict[tuple[str, str, str], LinkRef] = {}
    for link_raw in fields.get("issuelinks") or []:
        link = normalize_link(link_raw)
        if link is not None and link.key != key:
            links.setdefault((link.key, link.type_name, link.direction), link)
    catalog = version_catalog or {}
    versions = {}
    for version_raw in fields.get("fixVersions") or []:
        version = normalize_version(version_raw)
        if version.name:
            versions[version.name] = catalog.get(version.name, version)
    raw_comments = comments if comments is not None else ((fields.get("comment") or {}).get("comments") or [])
    custom = {}
    for logical, field_id in config.escalation_fields.items():
        text = text_of(fields.get(field_id)).strip()
        if text:
            custom[logical] = text
    resolution = fields.get("resolution") or {}
    return IssueRecord(
        key=key,
        project=project_of(key),
        issue_type=str(issue_type.get("name", "")),
        is_subtask=bool(issue_type.get("subtask", False)),
        summary=str(fields.get("summary") or ""),
        status=str(status.get("name") or "Unknown"),
        status_id=str(status["id"]) if status.get("id") is not None else None,
        status_category=status_category(status),
        status_since=parse_datetime(fields.get("statuscategorychangedate")),
        resolution=resolution.get("name") if isinstance(resolution, dict) else None,
        resolved_at=parse_datetime(fields.get("resolutiondate")),
        created_at=parse_datetime(fields.get("created")),
        updated_at=parse_datetime(fields.get("updated")),
        assignee=text_of(fields.get("assignee")) or None,
        priority=text_of(fields.get("priority")) or None,
        fix_versions=tuple(sorted(versions.values(), key=lambda v: version_sort_key(v.name))),
        links=tuple(sorted(links.values(), key=lambda l: (natural_key(l.key), l.type_name, l.direction))),
        parent_key=(fields.get("parent") or {}).get("key"),
        subtask_keys=tuple(
            sorted(
                (task["key"] for task in fields.get("subtasks") or [] if is_issue_key(task.get("key"))),
                key=natural_key,
            )
        ),
        labels=tuple(sorted(str(label) for label in fields.get("labels") or [])),
        description=text_of(fields.get("description")),
        comments=tuple(
            sorted(
                (normalize_comment(comment) for comment in raw_comments),
                key=lambda c: (c.created or datetime.min.replace(tzinfo=timezone.utc), c.body),
            )
        ),
        fields=custom,
    )


def unreadable_issue(key: str) -> IssueRecord:
    return IssueRecord(
        key=key,
        project=project_of(key),
        issue_type="",
        is_subtask=False,
        summary="",
        status="Unreadable",
        status_id=None,
        status_category="unknown",
        status_since=None,
        resolution=None,
        resolved_at=None,
        created_at=None,
        updated_at=None,
        assignee=None,
        priority=None,
        fix_versions=(),
        links=(),
        parent_key=None,
        subtask_keys=(),
        labels=(),
        description="",
        comments=(),
        fields={},
        readable=False,
    )


def version_catalogs(snapshot: Mapping[str, Any]) -> dict[str, dict[str, VersionRef]]:
    catalogs: dict[str, dict[str, VersionRef]] = {}
    for project, versions in (snapshot.get("versions") or {}).items():
        catalogs[project] = {}
        for raw in versions:
            version = normalize_version(raw)
            if version.name:
                catalogs[project][version.name] = version
    return catalogs


def build_issue_index(snapshot: Mapping[str, Any], config: Config) -> dict[str, IssueRecord]:
    catalogs = version_catalogs(snapshot)
    comments = snapshot.get("comments") or {}
    index: dict[str, IssueRecord] = {}
    for key in sorted(snapshot.get("issues") or {}, key=natural_key):
        raw = snapshot["issues"][key]
        index[key] = normalize_issue(
            raw,
            config,
            comments=comments.get(key),
            version_catalog=catalogs.get(project_of(key)),
        )
    for key in snapshot.get("unreadable") or []:
        index.setdefault(key, unreadable_issue(key))
    return index
