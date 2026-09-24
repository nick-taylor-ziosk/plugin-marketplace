"""Jira Cloud REST v2 client: token pagination, bulk fetch, paced retries, and a request budget."""

from __future__ import annotations

import email.utils
import http.client
import json
import random
import socket
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable, Iterable, Mapping, Protocol, Sequence

from . import __version__
from .credentials import Credentials, redact
from .errors import BudgetExceededError, JiraHttpError, OperationalError, TransportError
from .keys import batched, natural_key, sort_keys

SEARCH_PATH = "/rest/api/2/search/jql"
BULK_FETCH_PATH = "/rest/api/2/issue/bulkfetch"


@dataclass(frozen=True)
class TransportResponse:
    status: int
    headers: Mapping[str, str]
    body: bytes


class Transport(Protocol):
    def send(
        self,
        method: str,
        url: str,
        headers: Mapping[str, str],
        body: bytes | None,
        timeout: float,
    ) -> TransportResponse: ...


class UrllibTransport:
    """Real HTTPS transport; HTTP errors become responses, socket errors become TransportError."""

    def send(
        self,
        method: str,
        url: str,
        headers: Mapping[str, str],
        body: bytes | None,
        timeout: float,
    ) -> TransportResponse:
        request = urllib.request.Request(url, data=body, method=method, headers=dict(headers))
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                return TransportResponse(
                    status=response.status,
                    headers={name.lower(): value for name, value in response.headers.items()},
                    body=response.read(),
                )
        except urllib.error.HTTPError as exc:
            headers = {name.lower(): value for name, value in (exc.headers or {}).items()}
            try:
                payload = exc.read()
            except OSError:
                payload = b""
            return TransportResponse(status=exc.code, headers=headers, body=payload)
        except (urllib.error.URLError, ConnectionError, TimeoutError, socket.timeout, http.client.HTTPException) as exc:
            reason = getattr(exc, "reason", None) or exc.__class__.__name__
            raise TransportError(f"connection to Jira failed: {reason}") from None


@dataclass(frozen=True)
class RetryPolicy:
    max_retries: int = 5
    base_seconds: float = 1.0
    max_seconds: float = 16.0
    retry_after_cap_seconds: float = 60.0
    statuses: frozenset[int] = frozenset({429, 502, 503, 504})


DEFAULT_RETRY = RetryPolicy()


@dataclass(frozen=True)
class SearchResult:
    issues: tuple[dict[str, Any], ...]
    keys: tuple[str, ...]
    pages: int
    complete: bool
    reason: str | None
    raw_pages: tuple[Any, ...] = field(default=(), repr=False)


@dataclass(frozen=True)
class BulkResult:
    issues: tuple[dict[str, Any], ...]
    unreadable: tuple[str, ...]
    raw: tuple[Any, ...] = field(default=(), repr=False)


class JiraClient:
    def __init__(
        self,
        credentials: Credentials,
        transport: Transport | None = None,
        *,
        pacing_seconds: float = 0.2,
        retry: RetryPolicy = DEFAULT_RETRY,
        request_budget: int = 400,
        timeout: float = 30.0,
        sleep: Callable[[float], None] = time.sleep,
        monotonic: Callable[[], float] = time.monotonic,
        rng: random.Random | None = None,
        wall_clock: Callable[[], datetime] = lambda: datetime.now(timezone.utc),
    ):
        self.credentials = credentials
        self.transport = transport or UrllibTransport()
        self.pacing_seconds = pacing_seconds
        self.retry = retry
        self.request_budget = request_budget
        self.timeout = timeout
        self.sleep = sleep
        self.monotonic = monotonic
        self.rng = rng or random.Random()
        self.wall_clock = wall_clock
        self.requests = 0
        self._last_start: float | None = None

    def _pace(self) -> None:
        if self._last_start is not None:
            wait = self.pacing_seconds - (self.monotonic() - self._last_start)
            if wait > 0:
                self.sleep(wait)
        self._last_start = self.monotonic()

    def _backoff(self, attempt: int) -> float:
        delay = min(self.retry.max_seconds, self.retry.base_seconds * (2 ** attempt))
        return delay + self.rng.uniform(0, delay * 0.25)

    def _retry_after(self, headers: Mapping[str, str]) -> float | None:
        value = headers.get("retry-after")
        if not value:
            return None
        try:
            seconds = float(value)
        except ValueError:
            try:
                moment = email.utils.parsedate_to_datetime(value)
            except (TypeError, ValueError):
                return None
            if moment.tzinfo is None:
                moment = moment.replace(tzinfo=timezone.utc)
            seconds = (moment - self.wall_clock()).total_seconds()
        return max(0.0, min(seconds, self.retry.retry_after_cap_seconds))

    def _detail(self, response: TransportResponse) -> str:
        text = response.body.decode("utf-8", "replace")[:800]
        try:
            data = json.loads(text)
        except ValueError:
            data = None
        if isinstance(data, dict):
            messages = [str(message) for message in data.get("errorMessages") or []]
            errors = [f"{name}: {value}" for name, value in (data.get("errors") or {}).items()]
            text = "; ".join([*messages, *errors]) or text
        return redact(text.strip() or "no detail", self.credentials.secrets())

    def request(
        self,
        method: str,
        path: str,
        *,
        params: Mapping[str, Any] | None = None,
        payload: Any = None,
    ) -> Any:
        query = f"?{urllib.parse.urlencode(params)}" if params else ""
        url = f"{self.credentials.base_url}{path}{query}"
        body = json.dumps(payload).encode("utf-8") if payload is not None else None
        headers = {
            "Accept": "application/json",
            "Authorization": self.credentials.authorization(),
            "User-Agent": f"eng-uat-triage/{__version__}",
        }
        if body is not None:
            headers["Content-Type"] = "application/json"
        attempt = 0
        while True:
            if self.requests >= self.request_budget:
                raise BudgetExceededError(
                    f"request budget of {self.request_budget} is exhausted before {method} {path}; "
                    "narrow --keys or raise --max-requests"
                )
            self._pace()
            self.requests += 1
            try:
                response = self.transport.send(method, url, headers, body, self.timeout)
            except TransportError as exc:
                if attempt >= self.retry.max_retries:
                    raise TransportError(redact(str(exc), self.credentials.secrets())) from None
                self.sleep(self._backoff(attempt))
                attempt += 1
                continue
            if 200 <= response.status < 300:
                if not response.body:
                    return None
                try:
                    return json.loads(response.body.decode("utf-8"))
                except (UnicodeDecodeError, ValueError) as exc:
                    raise OperationalError(f"Jira returned invalid JSON for {path}: {exc}") from None
            if response.status in self.retry.statuses and attempt < self.retry.max_retries:
                self.sleep(self._retry_after(response.headers) or self._backoff(attempt))
                attempt += 1
                continue
            raise JiraHttpError(response.status, path, self._detail(response))

    def myself(self) -> dict[str, Any]:
        return self.request("GET", "/rest/api/2/myself") or {}

    def fields_catalog(self) -> list[dict[str, Any]]:
        return self.request("GET", "/rest/api/2/field") or []

    def project_statuses(self, project: str) -> list[dict[str, Any]]:
        return self.request("GET", f"/rest/api/2/project/{urllib.parse.quote(project)}/statuses") or []

    def versions(self, project: str) -> list[dict[str, Any]]:
        return self.request("GET", f"/rest/api/2/project/{urllib.parse.quote(project)}/versions") or []

    def comments(self, key: str, limit: int) -> list[dict[str, Any]]:
        data = self.request(
            "GET",
            f"/rest/api/2/issue/{urllib.parse.quote(key)}/comment",
            params={"orderBy": "-created", "maxResults": limit},
        )
        return list((data or {}).get("comments") or [])

    def search(
        self,
        jql: str,
        fields: Sequence[str],
        *,
        page_size: int = 100,
        max_pages: int = 50,
    ) -> SearchResult:
        token: str | None = None
        seen: set[str] = set()
        found: dict[str, dict[str, Any]] = {}
        raw_pages: list[Any] = []
        pages = 0
        while True:
            if pages >= max_pages:
                return self._result(found, pages, False, f"page cap of {max_pages} reached", raw_pages)
            payload: dict[str, Any] = {"jql": jql, "fields": list(fields), "maxResults": page_size}
            if token:
                payload["nextPageToken"] = token
            data = self.request("POST", SEARCH_PATH, payload=payload) or {}
            pages += 1
            raw_pages.append(data)
            for raw in data.get("issues") or []:
                key = raw.get("key")
                if isinstance(key, str) and key not in found:
                    found[key] = raw
            token = data.get("nextPageToken")
            if not token or data.get("isLast") is True:
                return self._result(found, pages, True, None, raw_pages)
            if token in seen:
                return self._result(found, pages, False, "repeated nextPageToken", raw_pages)
            seen.add(token)

    @staticmethod
    def _result(
        found: Mapping[str, dict[str, Any]],
        pages: int,
        complete: bool,
        reason: str | None,
        raw_pages: Sequence[Any],
    ) -> SearchResult:
        keys = tuple(sorted(found, key=natural_key))
        return SearchResult(
            issues=tuple(found[key] for key in keys),
            keys=keys,
            pages=pages,
            complete=complete,
            reason=reason,
            raw_pages=tuple(raw_pages),
        )

    def bulk_fetch(self, keys: Iterable[str], fields: Sequence[str], *, batch_size: int = 100) -> BulkResult:
        wanted = sort_keys(keys)
        issues: dict[str, dict[str, Any]] = {}
        raw: list[Any] = []
        for batch in batched(wanted, batch_size):
            data = self.request(
                "POST", BULK_FETCH_PATH, payload={"issueIdsOrKeys": batch, "fields": list(fields)}
            ) or {}
            raw.append(data)
            for item in data.get("issues") or []:
                key = item.get("key")
                if isinstance(key, str):
                    issues[key] = item
        ordered = sorted(issues, key=natural_key)
        return BulkResult(
            issues=tuple(issues[key] for key in ordered),
            unreadable=tuple(key for key in wanted if key not in issues),
            raw=tuple(raw),
        )
