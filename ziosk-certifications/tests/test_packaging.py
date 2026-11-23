from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

PLUGIN_ROOT = Path(__file__).resolve().parents[1]
MARKETPLACE_ROOT = PLUGIN_ROOT.parent
SKILL_DIR = PLUGIN_ROOT / "skills" / "ziosk-certifications"
SKILL_MD = SKILL_DIR / "SKILL.md"

FORBIDDEN_PATTERNS = {
    "email": re.compile(r"[\w.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"),
    "private or lab IPv4 address": re.compile(r"(?<![\d.])(?:10|100|169|172|192)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![\d.])"),
    "personal Confluence space URL": re.compile(r"/wiki/spaces/~"),
    "Atlassian account ID": re.compile(r"\b\d{6}:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"),
    "local user path": re.compile(r"[A-Za-z]:\\Users\\", re.IGNORECASE),
    "private research store": re.compile(r"AgentStores"),
    "signed URL": re.compile(r"Key-Pair-Id=|Signature=|[?&]sig=", re.IGNORECASE),
    "private key": re.compile(r"BEGIN [A-Z ]*PRIVATE KEY"),
    "tool name specific to one agent": re.compile(r"\b(?:CallDynamicTool|GetDynamicTools|AskQuestion)\b"),
}
CARD_NUMBER_CANDIDATE = re.compile(r"(?<![\d-])[2-6](?:[ -]?\d){12,18}(?![\d-])")


def _luhn_valid(digits: str) -> bool:
    total = 0
    for index, character in enumerate(reversed(digits)):
        value = int(character)
        if index % 2 == 1:
            value *= 2
            if value > 9:
                value -= 9
        total += value
    return total % 10 == 0


def _shipped_text_files() -> list[Path]:
    this_file = Path(__file__).resolve()
    return [
        path
        for path in PLUGIN_ROOT.rglob("*")
        if path.is_file() and path.suffix in {".md", ".json", ".py"} and path.resolve() != this_file and "__pycache__" not in path.parts
    ]


def _reference_files() -> list[Path]:
    return sorted(path for path in SKILL_DIR.glob("*.md") if path.name != "SKILL.md")


class ManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = json.loads((PLUGIN_ROOT / ".cursor-plugin" / "plugin.json").read_text(encoding="utf-8"))

    def test_plugin_manifest_follows_marketplace_conventions(self) -> None:
        self.assertEqual("ziosk-certifications", self.manifest["name"])
        self.assertRegex(self.manifest["version"], r"^\d+\.\d+\.\d+$")
        self.assertEqual("skills/", self.manifest["skills"])
        self.assertEqual("Ziosk Frontend", self.manifest["author"]["name"])

    def test_marketplace_and_root_readme_list_the_plugin(self) -> None:
        marketplace = json.loads((MARKETPLACE_ROOT / ".cursor-plugin" / "marketplace.json").read_text(encoding="utf-8"))
        entries = [entry for entry in marketplace["plugins"] if entry["name"] == "ziosk-certifications"]
        self.assertEqual(1, len(entries))
        self.assertEqual("ziosk-certifications", entries[0]["source"])
        readme = (MARKETPLACE_ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("### Ziosk Certifications", readme)
        self.assertIn("/ziosk-certifications", readme)


class SkillTests(unittest.TestCase):
    def setUp(self) -> None:
        self.text = SKILL_MD.read_text(encoding="utf-8")
        self.frontmatter = self.text.split("---", 2)[1]

    def test_frontmatter_names_the_skill_and_lets_it_load_automatically(self) -> None:
        self.assertRegex(self.frontmatter, r"(?m)^name: ziosk-certifications\s*$")
        description = re.search(r"(?m)^description: (.+)$", self.frontmatter)
        self.assertIsNotNone(description)
        self.assertLessEqual(len(description.group(1)), 1024)
        self.assertNotIn("disable-model-invocation", self.frontmatter, "the skill must load automatically for certification work")

    def test_skill_stays_under_the_line_budget(self) -> None:
        self.assertLess(len(self.text.splitlines()), 500)

    def test_every_reference_file_is_routed_from_the_skill(self) -> None:
        references = _reference_files()
        self.assertGreater(len(references), 0)
        for path in references:
            with self.subTest(file=path.name):
                self.assertIn(f"`{path.name}`", self.text)

    def test_every_file_the_skill_names_exists(self) -> None:
        for name in set(re.findall(r"`([a-z0-9-]+\.md)`", self.text)):
            with self.subTest(file=name):
                self.assertTrue((SKILL_DIR / name).is_file())

    def test_reference_files_have_a_title_and_a_last_verified_date(self) -> None:
        for path in _reference_files():
            lines = path.read_text(encoding="utf-8").splitlines()
            with self.subTest(file=path.name):
                self.assertTrue(lines and lines[0].startswith("# "))
                self.assertTrue(any(re.match(r"^Last verified: \d{4}-\d{2}-\d{2}", line) for line in lines[:15]))

    def test_reference_files_stay_one_level_deep(self) -> None:
        self.assertEqual([], [path.name for path in SKILL_DIR.iterdir() if path.is_dir()])


class HygieneTests(unittest.TestCase):
    def test_shipped_files_have_no_secrets_personal_data_or_private_locations(self) -> None:
        for path in _shipped_text_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            for label, pattern in FORBIDDEN_PATTERNS.items():
                with self.subTest(file=str(path.relative_to(PLUGIN_ROOT)), check=label):
                    self.assertIsNone(pattern.search(text))

    def test_shipped_files_have_no_card_number_like_values(self) -> None:
        for path in _shipped_text_files():
            text = path.read_text(encoding="utf-8", errors="replace")
            for match in CARD_NUMBER_CANDIDATE.finditer(text):
                digits = re.sub(r"[ -]", "", match.group(0))
                if digits.startswith("20"):
                    continue
                with self.subTest(file=str(path.relative_to(PLUGIN_ROOT))):
                    self.assertFalse(_luhn_valid(digits), "a Luhn-valid, card-number-like value is present")

    def test_no_binaries_or_env_files_are_bundled(self) -> None:
        allowed = {".md", ".json", ".py"}
        bundled = [
            str(path.relative_to(PLUGIN_ROOT))
            for path in PLUGIN_ROOT.rglob("*")
            if path.is_file() and path.suffix not in allowed and "__pycache__" not in path.parts
        ]
        self.assertEqual([], bundled)


if __name__ == "__main__":
    unittest.main()
