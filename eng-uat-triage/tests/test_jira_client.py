from __future__ import annotations

import random
import tempfile
import unittest
from pathlib import Path

from support import AS_OF, FakeTransport, http, ok

from eng_uat_triage.credentials import Credentials, load_credentials, normalize_site, redact
from eng_uat_triage.errors import (
    BudgetExceededError,
    JiraHttpError,
    MissingCredentialsError,
    OperationalError,
    TransportError,
    UsageError,
)
from eng_uat_triage.jira_client import BULK_FETCH_PATH, SEARCH_PATH, JiraClient, RetryPolicy

TOKEN = "tok-secret-123456789"
EMAIL = "runner@example.test"


def issue(key: str) -> dict:
    return {"fields": {"summary": key}, "key": key}


class Harness:
    def __init__(self, responses, *, monotonic=None, **kwargs):
        self.sleeps: list[float] = []
        self.transport = FakeTransport(responses)
        self.credentials = Credentials(site="example", email=EMAIL, token=TOKEN)
        self.client = JiraClient(
            self.credentials,
            self.transport,
            sleep=self.sleeps.append,
            monotonic=monotonic or (lambda: 0.0),
            rng=random.Random(7),
            wall_clock=lambda: AS_OF,
            pacing_seconds=kwargs.pop("pacing_seconds", 0.0),
            **kwargs,
        )


class PaginationTests(unittest.TestCase):
    def test_search_follows_next_page_token_and_ignores_total(self) -> None:
        harness = Harness(
            [
                ok({"issues": [issue("QA-2"), issue("QA-1")], "nextPageToken": "t1", "total": -1}),
                ok({"issues": [issue("QA-3")], "nextPageToken": "t2", "total": -1}),
                ok({"issues": [issue("QA-10")], "isLast": True, "total": -1}),
            ]
        )
        result = harness.client.search("project = QA ORDER BY key ASC", ["summary"], page_size=2)
        self.assertTrue(result.complete)
        self.assertEqual(3, result.pages)
        self.assertEqual(("QA-1", "QA-2", "QA-3", "QA-10"), result.keys)
        bodies = [call.body for call in harness.transport.calls]
        self.assertNotIn("nextPageToken", bodies[0])
        self.assertEqual(["t1", "t2"], [body["nextPageToken"] for body in bodies[1:]])
        self.assertTrue(all(call.method == "POST" and call.url.endswith(SEARCH_PATH) for call in harness.transport.calls))
        self.assertEqual("project = QA ORDER BY key ASC", bodies[0]["jql"])
        self.assertEqual(2, bodies[0]["maxResults"])

    def test_duplicate_keys_across_pages_are_merged(self) -> None:
        harness = Harness(
            [
                ok({"issues": [issue("QA-1")], "nextPageToken": "t1"}),
                ok({"issues": [issue("QA-1"), issue("QA-2")], "isLast": True}),
            ]
        )
        self.assertEqual(("QA-1", "QA-2"), harness.client.search("x", ["summary"]).keys)

    def test_repeated_token_marks_the_query_incomplete(self) -> None:
        harness = Harness(
            [
                ok({"issues": [issue("QA-1")], "nextPageToken": "t1"}),
                ok({"issues": [issue("QA-2")], "nextPageToken": "t1"}),
            ]
        )
        result = harness.client.search("x", ["summary"])
        self.assertFalse(result.complete)
        self.assertEqual("repeated nextPageToken", result.reason)

    def test_page_cap_marks_the_query_incomplete(self) -> None:
        harness = Harness([ok({"issues": [issue(f"QA-{n}")], "nextPageToken": f"t{n}"}) for n in range(1, 4)])
        result = harness.client.search("x", ["summary"], max_pages=2)
        self.assertFalse(result.complete)
        self.assertIn("page cap", result.reason)
        self.assertEqual(2, len(harness.transport.calls))

    def test_bulk_fetch_batches_and_reports_missing_keys_as_unreadable(self) -> None:
        harness = Harness(
            [
                ok({"issues": [issue("QA-1")], "issueErrors": [{"errorMessages": ["hidden"]}]}),
                ok({"issues": [issue("QA-3")]}),
            ]
        )
        result = harness.client.bulk_fetch(["QA-3", "QA-2", "QA-1"], ["summary"], batch_size=2)
        self.assertEqual(("QA-1", "QA-3"), tuple(item["key"] for item in result.issues))
        self.assertEqual(("QA-2",), result.unreadable)
        self.assertEqual([["QA-1", "QA-2"], ["QA-3"]], [call.body["issueIdsOrKeys"] for call in harness.transport.calls])
        self.assertTrue(harness.transport.calls[0].url.endswith(BULK_FETCH_PATH))


class RetryTests(unittest.TestCase):
    def test_429_honors_retry_after_seconds(self) -> None:
        harness = Harness([http(429, headers={"retry-after": "3"}), ok({"accountId": "x"})])
        harness.client.myself()
        self.assertEqual([3.0], harness.sleeps)
        self.assertEqual(2, harness.client.requests)

    def test_429_honors_retry_after_http_date(self) -> None:
        harness = Harness([http(429, headers={"retry-after": "Wed, 23 Sep 2026 19:00:05 GMT"}), ok({})])
        harness.client.myself()
        self.assertEqual([5.0], harness.sleeps)

    def test_retry_after_is_capped(self) -> None:
        harness = Harness([http(429, headers={"retry-after": "600"}), ok({})])
        harness.client.myself()
        self.assertEqual([60.0], harness.sleeps)

    def test_503_backs_off_exponentially_with_bounded_jitter(self) -> None:
        harness = Harness([http(503), http(503), http(502), ok({})])
        harness.client.myself()
        self.assertEqual(3, len(harness.sleeps))
        for delay, base in zip(harness.sleeps, (1, 2, 4), strict=True):
            self.assertGreaterEqual(delay, base)
            self.assertLessEqual(delay, base * 1.25)

    def test_connection_resets_are_retried(self) -> None:
        harness = Harness([TransportError("connection reset"), ok({"accountId": "x"})])
        self.assertEqual({"accountId": "x"}, harness.client.myself())

    def test_exhausted_retries_raise_the_last_status(self) -> None:
        harness = Harness([http(503)] * 3, retry=RetryPolicy(max_retries=2))
        with self.assertRaises(JiraHttpError) as caught:
            harness.client.myself()
        self.assertEqual(503, caught.exception.status)
        self.assertEqual(3, len(harness.transport.calls))

    def test_auth_failures_fail_fast_and_never_leak_credentials(self) -> None:
        for status_code in (401, 403, 400, 404):
            with self.subTest(status=status_code):
                harness = Harness(
                    [
                        http(
                            status_code,
                            {"errorMessages": [f"rejected {harness_auth()} for {EMAIL} using {TOKEN}"]},
                        )
                    ]
                )
                with self.assertRaises(JiraHttpError) as caught:
                    harness.client.myself()
                message = str(caught.exception)
                self.assertEqual(1, len(harness.transport.calls))
                self.assertNotIn(TOKEN, message)
                self.assertNotIn(EMAIL, message)
                self.assertNotIn(harness.credentials.authorization(), message)
                self.assertIn(str(status_code), message)

    def test_authorization_header_is_sent(self) -> None:
        harness = Harness([ok({})])
        harness.client.myself()
        self.assertTrue(harness.transport.headers[0]["Authorization"].startswith("Basic "))
        self.assertTrue(harness.transport.calls[0].url.startswith("https://example.atlassian.net/rest/api/2/"))

    def test_request_budget_aborts_instead_of_truncating(self) -> None:
        harness = Harness([http(503), http(503), ok({})], request_budget=2)
        with self.assertRaises(BudgetExceededError):
            harness.client.myself()
        self.assertEqual(2, len(harness.transport.calls))

    def test_requests_are_paced(self) -> None:
        harness = Harness([ok({}), ok({})], monotonic=lambda: 100.0, pacing_seconds=0.2)
        harness.client.myself()
        harness.client.myself()
        self.assertEqual([0.2], harness.sleeps)

    def test_invalid_json_is_an_operational_error(self) -> None:
        from eng_uat_triage.jira_client import TransportResponse

        harness = Harness([TransportResponse(200, {}, b"<html>")])
        with self.assertRaises(OperationalError):
            harness.client.myself()


def harness_auth() -> str:
    return Credentials(site="example", email=EMAIL, token=TOKEN).authorization()


class CredentialTests(unittest.TestCase):
    def test_environment_credentials_load_and_repr_hides_secrets(self) -> None:
        credentials = load_credentials(
            {"ATLASSIAN_SITE": "https://Example.atlassian.net/", "ATLASSIAN_EMAIL": EMAIL, "ATLASSIAN_API_TOKEN": TOKEN}
        )
        self.assertEqual("example", credentials.site)
        self.assertEqual("https://example.atlassian.net", credentials.base_url)
        self.assertNotIn(TOKEN, repr(credentials))
        self.assertNotIn(EMAIL, repr(credentials))

    def test_explicit_env_file_wins_and_missing_names_are_listed(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            env_file = Path(directory) / "atlassian.env"
            env_file.write_text(
                "# comment\nexport ATLASSIAN_SITE=filesite\nATLASSIAN_EMAIL='file@example.test'\n", encoding="utf-8"
            )
            credentials = load_credentials(
                {"ATLASSIAN_SITE": "envsite", "ATLASSIAN_API_TOKEN": TOKEN}, env_file=env_file
            )
            self.assertEqual("filesite", credentials.site)
            self.assertIn("ATLASSIAN_API_TOKEN:environment", credentials.sources)
            with self.assertRaises(MissingCredentialsError) as caught:
                load_credentials({}, env_file=env_file)
        self.assertEqual(("ATLASSIAN_API_TOKEN",), caught.exception.missing)
        self.assertNotIn("file@example.test", str(caught.exception))

    def test_site_must_be_a_subdomain(self) -> None:
        self.assertEqual("acme-dev", normalize_site("acme-dev.atlassian.net"))
        with self.assertRaises(UsageError):
            normalize_site("not a site!")

    def test_redact_removes_secrets_emails_and_auth_headers(self) -> None:
        text = f"Basic {'Q' * 20} token {TOKEN} from {EMAIL}"
        cleaned = redact(text, (TOKEN,))
        self.assertNotIn(TOKEN, cleaned)
        self.assertNotIn(EMAIL, cleaned)
        self.assertNotIn("Q" * 20, cleaned)


if __name__ == "__main__":
    unittest.main()
