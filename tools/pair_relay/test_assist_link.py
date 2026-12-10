"""Remote assistance (assist_link.py): open with a code, join, sealed messages
both ways, frames, end. Local only, standard library.

Run from the repository root:
    python -m unittest discover -s tools/pair_relay -p "test_*.py" -v
"""
import base64
import http.client
import json
import threading
import time
import unittest
from unittest.mock import patch

import assist_link
import relay


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class AssistLinkTests(unittest.TestCase):
    host_pk = bytes(range(32))
    helper_pk = bytes(range(32, 64))

    def setUp(self):
        self.patches = [
            patch.object(relay, "REQUIRE_APP", True),
            patch.object(assist_link, "POLL_WAIT", 2),
            patch.object(assist_link, "FRAME_WAIT", 2),
        ]
        for item in self.patches:
            item.start()
            self.addCleanup(item.stop)
        assist_link._sessions.clear()
        assist_link._codes.clear()
        assist_link._ip_hits.clear()
        self.server = relay.ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01},
                         daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def request(self, method, path, body=None, token=None, app=True, raw=False):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=10)
        headers = {}
        if app:
            headers["X-VesperTV-App"] = "1"
        if token:
            headers["X-Assist-Token"] = token
        if body is not None and not raw:
            body = json.dumps(body).encode()
        conn.request(method, path, body=body, headers=headers)
        r = conn.getresponse()
        data = r.read()
        conn.close()
        return r.status, dict(r.getheaders()), data

    def open_and_join(self):
        st, _, data = self.request("POST", "/api/assist/open", {"pk": b64(self.host_pk)})
        self.assertEqual(st, 200)
        host = json.loads(data)
        self.assertRegex(host["code"], r"^\d{6}$")
        st, _, data = self.request("POST", "/api/assist/join",
                                   {"code": host["code"], "pk": b64(self.helper_pk)})
        self.assertEqual(st, 200)
        helper = json.loads(data)
        self.assertEqual(helper["sid"], host["sid"])
        self.assertEqual(helper["pk"], b64(self.host_pk))
        return host, helper

    def test_needs_the_app_header(self):
        st, _, _ = self.request("POST", "/api/assist/open", {"pk": b64(self.host_pk)}, app=False)
        self.assertEqual(st, 403)

    def test_join_wakes_the_host_with_the_helpers_key(self):
        host, helper = self.open_and_join()
        st, _, data = self.request("GET", f"/api/assist/{host['sid']}/poll?after=0", token=host["token"])
        self.assertEqual(st, 200)
        ans = json.loads(data)
        self.assertEqual(ans["m"], [""])          # the join notice
        self.assertEqual(ans["pk"], b64(self.helper_pk))
        self.assertTrue(ans["peer"])
        self.assertEqual(ans["next"], 1)

    def test_a_code_works_once(self):
        host, _ = self.open_and_join()
        st, headers, _ = self.request("POST", "/api/assist/join", {"code": host["code"], "pk": b64(self.helper_pk)})
        self.assertEqual(st, 404)
        self.assertEqual(headers.get("X-Assist-Error"), "no-code")

    def test_failed_joins_are_limited(self):
        with patch.object(assist_link, "FAILED_JOINS_PER_HOUR", 3):
            for _ in range(3):
                st, _, _ = self.request("POST", "/api/assist/join", {"code": "000000", "pk": b64(self.helper_pk)})
                self.assertEqual(st, 404)
            st, _, _ = self.request("POST", "/api/assist/join", {"code": "000000", "pk": b64(self.helper_pk)})
            self.assertEqual(st, 429)

    def test_messages_both_ways_in_order(self):
        host, helper = self.open_and_join()
        sid = host["sid"]
        for i in range(3):
            st, _, _ = self.request("POST", f"/api/assist/{sid}/send", bytes([i]) * 10, helper["token"], raw=True)
            self.assertEqual(st, 204)
        st, _, data = self.request("GET", f"/api/assist/{sid}/poll?after=1", token=host["token"])
        ans = json.loads(data)
        self.assertEqual([base64.urlsafe_b64decode(m + "==") for m in ans["m"]],
                         [bytes([0]) * 10, bytes([1]) * 10, bytes([2]) * 10])
        self.assertEqual(ans["next"], 4)
        self.request("POST", f"/api/assist/{sid}/send", b"hello", host["token"], raw=True)
        st, _, data = self.request("GET", f"/api/assist/{sid}/poll?after=0", token=helper["token"])
        self.assertEqual(json.loads(data)["m"], [b64(b"hello")])

    def test_a_poll_with_nothing_new_times_out_empty(self):
        host, helper = self.open_and_join()
        t0 = time.time()
        st, _, data = self.request("GET", f"/api/assist/{host['sid']}/poll?after=0", token=helper["token"])
        self.assertEqual(st, 200)
        self.assertEqual(json.loads(data)["m"], [])
        self.assertGreaterEqual(time.time() - t0, 1.5)

    def test_frames_newest_only_and_helper_only(self):
        host, helper = self.open_and_join()
        sid = host["sid"]
        self.assertEqual(self.request("POST", f"/api/assist/{sid}/frame", b"f1", helper["token"], raw=True)[0], 403)
        self.assertEqual(self.request("POST", f"/api/assist/{sid}/frame", b"f1", host["token"], raw=True)[0], 204)
        self.assertEqual(self.request("POST", f"/api/assist/{sid}/frame", b"f2", host["token"], raw=True)[0], 204)
        st, headers, data = self.request("GET", f"/api/assist/{sid}/frame?after=0", token=helper["token"])
        self.assertEqual((st, data, headers.get("X-Assist-Seq")), (200, b"f2", "2"))
        st, _, _ = self.request("GET", f"/api/assist/{sid}/frame?after=2", token=helper["token"])
        self.assertEqual(st, 204)
        self.assertEqual(self.request("GET", f"/api/assist/{sid}/frame?after=0", token=host["token"])[0], 403)

    def test_frame_rate_cap(self):
        host, _ = self.open_and_join()
        with patch.object(assist_link, "FRAMES_PER_SEC", 2):
            codes = [self.request("POST", f"/api/assist/{host['sid']}/frame", b"x", host["token"], raw=True)[0]
                     for _ in range(3)]
        self.assertEqual(codes, [204, 204, 429])

    def test_end_reaches_both_sides(self):
        host, helper = self.open_and_join()
        sid = host["sid"]
        self.assertEqual(self.request("POST", f"/api/assist/{sid}/end", b"", helper["token"], raw=True)[0], 204)
        st, _, data = self.request("GET", f"/api/assist/{sid}/poll?after=1", token=host["token"])
        self.assertTrue(json.loads(data)["ended"])
        self.assertEqual(self.request("POST", f"/api/assist/{sid}/send", b"x", host["token"], raw=True)[0], 410)

    def test_wrong_token_is_a_missing_session(self):
        host, _ = self.open_and_join()
        st, _, _ = self.request("GET", f"/api/assist/{host['sid']}/poll", token="nope")
        self.assertEqual(st, 404)

    def test_unjoined_code_expires(self):
        st, _, data = self.request("POST", "/api/assist/open", {"pk": b64(self.host_pk)})
        host = json.loads(data)
        assist_link._sessions[host["sid"]].opened -= assist_link.CODE_LIFE + 5
        st, _, _ = self.request("POST", "/api/assist/join", {"code": host["code"], "pk": b64(self.helper_pk)})
        self.assertEqual(st, 404)


if __name__ == "__main__":
    unittest.main()
