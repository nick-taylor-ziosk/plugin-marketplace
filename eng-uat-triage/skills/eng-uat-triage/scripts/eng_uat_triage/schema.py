"""Small JSON Schema (Draft 2020-12 subset) validator for the bundled v1 contracts."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

from .errors import UsageError
from .serialization import read_json

SCHEMA_FILES = {
    "snapshot": "snapshot.v1.schema.json",
    "report": "triage-report.v1.schema.json",
}


def load_schema(plugin_root: Path, kind: str) -> dict[str, Any]:
    try:
        filename = SCHEMA_FILES[kind]
    except KeyError as exc:
        raise UsageError(f"unknown schema kind {kind!r}") from exc
    value = read_json(plugin_root / "schemas" / filename)
    if not isinstance(value, dict):
        raise UsageError(f"bundled schema {filename} is not an object")
    return value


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


class SchemaValidator:
    def __init__(self, schema: dict[str, Any]):
        self.schema = schema

    def validate(self, value: Any) -> list[str]:
        issues: list[str] = []
        self._validate(value, self.schema, "$", issues)
        return sorted(set(issues))

    def _resolve(self, reference: str) -> dict[str, Any]:
        if not reference.startswith("#/"):
            raise UsageError(f"unsupported schema reference {reference!r}")
        node: Any = self.schema
        for part in reference[2:].split("/"):
            node = node[part.replace("~1", "/").replace("~0", "~")]
        return node

    def _is_valid(self, value: Any, schema: dict[str, Any], path: str) -> bool:
        probe: list[str] = []
        self._validate(value, schema, path, probe)
        return not probe

    def _validate(self, value: Any, schema: dict[str, Any], path: str, issues: list[str]) -> None:
        if "$ref" in schema:
            self._validate(value, self._resolve(schema["$ref"]), path, issues)
        if "const" in schema and value != schema["const"]:
            issues.append(f"{path}: must equal {schema['const']!r}")
        if "enum" in schema and value not in schema["enum"]:
            issues.append(f"{path}: must be one of {schema['enum']!r}")
        expected = schema.get("type")
        if expected is not None:
            types = [expected] if isinstance(expected, str) else expected
            if not any(_matches_type(value, item) for item in types):
                issues.append(f"{path}: must have type {' or '.join(types)}")
                return
        if "anyOf" in schema and not any(self._is_valid(value, option, path) for option in schema["anyOf"]):
            issues.append(f"{path}: must match at least one allowed shape")
        if isinstance(value, dict):
            for key in schema.get("required", []):
                if key not in value:
                    issues.append(f"{path}.{key}: is required")
            properties = schema.get("properties", {})
            for key, subschema in properties.items():
                if key in value:
                    self._validate(value[key], subschema, f"{path}.{key}", issues)
            additional = schema.get("additionalProperties", True)
            for key in value.keys() - properties.keys():
                if additional is False:
                    issues.append(f"{path}.{key}: is not allowed")
                elif isinstance(additional, dict):
                    self._validate(value[key], additional, f"{path}.{key}", issues)
        if isinstance(value, list):
            if len(value) < schema.get("minItems", 0):
                issues.append(f"{path}: must contain at least {schema['minItems']} items")
            items = schema.get("items")
            if isinstance(items, dict):
                for index, item in enumerate(value):
                    self._validate(item, items, f"{path}[{index}]", issues)
        if isinstance(value, str):
            if len(value) < schema.get("minLength", 0):
                issues.append(f"{path}: must contain at least {schema['minLength']} characters")
            pattern = schema.get("pattern")
            if pattern and re.search(pattern, value) is None:
                issues.append(f"{path}: must match /{pattern}/")
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            if "minimum" in schema and value < schema["minimum"]:
                issues.append(f"{path}: must be at least {schema['minimum']}")


def validate_document(plugin_root: Path, kind: str, value: Any) -> list[str]:
    return SchemaValidator(load_schema(plugin_root, kind)).validate(value)
