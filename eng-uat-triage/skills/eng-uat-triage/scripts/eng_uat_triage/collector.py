"""Fixed-order Jira query plan (Q1-Q9) that produces one immutable snapshot."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Iterable, Sequence

from .cache import Cache
from .config import Config
from .errors import IncompleteSnapshotError
from .jira_client import JiraClient, SearchResult
from .keys import (
    batched,
    is_issue_key,
    jql_key_list,
    jql_or,
    jql_project_list,
    jql_text_phrase,
    key_pattern,
    project_of,
    sort_keys,
)
from .normalize import build_issue_index, text_of
from .resolver import Resolver
from .serialization import write_json
from .snapshot import add_query, merge_issue, new_snapshot, query_keys


@dataclass(frozen=True)
class CollectOptions:
    keys: tuple[str, ...] = ()
    window_days: int = 180
    include_comments: bool = True


def _link_keys(raw: dict[str, Any]) -> list[str]:
    keys = []
    fields = raw.get("fields") or {}
    for link in fields.get("issuelinks") or []:
        for side in ("outwardIssue", "inwardIssue"):
            other = link.get(side)
            if isinstance(other, dict) and is_issue_key(other.get("key")):
                keys.append(other["key"])
    for task in fields.get("subtasks") or []:
        if is_issue_key(task.get("key")):
            keys.append(task["key"])
    return keys


class Collector:
    def __init__(
        self,
        client: JiraClient,
        config: Config,
        cache: Cache,
        *,
        captured_at: datetime,
        raw_dir: Path | None = None,
    ):
        self.client = client
        self.config = config
        self.cache = cache
        self.captured_at = captured_at
        self.raw_dir = raw_dir
        self.collection = config.collection
        self._raw_index = 0

    def _save_raw(self, label: str, data: Any) -> None:
        if self.raw_dir is None:
            return
        self._raw_index += 1
        write_json(self.raw_dir / f"{self._raw_index:03d}-{label}.json", data)

    def _role(self, raw: dict[str, Any]) -> str:
        issue_type = ((raw.get("fields") or {}).get("issuetype") or {}).get("name")
        return self.config.project_role(project_of(raw["key"]), issue_type)

    def _search(
        self, snapshot: dict[str, Any], query_id: str, purpose: str, jql: str, fields: Sequence[str]
    ) -> SearchResult:
        result = self.client.search(
            jql,
            fields,
            page_size=int(self.collection["page_size"]),
            max_pages=int(self.collection["max_pages_per_query"]),
        )
        for number, page in enumerate(result.raw_pages, start=1):
            self._save_raw(f"{query_id}-p{number}", page)
        for raw in result.issues:
            merge_issue(snapshot, raw)
        add_query(
            snapshot,
            query_id=query_id,
            purpose=purpose,
            jql=jql,
            pages=result.pages,
            complete=result.complete,
            keys=result.keys,
        )
        if not result.complete:
            raise IncompleteSnapshotError(f"{query_id} did not finish paging: {result.reason}")
        return result

    def _bulk(
        self, snapshot: dict[str, Any], query_id: str, purpose: str, keys: Iterable[str], fields: Sequence[str]
    ) -> list[dict[str, Any]]:
        wanted = [
            key for key in sort_keys(keys)
            if key not in snapshot["issues"] and key not in snapshot["unreadable"]
        ]
        if not wanted:
            add_query(snapshot, query_id=query_id, purpose=purpose, jql=None, pages=0, complete=True, keys=[])
            return []
        result = self.client.bulk_fetch(wanted, fields, batch_size=int(self.collection["bulk_fetch_size"]))
        for number, page in enumerate(result.raw, start=1):
            self._save_raw(f"{query_id}-b{number}", page)
        for raw in result.issues:
            merge_issue(snapshot, raw)
        snapshot["unreadable"] = sort_keys([*snapshot["unreadable"], *result.unreadable])
        add_query(
            snapshot,
            query_id=query_id,
            purpose=purpose,
            jql=None,
            pages=len(result.raw),
            complete=True,
            keys=wanted,
        )
        return list(result.issues)

    def _catalog(self, snapshot: dict[str, Any]) -> None:
        ttl = timedelta(hours=int(self.collection["cache_ttl_hours"]["catalog"]))
        fields = self.cache.get("catalog", "fields", ttl=ttl)
        if fields is None:
            fields = [
                {"id": item.get("id"), "name": item.get("name")}
                for item in self.client.fields_catalog()
                if isinstance(item, dict)
            ]
            self.cache.put("catalog", "fields", fields)
        known_ids = {item.get("id") for item in fields}
        missing_fields = sorted(
            field_id for field_id in self.config.escalation_fields.values() if field_id not in known_ids
        )
        unmapped: set[str] = set()
        for project in self.config.escalation_projects:
            statuses = self.cache.get("catalog", f"statuses-{project}", ttl=ttl)
            if statuses is None:
                statuses = sorted(
                    {
                        (str(status.get("id")), str(status.get("name")))
                        for issue_type in self.client.project_statuses(project)
                        for status in issue_type.get("statuses") or []
                    }
                )
                statuses = [list(item) for item in statuses]
                self.cache.put("catalog", f"statuses-{project}", statuses)
            for status_id, name in statuses:
                if self.config.escalation_stage(status_id, name) is None:
                    unmapped.add(f"{project}:{name}")
        snapshot["catalog"] = {"missing_fields": missing_fields, "unmapped_statuses": sorted(unmapped)}

    def collect(self, options: CollectOptions) -> dict[str, Any]:
        config = self.config
        snapshot = new_snapshot(captured_at=self.captured_at, source="rest", site=self.client.credentials.site)
        fields = config.issue_fields()
        self.client.myself()
        self._catalog(snapshot)

        if options.keys:
            q1_jql = f"key in ({jql_key_list(options.keys)}) ORDER BY key ASC"
        else:
            q1_jql = (
                f"project in ({jql_project_list(config.escalation_projects)}) "
                "AND statusCategory != Done ORDER BY key ASC"
            )
        escalations = self._search(snapshot, "Q1", "open escalations", q1_jql, fields).issues

        umbrellas = [raw["key"] for raw in escalations if config.is_umbrella_type(
            ((raw.get("fields") or {}).get("issuetype") or {}).get("name", "")
        )]
        for number, batch in enumerate(batched(umbrellas, int(self.collection["key_batch_size"])), start=1):
            self._search(
                snapshot, f"Q2.{number}", "umbrella children", f"parent in ({jql_key_list(batch)}) ORDER BY key ASC", fields
            )

        first_hop_keys = sort_keys(key for raw in escalations for key in _link_keys(raw))
        self._bulk(snapshot, "Q3", "first-hop linked issues", first_hop_keys, fields)
        first_hop = [snapshot["issues"][key] for key in first_hop_keys if key in snapshot["issues"]]
        escalation_keys = {raw["key"] for raw in escalations}
        fix_keys = sort_keys(
            raw["key"] for raw in first_hop if self._role(raw) == "dev" and raw["key"] not in escalation_keys
        )
        second_hop = [
            key
            for raw in first_hop
            if raw["key"] in fix_keys
            for key in _link_keys(raw)
        ]
        self._bulk(snapshot, "Q4", "second-hop issues linked from dev fixes", second_hop, fields)

        delivery_projects = config.delivery_projects()
        window = int(options.window_days)
        self._search(
            snapshot,
            "Q5",
            "delivery index",
            f"project in ({jql_project_list(delivery_projects)}) AND "
            f"(updated >= -{window}d OR statusCategory != Done) ORDER BY key ASC",
            fields,
        )

        terms = sort_keys([*escalation_keys, *fix_keys])
        batch_size = int(self.collection["text_batch_size"])
        unconfirmed: set[str] = set()
        for number, batch in enumerate(batched(terms, batch_size), start=1):
            clauses = jql_or([jql_text_phrase(term) for term in batch])
            result = self._search(
                snapshot,
                f"Q6.{number}",
                "delivery tickets naming escalation or dev keys",
                f"project in ({jql_project_list(delivery_projects)}) AND {clauses} ORDER BY key ASC",
                fields,
            )
            patterns = [key_pattern(term) for term in batch]
            for raw in result.issues:
                fields_raw = raw.get("fields") or {}
                text = f"{text_of(fields_raw.get('summary'))}\n{text_of(fields_raw.get('description'))}"
                if not any(pattern.search(text) for pattern in patterns):
                    unconfirmed.add(raw["key"])
            snapshot["queries"][-1]["unconfirmed"] = sort_keys(
                key for key in result.keys if key in unconfirmed
            )

        for number, batch in enumerate(batched(fix_keys, batch_size), start=1):
            clauses = jql_or([jql_text_phrase(term) for term in batch])
            self._search(
                snapshot, f"Q7.{number}", "bugs naming a dev fix (Track 1)", f"issuetype = Bug AND {clauses} ORDER BY key ASC", fields
            )

        index = build_issue_index(snapshot, config)
        resolver = Resolver(
            index, config, delivery_index=[*query_keys(snapshot, "Q5"), *query_keys(snapshot, "Q6")]
        )
        missing: set[str] = set()
        for key in sort_keys(escalation_keys):
            if key in index and index[key].readable:
                missing.update(resolver.resolve(index[key]).unreadable)
        self._bulk(snapshot, "Q4.2", "delivery hops and late references", missing, fields)

        version_ttl = timedelta(hours=int(self.collection["cache_ttl_hours"]["versions"]))
        dev_projects = sorted({project_of(key) for key in fix_keys})
        for project in dev_projects:
            versions = self.cache.get("versions", project, ttl=version_ttl)
            if versions is None:
                versions = self.client.versions(project)
                self.cache.put("versions", project, versions)
            snapshot["versions"][project] = [
                {
                    "archived": bool(item.get("archived", False)),
                    "name": item.get("name"),
                    "releaseDate": item.get("releaseDate"),
                    "released": item.get("released"),
                }
                for item in versions
                if isinstance(item, dict) and item.get("name")
            ]
        add_query(snapshot, query_id="Q8", purpose="version catalogs", jql=None, pages=len(dev_projects), complete=True, keys=[])

        comment_keys: set[str] = set(unconfirmed)
        if options.include_comments:
            for key in sort_keys(escalation_keys):
                issue = index.get(key)
                if issue is None:
                    continue
                linked_fixes = [link.key for link in issue.links if link.key in fix_keys]
                if linked_fixes and all(
                    config.dev_stage(index[fix].status, index[fix].status_category)[0] in ("code-complete", "done")
                    for fix in linked_fixes
                    if fix in index
                ):
                    comment_keys.update([key, *linked_fixes])
        limit = int(self.collection["comment_limit"])
        for key in sort_keys(comment_keys):
            raw = snapshot["issues"].get(key)
            if raw is None:
                continue
            updated = (raw.get("fields") or {}).get("updated")
            comments = self.cache.get_for_update("comments", key, updated)
            if comments is None:
                comments = self.client.comments(key, limit)
                self.cache.put_for_update("comments", key, updated, comments)
            snapshot["comments"][key] = [
                {
                    "author": {"displayName": ((item.get("author") or {}).get("displayName"))},
                    "body": item.get("body"),
                    "created": item.get("created"),
                }
                for item in comments
                if isinstance(item, dict)
            ]
        add_query(snapshot, query_id="Q9", purpose="comments", jql=None, pages=len(comment_keys), complete=True, keys=comment_keys)
        return snapshot
