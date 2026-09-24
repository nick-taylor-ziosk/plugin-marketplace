from __future__ import annotations

import copy
import json
import re
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable, Mapping

TEST_ROOT = Path(__file__).resolve().parent
PLUGIN_ROOT = TEST_ROOT.parent
SCRIPTS_ROOT = PLUGIN_ROOT / "skills" / "eng-uat-triage" / "scripts"
CLI = SCRIPTS_ROOT / "audit_pipeline.py"
GOLDEN_DIR = TEST_ROOT / "fixtures" / "golden-2026-09-23"
AS_OF_TEXT = "2026-09-23T19:00:00Z"
AS_OF = datetime(2026, 9, 23, 19, 0, 0, tzinfo=timezone.utc)
SITE = "example"

if str(SCRIPTS_ROOT) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_ROOT))

from eng_uat_triage.config import load_config  # noqa: E402
from eng_uat_triage.jira_client import TransportResponse  # noqa: E402
from eng_uat_triage.ladder import ClassifyOptions, classify_snapshot  # noqa: E402
from eng_uat_triage.ledger import Ledger  # noqa: E402
from eng_uat_triage.models import RunInfo  # noqa: E402
from eng_uat_triage.render.report_json import build_report, report_document  # noqa: E402
from eng_uat_triage.snapshot import captured_at, snapshot_digest  # noqa: E402

CATEGORY_KEYS = {"todo": "new", "in-progress": "indeterminate", "done": "done"}
LINK_TYPES = {
    "Relates": ("relates to", "relates to"),
    "Blocks": ("blocks", "is blocked by"),
    "Cloners": ("clones", "is cloned by"),
    "Polaris issue link": ("implements", "is implemented by"),
    "Problem/Incident": ("causes", "is caused by"),
    "Post-Incident Reviews": ("reviews", "is reviewed by"),
}
STATUS_CATEGORY = {
    "To Do": "todo",
    "Backlog": "todo",
    "Open": "todo",
    "Awaiting Dev Approval": "todo",
    "Blocked": "in-progress",
    "In Progress": "in-progress",
    "In Code Review": "in-progress",
    "Ready for Test": "in-progress",
    "In Testing": "in-progress",
    "Awaiting QA Approval": "in-progress",
    "Ready For Final Build": "in-progress",
    "Pending": "in-progress",
    "In Triage": "todo",
    "Send To Development": "in-progress",
    "Ready For Regression": "in-progress",
    "Ready for Deployment": "in-progress",
    "Waiting for customer": "in-progress",
    "Reopened": "todo",
    "Closed": "done",
    "Done": "done",
    "Rejected": "done",
    "Canceled": "done",
    "Deployed": "done",
}
STATUS_IDS = {"Send To Development": "14026", "Ready For Regression": "14056"}


def jira_time(value: str | None) -> str | None:
    if value is None:
        return None
    if len(value) == 10:
        value += "T15:00:00Z"
    return value.replace("Z", ".000+0000")


def status(name: str, category: str | None = None) -> dict[str, Any]:
    resolved = category or STATUS_CATEGORY.get(name, "in-progress")
    payload: dict[str, Any] = {"name": name, "statusCategory": {"key": CATEGORY_KEYS[resolved]}}
    if name in STATUS_IDS:
        payload["id"] = STATUS_IDS[name]
    return payload


def version(name: str, released: bool | None, release_date: str | None = None) -> dict[str, Any]:
    return {"archived": False, "name": name, "releaseDate": release_date, "released": released}


@dataclass
class IssueSpec:
    key: str
    summary: str
    issue_type: str = "Bug"
    status: str = "Backlog"
    category: str | None = None
    resolution: str | None = None
    resolved: str | None = None
    created: str = "2026-08-01"
    updated: str | None = None
    status_since: str | None = None
    assignee: str | None = None
    priority: str | None = "Major"
    fix_versions: tuple[dict[str, Any], ...] = ()
    parent: str | None = None
    subtasks: tuple[str, ...] = ()
    labels: tuple[str, ...] = ()
    description: str = ""
    custom: dict[str, Any] = field(default_factory=dict)
    subtask: bool = False


class SnapshotBuilder:
    """Builds snapshot.v1 documents with links mirrored onto both endpoints."""

    def __init__(self, *, captured: str = AS_OF_TEXT, site: str | None = SITE, source: str = "fixture"):
        self.captured = captured
        self.site = site
        self.source = source
        self.specs: dict[str, IssueSpec] = {}
        self.links: list[tuple[str, str, str]] = []
        self.stub_links: list[tuple[str, str, str, dict[str, Any]]] = []
        self.queries: list[dict[str, Any]] = []
        self.versions: dict[str, list[dict[str, Any]]] = {}
        self.comments: dict[str, list[dict[str, Any]]] = {}
        self.unreadable: list[str] = []

    def add(self, spec: IssueSpec) -> "SnapshotBuilder":
        self.specs[spec.key] = spec
        return self

    def issue(self, key: str, summary: str, **kwargs: Any) -> "SnapshotBuilder":
        return self.add(IssueSpec(key=key, summary=summary, **kwargs))

    def link(self, source: str, link_type: str, target: str) -> "SnapshotBuilder":
        self.links.append((source, link_type, target))
        return self

    def stub_link(
        self,
        source: str,
        link_type: str,
        target: str,
        *,
        direction: str = "inward",
        status_name: str = "In Progress",
        summary: str = "",
        issue_type: str = "Bug",
    ) -> "SnapshotBuilder":
        stub = {"key": target, "fields": {"issuetype": {"name": issue_type}, "status": status(status_name), "summary": summary}}
        self.stub_links.append((source, link_type, direction, stub))
        return self

    def query(self, query_id: str, keys: Iterable[str], *, purpose: str = "fixture", jql: str | None = None) -> "SnapshotBuilder":
        self.queries.append(
            {
                "complete": True,
                "id": query_id,
                "jql": jql,
                "keys": sorted(set(keys), key=_natural),
                "pages": 1,
                "purpose": purpose,
                "unconfirmed": [],
            }
        )
        return self

    def version_list(self, project: str, *versions: dict[str, Any]) -> "SnapshotBuilder":
        self.versions[project] = list(versions)
        return self

    def comment(self, key: str, created: str, body: str, author: str = "Engineer A") -> "SnapshotBuilder":
        self.comments.setdefault(key, []).append(
            {"author": {"displayName": author}, "body": body, "created": jira_time(created)}
        )
        return self

    def _stub(self, key: str) -> dict[str, Any]:
        spec = self.specs.get(key)
        if spec is None:
            return {"key": key, "fields": {}}
        return {
            "key": key,
            "fields": {
                "issuetype": {"name": spec.issue_type},
                "status": status(spec.status, spec.category),
                "summary": spec.summary,
            },
        }

    def _raw(self, spec: IssueSpec) -> dict[str, Any]:
        link_list: list[dict[str, Any]] = []
        for source, link_type, target in self.links:
            outward, inward = LINK_TYPES[link_type]
            kind = {"inward": inward, "name": link_type, "outward": outward}
            if source == spec.key:
                link_list.append({"outwardIssue": self._stub(target), "type": kind})
            if target == spec.key:
                link_list.append({"inwardIssue": self._stub(source), "type": kind})
        for source, link_type, direction, stub in self.stub_links:
            if source == spec.key:
                outward, inward = LINK_TYPES[link_type]
                side = "inwardIssue" if direction == "inward" else "outwardIssue"
                link_list.append({side: copy.deepcopy(stub), "type": {"inward": inward, "name": link_type, "outward": outward}})
        fields: dict[str, Any] = {
            "assignee": {"displayName": spec.assignee} if spec.assignee else None,
            "created": jira_time(spec.created),
            "description": spec.description,
            "fixVersions": [copy.deepcopy(v) for v in spec.fix_versions],
            "issuelinks": link_list,
            "issuetype": {"name": spec.issue_type, "subtask": spec.subtask},
            "labels": list(spec.labels),
            "priority": {"name": spec.priority} if spec.priority else None,
            "resolution": {"name": spec.resolution} if spec.resolution else None,
            "resolutiondate": jira_time(spec.resolved),
            "status": status(spec.status, spec.category),
            "statuscategorychangedate": jira_time(spec.status_since or spec.updated or spec.created),
            "subtasks": [{"key": key} for key in spec.subtasks],
            "summary": spec.summary,
            "updated": jira_time(spec.updated or spec.resolved or spec.created),
        }
        if spec.parent:
            fields["parent"] = {"key": spec.parent}
        fields.update(copy.deepcopy(spec.custom))
        return {"fields": fields, "key": spec.key}

    def build(self) -> dict[str, Any]:
        return {
            "captured_at": self.captured,
            "catalog": {"missing_fields": [], "unmapped_statuses": []},
            "comments": copy.deepcopy(self.comments),
            "complete": True,
            "issues": {key: self._raw(spec) for key, spec in sorted(self.specs.items(), key=lambda item: _natural(item[0]))},
            "queries": copy.deepcopy(self.queries),
            "redacted": True,
            "schema_version": 1,
            "site": self.site,
            "source": self.source,
            "unreadable": sorted(self.unreadable, key=_natural),
            "versions": copy.deepcopy(self.versions),
        }


def _natural(key: str) -> tuple[str, int]:
    project, _, number = key.rpartition("-")
    return (project, int(number)) if number.isdigit() else (key, 0)


def custom_fields(*, brand: str | None = None, sites: str | None = None, progress: str | None = None,
                  progress_updated: str | None = None, uat_required: str | None = "No") -> dict[str, Any]:
    fields: dict[str, Any] = {}
    if brand:
        fields["customfield_10801"] = {"value": brand}
    if sites:
        fields["customfield_13215"] = sites
    if progress:
        fields["customfield_13775"] = progress
    if progress_updated:
        fields["customfield_13777"] = jira_time(progress_updated)
    if uat_required:
        fields["customfield_13117"] = {"value": uat_required}
    return fields


def config(overrides: dict[str, Any] | None = None):
    return load_config(PLUGIN_ROOT, None, overrides)


DONE_STATUSES = {"Closed", "Done", "Rejected", "Canceled", "Deployed"}


def chain_builder(
    *,
    escalation: str = "ENG-1",
    summary: str = "Tables do not swap",
    escalation_status: str = "Send To Development",
    sites: str | None = "DEAPP9868",
    brand: str | None = "Applebee's",
    fix: str = "FE-1",
    fix_status: str = "Closed",
    fix_resolution: str | None = "Fixed",
    fix_resolved: str = "2026-09-01",
    fix_versions: tuple[dict[str, Any], ...] = (version("7.2.32.66", True, "2026-08-31"),),
    qa: tuple[str, str | None] | None = ("Closed", "Fixed"),
    crm: tuple[str, str | None] | None = ("Done", "Done"),
    crm_summary: str = "DEAPP - Deploy FE Build 7.2.32.66",
) -> SnapshotBuilder:
    """A fully linked, structured escalation chain that tests mutate one piece at a time."""

    builder = SnapshotBuilder()
    builder.issue(
        escalation,
        summary,
        status=escalation_status,
        created="2026-08-01",
        updated="2026-09-02",
        assignee="Support Lead A",
        custom=custom_fields(brand=brand, sites=sites),
    )
    fix_done = fix_status in DONE_STATUSES
    builder.issue(
        fix,
        "Shared fix",
        status=fix_status,
        resolution=fix_resolution if fix_done else None,
        resolved=fix_resolved if fix_done else None,
        created="2026-08-02",
        updated=fix_resolved if fix_done else "2026-09-01",
        assignee="Developer A",
        fix_versions=fix_versions,
    )
    builder.link(escalation, "Relates", fix)
    if qa is not None:
        builder.issue(
            "QA-1",
            f"DEAPP - Regression Testing for {fix}",
            issue_type="Regression Test",
            status=qa[0],
            resolution=qa[1],
            resolved="2026-09-03" if qa[0] in DONE_STATUSES else None,
            created="2026-09-02",
            updated="2026-09-15",
            assignee="QA Engineer A",
        )
        builder.link(escalation, "Relates", "QA-1")
    if crm is not None:
        builder.issue(
            "CRM-1",
            crm_summary,
            issue_type="CRM Intake",
            status=crm[0],
            resolution=crm[1],
            resolved="2026-09-05" if crm[0] in DONE_STATUSES else None,
            created="2026-09-04",
            updated="2026-09-15",
            assignee="Release Coordinator A",
        )
        builder.link(escalation, "Relates", "CRM-1")
    return builder


def finalize(
    builder: SnapshotBuilder,
    *,
    escalations: Iterable[str] | None = None,
    delivery: Iterable[str] | None = None,
    q6: Iterable[str] = (),
    q7: Iterable[str] = (),
) -> dict[str, Any]:
    specs = builder.specs
    if escalations is None:
        escalations = [
            key for key, spec in specs.items()
            if key.split("-")[0] in ("ENG", "UAT") and spec.status not in DONE_STATUSES
        ]
    if delivery is None:
        delivery = [key for key in specs if key.split("-")[0] in ("QA", "CRM", "IM")]
    builder.query("Q1", escalations, purpose="open escalations")
    builder.query("Q5", delivery, purpose="delivery index")
    if q6:
        builder.query("Q6.1", q6, purpose="key text")
    if q7:
        builder.query("Q7.1", q7, purpose="track 1 bugs")
    return builder.build()


def run_info(snapshot: Mapping[str, Any], cfg, ledger: Ledger, *, run_id: str = "test-run") -> RunInfo:
    return RunInfo(
        run_id=run_id,
        as_of=AS_OF,
        tool_version="0.1.0",
        config_digest=cfg.digest,
        overlays=cfg.overlays,
        snapshot_captured_at=captured_at(snapshot),
        snapshot_source=str(snapshot["source"]),
        snapshot_digest=snapshot_digest(snapshot),
        site=snapshot.get("site"),
        ledger_entries=len(ledger),
        include_pre_dev=False,
        keys=(),
    )


def classify(snapshot: Mapping[str, Any], *, ledger: Ledger | None = None, cfg=None, as_of: datetime = AS_OF,
             include_pre_dev: bool = False, keys: tuple[str, ...] = ()):
    cfg = cfg or config()
    return classify_snapshot(
        snapshot,
        cfg,
        ledger=ledger or Ledger(),
        options=ClassifyOptions(as_of=as_of, include_pre_dev=include_pre_dev, keys=keys),
    )


def document(snapshot: Mapping[str, Any], *, ledger: Ledger | None = None, cfg=None) -> dict[str, Any]:
    cfg = cfg or config()
    ledger = ledger or Ledger()
    result = classify(snapshot, ledger=ledger, cfg=cfg)
    return report_document(build_report(result, run=run_info(snapshot, cfg, ledger), config=cfg))


def verdict(result, key: str):
    for item in [*result.verdicts, *result.umbrellas]:
        if item.key == key:
            return item
    raise AssertionError(f"no verdict for {key}")


def load_golden_snapshot() -> dict[str, Any]:
    return json.loads((GOLDEN_DIR / "snapshot.json").read_text(encoding="utf-8"))


def golden_ledger() -> Ledger:
    return Ledger.load(GOLDEN_DIR / "decisions.jsonl")


@dataclass
class ScriptedCall:
    method: str
    url: str
    body: Any


class FakeTransport:
    """Returns scripted responses in order and records every request."""

    def __init__(self, responses: Iterable[Any]):
        self.responses = list(responses)
        self.calls: list[ScriptedCall] = []
        self.headers: list[Mapping[str, str]] = []

    def send(self, method: str, url: str, headers: Mapping[str, str], body: bytes | None, timeout: float) -> TransportResponse:
        self.calls.append(ScriptedCall(method, url, json.loads(body) if body else None))
        self.headers.append(dict(headers))
        if not self.responses:
            raise AssertionError(f"unexpected request {method} {url}")
        response = self.responses.pop(0)
        if isinstance(response, Exception):
            raise response
        return response


def ok(payload: Any, headers: Mapping[str, str] | None = None) -> TransportResponse:
    return TransportResponse(200, dict(headers or {}), json.dumps(payload).encode("utf-8"))


def http(status_code: int, payload: Any = None, headers: Mapping[str, str] | None = None) -> TransportResponse:
    body = json.dumps(payload).encode("utf-8") if payload is not None else b""
    return TransportResponse(status_code, dict(headers or {}), body)


_TEXT_TERM = re.compile(r'text ~ "\\"([^"\\]+)\\""')


class FakeJira:
    """Serves the Jira REST endpoints the collector uses from snapshot issue payloads."""

    def __init__(self, snapshot: Mapping[str, Any], *, now: datetime = AS_OF, page_size: int | None = None,
                 repeat_token: bool = False, hidden: Iterable[str] = ()):
        self.issues = copy.deepcopy(snapshot["issues"])
        self.versions = copy.deepcopy(snapshot.get("versions", {}))
        self.comments = copy.deepcopy(snapshot.get("comments", {}))
        self.now = now
        self.page_size = page_size
        self.repeat_token = repeat_token
        self.hidden = set(hidden)
        self.requests: list[tuple[str, str]] = []

    def _visible(self) -> dict[str, dict[str, Any]]:
        return {key: raw for key, raw in self.issues.items() if key not in self.hidden}

    def _text(self, raw: Mapping[str, Any]) -> str:
        fields = raw["fields"]
        comments = " ".join(str(item.get("body")) for item in self.comments.get(raw["key"], []))
        return f"{fields.get('summary', '')}\n{fields.get('description', '')}\n{comments}"

    def _matches(self, jql: str, raw: Mapping[str, Any]) -> bool:
        fields = raw["fields"]
        key = raw["key"]
        project = key.rsplit("-", 1)[0]
        body = jql.split(" ORDER BY")[0]
        keys = re.search(r"^key in \(([^)]*)\)", body)
        if keys:
            return key in [part.strip() for part in keys.group(1).split(",")]
        parents = re.search(r"^parent in \(([^)]*)\)", body)
        if parents:
            return (fields.get("parent") or {}).get("key") in [p.strip() for p in parents.group(1).split(",")]
        projects = re.search(r"project in \(([^)]*)\)", body)
        if projects and project not in [p.strip() for p in projects.group(1).split(",")]:
            return False
        if body.startswith("issuetype = Bug") and fields["issuetype"]["name"] != "Bug":
            return False
        done = fields["status"]["statusCategory"]["key"] == "done"
        if "statusCategory != Done" in body and "updated >=" not in body and done:
            return False
        window = re.search(r"updated >= -(\d+)d", body)
        if window:
            updated = datetime.fromisoformat(fields["updated"].replace(".000+0000", "+00:00"))
            if done and (self.now - updated).days > int(window.group(1)):
                return False
        terms = _TEXT_TERM.findall(body)
        if terms:
            text = self._text(raw)
            return any(term in text for term in terms)
        return True

    def send(self, method: str, url: str, headers: Mapping[str, str], body: bytes | None, timeout: float) -> TransportResponse:
        path = url.split(".atlassian.net", 1)[1]
        route = path.split("?", 1)[0]
        self.requests.append((method, route))
        payload = json.loads(body) if body else None
        if route == "/rest/api/2/myself":
            return ok({"accountId": "fake", "displayName": "Test Runner"})
        if route == "/rest/api/2/field":
            return ok([{"id": f"customfield_{n}", "name": f"Field {n}"} for n in (10801, 13215, 13775, 13777, 13117)])
        if route.endswith("/statuses"):
            names = ["In Triage", "Send To Development", "Ready For Regression", "Ready for Deployment", "Closed"]
            return ok([{"name": "Bug", "statuses": [{"id": STATUS_IDS.get(n, str(i)), "name": n} for i, n in enumerate(names)]}])
        if route.endswith("/versions"):
            project = route.split("/")[-2]
            return ok(self.versions.get(project, []))
        if route.endswith("/comment"):
            key = route.split("/")[-2]
            return ok({"comments": self.comments.get(key, [])})
        if route == "/rest/api/2/issue/bulkfetch":
            wanted = payload["issueIdsOrKeys"]
            visible = self._visible()
            return ok({"issues": [visible[key] for key in wanted if key in visible], "issueErrors": []})
        if route == "/rest/api/2/search/jql":
            matches = [raw for key, raw in sorted(self._visible().items(), key=lambda i: _natural(i[0])) if self._matches(payload["jql"], raw)]
            size = self.page_size or payload.get("maxResults", 100)
            start = int(payload.get("nextPageToken") or 0)
            page = matches[start : start + size]
            result: dict[str, Any] = {"issues": page}
            if start + size < len(matches):
                result["nextPageToken"] = "0" if self.repeat_token else str(start + size)
            else:
                result["isLast"] = True
            return ok(result)
        raise AssertionError(f"unrouted request {method} {path}")


CREDENTIALS_ENV = {
    "ATLASSIAN_API_TOKEN": "tok-test-value-123456",
    "ATLASSIAN_EMAIL": "runner@example.test",
    "ATLASSIAN_SITE": SITE,
}
