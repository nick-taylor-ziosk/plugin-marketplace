"""Drives the JetStream Agent's Lab Mode form (a WebView) through one Appium session.

Every field is set: Site, Group, Center, Table, and POS IP Address.
"""

from __future__ import annotations

import ipaddress
import re
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

from .appium_client import Session, wait_until
from .config import TabletConfig
from .device import Device
from .errors import AppiumError, FormError, GroupNotFoundError, SiteAmbiguousError, SiteNotFoundError, UsageError

UPDATE_BUTTON = "//*[@text='Update Settings']"
CLOSE_BUTTON = "//*[@text='Close Button']"
DISMISS_BUTTON = "//android.widget.Button[@text='Dismiss']"
SITE_FIELD = "//*[@text='Site']/following::android.widget.EditText[1]"
SITE_BUTTONS = "//*[@text='Site']/following::android.widget.Spinner[@text='Show suggestions']"
GROUP_SPINNER = "//android.widget.Spinner[contains(@text, 'Group')]"
CENTER, TABLE, POS_IP = "Center", "Table", "POS IP Address"
LIST_OPTIONS = "//*[contains(@text, ', in list, item ')]"
LIST_SCROLL_AREA = "//*[@scrollable='true'][.//*[contains(@text, ', in list, item ')]]"
NO_RESULTS = "//*[@text='No results found.']"
SERVER_RESULT_LIMIT = 10
MAX_LIST_SCROLLS = 6
LIST_SCROLL_PERCENT = 0.5
ZAPP_RECLAIM_SECONDS = 75

_SITE_OPTION = re.compile(r"^(?P<code>[^|]+?) \| (?P<name>.+), in list, item (?P<index>\d+) of (?P<total>\d+)$")
_GROUP_OPTION = re.compile(r"^(?P<name>.+), in list, item (?P<index>\d+) of (?P<total>\d+)$")


@dataclass(frozen=True)
class SiteOption:
    code: str
    name: str
    total: int

    @property
    def label(self) -> str:
        return f"{self.code} | {self.name}"


def parse_site_option(text: str) -> SiteOption | None:
    match = _SITE_OPTION.match(text)
    return SiteOption(match["code"].strip(), match["name"].strip(), int(match["total"])) if match else None


def parse_group_option(text: str) -> str | None:
    match = _GROUP_OPTION.match(text)
    return match["name"].strip() if match else None


def field_tap_area(label: str) -> str:
    return f"//*[@text='{label}']/following::android.view.View[@clickable='true'][1]"


def field_input(label: str) -> str:
    return f"//android.widget.EditText[contains(@hint, '{label}')]"


@dataclass(frozen=True)
class Station:
    center: str
    table: str
    pos_ip: str

    def __post_init__(self) -> None:
        for name, value in (("center", self.center), ("table", self.table)):
            if not re.fullmatch(r"-?\d+", value):
                raise UsageError(f"{name} must be a whole number, not {value!r}")
        try:
            ipaddress.ip_address(self.pos_ip)
        except ValueError:
            raise UsageError(f"POS IP address {self.pos_ip!r} is not an IPv4 or IPv6 address") from None

    def by_label(self) -> dict[str, str]:
        return {CENTER: self.center, TABLE: self.table, POS_IP: self.pos_ip}


def scroll_direction(area: dict[str, float], option: dict[str, float]) -> str | None:
    if option["y"] + option["height"] > area["y"] + area["height"]:
        return "down"
    if option["y"] < area["y"]:
        return "up"
    return None


@dataclass
class FormResult:
    site: SiteOption | None = None
    site_options: list[str] = field(default_factory=list)
    groups: list[str] = field(default_factory=list)
    submitted: bool = False
    submitted_at_device: str | None = None
    timings: dict[str, float] = field(default_factory=dict)


class Evidence:
    def __init__(self, directory: Path | None) -> None:
        self.directory = directory

    def page(self, session: Session, name: str) -> None:
        if self.directory is None:
            return
        self.directory.mkdir(parents=True, exist_ok=True)
        try:
            (self.directory / f"{name}.xml").write_text(session.page_source(), encoding="utf-8")
        except AppiumError:
            pass

    def screenshot(self, session: Session, name: str) -> None:
        if self.directory is None:
            return
        self.directory.mkdir(parents=True, exist_ok=True)
        try:
            (self.directory / f"{name}.png").write_bytes(session.screenshot_png())
        except AppiumError:
            pass


class LabModeForm:
    def __init__(
        self,
        session: Session,
        device: Device,
        config: TabletConfig,
        evidence: Evidence,
        *,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self.session = session
        self.device = device
        self.config = config
        self.evidence = evidence
        self._clock = clock
        self._sleep = sleep
        self._opened_at: float | None = None
        self._button: str | None = None
        self.result = FormResult()

    def _wait(self, probe: Callable[[], object], timeout: float) -> object:
        return wait_until(probe, timeout=timeout, clock=self._clock, sleep=self._sleep)

    def _elapsed(self) -> float:
        return 0.0 if self._opened_at is None else self._clock() - self._opened_at

    def _mark(self, name: str) -> None:
        self.result.timings[name] = round(self._elapsed(), 1)

    def settings_in_front(self) -> bool:
        return self.device.foreground() == self.config.settings_activity

    def close_if_open(self) -> None:
        if not self.settings_in_front():
            return
        dismiss = self.session.xpath(DISMISS_BUTTON)
        if dismiss:
            self.session.click(dismiss[0])
        close = self._wait(lambda: self.session.xpath(CLOSE_BUTTON), timeout=8)
        if close:
            self.session.click(close[0])
        if self._wait(lambda: not self.settings_in_front(), timeout=10):
            return
        if not self._wait(lambda: not self.settings_in_front(), timeout=ZAPP_RECLAIM_SECONDS):
            raise FormError("a Lab Mode page was already open and could not be closed")

    def open_fresh(self) -> None:
        self.close_if_open()
        self.device.broadcast(self.config.settings_broadcast)
        button = self._wait(lambda: self.session.xpath(UPDATE_BUTTON), timeout=20)
        if not button or not self.settings_in_front():
            raise FormError("Lab Mode page did not open")
        self._opened_at = self._clock()
        self._button = button[0]
        self.evidence.page(self.session, "01-open")
        self._mark("opened")

    def _options(self) -> list[tuple[str, str]]:
        return [(element, self.session.text(element)) for element in self.session.xpath(LIST_OPTIONS)]

    def _site_and_group_empty(self) -> bool:
        site = self.session.xpath(SITE_FIELD)
        group = self.session.xpath(GROUP_SPINNER)
        return bool(site and group) and self.session.text(site[0]) == "" and self.session.text(group[0]) == "Group"

    def clear_site(self) -> None:
        """A saved site shows a clear button left of the suggestions button; it empties Site and Group together."""

        field_ = self._wait(lambda: self.session.xpath(SITE_FIELD), timeout=self.config.timeouts.options_seconds)
        if not field_:
            raise FormError("Site field not found")
        if self.session.text(field_[0]) == "":
            return
        buttons = self.session.xpath(SITE_BUTTONS)
        if len(buttons) != 2:
            raise FormError("Site clear button not found")
        self.session.click(buttons[0])
        if not self._wait(self._site_and_group_empty, timeout=5):
            raise FormError("Site and Group did not empty after the Site clear button was tapped")
        self.evidence.page(self.session, "01-site-cleared")
        self._mark("site_cleared")

    def search(self, query: str) -> list[tuple[str, SiteOption]]:
        self.clear_site()
        field_ = self._wait(lambda: self.session.xpath(SITE_FIELD), timeout=self.config.timeouts.options_seconds)
        if not field_:
            raise FormError("Site field not found")
        self.session.click(field_[0])
        self.session.clear(field_[0])
        self.session.send_keys(field_[0], query)
        settled = self._wait(
            lambda: self._options() or self.session.xpath(NO_RESULTS), timeout=self.config.timeouts.options_seconds
        )
        self.evidence.page(self.session, "02-site-results")
        self._mark("site_results")
        if not settled:
            raise FormError(f"site search for {query!r} returned neither results nor 'No results found.'")
        found = self._options()
        self.result.site_options = [text for _, text in found]
        return [(element, option) for element, option in ((e, parse_site_option(t)) for e, t in found) if option]

    def choose_site(self, site_code: str) -> SiteOption:
        found = self.search(site_code)
        matches = [(element, option) for element, option in found if option.code == site_code]
        if not matches:
            truncated = bool(found) and found[0][1].total >= SERVER_RESULT_LIMIT
            raise SiteNotFoundError(
                f"Lab Mode has no site with code {site_code}",
                options=[option.label for _, option in found],
                possibly_truncated=truncated,
            )
        if len(matches) > 1:
            raise SiteAmbiguousError(
                f"Lab Mode lists {len(matches)} sites with code {site_code}", options=[o.label for _, o in matches]
            )
        return self.pick_site(*matches[0])

    def pick_site(self, element: str, option: SiteOption) -> SiteOption:
        self.session.click(element)
        self.result.site = option
        self._sleep(0.5)
        self.evidence.page(self.session, "03-site-chosen")
        self._mark("site_chosen")
        return option

    def open_groups(self) -> list[tuple[str, str]]:
        spinner = self._wait(lambda: self.session.xpath(GROUP_SPINNER), timeout=self.config.timeouts.options_seconds)
        if not spinner:
            raise FormError("Group field not found after choosing the site")
        self.session.click(spinner[0])
        found = self._wait(self._options, timeout=self.config.timeouts.options_seconds) or []
        self.evidence.page(self.session, "04-group-list")
        self._mark("group_list")
        groups = [(element, name) for element, name in ((e, parse_group_option(t)) for e, t in found) if name]
        if not groups:
            raise FormError("the site's group list did not load")
        self.result.groups = [name for _, name in groups]
        return groups

    def _group_option(self, group_name: str) -> str | None:
        matches = [element for element, text in self._options() if parse_group_option(text) == group_name]
        return matches[0] if len(matches) == 1 else None

    def _list_area(self) -> tuple[str, dict[str, float]] | None:
        """The WebView and the popup both scroll and hold the options; the smaller one is the popup."""

        areas = [(element, self.session.rect(element)) for element in self.session.xpath(LIST_SCROLL_AREA)]
        return min(areas, key=lambda area: area[1]["width"] * area[1]["height"], default=None)

    def reveal_group(self, element: str, group_name: str) -> str:
        """Options past the popup edge ignore clicks, so scroll the popup until the option sits inside it."""

        scrolls = 0
        while True:
            area = self._list_area()
            direction = scroll_direction(area[1], self.session.rect(element)) if area else None
            if direction is None:
                return element
            if scrolls == MAX_LIST_SCROLLS:
                raise FormError(f"{group_name} stayed outside the group list after {scrolls} scrolls")
            self.session.scroll(area[0], direction, LIST_SCROLL_PERCENT)
            scrolls += 1
            self._sleep(0.5)
            self.evidence.page(self.session, f"04-group-scroll-{scrolls}")
            refreshed = self._group_option(group_name)
            if refreshed is None:
                raise FormError(f"{group_name} disappeared from the group list while scrolling")
            element = refreshed

    def choose_group(self, group_name: str) -> None:
        matches = [element for element, name in self.open_groups() if name == group_name]
        if len(matches) != 1:
            raise GroupNotFoundError(f"site offers no single group named {group_name}", groups=self.result.groups)
        self.session.click(self.reveal_group(matches[0], group_name))
        expected = f"{group_name} Group"
        shown = self._wait(
            lambda: [text for text in map(self.session.text, self.session.xpath(GROUP_SPINNER)) if text == expected],
            timeout=5,
        )
        if not shown:
            raise FormError(f"Group field does not show {group_name} after choosing it")
        self.evidence.page(self.session, "05-group-chosen")
        self._mark("group_chosen")

    def _field_shows(self, label: str, value: str) -> bool:
        return any(self.session.text(element) == value for element in self.session.xpath(field_input(label)))

    def fill_field(self, label: str, value: str) -> None:
        """Once a list has been opened the inputs leave the tree until their field is tapped."""

        area = self._wait(lambda: self.session.xpath(field_tap_area(label)), timeout=self.config.timeouts.options_seconds)
        if not area:
            raise FormError(f"{label} field not found")
        self.session.click(area[0])
        entry = self._wait(lambda: self.session.xpath(field_input(label)), timeout=5)
        if not entry:
            raise FormError(f"{label} did not open for typing after it was tapped")
        self.session.clear(entry[0])
        self.session.send_keys(entry[0], value)
        if not self._wait(lambda: self._field_shows(label, value), timeout=5):
            raise FormError(f"{label} does not show {value} after typing it")
        self._mark(f"{label.split()[0].lower()}_filled")

    def fill_station(self, station: Station) -> None:
        for label, value in station.by_label().items():
            self.fill_field(label, value)
        self.evidence.page(self.session, "06-station-filled")
        self.press_enter()

    def press_enter(self) -> None:
        """The keyboard covers Update Settings until its green arrow key is pressed."""

        self.session.execute("mobile: performEditorAction", {"action": "go"})
        if not self._wait(lambda: not self.session.execute("mobile: isKeyboardShown"), timeout=5):
            raise FormError("the keyboard stayed open after Enter")
        self.evidence.page(self.session, "07-keyboard-closed")
        self._mark("keyboard_closed")

    def _ready_button(self, element: str | None) -> bool:
        if element is None:
            return False
        try:
            return self.session.text(element) == "Update Settings" and self.session.is_enabled(element)
        except AppiumError:
            return False

    def _update_button(self) -> str:
        """The handle cached at open stays valid after popovers hide the button from fresh lookups."""

        if self._ready_button(self._button):
            return self._button
        fresh = self._wait(lambda: self.session.xpath(UPDATE_BUTTON), timeout=self.config.timeouts.button_seconds)
        if fresh and self._ready_button(fresh[0]):
            return fresh[0]
        raise FormError("Update Settings is not present and enabled")

    def require_update_button(self) -> None:
        self._update_button()
        self._mark("update_ready")

    def submit(self) -> None:
        element = self._update_button()
        if self._elapsed() > self.config.timeouts.form_budget_seconds:
            raise FormError(f"form took {self._elapsed():.0f}s, past the {self.config.timeouts.form_budget_seconds:.0f}s budget")
        self.result.submitted_at_device = self.device.device_time()
        self.session.click(element)
        self.result.submitted = True
        self._mark("submitted")
        self._wait(lambda: not self.settings_in_front(), timeout=15)

    def cancel(self) -> None:
        try:
            self.close_if_open()
        except (FormError, AppiumError):
            pass


def fill_lab_mode(form: LabModeForm, site_code: str, group_name: str, station: Station, *, submit: bool) -> FormResult:
    form.open_fresh()
    try:
        form.choose_site(site_code)
        form.choose_group(group_name)
        form.fill_station(station)
        if submit:
            form.submit()
        else:
            form.require_update_button()
            form.cancel()
    except Exception:
        form.evidence.page(form.session, "99-failure")
        form.evidence.screenshot(form.session, "99-failure")
        if not form.result.submitted:
            form.cancel()
        raise
    return form.result


def lookup_matching(form: LabModeForm, query: str, matches: Callable[[str], bool]) -> tuple[list[SiteOption], FormResult]:
    """Search by prefix; when exactly one option satisfies `matches`, also list that site's groups."""

    form.open_fresh()
    try:
        found = form.search(query)
        chosen = [(element, option) for element, option in found if matches(option.code)]
        if len(chosen) == 1:
            form.pick_site(*chosen[0])
            form.open_groups()
        return [option for _, option in found], form.result
    finally:
        form.cancel()


def lookup_sites(form: LabModeForm, query: str, *, site_code: str | None = None) -> FormResult:
    form.open_fresh()
    try:
        if site_code:
            form.choose_site(site_code)
            form.open_groups()
        else:
            form.search(query)
    finally:
        form.cancel()
    return form.result
