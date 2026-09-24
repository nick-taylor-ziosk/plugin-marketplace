"""Expected failure types and the exit code each one maps to."""

from __future__ import annotations

EXIT_OK = 0
EXIT_OPERATIONAL = 1
EXIT_USAGE = 2
EXIT_DATA_QUALITY = 3
EXIT_SELFTEST_MISMATCH = 4


class TriageError(Exception):
    """Base class for expected command failures."""

    exit_code = EXIT_OPERATIONAL


class OperationalError(TriageError):
    """Auth, network, budget, pagination, lock, or I/O failure; nothing is rendered."""


class TransportError(OperationalError):
    """A connection-level failure that may succeed on retry."""


class JiraHttpError(OperationalError):
    """A non-retryable or exhausted HTTP failure from Jira."""

    def __init__(self, status: int, path: str, detail: str):
        self.status = status
        self.path = path
        self.detail = detail
        super().__init__(f"Jira returned HTTP {status} for {path}: {detail}")


class BudgetExceededError(OperationalError):
    """The run needed more requests than its budget allows."""


class IncompleteSnapshotError(OperationalError):
    """A query did not finish paging, so classification must not run."""


class UsageError(TriageError):
    """Bad arguments, config, or input documents."""

    exit_code = EXIT_USAGE


class ConfigError(UsageError):
    """One or more configuration files failed validation."""

    def __init__(self, issues: list[str] | tuple[str, ...]):
        self.issues = tuple(sorted(set(issues)))
        super().__init__("; ".join(self.issues))


class PackagingError(UsageError):
    """The plugin install is incomplete or is not eng-uat-triage."""


class MissingCredentialsError(UsageError):
    """Required Atlassian credentials are not available."""

    def __init__(self, missing: list[str]):
        self.missing = tuple(missing)
        names = ", ".join(self.missing)
        super().__init__(
            f"missing Atlassian credentials: {names}. Set them in the environment "
            "or pass --env-file with KEY=VALUE lines."
        )


class SelftestMismatch(TriageError):
    """The bundled benchmark no longer classifies as expected."""

    exit_code = EXIT_SELFTEST_MISMATCH
