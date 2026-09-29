"""Which app versions a synced site runs, from its manifest and from what is installed."""

from __future__ import annotations

from typing import Any

from .manifest import Manifest

VERSIONED_PACKAGE_TYPES = ("App_Android", "BSP", "Package", "Global")


def manifest_versions(manifest: Manifest) -> dict[str, str]:
    return {
        package.name: package.dotted_version
        for package in manifest.packages
        if package.package_type in VERSIONED_PACKAGE_TYPES
    }


def site_versions(manifest: Manifest, installed: dict[str, str | None]) -> dict[str, Any]:
    listed = manifest_versions(manifest)
    zapp_listed = listed.get("zApp")
    return {
        "installed": dict(installed),
        "manifest": listed,
        "zapp": zapp_listed or installed.get("zapp"),
        "rnzapp": installed.get("rnzapp"),
        "zapp_matches_install": zapp_listed is None or zapp_listed == installed.get("zapp"),
    }
