"""Minimal W3C WebDriver client for the dedicated Appium UiAutomator2 server."""

from __future__ import annotations

import base64
import json
import time
import urllib.error
import urllib.request
from typing import Any, Callable, TypeVar

from .errors import AppiumError

ELEMENT_KEY = "element-6066-11e4-a52e-4f735466cecf"
T = TypeVar("T")


def request_json(base_url: str, method: str, path: str, body: Any = None, *, timeout: float = 60.0) -> Any:
    data = None if body is None else json.dumps(body).encode("utf-8")
    request = urllib.request.Request(
        base_url.rstrip("/") + path,
        data=data,
        method=method,
        headers={"Content-Type": "application/json; charset=utf-8"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = response.read()
    except urllib.error.HTTPError as exc:
        with exc:
            raise _webdriver_error(method, path, exc.code, exc.read()) from None
    except (urllib.error.URLError, TimeoutError, ConnectionError) as exc:
        raise AppiumError(f"{method} {path} failed: {exc}") from None
    if not payload:
        return None
    document = json.loads(payload.decode("utf-8"))
    return document.get("value") if isinstance(document, dict) else None


def _webdriver_error(method: str, path: str, status: int, payload: bytes) -> AppiumError:
    error, message = "unknown error", payload[:400].decode("utf-8", "replace")
    try:
        value = json.loads(payload.decode("utf-8")).get("value") or {}
        error = value.get("error", error)
        message = value.get("message", message)
    except (ValueError, AttributeError):
        pass
    return AppiumError(f"{method} {path} -> HTTP {status} {error}: {message[:300]}", status=status, error=error)


def server_status(base_url: str, *, timeout: float = 3.0) -> Any:
    try:
        return request_json(base_url, "GET", "/status", timeout=timeout)
    except AppiumError:
        return None


def wait_until(
    probe: Callable[[], T],
    *,
    timeout: float,
    interval: float = 0.5,
    clock: Callable[[], float] = time.monotonic,
    sleep: Callable[[float], None] = time.sleep,
) -> T | None:
    deadline = clock() + timeout
    while True:
        result = probe()
        if result:
            return result
        if clock() >= deadline:
            return None
        sleep(interval)


class Session:
    """One WebDriver session; element handles are plain id strings."""

    def __init__(self, base_url: str, session_id: str, *, command_timeout: float = 60.0) -> None:
        self.base_url = base_url.rstrip("/")
        self.session_id = session_id
        self.command_timeout = command_timeout

    @classmethod
    def create(cls, base_url: str, capabilities: dict[str, Any], *, timeout: float = 180.0) -> "Session":
        body = {"capabilities": {"alwaysMatch": capabilities, "firstMatch": [{}]}}
        value = request_json(base_url, "POST", "/session", body, timeout=timeout)
        if not isinstance(value, dict) or not value.get("sessionId"):
            raise AppiumError(f"session creation returned no sessionId: {value!r}")
        return cls(base_url, value["sessionId"])

    def command(self, method: str, path: str, body: Any = None) -> Any:
        return request_json(
            self.base_url, method, f"/session/{self.session_id}{path}", body, timeout=self.command_timeout
        )

    def find_all(self, using: str, value: str) -> list[str]:
        found = self.command("POST", "/elements", {"using": using, "value": value}) or []
        return [item[ELEMENT_KEY] for item in found]

    def xpath(self, expression: str) -> list[str]:
        return self.find_all("xpath", expression)

    def text(self, element: str) -> str:
        return self.command("GET", f"/element/{element}/text") or ""

    def attribute(self, element: str, name: str) -> str | None:
        return self.command("GET", f"/element/{element}/attribute/{name}")

    def is_enabled(self, element: str) -> bool:
        return bool(self.command("GET", f"/element/{element}/enabled"))

    def rect(self, element: str) -> dict[str, float]:
        value = self.command("GET", f"/element/{element}/rect")
        if not isinstance(value, dict):
            raise AppiumError(f"element {element} returned no rect: {value!r}")
        return value

    def scroll(self, element: str, direction: str, percent: float) -> bool:
        args = {"elementId": element, "direction": direction, "percent": percent}
        return bool(self.execute("mobile: scrollGesture", args))

    def click(self, element: str) -> None:
        self.command("POST", f"/element/{element}/click", {})

    def clear(self, element: str) -> None:
        self.command("POST", f"/element/{element}/clear", {})

    def send_keys(self, element: str, text: str) -> None:
        self.command("POST", f"/element/{element}/value", {"text": text})

    def execute(self, script: str, args: dict[str, Any] | None = None) -> Any:
        return self.command("POST", "/execute/sync", {"script": script, "args": [args or {}]})

    def page_source(self) -> str:
        return self.command("GET", "/source") or ""

    def screenshot_png(self) -> bytes:
        return base64.b64decode(self.command("GET", "/screenshot") or "")

    def delete(self) -> None:
        request_json(self.base_url, "DELETE", f"/session/{self.session_id}", timeout=self.command_timeout)

    def __enter__(self) -> "Session":
        return self

    def __exit__(self, *_: object) -> None:
        try:
            self.delete()
        except AppiumError:
            pass
