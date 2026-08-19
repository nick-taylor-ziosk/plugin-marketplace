"""Shared error types for the coverage traceability tooling."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True, order=True)
class ValidationIssue:
    """One deterministic validation failure."""

    path: str
    code: str
    message: str

    def format(self) -> str:
        return f"{self.path}: {self.message} [{self.code}]"


class CovtraceError(Exception):
    """Base class for expected command failures."""


class InputError(CovtraceError):
    """An input could not be read or parsed."""


class ValidationError(CovtraceError):
    """An input failed structural or runtime validation."""

    def __init__(self, issues: list[ValidationIssue] | tuple[ValidationIssue, ...]):
        ordered = tuple(sorted(set(issues)))
        self.issues = ordered
        super().__init__("\n".join(issue.format() for issue in ordered))

