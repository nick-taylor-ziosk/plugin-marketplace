"""Expected failures, each mapped to a named final_state and an exit code."""

from __future__ import annotations

from typing import Any

EXIT_OK = 0
EXIT_FAILED = 1
EXIT_USAGE = 2
EXIT_NEEDS_INPUT = 3
EXIT_IN_PROGRESS = 4


class ReproError(Exception):
    """Base class for expected command failures."""

    final_state = "failed"
    exit_code = EXIT_FAILED

    def __init__(self, message: str, **details: Any) -> None:
        super().__init__(message)
        self.details = details

    def to_json(self) -> dict[str, Any]:
        document: dict[str, Any] = {"final_state": self.final_state, "error": str(self)}
        if self.details:
            document["details"] = self.details
        return document


class UsageError(ReproError):
    """Bad arguments or input documents."""

    final_state = "usage_error"
    exit_code = EXIT_USAGE


class PackagingError(UsageError):
    """The plugin install is incomplete or is not ziosk-repro-env."""

    final_state = "packaging_error"


class ConfigError(UsageError):
    """config/sync-tablet.json is missing or invalid."""

    final_state = "config_error"


class DeviceError(ReproError):
    """adb failed or the tablet is not in a usable state."""

    final_state = "device_error"


class WrongDeviceError(DeviceError):
    """A command targeted a serial other than the pinned sync tablet."""

    final_state = "wrong_device"


class DeviceOfflineError(DeviceError):
    """The pinned tablet is not attached or did not come back."""

    final_state = "device_offline"


class AgentUiChangedError(DeviceError):
    """The installed JetStream Agent no longer ships the Lab Mode bundle the form driver knows."""

    final_state = "agent_ui_changed"


class HelpersError(DeviceError):
    """The signed Appium helpers are missing, mismatched, or failed to install."""

    final_state = "helpers_invalid"


class AppiumError(ReproError):
    """The Appium server or a WebDriver command failed."""

    final_state = "appium_error"

    def __init__(self, message: str, *, status: int | None = None, error: str | None = None) -> None:
        details = {"status": status, "webdriver_error": error} if status is not None else {}
        super().__init__(message, **details)
        self.status = status
        self.error = error


class FormError(ReproError):
    """The Lab Mode form did not reach an expected state."""

    final_state = "form_failed"


class SiteNotFoundError(ReproError):
    """The Lab Mode site search returned no exact match."""

    final_state = "site_not_found"
    exit_code = EXIT_NEEDS_INPUT


class SiteAmbiguousError(ReproError):
    """The Lab Mode site search returned more than one exact match."""

    final_state = "site_ambiguous"
    exit_code = EXIT_NEEDS_INPUT


class GroupNotFoundError(ReproError):
    """The site's group list has no group with the requested name."""

    final_state = "group_not_found"
    exit_code = EXIT_NEEDS_INPUT


class SelectionNotAppliedError(ReproError):
    """Update Settings was pressed but settings_global.data does not show the selection."""

    final_state = "selection_not_applied"


class SyncFailedError(ReproError):
    """JetStream reported a sync failure or the synced manifest never matched."""

    final_state = "sync_failed"


class SyncStillRunning(ReproError):
    """The wait budget ran out while the sync was still progressing; rerun to resume."""

    final_state = "in_progress"
    exit_code = EXIT_IN_PROGRESS


class VerifyError(ReproError):
    """The pulled content does not match the manifest."""

    final_state = "verify_failed"


class EmulatorSetupError(ReproError):
    """ziosk-emulator Setup failed or printed no terminal state."""

    final_state = "emulator_failed"


class BusyError(ReproError):
    """Another run holds the sync tablet lock."""

    final_state = "busy"
    exit_code = EXIT_IN_PROGRESS
