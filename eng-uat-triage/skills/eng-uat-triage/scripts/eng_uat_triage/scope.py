"""Customer scope extraction and matching between escalations and delivery tickets."""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Iterable, Sequence

from .config import Config
from .models import IssueRecord, Scope

_BARE_TOKEN = re.compile(r"(?<![A-Za-z0-9])([A-Z]{2,6})(?![A-Za-z0-9])")
_SUMMARY_PREFIX = re.compile(r"^\s*\[?([A-Z]{2,6})\]?(?:\s*[-:|]|\s)")
_JETSTREAM_PATH = re.compile(r"Root\s*>\s*([^>\n]+?)\s*(?:>\s*([^>\n]+?)\s*)?(?:>|$)", re.MULTILINE)
_ENVIRONMENT_ORDER = ("uat", "lab", "prod")


@dataclass(frozen=True)
class ScopeMatch:
    kind: str
    gates: bool
    reason: str | None = None


def site_codes(text: str, config: Config) -> list[tuple[str, str, str | None]]:
    found: list[tuple[str, str, str | None]] = []
    if not text:
        return found
    for match in config.site_code_re.finditer(text):
        code = match.group("code")
        if code in config.customers:
            found.append((code, match.group(0), None))
    for match in config.lab_site_re.finditer(text):
        code = match.group("code")
        if code in config.customers:
            found.append((code, match.group(0), "lab"))
    return found


def bare_codes(text: str, config: Config) -> tuple[list[str], list[str]]:
    codes: list[str] = []
    parents: list[str] = []
    for match in _BARE_TOKEN.finditer(text or ""):
        token = match.group(1)
        if token in config.stopwords:
            continue
        if token in config.customers:
            codes.append(token)
        elif token in config.parents:
            parents.append(token)
    return codes, parents


def environment_of(text: str, config: Config) -> str | None:
    for environment in _ENVIRONMENT_ORDER:
        if any(pattern.search(text or "") for pattern in config.environment_res.get(environment, [])):
            return environment
    return None


def _jetstream_scope(text: str, config: Config) -> tuple[list[str], list[str], str | None]:
    codes: list[str] = []
    brands: list[str] = []
    environment = None
    for match in _JETSTREAM_PATH.finditer(text or ""):
        for token in (match.group(1), match.group(2)):
            if not token:
                continue
            token = token.strip()
            if token.upper() in config.customers:
                codes.append(token.upper())
            elif config.brand_for(token):
                brands.append(config.brand_for(token) or "")
        tail = text[match.start():].split("\n", 1)[0]
        environment = environment or environment_of(tail, config)
    return codes, brands, environment


def _brands_for_codes(codes: Iterable[str], config: Config) -> set[str]:
    return {config.customers[code]["brand"] for code in codes if config.customers.get(code, {}).get("brand")}


def _ordered(items: Iterable[str]) -> tuple[str, ...]:
    return tuple(sorted(set(items)))


def escalation_scope(
    issue: IssueRecord,
    config: Config,
    *,
    incidents: Sequence[IssueRecord] = (),
    override_codes: Sequence[str] | None = None,
) -> Scope:
    environment = config.definition_of_done(issue.project)["environment"]
    if override_codes:
        codes = {code for code in override_codes if code in config.customers}
        return Scope(
            codes=_ordered(codes),
            sites=(),
            brands=_ordered(_brands_for_codes(codes, config)),
            parents=(),
            environment=environment,
            brand_wide=False,
            sources=("decision-scope",),
        )
    codes: set[str] = set()
    sites: set[str] = set()
    brands: set[str] = set()
    parents: set[str] = set()
    sources: list[str] = []

    def absorb(text: str, source: str) -> None:
        before = (len(codes), len(sites))
        for code, site, _ in site_codes(text, config):
            codes.add(code)
            sites.add(site)
        found_codes, found_parents = bare_codes(text, config)
        codes.update(found_codes)
        parents.update(found_parents)
        if (len(codes), len(sites)) != before and source not in sources:
            sources.append(source)

    absorb(issue.fields.get("affected_sites", ""), "affected-sites")
    absorb(issue.summary, "summary")
    for incident in incidents:
        absorb(incident.summary, "incident")
    brand_field = issue.fields.get("brand_franchise", "")
    for part in re.split(r"[,;/]", brand_field):
        brand = config.brand_for(part.split(" - ")[0])
        if brand:
            brands.add(brand)
            if "brand-franchise" not in sources:
                sources.append("brand-franchise")
    brands.update(_brands_for_codes(codes, config))
    return Scope(
        codes=_ordered(codes),
        sites=_ordered(sites),
        brands=_ordered(brands),
        parents=_ordered(parents),
        environment=environment,
        brand_wide=not codes and not sites and bool(brands),
        sources=tuple(sources),
    )


def delivery_scope(issue: IssueRecord, config: Config) -> Scope:
    codes: set[str] = set()
    sites: set[str] = set()
    parents: set[str] = set()
    brands: set[str] = set()
    sources: list[str] = []
    prefix = _SUMMARY_PREFIX.match(issue.summary)
    if prefix and prefix.group(1) in config.customers:
        codes.add(prefix.group(1))
        sources.append("summary-prefix")
    for code, site, _ in site_codes(issue.summary, config):
        codes.add(code)
        sites.add(site)
    found_codes, found_parents = bare_codes(issue.summary, config)
    if found_codes and "summary" not in sources:
        sources.append("summary")
    codes.update(found_codes)
    parents.update(found_parents)
    path_codes, path_brands, path_environment = _jetstream_scope(issue.description, config)
    if not codes and (path_codes or path_brands):
        codes.update(path_codes)
        brands.update(path_brands)
        sources.append("jetstream-path")
    if not codes and not brands:
        for code, site, _ in site_codes(issue.description, config):
            codes.add(code)
            sites.add(site)
        if codes:
            sources.append("description")
    brands.update(_brands_for_codes(codes, config))
    environment = environment_of(issue.summary, config) or path_environment
    return Scope(
        codes=_ordered(codes),
        sites=_ordered(sites),
        brands=_ordered(brands),
        parents=_ordered(parents),
        environment=environment,
        brand_wide=not codes and bool(brands),
        sources=tuple(sources),
    )


def match_scope(
    escalation: Scope,
    delivery: Scope,
    config: Config,
    *,
    directly_linked: bool,
    saas_global: bool,
) -> ScopeMatch:
    if escalation.sites and set(delivery.sites) & set(escalation.sites):
        return ScopeMatch("exact-site", True)
    if set(delivery.codes) & set(escalation.codes):
        return ScopeMatch("exact-code", True)
    shared_brands = set(delivery.brands) & set(escalation.brands)
    if escalation.brand_wide and shared_brands:
        return ScopeMatch("brand-only", True)
    if not delivery.codes:
        if delivery.parents and not delivery.brands:
            return ScopeMatch("parent-only", False, "parent company scope never gates")
        if directly_linked:
            return ScopeMatch("linked-no-scope", True)
        if saas_global:
            return ScopeMatch("global-saas", True)
        return ScopeMatch("unresolved", False, "no customer scope")
    if escalation.empty:
        if directly_linked:
            return ScopeMatch("linked-unscoped-escalation", True)
        return ScopeMatch("unresolved", False, "escalation has no customer scope")
    unconfirmed = sorted(
        {code for code in (*delivery.codes, *escalation.codes) if not config.is_confirmed(code)}
    )
    if directly_linked and unconfirmed:
        return ScopeMatch("linked-unconfirmed", True, f"unconfirmed customer: {', '.join(unconfirmed)}")
    if all(config.is_confirmed(code) for code in delivery.codes):
        return ScopeMatch("other-customer", False, f"other-customer: {', '.join(delivery.codes)}")
    return ScopeMatch("unresolved", False, f"unconfirmed customer: {', '.join(unconfirmed)}")
