"""Regenerate the golden fixture and expected renders after an intentional change.

Run from the marketplace root:  python eng-uat-triage/tests/_generate_goldens.py
Review every diff before committing; the expectations.json contract is hand-authored.
"""

from __future__ import annotations

import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from golden import LEAD_VERDICTS, build_golden_snapshot  # noqa: E402
from support import AS_OF, GOLDEN_DIR, config, document  # noqa: E402

from eng_uat_triage.ledger import DecisionEntry, Ledger, append_entry  # noqa: E402
from eng_uat_triage.render.markdown import render_markdown  # noqa: E402
from eng_uat_triage.render.teams import render_teams  # noqa: E402
from eng_uat_triage.serialization import stable_json_text  # noqa: E402


def main() -> int:
    GOLDEN_DIR.mkdir(parents=True, exist_ok=True)
    snapshot = build_golden_snapshot()
    (GOLDEN_DIR / "snapshot.json").write_bytes(stable_json_text(snapshot).encode("utf-8"))

    baseline = document(snapshot)
    fingerprints = {verdict["key"]: verdict["evidence_fingerprint"] for verdict in baseline["escalations"]}
    ledger_path = GOLDEN_DIR / "decisions.jsonl"
    ledger_path.unlink(missing_ok=True)
    for key, decision, rationale in LEAD_VERDICTS:
        append_entry(
            ledger_path,
            DecisionEntry(
                key=key,
                decision=decision,
                by="UAT/ENG lead",
                at=AS_OF.date(),
                rationale=rationale,
                fingerprint=fingerprints[key],
                recorded_at=datetime(2026, 9, 23, 17, 30, tzinfo=timezone.utc),
            ),
        )

    expected = GOLDEN_DIR / "expected"
    expected.mkdir(exist_ok=True)
    with_decisions = document(snapshot, ledger=Ledger.load(ledger_path), cfg=config())
    for name, report in (("no-decisions", baseline), ("lead-verdicts", with_decisions)):
        (expected / f"teams.{name}.txt").write_bytes(render_teams(report).encode("utf-8"))
        (expected / f"report.{name}.md").write_bytes(render_markdown(report).encode("utf-8"))
    print(f"regenerated golden fixture in {GOLDEN_DIR}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
