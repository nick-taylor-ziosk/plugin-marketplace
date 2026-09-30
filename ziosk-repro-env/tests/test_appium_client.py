from __future__ import annotations

import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import support  # noqa: F401

from repro_env.appium_client import ELEMENT_KEY, Session, server_status, wait_until
from repro_env.errors import AppiumError


class FakeWebDriver(BaseHTTPRequestHandler):
    requests: list[tuple[str, str, object]] = []

    def log_message(self, *_: object) -> None:
        pass

    def _reply(self, status: int, value: object) -> None:
        body = json.dumps({"value": value}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _handle(self, method: str) -> None:
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"null") if length else None
        FakeWebDriver.requests.append((method, self.path, body))
        routes = {
            ("GET", "/status"): (200, {"ready": True, "build": {"version": "3.8.0"}}),
            ("POST", "/session"): (200, {"sessionId": "s1", "capabilities": {}}),
            ("POST", "/session/s1/elements"): (200, [{ELEMENT_KEY: "e1"}, {ELEMENT_KEY: "e2"}]),
            ("GET", "/session/s1/element/e1/text"): (200, "Update Settings"),
            ("GET", "/session/s1/element/e1/enabled"): (200, True),
            ("POST", "/session/s1/element/e1/click"): (200, None),
            ("POST", "/session/s1/element/e1/value"): (200, None),
            ("GET", "/session/s1/element/e1/rect"): (200, {"x": 48, "y": 822, "width": 504, "height": 51}),
            ("GET", "/session/s1/element/e2/rect"): (200, None),
            ("POST", "/session/s1/execute/sync"): (200, True),
            ("GET", "/session/s1/source"): (200, "<hierarchy/>"),
            ("DELETE", "/session/s1"): (200, None),
            ("POST", "/session/s1/element/gone/click"): (404, {"error": "stale element reference", "message": "gone"}),
        }
        status, value = routes.get((method, self.path), (404, {"error": "unknown command", "message": self.path}))
        self._reply(status, value)

    def do_GET(self) -> None:
        self._handle("GET")

    def do_POST(self) -> None:
        self._handle("POST")

    def do_DELETE(self) -> None:
        self._handle("DELETE")


class ClientTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), FakeWebDriver)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.url = f"http://127.0.0.1:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self) -> None:
        FakeWebDriver.requests.clear()

    def test_session_lifecycle_speaks_w3c(self) -> None:
        with Session.create(self.url, {"platformName": "Android"}) as session:
            elements = session.xpath("//*[@text='Update Settings']")
            self.assertEqual(["e1", "e2"], elements)
            self.assertEqual("Update Settings", session.text("e1"))
            self.assertTrue(session.is_enabled("e1"))
            session.click("e1")
            session.send_keys("e1", "TXRHLAB9090")
            self.assertEqual("<hierarchy/>", session.page_source())
        methods = [(method, path) for method, path, _ in FakeWebDriver.requests]
        self.assertEqual(("POST", "/session"), methods[0])
        self.assertEqual(("DELETE", "/session/s1"), methods[-1])
        create_body = FakeWebDriver.requests[0][2]
        self.assertEqual({"platformName": "Android"}, create_body["capabilities"]["alwaysMatch"])
        value_body = next(body for method, path, body in FakeWebDriver.requests if path.endswith("/value"))
        self.assertEqual({"text": "TXRHLAB9090"}, value_body)

    def test_rect_reads_the_element_box_and_rejects_an_empty_answer(self) -> None:
        session = Session(self.url, "s1")
        self.assertEqual({"x": 48, "y": 822, "width": 504, "height": 51}, session.rect("e1"))
        with self.assertRaises(AppiumError):
            session.rect("e2")

    def test_scroll_sends_the_mobile_scroll_gesture_for_the_element(self) -> None:
        session = Session(self.url, "s1")
        self.assertTrue(session.scroll("e1", "down", 0.5))
        body = next(body for method, path, body in FakeWebDriver.requests if path.endswith("/execute/sync"))
        self.assertEqual(
            {"script": "mobile: scrollGesture", "args": [{"elementId": "e1", "direction": "down", "percent": 0.5}]},
            body,
        )

    def test_webdriver_errors_keep_their_code(self) -> None:
        session = Session(self.url, "s1")
        with self.assertRaises(AppiumError) as raised:
            session.click("gone")
        self.assertEqual((404, "stale element reference"), (raised.exception.status, raised.exception.error))

    def test_status_probe(self) -> None:
        self.assertEqual("3.8.0", server_status(self.url)["build"]["version"])
        self.assertIsNone(server_status("http://127.0.0.1:9", timeout=0.5))


class WaitUntilTests(unittest.TestCase):
    def test_returns_first_truthy_result_or_none_after_timeout(self) -> None:
        now = [0.0]
        values = iter([[], [], ["found"]])
        self.assertEqual(["found"], wait_until(lambda: next(values), timeout=10, clock=lambda: now[0],
                                              sleep=lambda s: now.__setitem__(0, now[0] + s)))
        self.assertIsNone(wait_until(lambda: [], timeout=2, interval=1, clock=lambda: now[0],
                                     sleep=lambda s: now.__setitem__(0, now[0] + s)))


if __name__ == "__main__":
    unittest.main()
