"""One host lock per sync tablet serial, so a single tablet serves a single queue."""

from __future__ import annotations

import json
import os
import socket
import sys
import time
from pathlib import Path
from typing import Any, Callable

from .errors import BusyError

PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
STILL_ACTIVE = 259


def process_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    if sys.platform == "win32":
        import ctypes

        kernel32 = ctypes.windll.kernel32
        handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
        if not handle:
            return False
        try:
            exit_code = ctypes.c_ulong()
            if not kernel32.GetExitCodeProcess(handle, ctypes.byref(exit_code)):
                return False
            return exit_code.value == STILL_ACTIVE
        finally:
            kernel32.CloseHandle(handle)
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


class TabletLock:
    def __init__(
        self,
        directory: Path,
        serial: str,
        *,
        owner: dict[str, Any],
        alive: Callable[[int], bool] = process_alive,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self.path = directory / f"{serial}.lock"
        self.owner = owner
        self._alive = alive
        self._clock = clock
        self._sleep = sleep
        self._held = False

    def holder(self) -> dict[str, Any] | None:
        try:
            return json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None

    def _try_acquire(self) -> bool:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        try:
            descriptor = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
        except FileExistsError:
            holder = self.holder()
            same_host = holder is not None and holder.get("host") == socket.gethostname()
            if holder is not None and same_host and not self._alive(int(holder.get("pid", 0))):
                self.path.unlink(missing_ok=True)
                return self._try_acquire()
            return False
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump({**self.owner, "pid": os.getpid(), "host": socket.gethostname(), "acquired": time.time()}, stream)
        self._held = True
        return True

    def acquire(self, *, wait_seconds: float = 0, poll_seconds: float = 5) -> "TabletLock":
        deadline = self._clock() + wait_seconds
        while not self._try_acquire():
            if self._clock() >= deadline:
                raise BusyError(f"sync tablet is busy: {self.path} is held", holder=self.holder())
            self._sleep(poll_seconds)
        return self

    def release(self) -> None:
        if self._held:
            self.path.unlink(missing_ok=True)
            self._held = False

    def __enter__(self) -> "TabletLock":
        return self

    def __exit__(self, *_: object) -> None:
        self.release()
