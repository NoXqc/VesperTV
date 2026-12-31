"""Supporters' lounge (dev-notes/supporters-lounge.md): the people who help
pay for VesperTV write to its developer from the app, read the answers and
can put their name on the wall. No feature of the app is behind it.

Who is a supporter is decided by the developer alone: /supporter add on
Discord makes a personal code, the supporter types it once. The code is the
only key: every request carries it, so a build of the app without the check
gets nothing from here.

    GET  /lounge                 the page for a phone's or computer's browser
    GET  /api/lounge/wall        -> {"moderators":[{"name","since"}],
                                    "founders":[...],"supporters":[...]};
                                    public, only names whose owner said yes
    GET  /api/lounge?after=N     X-Lounge-Code, X-Lounge-Device -> {"kind",
                                    "name","since","wall","last","messages":
                                    [{"n","from","text","at"}]} newer than N
    POST /api/lounge/say         {"text","app"} -> 201 {"n","at"}
    POST /api/lounge/wall        {"show": bool} -> 204

Refusals carry X-Lounge-Error: code (403, not a code), off (410, turned off
or replaced), devices (409, MAX_DEVICES use it already), too-many (429).

For the Discord bot (tools/discord_help_bot/lounge.mjs), with X-Lounge-Key =
PAIR_LOUNGE_KEY (404 without the variable):

    POST /api/lounge/admin/poll  -> {"messages":[...]} not on Discord yet,
                                    held POLL_WAIT seconds while there are none
    POST /api/lounge/admin/sent  {"pid","n","thread"} -> 204
    POST /api/lounge/admin/reply {"thread","text"} -> {"name"}
    POST /api/lounge/admin/person {"do": add | list | change | code | off | on | delete}

Kept on this server's disk (lounge/lounge.json and the copy before it): the
name, a hash of the code and the last KEEP messages of each person. Nothing
of it is ever printed.
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import sys
import threading
import time
from urllib.parse import parse_qs

from assist_link import _body, _count, _ip, _send

PAGE = os.environ.get(
    "PAIR_LOUNGE_PAGE", os.path.join(os.path.dirname(__file__), "lounge.html"))
KEY = os.environ.get("PAIR_LOUNGE_KEY", "")
# The relay's own state folder (relay.VAULT_DIR; the relay runs as __main__,
# importing it from here would load it twice).
FOLDER = os.environ.get("PAIR_VAULT_DIR", "/var/lib/pair-relay")
LOUNGE_ERROR = "X-Lounge-Error"

# No 0 O 1 I L U: read off a screen, typed with a remote.
CODE_CHARS = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
CODE_LENGTH = 8
# The wall's rows, in this order.
KINDS = ("moderator", "founder", "supporter")
DEVICE_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")
THREAD_RE = re.compile(r"^\d{17,22}$")

MAX_DEVICES = 8           # a sync has 6, plus a phone's browser
DEVICE_IDLE = 60 * 24 * 3600   # a device not seen for this long frees its place
DEVICE_TOUCH = 12 * 3600       # "last seen" is written at most this often
MAX_NAME = 24
MAX_TEXT = 1500           # characters of one message
MAX_ANSWER = 4000
KEEP = 200                # messages kept per person
SAYS_PER_DAY = 20         # per person
WRONG_PER_HOUR = 10       # codes that aren't one, per IP
CALLS_PER_HOUR = 1200     # per IP: an open chat asks every 15 s
POLL_WAIT = 25            # the bot's poll (nginx: proxy_read_timeout 40 s)
MAX_PEOPLE = 5000

_lock = threading.Lock()
_new = threading.Condition(_lock)
_people = None            # pid -> person; None = not read yet
_dir = None


class _Broken(Exception):
    """The file is there but can't be read: never answer "not a code"."""


# ----------------------------------------------------------------- the file

def _path(folder):
    return os.path.join(folder, "lounge", "lounge.json")


def _load(folder):
    """The people, read once (call with _lock held)."""
    global _people, _dir
    if _people is not None and _dir == folder:
        return _people
    path = _path(folder)
    found = False
    for name in (path, path + ".bak"):
        try:
            with open(name, "r", encoding="utf-8") as f:
                people = json.load(f)["people"]
        except FileNotFoundError:
            continue
        except (OSError, ValueError, KeyError, TypeError):
            found = True
            continue
        _people, _dir = people, folder
        return _people
    if found:
        print("lounge: the file can't be read", file=sys.stderr, flush=True)
        raise _Broken
    _people, _dir = {}, folder
    return _people


def _save(folder):
    """Writes the people; the file before it stays as .bak (_lock held)."""
    path = _path(folder)
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump({"v": 1, "people": _people}, f, ensure_ascii=False,
                  separators=(",", ":"))
        f.flush()
        os.fsync(f.fileno())
    if os.path.exists(path):
        os.replace(path, path + ".bak")
    os.replace(path + ".tmp", path)


# ------------------------------------------------------------------- codes

def plain(code):
    """What counts of a typed code: VESPER-7k2q m4xd -> 7K2QM4XD."""
    text = re.sub(r"[^A-Z0-9]", "", str(code or "").upper())
    if len(text) == CODE_LENGTH + 6 and text.startswith("VESPER"):
        text = text[6:]
    return text


def shown(code):
    return f"VESPER-{code[:4]}-{code[4:]}"


def _hash(code):
    return hashlib.sha256(("lounge:" + code).encode("utf-8")).hexdigest()


def _new_code(people):
    used = {h for p in people.values() for h in (p["code"], *p.get("old", ()))}
    while True:
        code = "".join(secrets.choice(CODE_CHARS) for _ in range(CODE_LENGTH))
        if _hash(code) not in used:
            return code


# ------------------------------------------------------------- small helpers

def _json(h, code, obj, headers=()):
    _send(h, code, json.dumps(obj, ensure_ascii=False,
                              separators=(",", ":")).encode("utf-8"),
          headers=headers)


def _error(h, code, why, retry=None):
    headers = [(LOUNGE_ERROR, why)]
    if retry is not None:
        headers.append(("Retry-After", str(retry)))
    _send(h, code, headers=headers)


def _read(h, limit):
    data = _body(h, limit)
    if data is None:
        return None
    try:
        obj = json.loads(data)
    except ValueError:
        return None
    return obj if isinstance(obj, dict) else None


def _clean(text, limit):
    """Text without control characters, or None when empty / too long."""
    if not isinstance(text, str):
        return None
    text = "".join(c for c in text.replace("\r\n", "\n")
                   if c == "\n" or c >= " ").strip()
    return text if 0 < len(text) <= limit else None


def _name(text):
    text = _clean(text, 200)
    text = re.sub(r"\s+", " ", text) if text else None
    return text if text and len(text) <= MAX_NAME else None


# ----------------------------------------------------------- the supporters

def _who(h, clock):
    """(pid, person) of the request's code with _lock held, or None (an
    error already sent)."""
    if not _count("lounge", _ip(h), CALLS_PER_HOUR, clock=clock):
        _error(h, 429, "too-many", 600)
        return None
    code = plain(h.headers.get("X-Lounge-Code"))
    device = h.headers.get("X-Lounge-Device") or ""
    if not DEVICE_RE.match(device):
        _error(h, 400, "device")
        return None
    # A guesser is stopped before the code is looked at.
    if not _count("lounge-wrong", _ip(h), WRONG_PER_HOUR, add=False, clock=clock):
        _error(h, 429, "too-many", 600)
        return None
    wanted = _hash(code)
    try:
        people = _load(FOLDER)
    except _Broken:
        _error(h, 503, "broken", 600)
        return None
    for pid, p in people.items():
        if hmac.compare_digest(p["code"], wanted):
            if p.get("off"):
                _error(h, 410, "off")
                return None
            return (pid, p) if _device(h, p, device, clock()) else None
        if wanted in p.get("old", ()):
            _error(h, 410, "off")
            return None
    _count("lounge-wrong", _ip(h), WRONG_PER_HOUR, clock=clock)
    _error(h, 403, "code")
    return None


def _device(h, p, device, now):
    """Gives [device] a place on the person's code (_lock held)."""
    key = hashlib.sha256(device.encode("ascii")).hexdigest()[:16]
    devices = p.setdefault("devices", {})
    if key not in devices:
        for k in [k for k, t in devices.items() if now - t > DEVICE_IDLE]:
            del devices[k]
        if len(devices) >= MAX_DEVICES:
            _error(h, 409, "devices")
            return False
    if now - devices.get(key, 0) > DEVICE_TOUCH:
        devices[key] = int(now)
        _save(FOLDER)
    return True


def _add_message(p, who, text, now, **more):
    n = p.get("last", 0) + 1
    p["last"] = n
    p.setdefault("messages", []).append(
        {"n": n, "from": who, "text": text, "at": int(now), **more})
    # One still waiting for Discord is never dropped.
    extra = len(p["messages"]) - KEEP
    if extra > 0:
        p["messages"] = [m for i, m in enumerate(p["messages"])
                         if i >= extra or m.get("wait")]
    return n


def look(h, query, clock=time.time):
    try:
        after = int((parse_qs(query).get("after") or ["0"])[0])
    except ValueError:
        after = 0
    with _lock:
        found = _who(h, clock)
        if found is None:
            return
        p = found[1]
        out = {
            "kind": p["kind"], "name": p["name"], "since": p["since"],
            "wall": bool(p.get("wall")), "last": p.get("last", 0),
            "messages": [{k: m[k] for k in ("n", "from", "text", "at")}
                         for m in p.get("messages", []) if m["n"] > after],
        }
    _json(h, 200, out)


def say(h, clock=time.time):
    obj = _read(h, 16 * 1024)
    text = _clean(obj.get("text"), MAX_TEXT) if obj else None
    if text is None:
        return _error(h, 400, "text")
    app = re.sub(r"\s+", " ", _clean(obj.get("app"), 200) or "")[:120]
    with _lock:
        found = _who(h, clock)
        if found is None:
            return
        p, now = found[1], clock()
        today = [m for m in p.get("messages", ())
                 if m["from"] == "me" and now - m["at"] < 24 * 3600]
        if len(today) >= SAYS_PER_DAY:
            return _error(h, 429, "too-many", 3600)
        n = _add_message(p, "me", text, now, app=app, wait=True)
        _save(FOLDER)
        _new.notify_all()
    _json(h, 201, {"n": n, "at": int(now)})


def show_on_wall(h, clock=time.time):
    obj = _read(h, 1024)
    if obj is None or not isinstance(obj.get("show"), bool):
        return _error(h, 400, "show")
    with _lock:
        found = _who(h, clock)
        if found is None:
            return
        found[1]["wall"] = obj["show"]
        _save(FOLDER)
    _send(h, 204)


def wall(h):
    """Anyone may read it: the app of people without a code, the site."""
    with _lock:
        try:
            people = [p for p in _load(FOLDER).values()
                      if p.get("wall") and not p.get("off")]
        except _Broken:
            return _error(h, 503, "broken", 600)
        out = {kind + "s": [{"name": p["name"], "since": p["since"]}
                            for p in sorted(people, key=lambda p: p["added"])
                            if p["kind"] == kind]
               for kind in KINDS}
    _json(h, 200, out, headers=[("Access-Control-Allow-Origin", "*")])


# ------------------------------------------------------------------ the bot

def _key_ok(h):
    given = (h.headers.get("X-Lounge-Key") or "").encode("utf-8")
    if KEY and hmac.compare_digest(given, KEY.encode("utf-8")):
        return True
    _error(h, 403 if KEY else 404, "key")
    return False


def _waiting(people):
    return [{"pid": pid, "n": m["n"], "text": m["text"], "at": m["at"],
             "app": m.get("app", ""), "name": p["name"], "kind": p["kind"],
             "thread": p.get("thread", "")}
            for pid, p in people.items() for m in p.get("messages", ())
            if m.get("wait")]


def admin_poll(h):
    end = time.monotonic() + POLL_WAIT
    with _lock:
        while True:
            try:
                out = _waiting(_load(FOLDER))
            except _Broken:
                return _error(h, 503, "broken", 60)
            left = end - time.monotonic()
            if out or left <= 0:
                break
            _new.wait(left)
    _json(h, 200, {"messages": out[:20]})


def admin_sent(h, obj):
    with _lock:
        p = _load(FOLDER).get(str(obj.get("pid")))
        if p is None:
            return _error(h, 404, "person")
        if THREAD_RE.match(str(obj.get("thread") or "")):
            p["thread"] = str(obj["thread"])
        for m in p.get("messages", ()):
            if m["n"] == obj.get("n"):
                m.pop("wait", None)
                m.pop("app", None)
        _save(FOLDER)
    _send(h, 204)


def admin_reply(h, obj, clock=time.time):
    text = _clean(obj.get("text"), MAX_ANSWER)
    if text is None:
        return _error(h, 400, "text")
    with _lock:
        for p in _load(FOLDER).values():
            if p.get("thread") and p["thread"] == str(obj.get("thread")):
                _add_message(p, "nox", text, clock())
                _save(FOLDER)
                return _json(h, 200, {"name": p["name"]})
    _error(h, 404, "person")


def _find(people, name):
    name = (_name(name) or "").casefold()
    return next((p for p in people.values()
                 if p["name"].casefold() == name), None)


def admin_person(h, obj, clock=time.time):
    what = obj.get("do")
    with _lock:
        people = _load(FOLDER)
        if what == "list":
            return _json(h, 200, {"people": [
                {"name": p["name"], "kind": p["kind"], "since": p["since"],
                 "wall": bool(p.get("wall")), "off": bool(p.get("off")),
                 "devices": len(p.get("devices", {}))}
                for p in sorted(people.values(), key=lambda p: p["added"])]})
        p = _find(people, obj.get("name"))
        kind = obj.get("kind")
        if kind is not None and kind not in KINDS:
            return _error(h, 400, "kind")
        code = None
        if what == "add":
            name, now = _name(obj.get("name")), clock()
            if name is None:
                return _error(h, 400, "name")
            if p is not None:
                return _error(h, 409, "name")
            if len(people) >= MAX_PEOPLE:
                return _error(h, 507, "full")
            code = _new_code(people)
            p = people[secrets.token_hex(6)] = {
                "name": name, "kind": kind or "supporter",
                "since": time.strftime("%Y-%m", time.gmtime(now)),
                "added": int(now), "code": _hash(code),
                "wall": obj.get("wall") is True,
            }
        elif p is None:
            return _error(h, 404, "name")
        elif what == "change":
            if obj.get("new_name") is not None:
                name = _name(obj["new_name"])
                if name is None:
                    return _error(h, 400, "name")
                if _find(people, name) not in (None, p):
                    return _error(h, 409, "name")
                p["name"] = name
            if kind:
                p["kind"] = kind
            if isinstance(obj.get("wall"), bool):
                p["wall"] = obj["wall"]
        elif what == "code":
            code = _new_code(people)
            p.setdefault("old", []).append(p["code"])
            p["code"], p["devices"] = _hash(code), {}
            p.pop("off", None)
        elif what in ("off", "on"):
            if what == "off":
                p["off"] = True
            else:
                p.pop("off", None)
        elif what == "delete":
            for pid in [k for k, v in people.items() if v is p]:
                del people[pid]
            # Twice: the first save keeps the one before it as .bak.
            _save(FOLDER)
        else:
            return _error(h, 400, "do")
        _save(FOLDER)
        out = {"name": p["name"], "kind": p["kind"], "since": p["since"],
               "wall": bool(p.get("wall")), "off": bool(p.get("off"))}
    if code:
        out["code"] = shown(code)
    _json(h, 200, out)


# ------------------------------------------------------------------- routes

def page(h):
    try:
        with open(PAGE, "rb") as f:
            body = f.read()
    except OSError:
        return h._send(404)
    return h._send(200, body, "text/html; charset=utf-8")


def route_get(h, path, query):
    if path == "/api/lounge":
        return look(h, query)
    return h._send(404)


def route_post(h, path):
    if path == "/api/lounge/say":
        return say(h)
    if path == "/api/lounge/wall":
        return show_on_wall(h)
    if not path.startswith("/api/lounge/admin/"):
        return h._send(404)
    if not _key_ok(h):
        return None
    what = path[len("/api/lounge/admin/"):]
    if what == "poll":
        return admin_poll(h)
    run = {"sent": admin_sent, "reply": admin_reply,
           "person": admin_person}.get(what)
    if run is None:
        return h._send(404)
    obj = _read(h, 24 * 1024)
    if obj is None:
        return _error(h, 400, "body")
    try:
        return run(h, obj)
    except _Broken:
        return _error(h, 503, "broken", 60)
