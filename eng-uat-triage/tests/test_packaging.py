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

import eng_uat_triage
from eng_uat_triage.errors import PackagingError, UsageError
from eng_uat_triage.paths import find_plugin_root, missing_required_files, resolve_state_paths

MARKETPLACE_ROOT = PLUGIN_ROOT.parent
SKILL_MD = PLUGIN_ROOT / "skills" / "eng-uat-triage" / "SKILL.md"
TEMPLATE = PLUGIN_ROOT / "templates" / "triage.canvas.template.tsx"
LOCAL_MODULES = {"eng_uat_triage", "support", "golden"}
PII_PATTERNS = {
    "email": re.compile(r"[\w.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"),
    "account id": re.compile(r"accountId", re.IGNORECASE),
    "avatar": re.compile(r"avatarUrls", re.IGNORECASE),
    "basic auth": re.compile(r"\bBasic\s+[A-Za-z0-9+/=]{12,}"),
    "atlassian token": re.compile(r"ATATT[0-9A-Za-z_-]{8,}"),
}


def _environment() -> dict[str, str]:
    environment = dict(os.environ)
    environment.pop("PYTHONPATH", None)
    return environment


def _shipped_data_files() -> list[Path]:
    roots = [PLUGIN_ROOT / name for name in ("config", "docs", "schemas", "templates")]
    roots.append(TEST_ROOT / "fixtures")
    files = [SKILL_MD, PLUGIN_ROOT / "README.md", PLUGIN_ROOT / ".cursor-plugin" / "plugin.json"]
    for root in roots:
        files.extend(path for path in root.rglob("*") if path.is_file())
    return files


class ManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = json.loads((PLUGIN_ROOT / ".cursor-plugin" / "plugin.json").read_text(encoding="utf-8"))

    def test_plugin_manifest_follows_marketplace_conventions(self) -> None:
        self.assertEqual("eng-uat-triage", self.manifest["name"])
        self.assertEqual("0.1.0", self.manifest["version"])
        self.assertEqual({"name": "Ziosk Frontend"}, self.manifest["author"])
        self.assertEqual("skills/", self.manifest["skills"])
        self.assertTrue(self.manifest["description"].strip())
        self.assertIn("jira", self.manifest["keywords"])

    def test_engine_version_matches_manifest(self) -> None:
        self.assertEqual(self.manifest["version"], eng_uat_triage.__version__)
        self.assertEqual(self.manifest["name"], eng_uat_triage.PLUGIN_NAME)

    def test_marketplace_and_root_readme_list_the_plugin(self) -> None:
        marketplace = json.loads((MARKETPLACE_ROOT / ".cursor-plugin" / "marketplace.json").read_text(encoding="utf-8"))
        entries = [entry for entry in marketplace["plugins"] if entry["name"] == "eng-uat-triage"]
        self.assertEqual(1, len(entries))
        self.assertEqual("eng-uat-triage", entries[0]["source"])
        readme = (MARKETPLACE_ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("### ENG/UAT Triage", readme)
        self.assertIn("/eng-uat-triage", readme)

    def test_skill_frontmatter_names_the_skill(self) -> None:
        text = SKILL_MD.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("---\n") or text.startswith("---\r\n"))
        frontmatter = text.split("---", 2)[1]
        self.assertRegex(frontmatter, r"(?m)^name: eng-uat-triage\s*$")
        self.assertRegex(frontmatter, r"(?m)^description:")

    def test_every_path_the_skill_requires_exists(self) -> None:
        text = SKILL_MD.read_text(encoding="utf-8")
        for relative in (
            r"skills\eng-uat-triage\scripts\audit_pipeline.py",
            r"config\projects.json",
            r"templates\triage.canvas.template.tsx",
        ):
            with self.subTest(path=relative):
                self.assertIn(relative, text)
                self.assertTrue(PLUGIN_ROOT.joinpath(*relative.split("\\")).is_file())

    def test_required_runtime_files_are_present_and_non_empty(self) -> None:
        self.assertEqual([], missing_required_files(PLUGIN_ROOT))


class PluginRootTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name)

    def _tree(self, name: str | None, folder: str) -> Path:
        root = self.base / folder
        skill = root / "skills" / "eng-uat-triage"
        skill.mkdir(parents=True)
        (skill / "SKILL.md").write_text("---\nname: eng-uat-triage\n---\n", encoding="utf-8")
        if name is not None:
            (root / ".cursor-plugin").mkdir()
            (root / ".cursor-plugin" / "plugin.json").write_text(json.dumps({"name": name}), encoding="utf-8")
        return root

    def test_walks_from_the_absolute_skill_path_to_the_plugin_root(self) -> None:
        self.assertEqual(PLUGIN_ROOT, find_plugin_root(SKILL_MD))
        self.assertEqual(PLUGIN_ROOT, find_plugin_root(SCRIPTS_ROOT))

    def test_relative_and_drive_relative_paths_are_rejected(self) -> None:
        for raw in ("skills/eng-uat-triage/SKILL.md", "C:skills\\eng-uat-triage\\SKILL.md"):
            with self.subTest(raw=raw):
                with self.assertRaisesRegex(PackagingError, "rooted absolute path"):
                    find_plugin_root(raw)

    def test_first_manifest_with_another_name_fails_closed(self) -> None:
        root = self._tree("checkpoint", "wrong")
        with self.assertRaisesRegex(PackagingError, "checkpoint"):
            find_plugin_root(root / "skills" / "eng-uat-triage" / "SKILL.md")

    def test_skill_only_copy_without_manifest_fails_closed(self) -> None:
        root = self._tree(None, "orphan")
        with self.assertRaisesRegex(PackagingError, "plugin.json"):
            find_plugin_root(root / "skills" / "eng-uat-triage" / "SKILL.md")

    def test_dot_dot_segments_are_collapsed_before_walking(self) -> None:
        good = self._tree("eng-uat-triage", "good")
        self._tree(None, "orphan")
        sneaky = good / "skills" / "eng-uat-triage" / ".." / ".." / ".." / "orphan" / "skills" / "eng-uat-triage" / "SKILL.md"
        with self.assertRaisesRegex(PackagingError, "plugin.json"):
            find_plugin_root(sneaky)
        self.assertEqual(good, find_plugin_root(good / "skills" / "eng-uat-triage" / "SKILL.md"))

    def test_state_directory_inside_the_plugin_is_rejected(self) -> None:
        with self.assertRaisesRegex(UsageError, "outside the plugin"):
            resolve_state_paths(str(PLUGIN_ROOT / "state"), PLUGIN_ROOT)
        self.assertEqual(self.base / "state", resolve_state_paths(str(self.base / "state"), PLUGIN_ROOT).root)


class ShimTests(unittest.TestCase):
    def test_shim_runs_from_any_working_directory(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                [sys.executable, str(CLI), "--version"],
                cwd=directory,
                env=_environment(),
                capture_output=True,
                check=False,
            )
        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertIn(b"0.1.0", result.stdout)

    def test_copied_install_layout_passes_selftest(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            installed = Path(directory) / "cache" / "eng-uat-triage" / "rev"
            shutil.copytree(PLUGIN_ROOT, installed, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            result = subprocess.run(
                [sys.executable, str(installed / "skills" / "eng-uat-triage" / "scripts" / "audit_pipeline.py"), "selftest"],
                cwd=directory,
                env=_environment(),
                capture_output=True,
                check=False,
            )
        self.assertEqual(0, result.returncode, result.stdout.decode() + result.stderr.decode())
        self.assertIn(b"selftest passed", result.stdout)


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
    def test_shipped_data_has_no_pii_or_secrets(self) -> None:
        for path in _shipped_data_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            for label, pattern in PII_PATTERNS.items():
                with self.subTest(file=str(path.relative_to(PLUGIN_ROOT)), check=label):
                    self.assertIsNone(pattern.search(text))

    def test_no_env_files_are_bundled(self) -> None:
        bundled = [path for path in PLUGIN_ROOT.rglob("*") if path.name == ".env" or path.suffix == ".env"]
        self.assertEqual([], bundled)

    def test_canvas_template_follows_canvas_rules(self) -> None:
        text = TEMPLATE.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("// eng-uat-triage canvas"))
        self.assertEqual(1, text.count("/*DATA_JSON*/"))
        self.assertIn("const DATA: TriageData = /*DATA_JSON*/;", text)
        self.assertEqual({"cursor/canvas"}, set(re.findall(r'from\s+"([^"]+)"', text)))
        self.assertTrue(text.isascii(), "template must not contain emojis or other non-ASCII glyphs")
        for forbidden in ("linear-gradient", "radial-gradient", "box-shadow", "boxShadow", "fetch("):
            with self.subTest(forbidden=forbidden):
                self.assertNotIn(forbidden, text)
        self.assertIn("useHostTheme()", text)
        for component in ("Stat", "BarChart", "UsageBar", "Card", "Table", "Pill", "Link", "Text", "Stack", "Row", "Grid", "CollapsibleSection"):
            with self.subTest(component=component):
                self.assertRegex(text, rf"<{component}\b")

    def test_canvas_tables_sort_with_distinct_persisted_state(self) -> None:
        text = TEMPLATE.read_text(encoding="utf-8")
        self.assertNotIn("headers={[", text, "table headers must come from useSortableTable")
        sort_keys = re.findall(r'useSortableTable\("([^"]+)"', text)
        self.assertEqual(text.count("<Table "), len(sort_keys))
        state_keys = [*re.findall(r'useCanvasState<\w+>\("([^"]+)"', text), *sort_keys]
        self.assertEqual(len(state_keys), len(set(state_keys)), state_keys)


if __name__ == "__main__":
    unittest.main()
