"""Supporters' lounge (lounge.py): codes, messages both ways, the wall and
the Discord bot's side. Local only, standard library.

Run from the repository root:
    python -m unittest discover -s tools/pair_relay -p "test_*.py" -v
"""
import http.client
import json
import os
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

import assist_link
import lounge
import relay

KEY = "fixture_lounge_key_0123456789abcdef"
THREAD = "1577103993895653426"


class LoungeTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="vesper-lounge-test-")
        self.addCleanup(self.directory.cleanup)
        for item in (
            patch.object(relay, "REQUIRE_APP", True),
            patch.object(lounge, "FOLDER", self.directory.name),
            patch.object(lounge, "KEY", KEY),
            patch.object(lounge, "POLL_WAIT", 1),
        ):
            item.start()
            self.addCleanup(item.stop)
        self.forget()
        assist_link._ip_hits.clear()
        self.server = relay.ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01},
                         daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def forget(self):
        """As after a restart of the relay."""
        lounge._people = None
        lounge._dir = None

    def request(self, method, path, obj=None, headers=None, app=True):
        c = http.client.HTTPConnection(*self.server.server_address, timeout=5)
        try:
            h = {**({"X-VesperTV-App": "1"} if app else {}), **(headers or {})}
            body = None if obj is None else json.dumps(obj).encode()
            c.request(method, path, body=body, headers=h)
            r = c.getresponse()
            data = r.read()
            self.last = r
            return r.status, json.loads(data) if data else r.getheader("X-Lounge-Error")
        finally:
            c.close()

    def bot(self, what, obj=None, key=KEY):
        return self.request("POST", f"/api/lounge/admin/{what}", obj or {},
                            {"X-Lounge-Key": key})

    def add(self, name="Sam", **more):
        status, out = self.bot("person", {"do": "add", "name": name, **more})
        self.assertEqual(status, 200, out)
        return out["code"]

    def me(self, code, device="device-0000000001", after=0):
        return self.request("GET", f"/api/lounge?after={after}", headers={
            "X-Lounge-Code": code, "X-Lounge-Device": device})

    def say(self, code, text, device="device-0000000001"):
        return self.request("POST", "/api/lounge/say", {"text": text, "app": "VesperTV 1 · Box"},
                            {"X-Lounge-Code": code, "X-Lounge-Device": device})

    # ------------------------------------------------------------- the code

    def test_a_code_opens_the_lounge_however_it_is_typed(self):
        code = self.add(kind="founder")
        self.assertRegex(code, r"^VESPER-[2-9A-Z]{4}-[2-9A-Z]{4}$")
        bare = code[7:].replace("-", "")
        for typed in (code, code.lower(), bare, f" {bare[:4]} {bare[4:]} "):
            status, out = self.me(typed)
            self.assertEqual((status, out["kind"], out["name"]), (200, "founder", "Sam"), typed)
        self.assertEqual(out["messages"], [])
        self.assertFalse(out["wall"])

    def test_the_file_never_holds_a_code(self):
        code = self.add()
        with open(os.path.join(self.directory.name, "lounge", "lounge.json"), encoding="utf-8") as f:
            text = f.read()
        self.assertIn("Sam", text)
        self.assertNotIn(code[7:].replace("-", ""), text)
        self.assertNotIn(code[7:], text)

    def test_a_wrong_code_and_guessing(self):
        code = self.add()
        for _ in range(lounge.WRONG_PER_HOUR):
            self.assertEqual(self.me("VESPER-2222-2222"), (403, "code"))
        self.assertEqual(self.me("VESPER-2222-2223"), (429, "too-many"))
        # Not even the right one from there: a guess gets no answer.
        self.assertEqual(self.me(code), (429, "too-many"))

    def test_eight_devices_then_no_more_until_one_is_idle(self):
        code = self.add()
        for i in range(lounge.MAX_DEVICES):
            self.assertEqual(self.me(code, f"device-00000000{i:02d}")[0], 200)
        self.assertEqual(self.me(code, "device-of-somebody-else"), (409, "devices"))
        self.assertEqual(self.me(code, "device-0000000003")[0], 200)
        person = next(iter(lounge._people.values()))
        oldest = next(iter(person["devices"]))
        person["devices"][oldest] -= lounge.DEVICE_IDLE + 1
        self.assertEqual(self.me(code, "device-of-somebody-else")[0], 200)

    def test_off_on_and_a_new_code(self):
        code = self.add()
        self.assertEqual(self.bot("person", {"do": "off", "name": "sam"})[0], 200)
        self.assertEqual(self.me(code), (410, "off"))
        self.assertEqual(self.bot("person", {"do": "on", "name": "Sam"})[0], 200)
        self.assertEqual(self.me(code)[0], 200)
        status, out = self.bot("person", {"do": "code", "name": "Sam"})
        self.assertEqual(status, 200)
        self.assertNotEqual(out["code"], code)
        self.assertEqual(self.me(code), (410, "off"))
        self.assertEqual(self.me(out["code"])[0], 200)

    def test_delete_leaves_nothing_of_the_person(self):
        code = self.add()
        self.add("Zoe")
        self.assertEqual(self.say(code, "a secret wish")[0], 201)
        self.assertEqual(self.bot("person", {"do": "delete", "name": "sam"})[0], 200)
        self.assertEqual(self.me(code), (403, "code"))
        people = self.bot("person", {"do": "list"})[1]["people"]
        self.assertEqual([p["name"] for p in people], ["Zoe"])
        folder = os.path.join(lounge.FOLDER, "lounge")
        for name in os.listdir(folder):
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                text = f.read()
            self.assertNotIn("secret wish", text, name)
            self.assertNotIn("Sam", text, name)

    def test_without_the_app_header_or_a_device(self):
        code = self.add()
        self.assertEqual(self.request("GET", "/api/lounge", app=False,
                                      headers={"X-Lounge-Code": code})[0], 403)
        self.assertEqual(self.me(code, "short"), (400, "device"))

    # ------------------------------------------------------------- messages

    def test_a_message_reaches_the_bot_and_the_answer_comes_back(self):
        code = self.add(kind="founder")
        status, sent = self.say(code, "Un thème bleu ? 💙\r\nMerci!\x07")
        self.assertEqual((status, sent["n"]), (201, 1))
        status, out = self.bot("poll")
        m = out["messages"][0]
        self.assertEqual((m["text"], m["name"], m["kind"], m["app"], m["thread"]),
                         ("Un thème bleu ? 💙\nMerci!", "Sam", "founder", "VesperTV 1 · Box", ""))
        # Not taken off before the bot says it is on Discord.
        self.assertEqual(len(self.bot("poll")[1]["messages"]), 1)
        self.assertEqual(self.bot("sent", {"pid": m["pid"], "n": 1, "thread": THREAD})[0], 204)
        self.assertEqual(self.bot("poll")[1]["messages"], [])
        self.assertEqual(self.bot("reply", {"thread": THREAD, "text": "Good idea"}),
                         (200, {"name": "Sam"}))
        out = self.me(code)[1]
        self.assertEqual([(x["n"], x["from"], x["text"]) for x in out["messages"]],
                         [(1, "me", "Un thème bleu ? 💙\nMerci!"), (2, "nox", "Good idea")])
        self.assertEqual(out["last"], 2)
        self.assertEqual([x["n"] for x in self.me(code, after=1)[1]["messages"]], [2])
        self.assertEqual(self.bot("reply", {"thread": "1" * 18, "text": "x"}), (404, "person"))

    def test_the_waiting_bot_gets_a_message_at_once(self):
        code = self.add()
        with patch.object(lounge, "POLL_WAIT", 4):
            got = []
            t = threading.Thread(target=lambda: got.append(
                (self.bot_alone(), time.monotonic())))
            t.start()
            time.sleep(.3)
            at = time.monotonic()
            self.say(code, "Hello")
            t.join(5)
        self.assertEqual(got[0][0]["messages"][0]["text"], "Hello")
        self.assertLess(got[0][1] - at, 2)

    def bot_alone(self):
        c = http.client.HTTPConnection(*self.server.server_address, timeout=6)
        try:
            c.request("POST", "/api/lounge/admin/poll", body=b"{}",
                      headers={"X-VesperTV-App": "1", "X-Lounge-Key": KEY})
            return json.loads(c.getresponse().read())
        finally:
            c.close()

    def test_too_long_empty_and_too_many(self):
        code = self.add()
        self.assertEqual(self.say(code, "x" * (lounge.MAX_TEXT + 1)), (400, "text"))
        self.assertEqual(self.say(code, " \n "), (400, "text"))
        self.assertEqual(self.say(code, "é" * lounge.MAX_TEXT)[0], 201)
        for i in range(lounge.SAYS_PER_DAY - 1):
            self.assertEqual(self.say(code, f"m{i}")[0], 201)
        self.assertEqual(self.say(code, "one more"), (429, "too-many"))

    def test_only_the_last_messages_are_kept_but_never_an_unsent_one_lost(self):
        self.add()
        p = next(iter(lounge._people.values()))
        lounge._add_message(p, "me", "unsent", 1, wait=True)
        for i in range(lounge.KEEP + 10):
            lounge._add_message(p, "nox", str(i), 1)
        self.assertEqual(p["messages"][0]["text"], "unsent")
        self.assertEqual(len(p["messages"]), lounge.KEEP + 1)

    # ------------------------------------------------------------- the wall

    def test_the_wall_shows_only_who_said_yes(self):
        sam = self.add("Sam", kind="founder")
        self.add("Zoé", kind="supporter", wall=True)
        self.add("Bob", kind="founder", wall=True)
        wall = lambda: self.request("GET", "/api/lounge/wall", app=False)[1]
        names = lambda out: ([p["name"] for p in out["founders"]],
                             [p["name"] for p in out["supporters"]])
        self.assertEqual(names(wall()), (["Bob"], ["Zoé"]))
        self.assertEqual(self.last.getheader("Access-Control-Allow-Origin"), "*")
        for show, expected in ((True, {"Sam", "Bob"}), (False, {"Bob"})):
            self.assertEqual(self.request("POST", "/api/lounge/wall", {"show": show}, {
                "X-Lounge-Code": sam, "X-Lounge-Device": "device-0000000001"})[0], 204)
            self.assertEqual(set(names(wall())[0]), expected)
        self.bot("person", {"do": "off", "name": "Bob"})
        self.assertEqual(names(wall()), ([], ["Zoé"]))

    def test_moderators_have_their_own_row_first(self):
        mia = self.add("Mia", kind="moderator", wall=True)
        self.assertEqual(self.me(mia)[1]["kind"], "moderator")
        wall = self.request("GET", "/api/lounge/wall", app=False)[1]
        self.assertEqual(list(wall), ["moderators", "founders", "supporters"])
        self.assertEqual([p["name"] for p in wall["moderators"]], ["Mia"])

    # -------------------------------------------------------------- the bot

    def test_the_bots_side_needs_its_key(self):
        self.assertEqual(self.bot("person", {"do": "list"}, key="nope"), (403, "key"))
        with patch.object(lounge, "KEY", ""):
            self.assertEqual(self.bot("person", {"do": "list"}, key=""), (404, "key"))

    def test_names_kinds_and_the_list(self):
        self.add("Sam", kind="founder")
        self.assertEqual(self.bot("person", {"do": "add", "name": "sam"}), (409, "name"))
        self.assertEqual(self.bot("person", {"do": "add", "name": "x" * 25}), (400, "name"))
        self.assertEqual(self.bot("person", {"do": "add", "name": "Al", "kind": "king"}),
                         (400, "kind"))
        self.assertEqual(self.bot("person", {"do": "change", "name": "nobody"}), (404, "name"))
        self.add("Al")
        self.assertEqual(self.bot("person", {"do": "change", "name": "Al", "new_name": "SAM"}),
                         (409, "name"))
        self.assertEqual(self.bot("person", {"do": "change", "name": "Al", "new_name": "Alex",
                                             "kind": "founder", "wall": True})[0], 200)
        people = self.bot("person", {"do": "list"})[1]["people"]
        self.assertEqual([(p["name"], p["kind"], p["wall"]) for p in people],
                         [("Sam", "founder", False), ("Alex", "founder", True)])

    # ------------------------------------------------------------- the file

    def test_everything_survives_a_restart(self):
        code = self.add(kind="founder")
        self.say(code, "Hello")
        self.forget()
        self.assertEqual(self.me(code)[1]["messages"][0]["text"], "Hello")
        self.assertEqual(self.bot("poll")[1]["messages"][0]["text"], "Hello")

    def test_a_damaged_file_never_locks_anybody_out(self):
        code = self.add()
        self.say(code, "Hello")
        path = os.path.join(self.directory.name, "lounge", "lounge.json")
        with open(path, "w", encoding="utf-8") as f:
            f.write("{")
        self.forget()
        # The copy before it.
        self.assertEqual(self.me(code)[0], 200)
        with open(path, "w", encoding="utf-8") as f:
            f.write("{")
        os.remove(path + ".bak")
        self.forget()
        self.assertEqual(self.me(code), (503, "broken"))
        self.assertEqual(self.bot("person", {"do": "add", "name": "New"}), (503, "broken"))

    def test_the_page(self):
        c = http.client.HTTPConnection(*self.server.server_address, timeout=5)
        c.request("GET", "/lounge")
        r = c.getresponse()
        body = r.read()
        c.close()
        self.assertEqual(r.status, 200)
        self.assertIn(b"lounge", body)


if __name__ == "__main__":
    unittest.main()
