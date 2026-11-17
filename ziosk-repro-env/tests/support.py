from __future__ import annotations

import base64
import hashlib
import io
import sqlite3
import sys
import tarfile
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any, Callable

TEST_ROOT = Path(__file__).resolve().parent
PLUGIN_ROOT = TEST_ROOT.parent
SCRIPTS_ROOT = PLUGIN_ROOT / "scripts"
CLI = SCRIPTS_ROOT / "repro.py"
FIXTURES = TEST_ROOT / "fixtures"
SERIAL = "544741BE82F7"

if str(SCRIPTS_ROOT) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_ROOT))

from repro_env.config import load_config  # noqa: E402
from repro_env.device import CommandResult, Device  # noqa: E402


def fixture_text(name: str) -> str:
    return (FIXTURES / name).read_text(encoding="utf-8")


def test_config(**overrides: Any):
    return replace(load_config(PLUGIN_ROOT), **overrides)


def jetstream_hash_of(content: bytes) -> str:
    return "$sha256$" + base64.b64encode(hashlib.sha256(content).digest()).decode("ascii")


class FakeRunner:
    """Answers adb argv lists from (predicate, result) rules; records every call."""

    def __init__(self) -> None:
        self.calls: list[list[str]] = []
        self.rules: list[tuple[Callable[[list[str]], bool], Callable[[list[str], bytes | None], CommandResult]]] = []

    def on(self, *fragments: str, stdout: str | bytes = "", returncode: int = 0, stderr: str = "") -> "FakeRunner":
        payload = stdout.encode() if isinstance(stdout, str) else stdout
        self.rules.insert(
            0,
            (
                lambda argv: all(any(fragment in part for part in argv) for fragment in fragments),
                lambda argv, stdin: CommandResult(returncode, payload, stderr.encode()),
            ),
        )
        return self

    def __call__(self, argv: list[str], stdin: bytes | None, timeout: float) -> CommandResult:
        self.calls.append(argv)
        for matches, respond in self.rules:
            if matches(argv):
                return respond(argv, stdin)
        return CommandResult(1, b"", f"no fake rule for {argv}".encode())


def fake_device(runner: FakeRunner) -> Device:
    return Device(SERIAL, pinned_serial=SERIAL, su_path="/system/xbin/su", runner=runner)


def build_manifest_db(path: Path, rows: list[dict[str, Any]]) -> Path:
    columns = (
        "_id", "manifest_file_id", "package_type", "package_name", "package_ver", "file_type", "file_name",
        "file_path", "file_hash", "file_size", "file_is_chunk",
    )
    connection = sqlite3.connect(path)
    connection.execute(f"CREATE TABLE manifest ({', '.join(columns)})")
    for index, row in enumerate(rows, start=1):
        values = {"_id": index, "file_is_chunk": 0, "file_size": 0, "package_ver": "1.0.0+1", "file_type": "File", **row}
        connection.execute(
            f"INSERT INTO manifest ({', '.join(columns)}) VALUES ({', '.join('?' for _ in columns)})",
            tuple(values.get(column) for column in columns),
        )
    connection.commit()
    connection.close()
    return path


def tar_bytes(entries: list[tuple[str, str, bytes | str]]) -> bytes:
    """entries: (kind, name, payload); kind is file, dir, hardlink, or symlink (payload = link target)."""

    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w") as archive:
        for kind, name, payload in entries:
            info = tarfile.TarInfo(name)
            if kind == "file":
                data = payload if isinstance(payload, bytes) else payload.encode()
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
                continue
            if kind == "dir":
                info.type = tarfile.DIRTYPE
            elif kind == "hardlink":
                info.type, info.linkname = tarfile.LNKTYPE, str(payload)
            elif kind == "symlink":
                info.type, info.linkname = tarfile.SYMTYPE, str(payload)
            archive.addfile(info)
    return buffer.getvalue()


SITE_OPTIONS_TXRHLAB = [
    "TXRHLAB5000 | TXRHLAB 5000, in list, item 1 of 6",
    "TXRHLAB9090 | TXRHLAB 9090, in list, item 2 of 6",
    "TXRHLAB9100 | TXRHLAB 9100, in list, item 3 of 6",
    "TXRHLAB9997 | TXRH_ZLAB_QA 9997, in list, item 4 of 6",
    "TXRHLAB9998 | TXRH_LAB_Ziosk_Product_UAT 9998, in list, item 5 of 6",
    "TXRHLAB9999 | TXRH_ZLAB_Content 9999, in list, item 6 of 6",
]
GROUP_OPTIONS_TXRHLAB9090 = [
    "Dining_zMini_UAT, in list, item 1 of 3",
    "TOGO_ZioskPro, in list, item 2 of 3",
    "TOGO_ZMini, in list, item 3 of 3",
]
ROW_HEIGHT = 50


@dataclass
class FakeLabModeForm:
    """Simulates the Agent's Lab Mode WebView as the probes observed it on 544741BE82F7."""

    sites_by_query: dict[str, list[str]]
    groups_by_site: dict[str, list[str]]
    button_returns_to_tree: bool = False
    open: bool = False
    popover: str | None = None
    query: str = ""
    site: str | None = "TXRH0073"
    group: str | None = "Dining_ZMini"
    station: dict[str, str] = field(
        default_factory=lambda: {"Center": "1", "Table": "12", "POS IP Address": "192.168.17.162"}
    )
    focused: str | None = None
    keyboard_shown: bool = False
    editor_actions: list[str] = field(default_factory=list)
    touched_popover: bool = False
    submitted: dict[str, Any] | None = None
    submitted_station: dict[str, str] | None = None
    clicks: list[str] = field(default_factory=list)
    visible_rows: int | None = None
    scroll_offset: int = 0
    scroll_stuck: bool = False
    scrolls: list[dict[str, Any]] = field(default_factory=list)


class FakeSession:
    """Implements the appium_client.Session surface the form driver uses."""

    def __init__(self, form: FakeLabModeForm) -> None:
        self.form = form
        self.session_id = "fake"
        self._texts: dict[str, str] = {}

    def _element(self, key: str, text: str) -> str:
        self._texts[key] = text
        return key

    def _popover_texts(self) -> list[str]:
        form = self.form
        if form.popover == "site":
            return form.sites_by_query.get(form.query, [])
        return form.groups_by_site.get(form.site or "", [])

    def _in_view(self, index: int) -> bool:
        form = self.form
        return form.visible_rows is None or form.scroll_offset <= index < form.scroll_offset + form.visible_rows

    def xpath(self, expression: str) -> list[str]:
        from repro_env import form_driver as fd

        form = self.form
        if not form.open:
            return []
        if form.popover:
            if expression == fd.LIST_OPTIONS:
                return [self._element(f"option:{index}", text) for index, text in enumerate(self._popover_texts())]
            if expression == fd.LIST_SCROLL_AREA:
                return [self._element("webview-area", ""), self._element("list-area", "")]
            if expression == fd.NO_RESULTS and form.popover == "site" and not form.sites_by_query.get(form.query):
                return [self._element("no-results", "No results found.")]
            if expression == fd.DISMISS_BUTTON:
                return [self._element("dismiss", "Dismiss")]
            return []
        if expression == fd.UPDATE_BUTTON:
            if form.touched_popover and not form.button_returns_to_tree:
                return []
            return [self._element("button", "Update Settings")]
        if expression == fd.SITE_FIELD:
            return [self._element("site-field", form.site or "")]
        if expression == fd.SITE_BUTTONS:
            suggestions = [self._element("site-suggestions", "Show suggestions")]
            return [self._element("site-clear", "Show suggestions")] + suggestions if form.site else suggestions
        for label, value in form.station.items():
            if expression == fd.field_tap_area(label):
                return [self._element(f"tap:{label}", "")]
            if expression == fd.field_input(label):
                in_tree = not form.touched_popover or form.focused == label
                return [self._element(f"input:{label}", value)] if in_tree else []
        if expression == fd.GROUP_SPINNER:
            return [self._element("group-spinner", f"{form.group} Group" if form.group else "Group")]
        if expression == fd.CLOSE_BUTTON:
            return [self._element("close", "Close Button")]
        return []

    def text(self, element: str) -> str:
        if element == "button":
            return "Update Settings"
        return self._texts.get(element, "")

    def is_enabled(self, element: str) -> bool:
        return element == "button" and bool(self.form.site and self.form.group)

    def rect(self, element: str) -> dict[str, float]:
        form = self.form
        rows = form.visible_rows or len(self._popover_texts())
        if element == "webview-area":
            return {"x": 0, "y": 0, "width": 600, "height": ROW_HEIGHT * (rows + 6)}
        if element == "list-area":
            return {"x": 0, "y": 0, "width": 500, "height": ROW_HEIGHT * rows}
        index = int(element.split(":", 1)[1])
        return {"x": 0, "y": ROW_HEIGHT * (index - form.scroll_offset), "width": 500, "height": ROW_HEIGHT}

    def scroll(self, element: str, direction: str, percent: float) -> bool:
        form = self.form
        form.scrolls.append({"element": element, "direction": direction, "percent": percent})
        if element != "list-area" or form.scroll_stuck or form.visible_rows is None:
            return False
        step = int(form.visible_rows * percent) * (1 if direction == "down" else -1)
        last_offset = max(len(self._popover_texts()) - form.visible_rows, 0)
        form.scroll_offset = min(max(form.scroll_offset + step, 0), last_offset)
        return form.scroll_offset < last_offset

    def click(self, element: str) -> None:
        form = self.form
        form.clicks.append(element)
        if element.startswith("option:"):
            index = int(element.split(":", 1)[1])
            if form.popover == "site":
                form.site = form.sites_by_query[form.query][index].split(" |", 1)[0]
            elif self._in_view(index):
                name = form.groups_by_site[form.site][index].split(",", 1)[0]
                form.group = None if form.group == name else name
            form.popover = None
        elif element == "site-clear":
            form.site, form.group, form.query = None, None, ""
        elif element == "group-spinner":
            form.popover, form.touched_popover, form.scroll_offset = "group", True, 0
        elif element == "dismiss":
            form.popover = None
        elif element == "close":
            form.open = False
        elif element.startswith("tap:"):
            form.focused, form.keyboard_shown = element.split(":", 1)[1], True
        elif element == "button" and not form.keyboard_shown:
            form.submitted = {"site": form.site, "group": form.group}
            form.submitted_station = dict(form.station)
            form.open = False

    def clear(self, element: str) -> None:
        if element.startswith("input:"):
            self.form.station[element.split(":", 1)[1]] = ""
        else:
            self.form.query = ""

    def send_keys(self, element: str, text: str) -> None:
        if element.startswith("input:"):
            self.form.station[element.split(":", 1)[1]] += text
            return
        self.form.query = text
        self.form.popover, self.form.touched_popover = "site", True

    def execute(self, script: str, args: dict[str, Any] | None = None) -> Any:
        if script == "mobile: isKeyboardShown":
            return self.form.keyboard_shown
        if script == "mobile: performEditorAction":
            self.form.editor_actions.append((args or {})["action"])
            self.form.keyboard_shown = False
        return None

    def page_source(self) -> str:
        return "<hierarchy/>"

    def screenshot_png(self) -> bytes:
        return b""


class FakeFormDevice:
    """The adb surface LabModeForm needs: foreground, broadcast, device_time."""

    def __init__(self, form: FakeLabModeForm, settings_activity: str) -> None:
        self.form = form
        self.settings_activity = settings_activity
        self.broadcasts = 0

    def foreground(self) -> str:
        return self.settings_activity if self.form.open else "com.ttm.zapp/com.ttm.zapp.ZActivity"

    def broadcast(self, action: str) -> None:
        self.broadcasts += 1
        self.form.open, self.form.popover, self.form.touched_popover = True, None, False

    def device_time(self) -> str:
        return "2026-09-29 13:46:23"


class FakeClock:
    def __init__(self) -> None:
        self.now = 0.0

    def __call__(self) -> float:
        return self.now

    def sleep(self, seconds: float) -> None:
        self.now += seconds
