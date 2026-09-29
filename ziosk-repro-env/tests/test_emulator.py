from __future__ import annotations

import subprocess
import tempfile
import unittest
from pathlib import Path

import support  # noqa: F401

from repro_env.emulator import EmulatorConfig, apply_compat_patch, choose_versions, ensure_worktree, run_setup
from repro_env.errors import UsageError

CONFIG = EmulatorConfig(
    frontend_repo=Path("frontend"),
    rnzapp_repo=Path("rnzapp"),
    worktree_root=Path("devInvestigate"),
    compat_submodule="Core",
    compat_branch="feature/legacy-appium-runtime-neutral",
    compat_target="master",
    compat_label="Core PR 14518",
)


class FakeGit:
    def __init__(self, answers: dict[str, tuple[int, str]]) -> None:
        self.answers = answers
        self.calls: list[tuple[str, ...]] = []

    def __call__(self, repo: Path, *args: str, stdin: bytes | None = None, check: bool = True) -> subprocess.CompletedProcess:
        self.calls.append(args)
        code, out = next((value for key, value in self.answers.items() if " ".join(args).startswith(key)), (0, ""))
        if check and code != 0:
            raise UsageError(f"git {' '.join(args)} failed")
        return subprocess.CompletedProcess(args, code, out.encode(), b"conflict" if code else b"")


class VersionChoiceTests(unittest.TestCase):
    PROVENANCE = {"versions": {"zapp": "7.2.32.62", "rnzapp": "8.0.1.23"}}

    def test_site_versions_are_built_and_ticket_mismatch_warns(self) -> None:
        same = choose_versions(self.PROVENANCE, ["7.2.32.62"], None)
        self.assertEqual(("7.2.32.62", "8.0.1.23", "site", []), (same["zapp"], same["rnzapp"], same["source"], same["warnings"]))
        older = choose_versions(self.PROVENANCE, ["7.2.32.47"], None)
        self.assertIn("7.2.32.47", older["warnings"][0])

    def test_override_wins_without_a_warning(self) -> None:
        chosen = choose_versions(self.PROVENANCE, ["7.2.32.47"], "7.2.32.47")
        self.assertEqual(("7.2.32.47", "override", []), (chosen["zapp"], chosen["source"], chosen["warnings"]))

    def test_provenance_without_versions_is_rejected(self) -> None:
        with self.assertRaises(UsageError):
            choose_versions({}, [], None)


class WorktreeTests(unittest.TestCase):
    def test_existing_worktree_at_another_commit_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            git = FakeGit({"rev-parse --verify": (0, "aaaa"), "rev-parse HEAD": (0, "bbbb")})
            with self.assertRaisesRegex(UsageError, "not tag"):
                ensure_worktree(Path("frontend"), "7.2.32.62", Path(directory), git)

    def test_existing_worktree_at_the_tag_is_reused(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            git = FakeGit({"rev-parse --verify": (0, "aaaa"), "rev-parse HEAD": (0, "aaaa")})
            self.assertFalse(ensure_worktree(Path("frontend"), "7.2.32.62", Path(directory), git)["created"])
            self.assertFalse(any(call[0] == "worktree" for call in git.calls))

    def test_new_worktree_is_detached_at_the_tag_commit(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "frontend-7.2.32.62"
            git = FakeGit({"rev-parse --verify": (0, "aaaa")})
            ensure_worktree(Path("frontend"), "7.2.32.62", target, git)
            self.assertIn(("worktree", "add", "--detach", str(target), "aaaa"), git.calls)


class CompatPatchTests(unittest.TestCase):
    def test_patch_that_does_not_apply_is_rolled_back_with_a_warning(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "Core").mkdir()
            git = FakeGit({"merge-base": (0, "base"), "rev-parse": (0, "head"), "apply": (1, "")})
            result = apply_compat_patch(Path(directory), CONFIG, git)
            self.assertEqual("not_applied", result["state"])
            self.assertIn("invisible to Appium", result["warning"])
            self.assertIn(("reset", "--hard"), git.calls)

    def test_applied_patch_is_recorded_and_reused(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "Core").mkdir()
            git = FakeGit({"merge-base": (0, "base"), "rev-parse": (0, "head")})
            first = apply_compat_patch(Path(directory), CONFIG, git)
            self.assertEqual(("applied", "base", "head"), (first["state"], first["base"], first["head"]))
            again = apply_compat_patch(Path(directory), CONFIG, FakeGit({}))
            self.assertTrue(again["reused"])


class SetupRunTests(unittest.TestCase):
    def test_terminal_state_is_read_from_the_machine_block(self) -> None:
        def runner(argv, stdout, stderr, check):
            stdout.write(b"======== RESULT ========\nPROFILE=Setup\nTERMINAL_STATE=restart_required\n")
            return subprocess.CompletedProcess(argv, 0)

        with tempfile.TemporaryDirectory() as directory:
            result = run_setup(Path(directory), "sync_X", Path("fe"), Path("rn"), plan_only=False,
                               log_path=Path(directory) / "logs" / "setup.log", runner=runner)
        self.assertEqual(("restart_required", 0), (result["terminal_state"], result["exit_code"]))


if __name__ == "__main__":
    unittest.main()
