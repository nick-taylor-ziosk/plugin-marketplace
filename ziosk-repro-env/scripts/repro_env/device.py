"""The only module that runs adb; every call is pinned to the sync tablet's serial."""

from __future__ import annotations

import re
import shlex
import subprocess
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import IO, Any, Callable, Iterator

from .errors import DeviceError, DeviceOfflineError, WrongDeviceError


@dataclass(frozen=True)
class CommandResult:
    returncode: int
    stdout: bytes
    stderr: bytes

    @property
    def text(self) -> str:
        return self.stdout.decode("utf-8", "replace")


Runner = Callable[[list[str], "bytes | None", float], CommandResult]


def run_process(argv: list[str], stdin: bytes | None, timeout: float) -> CommandResult:
    try:
        completed = subprocess.run(argv, input=stdin, capture_output=True, timeout=timeout, check=False)
    except FileNotFoundError as exc:
        raise DeviceError(f"{argv[0]} not found on PATH") from exc
    except subprocess.TimeoutExpired as exc:
        raise DeviceError(f"{' '.join(argv[3:6])} timed out after {timeout:.0f}s") from exc
    return CommandResult(completed.returncode, completed.stdout, completed.stderr)


@dataclass(frozen=True)
class PackageInfo:
    package: str
    version_name: str | None
    version_code: int | None
    signatures: str | None


_VERSION_NAME = re.compile(r"^\s*versionName=(\S+)", re.MULTILINE)
_VERSION_CODE = re.compile(r"^\s*versionCode=(\d+)", re.MULTILINE)
_SIGNATURES = re.compile(r"signatures:\[([0-9a-f, ]*)\]")
_FOCUS = re.compile(r"mCurrentFocus=Window\{\S+ \S+ ([^}\s]+)\}")


def parse_package_info(package: str, dumpsys: str) -> PackageInfo | None:
    if f"Package [{package}]" not in dumpsys:
        return None
    name = _VERSION_NAME.search(dumpsys)
    code = _VERSION_CODE.search(dumpsys)
    signatures = _SIGNATURES.search(dumpsys)
    version_name = name.group(1) if name else None
    return PackageInfo(
        package=package,
        version_name=None if version_name == "null" else version_name,
        version_code=int(code.group(1)) if code else None,
        signatures=signatures.group(1).strip() if signatures else None,
    )


def parse_focus(dumpsys_window: str) -> str | None:
    match = _FOCUS.search(dumpsys_window)
    return match.group(1) if match else None


class Device:
    def __init__(
        self,
        serial: str,
        *,
        pinned_serial: str,
        su_path: str,
        runner: Runner = run_process,
        popen: Callable[..., Any] = subprocess.Popen,
        adb: str = "adb",
    ) -> None:
        if serial != pinned_serial:
            raise WrongDeviceError(f"refusing {serial}: only the pinned sync tablet {pinned_serial} may be used")
        self.serial = serial
        self.su_path = su_path
        self._runner = runner
        self._popen = popen
        self._adb = adb

    def adb(self, *args: str, stdin: bytes | None = None, timeout: float = 60, check: bool = True) -> CommandResult:
        result = self._runner([self._adb, "-s", self.serial, *args], stdin, timeout)
        if check and result.returncode != 0:
            detail = (result.stderr or result.stdout).decode("utf-8", "replace").strip()[:300]
            raise DeviceError(f"adb {' '.join(args)[:120]} failed ({result.returncode}): {detail}")
        return result

    def shell(self, command: str, *, timeout: float = 60, check: bool = True) -> str:
        return self.adb("shell", command, timeout=timeout, check=check).text

    def state(self) -> str | None:
        result = self.adb("get-state", timeout=15, check=False)
        return result.text.strip() if result.returncode == 0 else None

    def require_online(self) -> None:
        if self.state() != "device":
            raise DeviceOfflineError(f"sync tablet {self.serial} is not attached as an adb device")

    def getprop(self, name: str) -> str:
        return self.shell(f"getprop {shlex.quote(name)}", timeout=15).strip()

    def boot_completed(self) -> bool:
        return self.getprop("sys.boot_completed") == "1"

    def foreground(self) -> str | None:
        return parse_focus(self.shell("dumpsys window", timeout=30))

    def read_text(self, path: str) -> str | None:
        result = self.adb("exec-out", "cat", path, timeout=30, check=False)
        if result.returncode != 0 or b"No such file" in result.stdout[:200]:
            return None
        return result.text

    def read_protected(self, path: str, *, timeout: float = 120) -> bytes:
        result = self.adb("exec-out", self.su_path, "0", "cat", path, timeout=timeout, check=False)
        if result.returncode != 0 or not result.stdout:
            detail = result.stderr.decode("utf-8", "replace").strip()[:200]
            raise DeviceError(f"cannot read {path} through su: {detail or 'empty output'}")
        return result.stdout

    def sqlite_scalar(self, database: str, sql: str) -> str | None:
        result = self.adb("shell", f"sqlite3 {shlex.quote(database)}", stdin=(sql + "\n").encode(), timeout=30, check=False)
        text = result.text.strip()
        if result.returncode != 0 or text.startswith("Error"):
            return None
        return text

    def package_info(self, package: str) -> PackageInfo | None:
        return parse_package_info(package, self.shell(f"dumpsys package {shlex.quote(package)}", timeout=30))

    def package_path(self, package: str) -> str | None:
        text = self.shell(f"pm path {shlex.quote(package)}", timeout=30, check=False).strip()
        return text[len("package:"):].splitlines()[0].strip() if text.startswith("package:") else None

    def broadcast(self, action: str) -> None:
        self.shell(f"am broadcast -a {shlex.quote(action)}", timeout=30)

    def install(self, apk: Path) -> str:
        result = self.adb("install", "-r", str(apk), timeout=300)
        return result.text.strip()

    def pull_file(self, remote: str, local: Path) -> None:
        local.parent.mkdir(parents=True, exist_ok=True)
        self.adb("pull", remote, str(local), timeout=300)

    def device_time(self) -> str:
        return self.shell("date '+%Y-%m-%d %H:%M:%S'", timeout=15).strip()

    def list_files(self, directory: str, *, max_depth: int = 1) -> list[str]:
        text = self.shell(f"find {shlex.quote(directory)} -maxdepth {max_depth} -type f", timeout=60, check=False)
        return sorted(line.strip() for line in text.splitlines() if line.strip().startswith(directory))

    def exists(self, path: str) -> bool:
        return self.shell(f"[ -e {shlex.quote(path)} ] && echo yes || echo no", timeout=15).strip() == "yes"

    @contextmanager
    def stream_protected(self, shell_command: str, *, timeout: float = 3600) -> Iterator[IO[bytes]]:
        argv = [self._adb, "-s", self.serial, "exec-out", self.su_path, "0", "sh", "-c", shell_command]
        with tempfile.TemporaryFile() as errors:
            process = self._popen(argv, stdout=subprocess.PIPE, stderr=errors)
            try:
                yield process.stdout
            finally:
                process.stdout.close()
                try:
                    returncode = process.wait(timeout=timeout)
                except subprocess.TimeoutExpired:
                    process.kill()
                    raise DeviceError(f"streaming {shell_command[:80]!r} timed out") from None
                errors.seek(0)
                detail = errors.read().decode("utf-8", "replace").strip()
            if returncode != 0:
                raise DeviceError(f"streaming {shell_command[:80]!r} failed ({returncode}): {detail[:300]}")
