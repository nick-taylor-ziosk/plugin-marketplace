"""The tool's own Appium server on a dedicated port, started and stopped around the form step."""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path
from typing import IO, Any, Callable

from .appium_client import server_status, wait_until
from .config import TabletConfig
from .errors import AppiumError


class AppiumServer:
    """Reuses a server already answering on the port, and only stops servers it started."""

    def __init__(
        self,
        config: TabletConfig,
        log_dir: Path,
        *,
        which: Callable[[str], str | None] = shutil.which,
        popen: Callable[..., Any] = subprocess.Popen,
        status: Callable[[str], Any] = server_status,
    ) -> None:
        self.config = config
        self.url = config.appium_url
        self.log_path = log_dir / f"appium-{config.appium_port}.log"
        self.owned = False
        self._which = which
        self._popen = popen
        self._status = status
        self._process: Any = None
        self._log: IO[bytes] | None = None

    def _command(self) -> list[str]:
        for command in self.config.appium_commands:
            executable = self._which(command[0])
            if executable:
                return [executable, *command[1:]]
        raise AppiumError("neither appium nor npx is on PATH; install Node.js and Appium 3")

    def start(self) -> "AppiumServer":
        if self._status(self.url):
            return self
        argv = [*self._command(), "--port", str(self.config.appium_port), "--log-timestamp", "--log-no-colors"]
        self.log_path.parent.mkdir(parents=True, exist_ok=True)
        self._log = self.log_path.open("ab")
        flags = subprocess.CREATE_NEW_PROCESS_GROUP if sys.platform == "win32" else 0
        self._process = self._popen(argv, stdout=self._log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=flags)
        self.owned = True
        if not wait_until(lambda: self._status(self.url), timeout=self.config.appium_startup_seconds, interval=1):
            self.stop()
            raise AppiumError(f"Appium did not answer {self.url}/status; see {self.log_path}")
        return self

    def stop(self) -> None:
        if self._process is not None and self.owned:
            if sys.platform == "win32":
                subprocess.run(["taskkill", "/PID", str(self._process.pid), "/T", "/F"], capture_output=True, check=False)
            else:
                self._process.terminate()
            try:
                self._process.wait(timeout=20)
            except subprocess.TimeoutExpired:
                self._process.kill()
        self._process = None
        self.owned = False
        if self._log is not None:
            self._log.close()
            self._log = None

    def __enter__(self) -> "AppiumServer":
        return self.start()

    def __exit__(self, *_: object) -> None:
        self.stop()
