"""Manage on the web (web_link.py): the code, the room, a question and its
answer, a slow answer, a closed mother ship. Local only, standard library.

Run from the repository root:
    python -m unittest discover -s tools/pair_relay -p "test_*.py" -v
"""
import http.client
import json
import threading
import time
import unittest
from unittest.mock import patch

import assist_link
import relay
import web_link

SECRET = "h" * 43


class WebLinkTests(unittest.TestCase):
    def setUp(self):
        self.patches = [
            patch.object(relay, "REQUIRE_APP", True),
            patch.object(web_link, "POLL_WAIT", 1),
            patch.object(web_link, "ASK_WAIT", 2),
        ]
        for item in self.patches:
            item.start()
            self.addCleanup(item.stop)
        web_link._rooms.clear()
        web_link._codes.clear()
        web_link._waiters = 0
        web_link._waiting.clear()
        assist_link._ip_hits.clear()
        self.server = relay.ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01},
                         daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def request(self, method, path, body=None, secret=None, app=True):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=10)
        headers = {}
        if app:
            headers["X-VesperTV-App"] = "1"
        if secret:
            headers["X-Web-Room"] = secret
        conn.request(method, path, body=None if body is None else json.dumps(body).encode(),
                     headers=headers)
        r = conn.getresponse()
        data = r.read()
        conn.close()
        return r.status, dict(r.getheaders()), json.loads(data) if data[:1] == b"{" else data

    def test_one_visitor_cannot_fill_it(self):
        with patch.object(web_link, "ROOMS_PER_HOUR", 2):
            for i in range(2):
                self.assertEqual(200, self.request(
                    "POST", "/api/web/host/code", {}, secret=f"{i}" * 43)[0])
            # An answer, or a code to drop, makes no room.
            self.assertEqual(204, self.request(
                "POST", "/api/web/host/nocode", {}, secret="x" * 43)[0])
            self.assertEqual(204, self.request(
                "POST", "/api/web/host/reply", {"id": "0" * 16, "m": "x"}, secret="x" * 43)[0])
            status, headers, _ = self.request("POST", "/api/web/host/code", {}, secret="x" * 43)
            self.assertEqual((429, "too-many"), (status, headers["X-Web-Error"]))
            # The ones there go on.
            self.assertEqual(204, self.poll("1" * 43)[0])
        with patch.object(web_link, "WAITERS_PER_IP", 1):
            held, _ = self.later(lambda: self.poll("0" * 43))
            time.sleep(.3)
            self.assertEqual(503, self.poll("1" * 43)[0])
            held.join(5)
        self.assertEqual({}, web_link._waiting)
        self.assertEqual(0, web_link._waiters)

    def test_a_full_room_says_so_to_the_mother_ship(self):
        room, _ = self.room()
        path = f"/api/web/{room}/ask"
        _, first = self.later(lambda: self.request("POST", path, {"m": "one"}))
        got = self.poll()[2]
        with patch.object(web_link, "MAX_ROOM_BYTES", 2):
            self.assertEqual(503, self.request(
                "POST", "/api/web/host/reply", {"id": got["id"], "m": "answer"}, secret=SECRET)[0])
        self.assertEqual(204, self.request(
            "POST", "/api/web/host/reply", {"id": got["id"], "m": "answer"}, secret=SECRET)[0])
        for _ in range(50):
            if first:
                break
            time.sleep(.05)
        self.assertEqual((200, {"m": "answer"}), (first[0][0], first[0][2]))

    def poll(self, secret=SECRET):
        return self.request("GET", "/api/web/host/poll", secret=secret)

    def later(self, fn):
        """fn() on a thread; the result list fills when it is done."""
        out = []
        t = threading.Thread(target=lambda: out.append(fn()), daemon=True)
        t.start()
        self.addCleanup(t.join, 5)
        return t, out

    def room(self):
        """An open mother ship's room, joined with its code."""
        st, _, got = self.request("POST", "/api/web/host/code", secret=SECRET)
        self.assertEqual(st, 200)
        self.assertRegex(got["code"], r"^\d{8}$")
        self.assertEqual(self.poll()[0], 204)
        st, _, joined = self.request("POST", "/api/web/join", {"code": got["code"]})
        self.assertEqual(st, 200)
        return joined["room"], got["code"]

    def test_the_page_and_the_app_header(self):
        st, headers, _ = self.request("GET", "/manage", app=False)
        self.assertEqual(st, 200)
        self.assertIn("default-src 'none'", headers["Content-Security-Policy"])
        st, _, _ = self.request("POST", "/api/web/join", {"code": "1"}, app=False)
        self.assertEqual(st, 403)

    def test_a_question_and_its_answer(self):
        room, _ = self.room()
        t, out = self.later(lambda: self.request("POST", f"/api/web/{room}/ask", {"m": "sealed?"}))
        st, _, q = self.poll()
        self.assertEqual((st, q["m"]), (200, "sealed?"))
        st, _, _ = self.request("POST", "/api/web/host/reply", {"id": q["id"], "m": "sealed!"},
                                secret=SECRET)
        self.assertEqual(st, 204)
        t.join(5)
        self.assertEqual((out[0][0], out[0][2]), (200, {"m": "sealed!"}))
        # A page whose connection broke fetches the same answer again.
        st, _, got = self.request("GET", f"/api/web/{room}/answer?id={q['id']}")
        self.assertEqual((st, got), (200, {"m": "sealed!"}))

    def test_a_slow_answer_is_fetched_with_its_id(self):
        room, _ = self.room()
        with patch.object(web_link, "ASK_WAIT", .2):
            st, _, got = self.request("POST", f"/api/web/{room}/ask", {"m": "slow"})
        self.assertEqual(st, 202)
        _, _, q = self.poll()
        self.assertEqual(q["id"], got["id"])
        t, out = self.later(lambda: self.request("GET", f"/api/web/{room}/answer?id={got['id']}"))
        time.sleep(.2)
        self.request("POST", "/api/web/host/reply", {"id": q["id"], "m": "done"}, secret=SECRET)
        t.join(5)
        self.assertEqual((out[0][0], out[0][2]), (200, {"m": "done"}))

    def test_a_code_works_once(self):
        _, code = self.room()
        st, headers, _ = self.request("POST", "/api/web/join", {"code": code})
        self.assertEqual((st, headers.get("X-Web-Error")), (404, "no-code"))

    def test_a_code_typed_while_vespertv_is_closed_stays_good(self):
        code = self.request("POST", "/api/web/host/code", secret=SECRET)[2]["code"]
        for _ in range(2):  # it hasn't asked for questions yet
            st, headers, _ = self.request("POST", "/api/web/join", {"code": code})
            self.assertEqual((st, headers.get("X-Web-Error")), (404, "closed"))
        self.poll()
        self.assertEqual(self.request("POST", "/api/web/join", {"code": code})[0], 200)
        self.assertEqual(self.request("POST", "/api/web/join", {"code": code})[0], 404)

    def test_a_new_code_ends_the_one_before(self):
        a = self.request("POST", "/api/web/host/code", secret=SECRET)[2]["code"]
        b = self.request("POST", "/api/web/host/code", secret=SECRET)[2]["code"]
        self.poll()
        self.assertEqual(self.request("POST", "/api/web/join", {"code": a})[0], 404)
        self.assertEqual(self.request("POST", "/api/web/join", {"code": b})[0], 200)

    def test_a_code_taken_back(self):
        a = self.request("POST", "/api/web/host/code", secret=SECRET)[2]["code"]
        self.poll()
        self.assertEqual(self.request("POST", "/api/web/host/nocode", secret=SECRET)[0], 204)
        self.assertEqual(self.request("POST", "/api/web/join", {"code": a})[0], 404)

    def test_wrong_codes_are_limited(self):
        with patch.object(web_link, "FAILED_JOINS_PER_HOUR", 3):
            for _ in range(3):
                self.assertEqual(self.request("POST", "/api/web/join", {"code": "0"})[0], 404)
            st, headers, _ = self.request("POST", "/api/web/join", {"code": "0"})
        self.assertEqual((st, headers.get("X-Web-Error")), (429, "too-many"))

    def test_a_closed_mother_ship(self):
        room, _ = self.room()
        self.assertEqual(self.request("GET", f"/api/web/{room}/state")[2], {"open": True})
        web_link._rooms[room].polled -= web_link.HOST_GONE + 1
        self.assertEqual(self.request("GET", f"/api/web/{room}/state")[2], {"open": False})
        st, headers, _ = self.request("POST", f"/api/web/{room}/ask", {"m": "x"})
        self.assertEqual((st, headers.get("X-Web-Error")), (404, "closed"))
        self.assertEqual(self.request("GET", f"/api/web/{'0' * 32}/state")[2], {"open": False})

    def test_a_mother_ship_that_leaves_ends_the_wait(self):
        room, _ = self.room()
        with patch.object(web_link, "ASK_WAIT", .1):
            _, _, q = self.request("POST", f"/api/web/{room}/ask", {"m": "never taken"})
            r = web_link._rooms[room]
            r.polled -= web_link.HOST_GONE + 1
            st, headers, _ = self.request("GET", f"/api/web/{room}/answer?id={q['id']}")
            self.assertEqual((st, headers.get("X-Web-Error")), (404, "closed"))
            self.assertEqual(self.poll()[0], 204)  # back: it isn't done now
            _, _, q = self.request("POST", f"/api/web/{room}/ask", {"m": "taken"})
            self.assertEqual(self.poll()[2]["m"], "taken")
            r.polled -= web_link.HOST_GONE + 1
            st, headers, _ = self.request("GET", f"/api/web/{room}/answer?id={q['id']}")
            self.assertEqual((st, headers.get("X-Web-Error")), (404, "gone"))

    def test_the_room_alone_makes_nobody_its_host(self):
        room, _ = self.room()
        t, out = self.later(lambda: self.request("POST", f"/api/web/{room}/ask", {"m": "q"}))
        self.assertEqual(self.request("GET", "/api/web/host/poll", secret=room)[0], 403)
        self.assertEqual(self.poll(secret="x" * 43)[0], 204)
        q = self.poll()[2]
        self.request("POST", "/api/web/host/reply", {"id": q["id"], "m": "theirs"}, secret="x" * 43)
        self.request("POST", "/api/web/host/reply", {"id": q["id"], "m": "ours"}, secret=SECRET)
        t.join(5)
        self.assertEqual(out[0][2], {"m": "ours"})

    def test_a_question_lost_on_the_way_goes_out_again(self):
        room, _ = self.room()
        with patch.object(web_link, "ASK_WAIT", .1), patch.object(web_link, "AGAIN", .3):
            self.request("POST", f"/api/web/{room}/ask", {"m": "q"})
            first = self.poll()[2]
            self.assertEqual(self.poll()[2], first)
            self.assertEqual(self.poll()[2], first)
            self.assertEqual(self.poll()[0], 204)  # three times is enough

    def test_the_newest_poll_gets_the_question(self):
        room, _ = self.room()
        old, old_out = self.later(self.poll)
        time.sleep(.2)
        new, new_out = self.later(self.poll)
        time.sleep(.2)
        with patch.object(web_link, "ASK_WAIT", .1):
            self.request("POST", f"/api/web/{room}/ask", {"m": "q"})
        old.join(5)
        new.join(5)
        self.assertEqual((old_out[0][0], new_out[0][0]), (204, 200))

    def test_too_many_questions_wait(self):
        room, _ = self.room()
        with patch.object(web_link, "ASK_WAIT", 0):
            for _ in range(web_link.QUEUE):
                self.assertEqual(self.request("POST", f"/api/web/{room}/ask", {"m": "q"})[0], 202)
            self.assertEqual(self.request("POST", f"/api/web/{room}/ask", {"m": "q"})[0], 429)

    def test_bad_bodies(self):
        room, _ = self.room()
        for body in ({}, {"m": 1}, {"m": ""}, [1], {"m": "x" * (web_link.MAX_ASK + 1)}):
            self.assertEqual(self.request("POST", f"/api/web/{room}/ask", body)[0], 400)

    def test_what_nobody_uses_is_forgotten(self):
        room, _ = self.room()
        web_link._rooms[room].polled -= web_link.ROOM_LIFE + 1
        web_link._rooms[room].used -= web_link.ROOM_LIFE + 1
        self.poll(secret="y" * 43)
        self.assertNotIn(room, web_link._rooms)


if __name__ == "__main__":
    unittest.main()
