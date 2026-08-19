"""Small Draft 2020-12 subset validator for the bundled v1 contracts."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

from .errors import InputError, ValidationIssue
from .serialization import read_json


SCHEMA_FILES = {
    "manifest": "traceability-manifest.v1.schema.json",
    "analysis": "coverage-analysis.v1.schema.json",
}


def schema_directory() -> Path:
    # coverage_traceability/ -> scripts/ -> legacy-coverage/
    return Path(__file__).resolve().parents[2] / "schemas"


def load_schema(kind: str) -> dict[str, Any]:
    try:
        filename = SCHEMA_FILES[kind]
    except KeyError as exc:
        raise InputError(f"unknown schema kind {kind!r}") from exc
    value, _ = read_json(schema_directory() / filename)
    if not isinstance(value, dict):
        raise InputError(f"bundled schema {filename} is not an object")
    return value


def _json_signature(value: Any) -> Any:
    if value is None:
        return ("null",)
    if isinstance(value, bool):
        return ("boolean", value)
    if isinstance(value, int):
        return ("integer", value)
    if isinstance(value, float):
        return ("number", value)
    if isinstance(value, str):
        return ("string", value)
    if isinstance(value, list):
        return ("array", tuple(_json_signature(item) for item in value))
    if isinstance(value, dict):
        return (
            "object",
            tuple(sorted((key, _json_signature(item)) for key, item in value.items())),
        )
    return ("unknown", repr(value))


def _json_equal(left: Any, right: Any) -> bool:
    return _json_signature(left) == _json_signature(right)


def _matches_type(value: Any, expected: str) -> bool:
    if expected == "null":
        return value is None
    if expected == "boolean":
        return isinstance(value, bool)
    if expected == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if expected == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    if expected == "string":
        return isinstance(value, str)
    if expected == "array":
        return isinstance(value, list)
    if expected == "object":
        return isinstance(value, dict)
    return False


def _child_path(path: str, key: str | int) -> str:
    if isinstance(key, int):
        return f"{path}[{key}]"
    if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_-]*", key):
        return f"{path}.{key}"
    return f"{path}[{key!r}]"


class SchemaValidator:
    """Validate the schema constructs used by the two checked-in contracts."""

    def __init__(self, schema: dict[str, Any]):
        self.schema = schema

    def validate(self, value: Any) -> list[ValidationIssue]:
        issues: list[ValidationIssue] = []
        self._validate(value, self.schema, "$", issues)
        return sorted(set(issues))

    def _resolve_ref(self, reference: str) -> dict[str, Any]:
        if not reference.startswith("#/"):
            raise InputError(f"unsupported non-local schema reference {reference!r}")
        current: Any = self.schema
        for encoded in reference[2:].split("/"):
            key = encoded.replace("~1", "/").replace("~0", "~")
            if not isinstance(current, dict) or key not in current:
                raise InputError(f"unresolvable schema reference {reference!r}")
            current = current[key]
        if not isinstance(current, dict):
            raise InputError(f"schema reference {reference!r} is not an object")
        return current

    def _is_valid(self, value: Any, schema: dict[str, Any], path: str) -> bool:
        probe: list[ValidationIssue] = []
        self._validate(value, schema, path, probe)
        return not probe

    def _issue(
        self,
        issues: list[ValidationIssue],
        path: str,
        code: str,
        message: str,
    ) -> None:
        issues.append(ValidationIssue(path, code, message))

    def _validate(
        self,
        value: Any,
        schema: dict[str, Any],
        path: str,
        issues: list[ValidationIssue],
    ) -> None:
        reference = schema.get("$ref")
        if isinstance(reference, str):
            self._validate(value, self._resolve_ref(reference), path, issues)

        if "const" in schema and not _json_equal(value, schema["const"]):
            self._issue(
                issues,
                path,
                "SCHEMA_CONST",
                f"must equal {schema['const']!r}",
            )

        enum = schema.get("enum")
        if isinstance(enum, list) and not any(_json_equal(value, item) for item in enum):
            self._issue(issues, path, "SCHEMA_ENUM", f"must be one of {enum!r}")

        expected_type = schema.get("type")
        if expected_type is not None:
            types = [expected_type] if isinstance(expected_type, str) else expected_type
            if not isinstance(types, list) or not all(isinstance(item, str) for item in types):
                raise InputError("bundled schema has an invalid type declaration")
            if not any(_matches_type(value, item) for item in types):
                self._issue(
                    issues,
                    path,
                    "SCHEMA_TYPE",
                    f"must have type {' or '.join(types)}",
                )
                return

        all_of = schema.get("allOf")
        if isinstance(all_of, list):
            for subschema in all_of:
                self._validate(value, subschema, path, issues)

        one_of = schema.get("oneOf")
        if isinstance(one_of, list):
            matches = [
                index
                for index, subschema in enumerate(one_of)
                if self._is_valid(value, subschema, path)
            ]
            if len(matches) != 1:
                if not matches:
                    branch_errors: list[list[ValidationIssue]] = []
                    for subschema in one_of:
                        candidate: list[ValidationIssue] = []
                        self._validate(value, subschema, path, candidate)
                        branch_errors.append(candidate)
                    if branch_errors:
                        issues.extend(min(branch_errors, key=lambda item: (len(item), item)))
                self._issue(
                    issues,
                    path,
                    "SCHEMA_ONE_OF",
                    f"must match exactly one alternative (matched {len(matches)})",
                )

        not_schema = schema.get("not")
        if isinstance(not_schema, dict) and self._is_valid(value, not_schema, path):
            self._issue(issues, path, "SCHEMA_NOT", "matches a forbidden shape")

        if_schema = schema.get("if")
        if isinstance(if_schema, dict):
            selected = schema.get("then") if self._is_valid(value, if_schema, path) else schema.get("else")
            if isinstance(selected, dict):
                self._validate(value, selected, path, issues)

        if isinstance(value, dict):
            required = schema.get("required")
            if isinstance(required, list):
                for key in required:
                    if key not in value:
                        self._issue(
                            issues,
                            _child_path(path, key),
                            "SCHEMA_REQUIRED",
                            "is required",
                        )

            properties = schema.get("properties")
            if isinstance(properties, dict):
                for key, subschema in properties.items():
                    if key in value:
                        self._validate(
                            value[key],
                            subschema,
                            _child_path(path, key),
                            issues,
                        )
                if schema.get("additionalProperties") is False:
                    for key in value.keys() - properties.keys():
                        self._issue(
                            issues,
                            _child_path(path, key),
                            "SCHEMA_ADDITIONAL_PROPERTY",
                            "is not allowed",
                        )

        if isinstance(value, list):
            minimum_items = schema.get("minItems")
            if isinstance(minimum_items, int) and len(value) < minimum_items:
                self._issue(
                    issues,
                    path,
                    "SCHEMA_MIN_ITEMS",
                    f"must contain at least {minimum_items} items",
                )
            maximum_items = schema.get("maxItems")
            if isinstance(maximum_items, int) and len(value) > maximum_items:
                self._issue(
                    issues,
                    path,
                    "SCHEMA_MAX_ITEMS",
                    f"must contain at most {maximum_items} items",
                )
            if schema.get("uniqueItems") is True:
                seen: dict[Any, int] = {}
                for index, item in enumerate(value):
                    signature = _json_signature(item)
                    if signature in seen:
                        self._issue(
                            issues,
                            _child_path(path, index),
                            "SCHEMA_UNIQUE_ITEMS",
                            f"duplicates item at index {seen[signature]}",
                        )
                    else:
                        seen[signature] = index
            items_schema = schema.get("items")
            if isinstance(items_schema, dict):
                for index, item in enumerate(value):
                    self._validate(
                        item,
                        items_schema,
                        _child_path(path, index),
                        issues,
                    )
            contains = schema.get("contains")
            if isinstance(contains, dict) and not any(
                self._is_valid(item, contains, _child_path(path, index))
                for index, item in enumerate(value)
            ):
                self._issue(
                    issues,
                    path,
                    "SCHEMA_CONTAINS",
                    "must contain an item matching the required shape",
                )

        if isinstance(value, str):
            minimum_length = schema.get("minLength")
            if isinstance(minimum_length, int) and len(value) < minimum_length:
                self._issue(
                    issues,
                    path,
                    "SCHEMA_MIN_LENGTH",
                    f"must contain at least {minimum_length} characters",
                )
            pattern = schema.get("pattern")
            if isinstance(pattern, str) and re.search(pattern, value) is None:
                self._issue(
                    issues,
                    path,
                    "SCHEMA_PATTERN",
                    f"must match /{pattern}/",
                )
            if schema.get("format") == "uri":
                parsed = urlparse(value)
                if not parsed.scheme or (
                    parsed.scheme in ("http", "https") and not parsed.netloc
                ):
                    self._issue(issues, path, "SCHEMA_FORMAT", "must be an absolute URI")

        if isinstance(value, (int, float)) and not isinstance(value, bool):
            minimum = schema.get("minimum")
            if isinstance(minimum, (int, float)) and value < minimum:
                self._issue(
                    issues,
                    path,
                    "SCHEMA_MINIMUM",
                    f"must be at least {minimum}",
                )


def validate_schema(value: Any, kind: str) -> list[ValidationIssue]:
    return SchemaValidator(load_schema(kind)).validate(value)

