"""Family photos from elsewhere (photo_link.py): a sealed photo to a TV's long
poll and its answer back, kept in memory only. Local only, standard library.

Run from the repository root:
    python -m unittest discover -s tools/pair_relay -p "test_*.py" -v
"""
import base64
import hashlib
import http.client
import json
import socket
import threading
import time
import unittest
from unittest.mock import patch

import assist_link
import photo_link
import relay


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class PhotoLinkTests(unittest.TestCase):
    token = "T" * 43
    place = hashlib.sha256(("T" * 43).encode()).hexdigest()[:32]
    mid = "m" * 22

    def setUp(self):
        for item in (
            patch.object(relay, "REQUIRE_APP", True),
            patch.object(photo_link, "POLL_WAIT", 3),
            patch.object(photo_link, "TTL", 1),
            patch.object(photo_link, "WAIT", 1),
            patch.object(assist_link, "POLL_WAIT", 2),
        ):
            item.start()
            self.addCleanup(item.stop)
        photo_link._boxes.clear()
        assist_link._ip_hits.clear()
        assist_link._sessions.clear()
        assist_link._codes.clear()
        self.server = relay.ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01},
                         daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.addCleanup(self.check_empty)

    def check_empty(self):
        """Whatever a test did, no photo is left in memory."""
        deadline = time.time() + 5
        while time.time() < deadline:
            s = photo_link.stats()
            if s["photos"] == s["bytes"] == s["waiting"] == 0:
                return
            time.sleep(.05)
        self.fail(f"left in memory: {photo_link.stats()}")

    def request(self, method, path, body=None, headers=None, app=True, ip=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=15)
        head = {"X-VesperTV-App": "1"} if app else {}
        if ip:
            head["X-Real-IP"] = ip
        head.update(headers or {})
        try:
            conn.request(method, "/api/photo/" + path, body=body, headers=head)
            r = conn.getresponse()
            return r.status, r.headers, r.read()
        finally:
            conn.close()

    def take(self, token=None):
        return self.request("GET", "take", headers={"X-Photo-Token": token or self.token})

    def send(self, body, mid=None, place=None, ip=None):
        return self.request("POST", "to/" + (place or self.place), body=body,
                            headers={"X-Photo-Message": mid or self.mid}, ip=ip)

    def answer(self, body, mid=None, token=None):
        return self.request("POST", "answer", body=body, headers={
            "X-Photo-Token": token or self.token, "X-Photo-Message": mid or self.mid})

    def background(self, run):
        got = {}
        t = threading.Thread(target=lambda: got.setdefault("r", run()), daemon=True)
        t.start()
        return lambda: (t.join(20), got.get("r"))[1]

    def wait_open(self):
        deadline = time.time() + 5
        while time.time() < deadline:
            if json.loads(self.request("POST", "on", json.dumps({"p": [self.place]}))[2])["on"]:
                return
            time.sleep(.02)
        self.fail("the TV never came on")

    def test_photo_and_answer(self):
        photo = bytes(range(256)) * 4 * 1024  # 1 MB
        poll = self.background(self.take)
        self.wait_open()
        sent = self.background(lambda: self.send(photo))
        status, headers, body = poll()
        self.assertEqual((status, headers["X-Photo-Message"]), (200, self.mid))
        self.assertEqual(body, photo)
        # The TV has it: nothing of it is left here while the phone waits.
        self.assertEqual(photo_link.stats()["bytes"], 0)
        self.assertEqual(self.answer(b"sealed answer")[0], 204)
        status, _, body = sent()
        self.assertEqual((status, body), (200, b"sealed answer"))
        # An answer nobody waits for.
        status, headers, _ = self.answer(b"again")
        self.assertEqual((status, headers["X-Photo-Error"]), (404, "late"))

    def test_a_tv_that_is_off(self):
        photo = b"x" * 1_000_000
        status, headers, _ = self.send(photo)
        self.assertEqual((status, headers["X-Photo-Error"]), (409, "offline"))
        _, _, body = self.request("POST", "on", json.dumps({"p": [self.place]}))
        self.assertEqual(json.loads(body), {"on": []})
        # Closed since its last poll: still offline, after ONLINE.
        poll = self.background(self.take)
        self.wait_open()
        self.assertEqual(poll()[0], 204)
        photo_link._boxes[self.place].seen -= photo_link.ONLINE
        self.assertEqual(self.send(photo)[0], 409)

    def test_no_answer_and_not_taken(self):
        poll = self.background(self.take)
        self.wait_open()
        sent = self.background(lambda: self.send(b"photo"))
        self.assertEqual(poll()[0], 200)
        status, headers, _ = sent()
        self.assertEqual((status, headers["X-Photo-Error"]), (504, "no-answer"))
        # Nobody polls any more: it waits TTL, then goes.
        status, headers, _ = self.send(b"photo", mid="n" * 22)
        self.assertEqual((status, headers["X-Photo-Error"]), (409, "offline"))

    def test_a_dead_poll_hands_nothing_out(self):
        s = socket.create_connection(self.server.server_address)
        s.sendall((f"GET /api/photo/take HTTP/1.1\r\nHost: x\r\nX-VesperTV-App: 1\r\n"
                   f"X-Photo-Token: {self.token}\r\n\r\n").encode())
        self.wait_open()
        s.close()
        sent = self.background(lambda: self.send(b"photo"))
        time.sleep(.2)
        status, _, body = self.take()
        self.assertEqual((status, body), (200, b"photo"))
        self.answer(b"ok")
        self.assertEqual(sent()[0], 200)

    def test_the_newest_poll_wins(self):
        old = self.background(self.take)
        self.wait_open()
        new = self.background(self.take)
        self.assertEqual(old()[0], 204)
        sent = self.background(lambda: self.send(b"photo"))
        self.assertEqual(new()[2], b"photo")
        self.answer(b"ok")
        self.assertEqual(sent()[2], b"ok")

    def test_only_the_token_opens_a_place(self):
        for token in ("", "short", "T" * 42 + "/", self.place):
            status, headers, _ = self.request("GET", "take", headers={"X-Photo-Token": token})
            self.assertEqual((status, headers["X-Photo-Error"]), (403, "no-token"))
        # Another token is another place: it gets nothing of this one.
        poll = self.background(self.take)
        self.wait_open()
        other = self.background(lambda: self.take("U" * 43))
        sent = self.background(lambda: self.send(b"photo"))
        self.assertEqual(poll()[2], b"photo")
        self.assertEqual(self.answer(b"fake", token="U" * 43)[0], 404)
        self.answer(b"real")
        self.assertEqual(sent()[2], b"real")
        self.assertEqual(other()[0], 204)

    def test_limits(self):
        poll = self.background(self.take)
        self.wait_open()
        status, headers, _ = self.send(b"x" * (photo_link.MAX_BODY + 1))
        self.assertEqual((status, headers["X-Photo-Error"]), (413, "too-large"))
        self.assertEqual(self.send(b"")[0], 400)
        self.assertEqual(self.send(b"x", mid="../../etc")[0], 400)
        self.assertEqual(self.answer(b"x" * (photo_link.MAX_ANSWER + 1))[0], 400)
        with patch.object(photo_link, "MAX_BYTES", 10):
            status, headers, _ = self.send(b"x" * 11)
            self.assertEqual((status, headers["X-Photo-Error"]), (503, "busy"))
        with patch.object(photo_link, "MAX_PHOTOS", 0):
            self.assertEqual(self.send(b"x")[0], 503)
        self.assertEqual(poll()[0], 204, "nothing refused reached the TV")

    def test_a_tv_with_enough_waiting(self):
        poll = self.background(self.take)
        self.wait_open()
        poll()
        waiting = [self.background(lambda i=i: self.send(b"x", mid=str(i) * 22))
                   for i in range(photo_link.MAX_PENDING)]
        deadline = time.time() + 1
        while photo_link.stats()["photos"] < photo_link.MAX_PENDING and time.time() < deadline:
            time.sleep(.01)
        status, headers, _ = self.send(b"x")
        self.assertEqual((status, headers["X-Photo-Error"]), (503, "busy"))
        self.assertEqual({w()[0] for w in waiting}, {409})

    def test_hourly_limits(self):
        with patch.object(photo_link, "SENDS_PER_HOUR", 2):
            for _ in range(2):
                self.assertEqual(self.send(b"x", ip="1.1.1.1")[0], 409)
            status, headers, _ = self.send(b"x" * 500_000, ip="1.1.1.1")
            self.assertEqual((status, headers["X-Photo-Error"]), (429, "too-many"))
            self.assertEqual(self.send(b"x", ip="2.2.2.2")[0], 409)
            # Per place too, whoever sends.
            poll = self.background(self.take)
            self.wait_open()
            poll()
            codes = [self.send(b"x", ip=f"3.3.3.{i}")[0] for i in range(3)]
            self.assertEqual(codes, [409, 409, 429])
        with patch.object(photo_link, "CALLS_PER_HOUR", 1):
            self.request("POST", "on", json.dumps({"p": []}), ip="4.4.4.4")
            self.assertEqual(
                self.request("POST", "on", json.dumps({"p": []}), ip="4.4.4.4")[0], 429)

    def test_who_is_on_takes_places_only(self):
        for body in ("", "[]", '{"p": "x"}', '{"p": ["x"]}',
                     json.dumps({"p": [self.place] * (photo_link.MAX_ASKED + 1)})):
            self.assertEqual(self.request("POST", "on", body)[0], 400)

    def test_every_refusal_says_it_is_ours(self):
        """An app takes a bare 404 / 405 / 413 for a relay without photos."""
        for method, path in (("GET", "nothing"), ("POST", "nothing"), ("POST", "to/short"),
                             ("GET", "0" * 32 + "/frame")):
            status, headers, _ = self.request(method, path, body=b"x" if method == "POST" else None)
            self.assertEqual((status, headers["X-Photo-Error"]), (404, "no-route"))
        self.assertEqual(self.request("GET", "take", app=False)[0], 403)

    def test_codes_are_their_own(self):
        """A photo code opens a photo session and nothing of Remote assistance."""
        def post(root, what, obj, token=None):
            conn = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1],
                                              timeout=10)
            head = {"X-VesperTV-App": "1"}
            if token:
                head["X-Assist-Token"] = token
            body = obj if isinstance(obj, bytes) else json.dumps(obj)
            conn.request("POST", root + what, body=body, headers=head)
            r = conn.getresponse()
            data = r.read()
            conn.close()
            return r.status, r.headers, json.loads(data) if data else None

        photo, assist = "/api/photo/", "/api/assist/"
        tv, phone = b64(bytes(32)), b64(bytes(range(32)))
        _, _, opened = post(photo, "open", {"pk": tv})
        status, headers, _ = post(assist, "join", {"code": opened["code"], "pk": phone})
        self.assertEqual((status, headers["X-Assist-Error"]), (404, "no-code"))
        status, _, joined = post(photo, "join", {"code": opened["code"], "pk": phone})
        self.assertEqual((status, joined["sid"], joined["pk"]), (200, opened["sid"], tv))
        self.assertEqual(post(photo, joined["sid"] + "/send", b"hi", joined["token"])[0], 204)
        status, _, body = self.request("GET", opened["sid"] + "/poll?after=0",
                                       headers={"X-Assist-Token": opened["token"]})
        got = json.loads(body)
        self.assertEqual((status, got["m"], got["pk"]), (200, ["", b64(b"hi")], phone))
        self.assertEqual(post(photo, joined["sid"] + "/end", b"", joined["token"])[0], 204)
        # The other way round, and each kind has its own number of sessions.
        _, _, helped = post(assist, "open", {"pk": tv})
        self.assertEqual(post(photo, "join", {"code": helped["code"], "pk": phone})[0], 404)
        self.assertEqual(post(assist, "join", {"code": helped["code"], "pk": phone})[0], 200)
        with patch.object(assist_link, "MAX_SESSIONS", 2):
            self.assertEqual(post(photo, "open", {"pk": tv})[0], 200)
            self.assertEqual(post(photo, "open", {"pk": tv})[0], 503)
            self.assertEqual(post(assist, "open", {"pk": tv})[0], 200)

    def test_counted_as_photos(self):
        self.assertEqual(relay._traffic_kind("/api/photo/take"), "photo")
        self.assertIn("photo", relay.TRAFFIC_KINDS)


if __name__ == "__main__":
    unittest.main()
