"""Read one manifest's file list and packages from a host copy of ManifestModel.db."""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from pathlib import Path

from .errors import VerifyError

MANIFEST_DB = "/data/ziosk/jetstream/ManifestModel.db"
PACKAGE_FILE_TYPES = ("APK", "master")

_ROWS_SQL = """
SELECT package_type, package_name, package_ver, file_type, file_name, file_path, file_hash, file_size, file_is_chunk
FROM manifest
WHERE manifest_file_id = ?
ORDER BY _id
"""


@dataclass(frozen=True)
class ManifestFile:
    path: str
    file_hash: str
    size: int
    package_name: str


@dataclass(frozen=True)
class ManifestPackage:
    package_type: str
    name: str
    version: str
    file_name: str

    @property
    def dotted_version(self) -> str:
        return self.version.replace("+", ".")


@dataclass(frozen=True)
class Override:
    path: str
    winner: str
    superseded: str


@dataclass(frozen=True)
class Manifest:
    manifest_id: str
    files: tuple[ManifestFile, ...]
    packages: tuple[ManifestPackage, ...]
    unpathed_rows: int
    overrides: tuple[Override, ...] = ()

    def package(self, name: str) -> ManifestPackage | None:
        return next((package for package in self.packages if package.name == name), None)


def load_manifest(database: Path, manifest_id: str) -> Manifest:
    """When two packages ship the same path, the later row wins, as on the tablet."""

    connection = sqlite3.connect(f"file:{database.as_posix()}?mode=ro", uri=True)
    try:
        rows = connection.execute(_ROWS_SQL, (manifest_id,)).fetchall()
    except sqlite3.DatabaseError as exc:
        raise VerifyError(f"cannot read manifest table from {database}: {exc}") from exc
    finally:
        connection.close()
    if not rows:
        raise VerifyError(f"ManifestModel.db has no rows for manifest {manifest_id}")
    files: dict[str, ManifestFile] = {}
    folded: dict[str, str] = {}
    packages: dict[tuple[str, str], ManifestPackage] = {}
    overrides: list[Override] = []
    unpathed = 0
    for row in rows:
        package_type, package_name, package_ver, file_type, file_name, file_path, file_hash = (value or "" for value in row[:7])
        file_size, is_chunk = row[7], row[8]
        if package_name:
            key = (package_type, package_name)
            if key not in packages or file_type in PACKAGE_FILE_TYPES:
                packages[key] = ManifestPackage(package_type, package_name, package_ver, file_name)
        if not file_path or is_chunk:
            unpathed += 1
            continue
        path = f"{file_path.strip('/')}/{file_name}"
        other = folded.setdefault(path.casefold(), path)
        if other != path:
            raise VerifyError(f"manifest {manifest_id} lists {path} and {other}, which collide on Windows")
        known = files.get(path)
        if known is not None and known.file_hash != file_hash:
            overrides.append(Override(path, winner=package_name, superseded=known.package_name))
        files[path] = ManifestFile(path, file_hash, int(file_size or 0), package_name)
    return Manifest(
        manifest_id=manifest_id,
        files=tuple(files[path] for path in sorted(files)),
        packages=tuple(packages[key] for key in sorted(packages)),
        unpathed_rows=unpathed,
        overrides=tuple(overrides),
    )
