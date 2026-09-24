"""Load, overlay, and validate the bundled JSON configuration."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

from .errors import ConfigError, OperationalError, UsageError
from .keys import is_project_key
from .serialization import digest_json, read_json

CONFIG_FILES = ("projects", "statuses", "resolutions", "customers", "fields", "policy")
RUNGS = ("R0", "R1", "R2", "R3", "R4", "R5", "R6", "R7")
FOLLOW_UP_POLICIES = ("confirm", "block", "ignore")
DONE_ENVIRONMENTS = ("prod", "lab-or-prod")
RESOLUTION_CLASSES = ("success", "declined", "negative", "void")
REQUIRED_ESCALATION_FIELDS = (
    "brand_franchise",
    "affected_sites",
    "progress_status",
    "progress_status_updated",
    "customer_uat_required",
)
DELIVERY_ROLES = ("qa", "deployment", "implementation")
_CUSTOMER_CODE = re.compile(r"^[A-Z]{2,6}$")
_CUSTOM_FIELD = re.compile(r"^customfield_\d+$")


def deep_merge(base: Any, overlay: Any) -> Any:
    if isinstance(base, dict) and isinstance(overlay, dict):
        merged = dict(base)
        for key, value in overlay.items():
            if value is None:
                merged.pop(key, None)
            elif key in merged:
                merged[key] = deep_merge(merged[key], value)
            else:
                merged[key] = value
        return merged
    return overlay


def _casefold_map(mapping: dict[str, Any]) -> dict[str, Any]:
    return {str(key).casefold(): value for key, value in mapping.items()}


def _compile_all(patterns: list[str], where: str, issues: list[str]) -> list[re.Pattern[str]]:
    compiled = []
    for pattern in patterns:
        try:
            compiled.append(re.compile(pattern))
        except re.error as exc:
            issues.append(f"{where}: invalid regex {pattern!r}: {exc}")
    return compiled


def _is_positive_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value > 0


def _is_non_negative_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def _string_list(value: Any) -> bool:
    return isinstance(value, list) and all(isinstance(item, str) and item for item in value)


def _check_casefold_collisions(mapping: dict[str, Any], where: str, issues: list[str]) -> None:
    seen: dict[str, tuple[str, Any]] = {}
    for key, value in mapping.items():
        folded = key.casefold()
        if folded in seen and seen[folded][1] != value:
            issues.append(f"{where}: {seen[folded][0]!r} and {key!r} differ only by case")
        seen.setdefault(folded, (key, value))


def _validate_projects(value: dict[str, Any], issues: list[str]) -> None:
    roles = value.get("roles")
    channels = value.get("channels")
    teams = value.get("teams", [])
    if not _string_list(roles):
        issues.append("projects.roles must be a list of role names")
        roles = []
    if not _string_list(channels):
        issues.append("projects.channels must be a list of channel names")
        channels = []
    if not isinstance(teams, list):
        issues.append("projects.teams must be a list")
        teams = []
    escalation = value.get("escalation_projects")
    if not _string_list(escalation) or not escalation:
        issues.append("projects.escalation_projects must list at least one project")
        escalation = []
    projects = value.get("projects")
    if not isinstance(projects, dict) or not projects:
        issues.append("projects.projects must map project keys to roles")
        return
    for key, entry in projects.items():
        where = f"projects.projects.{key}"
        if not is_project_key(key):
            issues.append(f"{where}: not a project key")
        if not isinstance(entry, dict):
            issues.append(f"{where}: must be an object")
            continue
        role = entry.get("role")
        if role not in roles:
            issues.append(f"{where}: unknown role {role!r}")
        channel = entry.get("channel")
        if channel is not None and channel not in channels:
            issues.append(f"{where}: unknown channel {channel!r}")
        team = entry.get("team")
        if team is not None and teams and team not in teams:
            issues.append(f"{where}: unknown team {team!r}")
        if role == "dev" and (channel is None or team is None):
            issues.append(f"{where}: dev projects need a channel and a team")
    for key in escalation:
        if projects.get(key, {}).get("role") != "escalation":
            issues.append(f"projects.escalation_projects: {key} must have role 'escalation'")
    for issue_type, role in value.get("issue_type_roles", {}).items():
        if role not in roles:
            issues.append(f"projects.issue_type_roles.{issue_type}: unknown role {role!r}")


def _validate_stage_map(
    mapping: Any, stages: list[str], where: str, issues: list[str]
) -> None:
    if not isinstance(mapping, dict):
        issues.append(f"{where} must be an object")
        return
    for name, stage in mapping.items():
        if stage not in stages:
            issues.append(f"{where}.{name}: unknown stage {stage!r}")
    _check_casefold_collisions(mapping, where, issues)


def _validate_statuses(value: dict[str, Any], issues: list[str]) -> list[str]:
    escalation = value.get("escalation", {})
    stages = escalation.get("stages")
    if not _string_list(stages):
        issues.append("statuses.escalation.stages must be a list")
        stages = []
    by_id = escalation.get("by_id", {})
    if isinstance(by_id, dict):
        for status_id, stage in by_id.items():
            if not str(status_id).isdigit():
                issues.append(f"statuses.escalation.by_id: {status_id!r} is not a numeric id")
            if stage not in stages:
                issues.append(f"statuses.escalation.by_id.{status_id}: unknown stage {stage!r}")
    else:
        issues.append("statuses.escalation.by_id must be an object")
    _validate_stage_map(escalation.get("by_name"), stages, "statuses.escalation.by_name", issues)
    for stage, status in escalation.get("recommended_status", {}).items():
        if stage not in stages or not isinstance(status, str):
            issues.append(f"statuses.escalation.recommended_status.{stage}: invalid entry")
    for role in ("dev", "delivery"):
        section = value.get(role, {})
        role_stages = section.get("stages")
        if not _string_list(role_stages):
            issues.append(f"statuses.{role}.stages must be a list")
            continue
        _validate_stage_map(section.get("by_name"), role_stages, f"statuses.{role}.by_name", issues)
        fallback = value.get("category_fallback", {}).get(role, {})
        for category in ("todo", "in-progress", "done"):
            if fallback.get(category) not in role_stages:
                issues.append(f"statuses.category_fallback.{role}.{category}: invalid stage")
    return stages


def _validate_resolutions(value: dict[str, Any], issues: list[str]) -> None:
    classes = value.get("classes")
    if not isinstance(classes, dict):
        issues.append("resolutions.classes must be an object")
        return
    owner: dict[str, str] = {}
    for name in RESOLUTION_CLASSES:
        members = classes.get(name)
        if not _string_list(members):
            issues.append(f"resolutions.classes.{name} must be a list of names")
            continue
        for member in members:
            folded = member.casefold()
            if folded in owner and owner[folded] != name:
                issues.append(
                    f"resolutions: {member!r} is in both {owner[folded]!r} and {name!r}"
                )
            owner.setdefault(folded, name)
    for status, outcome in value.get("status_outcomes", {}).items():
        if outcome not in RESOLUTION_CLASSES:
            issues.append(f"resolutions.status_outcomes.{status}: unknown class {outcome!r}")


def _validate_customers(value: dict[str, Any], issues: list[str]) -> None:
    customers = value.get("customers")
    parents = value.get("parents", {})
    if not isinstance(customers, dict):
        issues.append("customers.customers must be an object")
        return
    for code, entry in customers.items():
        where = f"customers.customers.{code}"
        if not _CUSTOMER_CODE.match(code):
            issues.append(f"{where}: codes are 2-6 uppercase letters")
        if not isinstance(entry, dict) or not isinstance(entry.get("confirmed"), bool):
            issues.append(f"{where}: needs a boolean 'confirmed'")
            continue
        parent = entry.get("parent")
        if parent is not None and parent not in parents:
            issues.append(f"{where}: unknown parent {parent!r}")
    for parent, entry in parents.items():
        if parent in customers:
            issues.append(f"customers.parents.{parent}: a parent cannot also be a customer")
        for child in entry.get("children", []):
            if customers.get(child, {}).get("parent") != parent:
                issues.append(f"customers.parents.{parent}: child {child} does not name it as parent")
    stopwords = set(value.get("stopwords", []))
    for code in sorted(stopwords & set(customers)):
        issues.append(f"customers.stopwords: {code} is also a customer code")
    brands = {entry.get("brand") for entry in customers.values() if isinstance(entry, dict)}
    for brand in value.get("brand_aliases", {}):
        if brand not in brands:
            issues.append(f"customers.brand_aliases: {brand!r} is not a customer brand")
    for key in ("site_code_pattern", "lab_site_pattern"):
        pattern = value.get(key)
        compiled = _compile_all([pattern] if isinstance(pattern, str) else [], f"customers.{key}", issues)
        if not compiled or "code" not in compiled[0].groupindex:
            issues.append(f"customers.{key} must be a regex with a named 'code' group")


def _validate_fields(value: dict[str, Any], issues: list[str]) -> None:
    escalation = value.get("escalation", {})
    for logical in REQUIRED_ESCALATION_FIELDS:
        spec = escalation.get(logical)
        if not isinstance(spec, dict) or not _CUSTOM_FIELD.match(str(spec.get("id"))):
            issues.append(f"fields.escalation.{logical}: needs a customfield_<n> id")
    live_ids = {spec.get("id") for spec in escalation.values() if isinstance(spec, dict)}
    live_names = {spec.get("name") for spec in escalation.values() if isinstance(spec, dict)}
    for entry in value.get("dead", []):
        if entry.get("id") is not None and entry.get("id") in live_ids:
            issues.append(f"fields.dead: {entry.get('id')} is wired as live evidence")
        if entry.get("name") in live_names:
            issues.append(f"fields.dead: {entry.get('name')!r} is wired as live evidence")
    if not _string_list(value.get("standard")):
        issues.append("fields.standard must list standard Jira fields")


def _validate_policy(value: dict[str, Any], stages: list[str], escalation: list[str], issues: list[str]) -> None:
    report = value.get("report_stages")
    count_only = value.get("count_only_stages")
    for name, stage_list in (("report_stages", report), ("count_only_stages", count_only)):
        if not _string_list(stage_list) or any(stage not in stages for stage in stage_list):
            issues.append(f"policy.{name} must list escalation stages")
    if _string_list(report) and _string_list(count_only) and set(report) & set(count_only):
        issues.append("policy.report_stages and policy.count_only_stages overlap")
    for name in ("delivery_index_days", "stale_days", "soak_days", "drift_days", "umbrella_child_threshold"):
        if not _is_positive_int(value.get(name)):
            issues.append(f"policy.{name} must be a positive integer")
    if not _is_non_negative_int(value.get("version_doubt_tolerance_days")):
        issues.append("policy.version_doubt_tolerance_days must be a non-negative integer")
    done = value.get("definition_of_done", {})
    for project in escalation:
        entry = done.get(project)
        if not isinstance(entry, dict) or entry.get("close_at") not in ("R6", "R7"):
            issues.append(f"policy.definition_of_done.{project}.close_at must be R6 or R7")
        elif entry.get("environment") not in DONE_ENVIRONMENTS:
            issues.append(f"policy.definition_of_done.{project}.environment must be one of {DONE_ENVIRONMENTS}")
    if value.get("follow_up_policy") not in FOLLOW_UP_POLICIES:
        issues.append(f"policy.follow_up_policy must be one of {FOLLOW_UP_POLICIES}")
    collection = value.get("collection", {})
    for name in (
        "page_size",
        "max_pages_per_query",
        "text_batch_size",
        "key_batch_size",
        "bulk_fetch_size",
        "request_budget",
        "comment_limit",
        "timeout_seconds",
    ):
        if not _is_positive_int(collection.get(name)):
            issues.append(f"policy.collection.{name} must be a positive integer")
    if not _is_non_negative_int(collection.get("pacing_ms")):
        issues.append("policy.collection.pacing_ms must be a non-negative integer")
    retry = collection.get("retry", {})
    for name in ("max_retries", "base_seconds", "max_seconds", "retry_after_cap_seconds"):
        if not _is_non_negative_int(retry.get(name)):
            issues.append(f"policy.collection.retry.{name} must be a non-negative integer")
    shapes = value.get("qa_shapes", {})
    for name in ("umbrella_activity_patterns", "release_train_patterns"):
        _compile_all(shapes.get(name, []), f"policy.qa_shapes.{name}", issues)
    for env, patterns in value.get("environment_markers", {}).items():
        _compile_all(patterns, f"policy.environment_markers.{env}", issues)


def validate_raw(raw: dict[str, Any]) -> list[str]:
    issues: list[str] = []
    for name in CONFIG_FILES:
        value = raw.get(name)
        if not isinstance(value, dict):
            issues.append(f"{name}.json must contain an object")
        elif value.get("version") != 1:
            issues.append(f"{name}.json must declare version 1")
    if issues:
        return issues
    _validate_projects(raw["projects"], issues)
    stages = _validate_statuses(raw["statuses"], issues)
    _validate_resolutions(raw["resolutions"], issues)
    _validate_customers(raw["customers"], issues)
    _validate_fields(raw["fields"], issues)
    escalation = raw["projects"].get("escalation_projects") or []
    _validate_policy(raw["policy"], stages, escalation, issues)
    return issues


class Config:
    """Validated configuration with typed lookups used by every pipeline stage."""

    def __init__(self, raw: dict[str, Any], overlays: tuple[str, ...] = ()):
        self.raw = raw
        self.overlays = overlays
        self.digest = digest_json(raw)
        projects = raw["projects"]
        self.escalation_projects = tuple(projects["escalation_projects"])
        self._projects: dict[str, dict[str, Any]] = projects["projects"]
        self._issue_type_roles = _casefold_map(projects.get("issue_type_roles", {}))
        self.team_order = tuple(projects.get("teams", []))

        statuses = raw["statuses"]
        escalation = statuses["escalation"]
        self._escalation_by_id = {str(key): value for key, value in escalation["by_id"].items()}
        self._escalation_by_name = _casefold_map(escalation["by_name"])
        self.recommended_status: dict[str, str] = dict(escalation.get("recommended_status", {}))
        self.transition_names: dict[str, str] = dict(escalation.get("transition_names", {}))
        self._dev_by_name = _casefold_map(statuses["dev"]["by_name"])
        self._dev_blocked = {name.casefold() for name in statuses["dev"].get("blocked", [])}
        self._dev_reopened = {name.casefold() for name in statuses["dev"].get("reopened", [])}
        self._delivery_by_name = _casefold_map(statuses["delivery"]["by_name"])
        self._fallback = statuses["category_fallback"]

        resolutions = raw["resolutions"]
        self._resolution_class = {
            member.casefold(): name
            for name, members in resolutions["classes"].items()
            for member in members
        }
        self._status_outcomes = _casefold_map(resolutions.get("status_outcomes", {}))

        customers = raw["customers"]
        self.customers: dict[str, dict[str, Any]] = customers["customers"]
        self.parents: dict[str, dict[str, Any]] = customers.get("parents", {})
        self.site_code_re = re.compile(customers["site_code_pattern"])
        self.lab_site_re = re.compile(customers["lab_site_pattern"])
        self.stopwords = frozenset(customers.get("stopwords", []))
        self._brand_lookup: dict[str, str] = {}
        for entry in self.customers.values():
            brand = entry.get("brand")
            if brand:
                self._brand_lookup[brand.casefold()] = brand
        for brand, aliases in customers.get("brand_aliases", {}).items():
            for alias in aliases:
                self._brand_lookup[alias.casefold()] = brand

        fields = raw["fields"]
        self.escalation_fields: dict[str, str] = {
            logical: spec["id"] for logical, spec in fields["escalation"].items()
        }
        self.standard_fields = tuple(fields["standard"])
        self.dead_fields = tuple(fields.get("dead", []))

        self.policy: dict[str, Any] = raw["policy"]
        self.collection: dict[str, Any] = self.policy["collection"]
        shapes = self.policy.get("qa_shapes", {})
        self.umbrella_activity_res = [re.compile(p, re.I) for p in shapes.get("umbrella_activity_patterns", [])]
        self.release_train_res = [re.compile(p, re.I) for p in shapes.get("release_train_patterns", [])]
        self.release_train_min_blockers = int(shapes.get("release_train_min_blockers", 5))
        self.environment_res = {
            env: [re.compile(p) for p in patterns]
            for env, patterns in self.policy.get("environment_markers", {}).items()
        }
        signals = self.policy.get("text_signals", {})
        self.text_signals = {name: tuple(p.casefold() for p in values) for name, values in signals.items()}
        sensitive = self.policy.get("sensitive", {})
        self.sensitive_labels = frozenset(label.casefold() for label in sensitive.get("labels", []))
        self.sensitive_patterns = tuple(p.casefold() for p in sensitive.get("summary_patterns", []))
        self.version_placeholders = frozenset(
            name.casefold() for name in self.policy.get("version_placeholders", [])
        )
        self.umbrella_issue_types = frozenset(
            name.casefold() for name in self.policy.get("umbrella_issue_types", [])
        )

    def project_role(self, project: str, issue_type: str | None = None) -> str:
        if issue_type and issue_type.casefold() in self._issue_type_roles:
            return self._issue_type_roles[issue_type.casefold()]
        entry = self._projects.get(project)
        return entry["role"] if entry else "unknown"

    def is_known_project(self, project: str) -> bool:
        return project in self._projects

    def channel(self, project: str) -> str:
        return self._projects.get(project, {}).get("channel", "unverified")

    def team(self, project: str) -> str:
        return self._projects.get(project, {}).get("team", project)

    def team_rank(self, team: str) -> int:
        return self.team_order.index(team) if team in self.team_order else len(self.team_order)

    def projects_with_roles(self, roles: tuple[str, ...]) -> list[str]:
        return sorted(key for key, entry in self._projects.items() if entry.get("role") in roles)

    def escalation_stage(self, status_id: str | None, status_name: str) -> str | None:
        if status_id and str(status_id) in self._escalation_by_id:
            return self._escalation_by_id[str(status_id)]
        return self._escalation_by_name.get(status_name.casefold())

    def dev_stage(self, status_name: str, category: str) -> tuple[str, bool]:
        stage = self._dev_by_name.get(status_name.casefold())
        if stage is not None:
            return stage, False
        return self._fallback["dev"].get(category, "not-started"), True

    def delivery_stage(self, status_name: str, category: str) -> tuple[str, bool]:
        stage = self._delivery_by_name.get(status_name.casefold())
        if stage is not None:
            return stage, False
        return self._fallback["delivery"].get(category, "open"), True

    def is_blocked(self, status_name: str) -> bool:
        return status_name.casefold() in self._dev_blocked

    def is_reopened(self, status_name: str) -> bool:
        return status_name.casefold() in self._dev_reopened

    def resolution_class(self, resolution: str | None) -> str | None:
        return self._resolution_class.get(resolution.casefold()) if resolution else None

    def status_outcome(self, status_name: str) -> str | None:
        return self._status_outcomes.get(status_name.casefold())

    def brand_for(self, text: str) -> str | None:
        return self._brand_lookup.get(text.strip().casefold()) if text else None

    def brand_names(self) -> list[str]:
        return sorted(self._brand_lookup)

    def codes_for_brand(self, brand: str) -> list[str]:
        return sorted(code for code, entry in self.customers.items() if entry.get("brand") == brand)

    def is_confirmed(self, code: str) -> bool:
        return bool(self.customers.get(code, {}).get("confirmed"))

    def issue_fields(self) -> list[str]:
        return [*self.standard_fields, *sorted(self.escalation_fields.values())]

    def delivery_projects(self) -> list[str]:
        return self.projects_with_roles(DELIVERY_ROLES)

    def definition_of_done(self, project: str) -> dict[str, str]:
        return self.policy["definition_of_done"].get(project, {"close_at": "R6", "environment": "prod"})

    def is_umbrella_type(self, issue_type: str) -> bool:
        return issue_type.casefold() in self.umbrella_issue_types

    def is_placeholder_version(self, name: str) -> bool:
        return name.casefold() in self.version_placeholders


def load_config(
    plugin_root: Path,
    overlay_dir: Path | None = None,
    overrides: dict[str, Any] | None = None,
) -> Config:
    base_dir = plugin_root / "config"
    raw: dict[str, Any] = {}
    overlays: list[str] = []
    for name in CONFIG_FILES:
        try:
            value = read_json(base_dir / f"{name}.json")
            overlay_path = overlay_dir / f"{name}.json" if overlay_dir else None
            if overlay_path is not None and overlay_path.is_file():
                value = deep_merge(value, read_json(overlay_path))
                overlays.append(f"{name}.json")
        except (OperationalError, UsageError) as exc:
            raise ConfigError([str(exc)]) from exc
        if overrides and name in overrides:
            value = deep_merge(value, overrides[name])
            overlays.append(f"cli:{name}")
        raw[name] = value
    issues = validate_raw(raw)
    if issues:
        raise ConfigError(issues)
    return Config(raw, tuple(overlays))
