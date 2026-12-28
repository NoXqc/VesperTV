"""Manage on the web (dev-notes/web-manage.md): the page at /manage asks the
open mother ship (the host), and the mother ship answers.

This relay is only the passage between the two. It hands the page's question
to the mother ship and the mother ship's answer back, both sealed with a key
the two derive from the password (which is never sent): nothing readable
comes by here but the first two steps of the login, which hold no password
and can't be used to guess one. A question waits in memory until it is
answered, three minutes at most. Nothing is written anywhere.

    POST /api/web/host/code     (X-Web-Room) -> {"code","life"}
    POST /api/web/host/nocode   (X-Web-Room) -> 204
    GET  /api/web/host/poll     (X-Web-Room) -> {"id","m"} | 204
    POST /api/web/host/reply    (X-Web-Room) {"id","m"} -> 204
    POST /api/web/join          {"code"} -> {"room"}
    GET  /api/web/<room>/state  -> {"open"}
    POST /api/web/<room>/ask    {"m"} -> 200 {"m"} | 202 {"id"}
    GET  /api/web/<room>/answer?id=   -> 200 {"m"} | 202 {"id"}

X-Web-Room is a secret only the mother ship has; <room> is its SHA-256, so
knowing a room never makes anyone its host.
"""
import hashlib
import json
import os
import re
import secrets
import threading
import time
from urllib.parse import parse_qs

from assist_link import _body, _count, _ip, _json, _send

WEB_ERROR = "X-Web-Error"
PAGE = os.environ.get(
    "PAIR_WEB_PAGE", os.path.join(os.path.dirname(__file__), "manage.html"))
SECRET_RE = re.compile(r"^[A-Za-z0-9_-]{43}$")
ROOM_RE = re.compile(r"^/api/web/([0-9a-f]{32})/(state|ask|answer)$")
ID_RE = re.compile(r"^[0-9a-f]{16}$")

CODE_LIFE = 600           # a code not used lives 10 min
POLL_WAIT = 25            # the host's poll (nginx: proxy_read_timeout 35 s)
ASK_WAIT = 25             # the page's question, held this long, then 202
HOST_GONE = 45            # no poll for this long = the mother ship is closed
ROOM_LIFE = 3600          # a room nobody used for this long is forgotten
ASK_LIFE = 180            # a question nobody answers
ANSWER_LIFE = 60          # an answer nobody fetches
MAX_ASK = 64 * 1024
MAX_REPLY = 512 * 1024
MAX_BYTES = 16 * 1024 * 1024  # questions + answers in memory
MAX_ROOM_BYTES = 1024 * 1024  # of one room
FETCHED_LIFE = 10         # an answer the page has: kept for a broken connection
AGAIN = 8                 # a question handed out but not answered goes out again
QUEUE = 8                 # questions waiting in one room
MAX_ROOMS = 2000
MAX_WAITERS = 1000        # connections held, each one a thread
WAITERS_PER_IP = 40
ROOMS_PER_HOUR = 15       # new ones, per IP: with MAX_ROOM_BYTES under MAX_BYTES
ASKS_PER_HOUR = 1500      # per IP
CODES_PER_HOUR = 60       # per IP
FAILED_JOINS_PER_HOUR = 20

_lock = threading.Lock()
_rooms = {}               # room -> _Room
_codes = {}               # code -> (room, made)
_waiters = 0
_waiting = {}             # IP -> how many of them


class _Room:
    __slots__ = ("room", "polled", "used", "queue", "items", "code", "cond", "poll")

    def __init__(self, room, now):
        self.room = room
        self.polled = 0
        self.used = now
        self.queue = []     # ids not handed to the host yet
        self.items = {}     # id -> _Item
        self.poll = 0       # the newest poll's number: an older one lets go
        self.code = None
        self.cond = threading.Condition(_lock)


class _Item:
    __slots__ = ("asked", "m", "given", "times", "answer", "answered")

    def __init__(self, now, m):
        self.asked = now
        self.m = m
        self.given = 0      # when the host last got it
        self.times = 0      # how often
        self.answer = None
        self.answered = 0


def _error(h, code, why, retry=None):
    headers = [(WEB_ERROR, why)]
    if retry is not None:
        headers.append(("Retry-After", str(retry)))
    _send(h, code, headers=headers)


def _expire(now):
    """Forgets what is past its life (call with _lock held)."""
    for code, (_, made) in list(_codes.items()):
        if now - made > CODE_LIFE:
            del _codes[code]
    for key, r in list(_rooms.items()):
        for i, q in list(r.items.items()):
            if (now - q.asked > ASK_LIFE if q.answer is None
                    else now - q.answered > ANSWER_LIFE):
                del r.items[i]
                if i in r.queue:
                    r.queue.remove(i)
        if now - max(r.used, r.polled) > ROOM_LIFE and not r.items:
            _codes.pop(r.code, None)
            del _rooms[key]


def _bytes(*rooms):
    return sum(len(q.m) + len(q.answer or "")
               for r in rooms or _rooms.values() for q in r.items.values())


def _full(r):
    return _bytes(r) >= MAX_ROOM_BYTES or _bytes() >= MAX_BYTES


def _open(r, now):
    return r is not None and now - r.polled <= HOST_GONE


def _host_room(h, now, make=True):
    """The calling host's room, or None (the answer already sent)."""
    secret = h.headers.get("X-Web-Room") or ""
    if not SECRET_RE.match(secret):
        _error(h, 403, "no-room")
        return None
    room = hashlib.sha256(secret.encode()).hexdigest()[:32]
    with _lock:
        _expire(now)
        r = _rooms.get(room)
        busy = r is None and len(_rooms) >= MAX_ROOMS
        if r is None and make and not busy and _count("web-room", _ip(h), ROOMS_PER_HOUR):
            r = _rooms[room] = _Room(room, now)
    if r is None:
        if not make:
            # Nothing there to answer or to drop a code of.
            _send(h, 204)
        elif busy:
            _error(h, 503, "busy", retry=60)
        else:
            _error(h, 429, "too-many", retry=600)
    return r


def _wait_begin(h):
    global _waiters
    ip = _ip(h)
    with _lock:
        if _waiters >= MAX_WAITERS or _waiting.get(ip, 0) >= WAITERS_PER_IP:
            return False
        _waiters += 1
        _waiting[ip] = _waiting.get(ip, 0) + 1
        return True


def _wait_end(h):
    global _waiters
    ip = _ip(h)
    with _lock:
        _waiters -= 1
        left = _waiting.get(ip, 0) - 1
        if left > 0:
            _waiting[ip] = left
        else:
            _waiting.pop(ip, None)


def page(h):
    try:
        with open(PAGE, "rb") as f:
            body = f.read()
    except OSError:
        return h._send(404)
    return h._send(200, body, "text/html; charset=utf-8")


def _read(h, limit, *names):
    """The text values of a JSON body, or None (an error already sent)."""
    data = _body(h, limit + 512)
    if data is None:
        _error(h, 400, "bad-body")
        return None
    try:
        obj = json.loads(data)
        out = [obj[n] for n in names]
        if not all(isinstance(v, str) and 0 < len(v) <= limit for v in out):
            raise ValueError
        return out
    except (ValueError, KeyError, TypeError):
        _error(h, 400, "bad-body")
        return None


# ------------------------------------------------------------- the mother ship

def _new_code(h, clock):
    if not _count("web-code", _ip(h), CODES_PER_HOUR):
        return _error(h, 429, "too-many", retry=600)
    now = clock()
    r = _host_room(h, now)
    if r is None:
        return
    with _lock:
        _codes.pop(r.code, None)
        for _ in range(50):
            code = f"{secrets.randbelow(10 ** 8):08d}"
            if code not in _codes:
                break
        r.code = code
        r.used = now
        _codes[code] = (r.room, now)
    _json(h, 200, {"code": code, "life": CODE_LIFE})


def _no_code(h, clock):
    r = _host_room(h, clock(), make=False)
    if r is None:
        return
    with _lock:
        _codes.pop(r.code, None)
        r.code = None
    _send(h, 204)


def _poll(h, clock):
    r = _host_room(h, clock())
    if r is None:
        return
    if not _wait_begin(h):
        return _error(h, 503, "busy", retry=5)
    out = None
    try:
        end = time.monotonic() + POLL_WAIT
        with _lock:
            r.poll += 1
            mine = r.poll
            while mine == r.poll:
                now = r.polled = clock()
                out = _next(r, now)
                left = end - time.monotonic()
                if out is not None or left <= 0:
                    break
                r.cond.wait(min(left, AGAIN))
    finally:
        _wait_end(h)
    if out is None:
        return _send(h, 204)
    _json(h, 200, out)


def _next(r, now):
    """The question the host gets now (with _lock held): a new one, else one
    whose way to it broke (it knows the ones it has by their id)."""
    if r.queue:
        i = r.queue.pop(0)
    else:
        i = next((i for i, q in r.items.items()
                  if q.answer is None and q.times in (1, 2)
                  and now - q.given >= AGAIN), None)
    q = r.items.get(i)
    if q is None:
        return None
    q.given = now
    q.times += 1
    return {"id": i, "m": q.m}


def _reply(h, clock):
    r = _host_room(h, clock(), make=False)
    if r is None:
        return
    got = _read(h, MAX_REPLY, "id", "m")
    if got is None:
        return
    with _lock:
        item = r.items.get(got[0])
        waited_for = item is not None and item.answer is None
        full = waited_for and _full(r)
        if waited_for and not full:
            item.answer = got[1]
            item.answered = clock()
            item.m = ""
            r.cond.notify_all()
    if full:
        # The mother ship tries again in a moment.
        return _error(h, 503, "busy", retry=5)
    _send(h, 204)


# ------------------------------------------------------------------ the page

def _join(h, clock):
    if not _count("web-join", _ip(h), FAILED_JOINS_PER_HOUR, add=False):
        return _error(h, 429, "too-many", retry=600)
    got = _read(h, 100, "code")
    if got is None:
        return
    now = clock()
    with _lock:
        _expire(now)
        room, _ = _codes.get(got[0], (None, 0))
        r = _rooms.get(room)
        up = _open(r, now)
        if up:
            # Used up. While VesperTV is closed there it stays good: the
            # viewer opens it and types the same code again.
            del _codes[got[0]]
            r.code = None
    if room is None:
        _count("web-join", _ip(h), FAILED_JOINS_PER_HOUR)
        return _error(h, 404, "no-code")
    if not up:
        return _error(h, 404, "closed")
    _json(h, 200, {"room": room})


def _state(h, room, clock):
    now = clock()
    with _lock:
        up = _open(_rooms.get(room), now)
    _json(h, 200, {"open": up})


def _ask(h, room, clock):
    if not _count("web-ask", _ip(h), ASKS_PER_HOUR):
        return _error(h, 429, "too-many", retry=600)
    got = _read(h, MAX_ASK, "m")
    if got is None:
        return
    now = clock()
    with _lock:
        _expire(now)
        r = _rooms.get(room)
        if not _open(r, now):
            why = (404, "closed")
        elif len(r.queue) >= QUEUE:
            why = (429, "too-many")
        elif _full(r):
            why = (503, "busy")
        else:
            why = None
            i = secrets.token_hex(8)
            r.items[i] = _Item(now, got[0])
            r.queue.append(i)
            r.used = now
            r.cond.notify_all()
    if why is not None:
        return _error(h, *why)
    _wait_for(h, r, i, clock)


def _answer(h, room, query, clock):
    i = (parse_qs(query).get("id") or [""])[0]
    with _lock:
        _expire(clock())
        r = _rooms.get(room)
        known = r is not None and ID_RE.match(i) and i in r.items
    if not known:
        return _error(h, 404, "gone")
    _wait_for(h, r, i, clock)


def _wait_for(h, r, i, clock):
    """The answer to question [i], held up to ASK_WAIT."""
    if not _wait_begin(h):
        return _json(h, 202, {"id": i})
    try:
        end = time.monotonic() + ASK_WAIT
        with _lock:
            while True:
                item = r.items.get(i)
                if item is None or item.answer is not None:
                    break
                left = end - time.monotonic()
                if left <= 0:
                    break
                r.cond.wait(left)
            answer = item.answer if item is not None else None
            if answer is not None:
                item.answered = min(item.answered,
                                    clock() - ANSWER_LIFE + FETCHED_LIFE)
            lost = None
            if item is not None and answer is None and not _open(r, clock()):
                # The mother ship left. A question it never took is over: it
                # must not be answered later, when nobody waits for it.
                lost = "gone" if item.times else "closed"
                del r.items[i]
                if i in r.queue:
                    r.queue.remove(i)
    finally:
        _wait_end(h)
    if item is None:
        return _error(h, 404, "gone")
    if lost is not None:
        return _error(h, 404, lost)
    if answer is None:
        return _json(h, 202, {"id": i})
    # Kept a moment (FETCHED_LIFE): a page whose connection broke here asks
    # for it again.
    _json(h, 200, {"m": answer})


# ------------------------------------------------------------------- routing

def route_get(h, path, query, clock=time.time):
    if path == "/api/web/host/poll":
        return _poll(h, clock)
    m = ROOM_RE.match(path)
    if m and m.group(2) == "state":
        return _state(h, m.group(1), clock)
    if m and m.group(2) == "answer":
        return _answer(h, m.group(1), query, clock)
    _send(h, 404)


def route_post(h, path, clock=time.time):
    if path == "/api/web/host/code":
        return _new_code(h, clock)
    if path == "/api/web/host/nocode":
        return _no_code(h, clock)
    if path == "/api/web/host/reply":
        return _reply(h, clock)
    if path == "/api/web/join":
        return _join(h, clock)
    m = ROOM_RE.match(path)
    if m and m.group(2) == "ask":
        return _ask(h, m.group(1), clock)
    _send(h, 404)


def stats():
    with _lock:
        now = time.time()
        return {"rooms": len(_rooms),
                "open": sum(1 for r in _rooms.values() if _open(r, now)),
                "waiting": _waiters}
