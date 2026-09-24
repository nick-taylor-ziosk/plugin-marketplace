"""Atlassian credentials from the environment or an explicit KEY=VALUE file."""

from __future__ import annotations

import base64
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Mapping

from .errors import MissingCredentialsError, OperationalError, UsageError

CREDENTIAL_NAMES = ("ATLASSIAN_SITE", "ATLASSIAN_EMAIL", "ATLASSIAN_API_TOKEN")
_SITE = re.compile(r"^[a-z0-9][a-z0-9-]{0,62}$")


@dataclass(frozen=True)
class Credentials:
    site: str
    email: str = field(repr=False)
    token: str = field(repr=False)
    sources: tuple[str, ...] = ()

    @property
    def base_url(self) -> str:
        return f"https://{self.site}.atlassian.net"

    def authorization(self) -> str:
        raw = f"{self.email}:{self.token}".encode("utf-8")
        return "Basic " + base64.b64encode(raw).decode("ascii")

    def secrets(self) -> tuple[str, ...]:
        return (self.token, self.email, self.authorization())


def normalize_site(value: str) -> str:
    site = value.strip().lower()
    site = re.sub(r"^https?://", "", site).rstrip("/")
    site = site.removesuffix(".atlassian.net")
    if not _SITE.match(site):
        raise UsageError("ATLASSIAN_SITE must be the Jira Cloud subdomain, for example 'yourcompany'")
    return site


def parse_env_file(path: Path) -> dict[str, str]:
    try:
        text = path.read_text(encoding="utf-8-sig")
    except OSError as exc:
        raise OperationalError(f"cannot read env file {path.name}: {exc.strerror}") from exc
    values: dict[str, str] = {}
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        name, _, value = stripped.partition("=")
        name = name.strip().removeprefix("export ").strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        values[name] = value
    return values


def load_credentials(
    environ: Mapping[str, str],
    *,
    env_file: Path | None = None,
    default_env_file: Path | None = None,
) -> Credentials:
    layers: list[tuple[str, Mapping[str, str]]] = []
    if env_file is not None:
        layers.append(("env-file", parse_env_file(env_file)))
    layers.append(("environment", environ))
    if default_env_file is not None and default_env_file.is_file():
        layers.append(("state-env-file", parse_env_file(default_env_file)))
    resolved: dict[str, str] = {}
    sources: list[str] = []
    for name in CREDENTIAL_NAMES:
        for label, values in layers:
            value = values.get(name, "").strip()
            if value:
                resolved[name] = value
                sources.append(f"{name}:{label}")
                break
    missing = [name for name in CREDENTIAL_NAMES if name not in resolved]
    if missing:
        raise MissingCredentialsError(missing)
    return Credentials(
        site=normalize_site(resolved["ATLASSIAN_SITE"]),
        email=resolved["ATLASSIAN_EMAIL"],
        token=resolved["ATLASSIAN_API_TOKEN"],
        sources=tuple(sources),
    )


def redact(text: str, secrets: tuple[str, ...]) -> str:
    redacted = text
    for secret in sorted((s for s in secrets if s), key=len, reverse=True):
        redacted = redacted.replace(secret, "[redacted]")
    redacted = re.sub(r"(?i)\b(basic|bearer)\s+[A-Za-z0-9+/=._-]{8,}", r"\1 [redacted]", redacted)
    return re.sub(r"[\w.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b", "[redacted-email]", redacted)
