"""Golden benchmark as reviewed read-only on 2026-09-23, minimized and pseudonymized."""

from __future__ import annotations

from typing import Any

from support import SnapshotBuilder, custom_fields, version

UMBRELLA_CHILDREN = tuple(f"UAT-{number}" for number in range(1480, 1504))


def build_golden_snapshot() -> dict[str, Any]:
    b = SnapshotBuilder()

    b.issue(
        "ENG-704",
        "Field Issue - Digisite device did not successfully swap tables",
        status="Ready For Regression",
        created="2026-05-19T14:00:00Z",
        updated="2026-09-23T16:03:27Z",
        status_since="2026-09-23T16:03:27Z",
        assignee="Support Lead A",
        priority="Critical",
        custom=custom_fields(
            brand="Applebee's",
            sites="DEAPP9868",
            progress="Waiting on the table reset fix",
            progress_updated="2026-06-05",
        ),
    )
    b.issue(
        "FE-13687",
        "Digisite table reset fails to swap tables",
        status="Closed",
        resolution="Fixed",
        resolved="2026-09-01T18:00:00Z",
        created="2026-05-21",
        assignee="Developer A",
        priority="Critical",
        fix_versions=(version("7.2.32.66", True, "2026-08-31"), version("7.2.33.1", True, "2026-09-10")),
    )
    b.issue(
        "QA-5396",
        "DEAPP - Regression Testing for FE-13687",
        issue_type="Regression Test",
        status="To Do",
        created="2026-09-02",
        updated="2026-09-10",
        description="Regression testing of the table reset fix for DEAPP9868.",
    )
    b.issue(
        "CRM-11601",
        "DEAPP - Implement Device Manager & FE Build 7.2.32.66 & Table Sync",
        issue_type="CRM Intake",
        created="2026-09-03",
        updated="2026-09-12",
        assignee="Release Coordinator B",
    )
    b.issue(
        "QA-5409",
        "IHOP - Release Regression - FE 7.2.32.66 and Tray POS",
        issue_type="Regression Test",
        status="Blocked",
        created="2026-09-05",
        updated="2026-09-20",
        assignee="QA Engineer C",
        description="Scope: Root > IHOP > Corporate > LAB",
    )
    b.issue(
        "QA-5390",
        "DigiSite - September/October 2026 | QA Activities & Regression Coverage",
        issue_type="Task",
        status="In Progress",
        created="2026-09-01",
        updated="2026-09-21",
        assignee="QA Engineer D",
    )
    b.issue(
        "ZROS-124671",
        "DEAPP9868 - Tables not swapping on Digisite devices",
        issue_type="Incident",
        status="Closed",
        resolution="Done",
        resolved="2026-05-20",
        created="2026-05-18T20:00:00Z",
    )
    b.issue(
        "CRM-11695",
        "IHOP - Deploy FE Build 7.2.32.66 to corporate stores",
        issue_type="CRM Intake",
        created="2026-09-15",
        updated="2026-09-18",
        assignee="Release Coordinator C",
    )
    b.link("ENG-704", "Relates", "FE-13687")
    b.link("ENG-704", "Polaris issue link", "FE-13687")
    b.link("ENG-704", "Relates", "ZROS-124671")
    b.link("FE-13687", "Blocks", "QA-5409")
    b.link("FE-13687", "Relates", "QA-5390")
    b.link("QA-5396", "Blocks", "CRM-11601")
    for blocker, state in (
        ("POS-2527", "In Testing"),
        ("TRAY-29", "Ready For Final Build"),
        ("TRAY-39", "Awaiting QA Approval"),
        ("POS-2530", "Closed"),
        ("CT-10901", "Closed"),
    ):
        b.stub_link("QA-5409", "Blocks", blocker, status_name=state, summary="IHOP release item")

    b.issue(
        "ENG-790",
        "RRAN0387 - Devices did not update",
        status="Send To Development",
        created="2026-08-28",
        updated="2026-09-12",
        assignee="Support Lead B",
        custom=custom_fields(sites="RRAN0387", progress="Fix deployed, confirming", progress_updated="2026-09-12"),
    )
    b.issue(
        "PLAT-7741",
        "Scheduled publish conflicts with the JetStream sync window",
        status="Closed",
        resolution="Fixed",
        resolved="2026-09-11T20:00:00Z",
        created="2026-08-29",
        assignee="Developer B",
        fix_versions=(version("zConnect 2.36", True, "2026-09-09"),),
    )
    b.issue(
        "PLAT-7764",
        "Handle daylight saving time for the scheduled publish trigger",
        issue_type="Story",
        created="2026-09-11",
        updated="2026-09-11",
    )
    b.issue(
        "QA-5388",
        "zConnect 2.36 | Regression",
        issue_type="Regression Test",
        status="Closed",
        resolution="Fixed",
        resolved="2026-09-08",
        created="2026-09-02",
        assignee="QA Engineer E",
    )
    b.issue(
        "SDM-1070",
        "Fixed In Release - October 2026",
        issue_type="Task",
        status="Done",
        resolution="Done",
        resolved="2026-09-15",
        created="2026-09-01",
    )
    b.link("ENG-790", "Relates", "PLAT-7741")
    b.link("PLAT-7764", "Cloners", "PLAT-7741")
    b.link("PLAT-7741", "Relates", "QA-5388")
    b.link("PLAT-7741", "Relates", "SDM-1070")
    b.comment(
        "PLAT-7741",
        "2026-09-09T18:00:00Z",
        "Azure cron updated to 0 30 6 * * * and deployed to production.",
        author="Developer C",
    )

    b.issue(
        "ENG-798",
        "Field Issue - STTX0001 - Device Has Flashing Screen",
        status="Ready For Regression",
        created="2026-08-20",
        updated="2026-09-23T16:05:12Z",
        status_since="2026-09-23T16:05:12Z",
        assignee="Support Lead A",
        custom=custom_fields(brand="Spare Time", sites="STTX0001", progress="Waiting on RNZAPP build", progress_updated="2026-09-18"),
    )
    b.issue(
        "RNFE-1699",
        "CSV rewrite loop causes screen flashing",
        status="Closed",
        resolution="Fixed",
        resolved="2026-09-17",
        created="2026-08-22",
        assignee="Developer D",
        fix_versions=(version("8.0.1.28", False, "2026-09-17"),),
    )
    b.issue(
        "QA-5410",
        "STTX - RNZAPP Regression",
        issue_type="Regression Test",
        created="2026-09-17",
        updated="2026-09-18",
        assignee="QA Engineer B",
    )
    for number, created in zip(range(125001, 125005), ("2026-08-19", "2026-08-27", "2026-09-04", "2026-09-15"), strict=True):
        key = f"ZROS-{number}"
        b.issue(
            key,
            "STTX0001 - Flashing screen on tablets",
            issue_type="Incident",
            status="Closed",
            resolution="Done",
            resolved=created,
            created=created,
        )
        b.link("ENG-798", "Relates", key)
    b.link("ENG-798", "Relates", "RNFE-1699")
    b.link("ENG-798", "Relates", "QA-5410")
    b.link("RNFE-1699", "Blocks", "QA-5410")

    b.issue(
        "UAT-1776",
        "TOGBH - Seats are disappearing in the middle of a check",
        status="Ready For Regression",
        created="2026-08-12",
        updated="2026-09-23T16:06:30Z",
        status_since="2026-09-23T16:06:30Z",
        assignee="Support Lead C",
        custom=custom_fields(brand="Benihana", progress="Fix in RNZAPP 8.0.1.27", progress_updated="2026-08-24"),
    )
    b.issue(
        "RNFE-1576",
        "Seat selector bar drops seats during check sync",
        status="Closed",
        resolution="Fixed",
        resolved="2026-08-17T20:00:00Z",
        created="2026-08-13",
        assignee="Developer E",
        fix_versions=(version("8.0.1.27", True, "2026-08-20"),),
    )
    b.issue(
        "QA-5393",
        "TOGBH Seats Disappearing from the Server Tablet while in use",
        issue_type="Regression Test",
        created="2026-08-24",
        updated="2026-09-02",
    )
    b.issue(
        "CRM-11519",
        "TOGBH - Benihana RNZAPP 8.0.1.27 release mapping",
        issue_type="CRM Intake",
        created="2026-08-24",
        updated="2026-08-24",
        assignee="Release Coordinator A",
        description="Fix is ready to deploy. The seat issue was resolved through an updated ZAPP setting for the pilot stores.",
    )
    b.issue(
        "IM-34",
        "TOGBH - Implementation",
        issue_type="Implementation",
        status="Pending",
        created="2026-08-25",
        updated="2026-09-01",
        assignee="Implementation Lead A",
    )
    b.link("UAT-1776", "Relates", "RNFE-1576")
    b.link("UAT-1776", "Relates", "CRM-11519")
    b.link("IM-34", "Relates", "UAT-1776")
    b.link("QA-5393", "Post-Incident Reviews", "RNFE-1576")
    b.link("RNFE-1576", "Relates", "CRM-11519")
    b.link("QA-5393", "Blocks", "CRM-11519")
    b.link("CRM-11519", "Relates", "IM-34")

    b.issue(
        "UAT-1476",
        "DRIOG zMini Pilot Feedback",
        issue_type="Epic",
        status="Send To Development",
        created="2026-05-01",
        updated="2026-09-10",
        assignee="Program Manager A",
        custom=custom_fields(brand="Olive Garden", progress="Pilot feedback tracked in child issues", progress_updated="2026-09-10"),
    )
    b.issue(
        "CT-10682",
        "DRIOG zMini EClub button label - JOIN ECLUB",
        issue_type="Task",
        status="Closed",
        resolution="Fixed",
        resolved="2026-07-15",
        created="2026-06-20",
        assignee="Content Engineer A",
    )
    b.issue("INIT-37", "DRIOG zMini Pilot", issue_type="Initiative", status="In Progress", created="2026-04-01")
    b.link("UAT-1476", "Relates", "CT-10682")
    b.link("UAT-1476", "Relates", "INIT-37")
    for key in UMBRELLA_CHILDREN:
        b.issue(
            key,
            f"DRIOG zMini pilot item {key}",
            issue_type="Task",
            status="Closed",
            resolution="Fixed",
            resolved="2026-09-01",
            created="2026-05-10",
            parent="UAT-1476",
        )
    b.issue(
        "DA-711",
        "DRIOG zMini pilot gift card prompt",
        issue_type="Task",
        status="Closed",
        resolution="Won't Fix",
        resolved="2026-08-15",
        created="2026-05-12",
        parent="UAT-1476",
    )

    b.version_list(
        "FE",
        version("7.2.32.66", True, "2026-08-31"),
        version("7.2.33.1", True, "2026-09-10"),
    )
    b.version_list(
        "RNFE",
        version("8.0.1.27", True, "2026-08-20"),
        version("8.0.1.28", False, "2026-09-17"),
        version("Unreleased", False, None),
        version("RNGM 5.0.0.3", True, "2026-07-10"),
    )
    b.version_list("PLAT", version("zConnect 2.36", True, "2026-09-09"), version("zConnect 2.37", False, "2026-10-07"))
    b.version_list("CT")

    escalations = ["ENG-704", "ENG-790", "ENG-798", "UAT-1476", "UAT-1776"]
    first_hop = [
        "FE-13687", "ZROS-124671", "PLAT-7741", "RNFE-1699", "QA-5410", "ZROS-125001", "ZROS-125002",
        "ZROS-125003", "ZROS-125004", "RNFE-1576", "CRM-11519", "IM-34", "CT-10682", "INIT-37",
    ]
    second_hop = ["QA-5409", "QA-5390", "PLAT-7764", "QA-5388", "SDM-1070", "QA-5393"]
    delivery_index = [
        "QA-5396", "CRM-11601", "QA-5409", "QA-5390", "QA-5410", "QA-5393", "CRM-11519", "IM-34",
        "QA-5388", "CRM-11695",
    ]
    b.query("Q1", escalations, purpose="open escalations",
            jql="project in (ENG, UAT) AND statusCategory != Done ORDER BY key ASC")
    b.query("Q2.1", [*UMBRELLA_CHILDREN, "DA-711"], purpose="umbrella children",
            jql="parent in (UAT-1476) ORDER BY key ASC")
    b.query("Q3", first_hop, purpose="first-hop linked issues")
    b.query("Q4", second_hop, purpose="second-hop issues linked from dev fixes")
    b.query("Q5", delivery_index, purpose="delivery index",
            jql="project in (CRM, IM, QA) AND (updated >= -180d OR statusCategory != Done) ORDER BY key ASC")
    b.query("Q6.1", ["QA-5396"], purpose="delivery tickets naming escalation or dev keys")
    b.query("Q7.1", [], purpose="bugs naming a dev fix (Track 1)")
    b.query("Q4.2", [], purpose="delivery hops and late references")
    b.query("Q8", [], purpose="version catalogs")
    b.query("Q9", ["PLAT-7741"], purpose="comments")
    return b.build()


LEAD_VERDICTS = (
    ("ENG-704", "close", "Lead said ENG-704 can be closed and informed the release manager."),
    ("ENG-798", "keep", "Lead said ENG-798 needs regression."),
    ("UAT-1776", "keep", "Lead said UAT-1776 needs regression."),
)
