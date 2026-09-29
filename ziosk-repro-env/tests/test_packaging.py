from __future__ import annotations

import ast
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from support import CLI, PLUGIN_ROOT, SCRIPTS_ROOT, TEST_ROOT

import repro_env
from repro_env.errors import PackagingError
from repro_env.paths import find_plugin_root, missing_required_files

MARKETPLACE_ROOT = PLUGIN_ROOT.parent
SKILL_MD = PLUGIN_ROOT / "skills" / "repro-env" / "SKILL.md"
AGENT_TEMPLATE = PLUGIN_ROOT / "templates" / "ziosk-sync-agent.agent.md"
LOCAL_MODULES = {"repro_env", "support"}
SECRET_PATTERNS = {
    "email": re.compile(r"[\w.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"),
    "api key value": re.compile(r'"ApiKey"\s*:\s*"(?!fixture-not-a-real-key)[^"]+"'),
    "signed url": re.compile(r"Key-Pair-Id=|Signature="),
}


def _environment() -> dict[str, str]:
    environment = dict(os.environ)
    environment.pop("PYTHONPATH", None)
    return environment


def _shipped_text_files() -> list[Path]:
    files = [PLUGIN_ROOT / "README.md", SKILL_MD, AGENT_TEMPLATE, PLUGIN_ROOT / ".cursor-plugin" / "plugin.json"]
    for folder in ("config", "scripts", "templates", "tests"):
        files.extend(path for path in (PLUGIN_ROOT / folder).rglob("*") if path.is_file() and path.suffix != ".pyc")
    return [path for path in files if path.resolve() != Path(__file__).resolve()]


class ManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = json.loads((PLUGIN_ROOT / ".cursor-plugin" / "plugin.json").read_text(encoding="utf-8"))

    def test_plugin_manifest_follows_marketplace_conventions(self) -> None:
        self.assertEqual("ziosk-repro-env", self.manifest["name"])
        self.assertEqual(repro_env.__version__, self.manifest["version"])
        self.assertEqual(repro_env.PLUGIN_NAME, self.manifest["name"])
        self.assertEqual("skills/", self.manifest["skills"])
        self.assertNotIn("agents", self.manifest, "the sync agent is user-defined, not plugin-provided")

    def test_marketplace_and_root_readme_list_the_plugin(self) -> None:
        marketplace = json.loads((MARKETPLACE_ROOT / ".cursor-plugin" / "marketplace.json").read_text(encoding="utf-8"))
        entries = [entry for entry in marketplace["plugins"] if entry["name"] == "ziosk-repro-env"]
        self.assertEqual(1, len(entries))
        self.assertEqual("ziosk-repro-env", entries[0]["source"])
        readme = (MARKETPLACE_ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("### Ziosk Repro Env", readme)
        self.assertIn("/repro-env", readme)

    def test_skill_frontmatter_names_the_skill(self) -> None:
        frontmatter = SKILL_MD.read_text(encoding="utf-8").split("---", 2)[1]
        self.assertRegex(frontmatter, r"(?m)^name: repro-env\s*$")
        self.assertRegex(frontmatter, r"(?m)^description: .+")

    def test_every_command_the_skill_names_exists(self) -> None:
        text = SKILL_MD.read_text(encoding="utf-8")
        help_text = subprocess.run([sys.executable, str(CLI), "--help"], capture_output=True, text=True, env=_environment()).stdout
        for command in set(re.findall(r"repro\.py\" (\w[\w-]*)", text)):
            with self.subTest(command=command):
                self.assertIn(command, help_text)

    def test_required_runtime_files_are_present(self) -> None:
        self.assertEqual([], missing_required_files(PLUGIN_ROOT))

    def test_agent_template_is_a_thin_runner_on_the_chosen_model(self) -> None:
        text = AGENT_TEMPLATE.read_text(encoding="utf-8")
        self.assertRegex(text, r"(?m)^name: ziosk-sync-agent$")
        self.assertRegex(text, r"(?m)^model: glm-5p3-flash-high$")
        self.assertIn("sync --site SITE --group GROUP", text)


class PluginRootTests(unittest.TestCase):
    def test_walks_from_the_skill_to_the_plugin_root(self) -> None:
        self.assertEqual(PLUGIN_ROOT, find_plugin_root(SKILL_MD))
        self.assertEqual(PLUGIN_ROOT, find_plugin_root(SCRIPTS_ROOT / "repro_env" / "cli.py"))

    def test_relative_paths_and_foreign_manifests_fail_closed(self) -> None:
        with self.assertRaises(PackagingError):
            find_plugin_root("skills/repro-env/SKILL.md")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / ".cursor-plugin").mkdir()
            (root / ".cursor-plugin" / "plugin.json").write_text('{"name": "ziosk-emulator"}', encoding="utf-8")
            (root / "skills").mkdir()
            with self.assertRaisesRegex(PackagingError, "ziosk-emulator"):
                find_plugin_root(root / "skills")


class ShimTests(unittest.TestCase):
    def test_shim_runs_from_any_working_directory(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run([sys.executable, str(CLI), "--version"], cwd=directory, env=_environment(), capture_output=True)
        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertIn(repro_env.__version__.encode(), result.stdout)

    def test_copied_install_layout_still_finds_its_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            installed = Path(directory) / "cache" / "ziosk-repro-env" / "rev"
            shutil.copytree(PLUGIN_ROOT, installed, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            result = subprocess.run(
                [sys.executable, str(installed / "scripts" / "repro.py"), "--help"], cwd=directory, env=_environment(), capture_output=True
            )
        self.assertEqual(0, result.returncode, result.stderr.decode())


class StdlibOnlyTests(unittest.TestCase):
    def test_engine_and_tests_import_only_the_standard_library(self) -> None:
        allowed = set(sys.stdlib_module_names) | LOCAL_MODULES | {"__future__"}
        sources = [*SCRIPTS_ROOT.rglob("*.py"), *TEST_ROOT.glob("*.py")]
        self.assertGreater(len(sources), 20)
        for path in sources:
            tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    names = [alias.name.split(".")[0] for alias in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                    names = [node.module.split(".")[0]]
                else:
                    continue
                for name in names:
                    with self.subTest(file=path.name, module=name):
                        self.assertIn(name, allowed)


class HygieneTests(unittest.TestCase):
    def test_shipped_files_have_no_emails_keys_or_signed_urls(self) -> None:
        for path in _shipped_text_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            for label, pattern in SECRET_PATTERNS.items():
                with self.subTest(file=str(path.relative_to(PLUGIN_ROOT)), check=label):
                    self.assertIsNone(pattern.search(text))

    def test_no_apks_or_env_files_are_bundled(self) -> None:
        bundled = [path for path in PLUGIN_ROOT.rglob("*") if path.suffix in (".apk", ".env") or path.name == ".env"]
        self.assertEqual([], bundled)


if __name__ == "__main__":
    unittest.main()
