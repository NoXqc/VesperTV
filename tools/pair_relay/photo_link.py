"""Family photos from elsewhere (lib/services/family_photos/transport/,
dev-notes/family-photos.md "How a photo travels"): a phone that isn't on the
TV's Wi-Fi sends it a photo while VesperTV is open there.

The TV holds one long poll for its place. The phone leaves a sealed message
(the photo in it) at that place, the TV takes it and leaves its sealed answer,
which goes back to the phone's waiting request. This relay passes bytes it
can't read, keeps them in memory only until the TV has them (TTL seconds at
most) and writes nothing anywhere: no list of places, no log line.

A place is sha256(token)[:32] of a random token only its TV has: whoever shows
the token owns the place, so there is nothing to register and nothing to keep.

    GET  /api/photo/take          X-Photo-Token. 200 + the sealed message
                                  (X-Photo-Message: its id), or 204 after
                                  POLL_WAIT; the newest poll of a place wins
    POST /api/photo/answer        X-Photo-Token, X-Photo-Message; body = the
                                  sealed answer (<= MAX_ANSWER) -> 204, 404
                                  late (nobody waits for it any more)
    POST /api/photo/to/<place>    X-Photo-Message; body = the sealed message
                                  (<= MAX_BODY). 200 + the TV's sealed answer;
                                  409 offline (VesperTV isn't open there);
                                  504 no-answer; 503 busy; 429 too-many
    POST /api/photo/on            {"p": [places]} -> {"on": [open ones]}

Codes ("From elsewhere" on the TV): the sessions of assist_link.py with a kind
of their own, so a photo code never opens a Remote assistance session:

    POST /api/photo/open, /api/photo/join
    GET  /api/photo/<sid>/poll?after=N, POST /api/photo/<sid>/(send|end)

Every refusal carries X-Photo-Error (X-Assist-Error on the code sessions). An
app that gets a 404 / 405 / 413 without it talks to a relay (or an nginx) that
has no photo part: it then uses the Wi-Fi only.
"""
import hashlib
import json
import re
import select
import socket
import threading
import time

import assist_link

POLL_WAIT = 50            # seconds the TV's poll is held (nginx: 90 s)
ONLINE = 30               # a TV that polled this recently counts as open
TTL = 30                  # a message waits this long for its TV to take it
WAIT = 45                 # then this long for the TV's answer (a slow box)
MAX_BODY = 1600 * 1024    # a photo of the app is ~0.4 MB, 1.5 MB at most
MAX_ANSWER = 16 * 1024
MAX_PHOTOS = 40           # messages in memory at once...
MAX_BYTES = 32 * 1024 * 1024  # ...and their bytes (the unit has MemoryMax=128M)
MAX_PENDING = 3           # messages waiting for one TV
MAX_POLLERS = 400         # TVs held open at once (each holds a thread)
MAX_WAITERS = 80          # phones waiting for an answer at once
MAX_BOXES = 5000          # memory cap
SENDS_PER_HOUR = 240      # per IP, and per place
CALLS_PER_HOUR = 1500     # per IP: polls, answers, "who is on"
MAX_ASKED = 20            # places in one "who is on"

PHOTO_ERROR = "X-Photo-Error"
TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{43}$")
MESSAGE_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")
PLACE_RE = re.compile(r"^[0-9a-f]{32}$")
TO_RE = re.compile(r"^/api/photo/to/([0-9a-f]{32})$")

_lock = threading.Lock()
_boxes = {}        # place -> _Box
_photos = 0        # messages in memory, being read ones included
_bytes = 0
_pollers = 0
_waiters = 0


class _Box:
    """One TV's place."""
    __slots__ = ("queue", "waiting", "seen", "turn", "cond")

    def __init__(self):
        self.queue = []      # [_Message] not taken yet
        self.waiting = {}    # message id -> _Message (its phone still waits)
        self.seen = 0.0
        self.turn = 0        # goes up with each poll: the newest one wins
        self.cond = threading.Condition(_lock)


class _Message:
    __slots__ = ("id", "body", "size", "held", "picked", "reply")

    def __init__(self, mid, size):
        self.id = mid
        self.body = None
        self.size = size
        self.held = True     # counts in _photos / _bytes
        self.picked = False
        self.reply = None


def _release(m):
    """The message's bytes leave the memory (call with _lock held)."""
    global _photos, _bytes
    m.body = None
    if m.held:
        m.held = False
        _photos -= 1
        _bytes -= m.size


def _box(place, now):
    box = _boxes.get(place)
    if box is None:
        if len(_boxes) >= MAX_BOXES:
            for k in [k for k, b in _boxes.items()
                      if not b.waiting and now - b.seen > ONLINE]:
                del _boxes[k]
            if len(_boxes) >= MAX_BOXES:
                return None
        box = _boxes[place] = _Box()
    return box


def _place(token):
    return hashlib.sha256(token.encode("ascii")).hexdigest()[:32]


def _error(h, code, why, retry=None):
    headers = [(PHOTO_ERROR, why)]
    if retry is not None:
        headers.append(("Retry-After", str(retry)))
    assist_link._send(h, code, headers=headers)


def _length(h):
    try:
        return int(h.headers.get("Content-Length", "0"))
    except ValueError:
        return -1


def _drain(h, length):
    """Reads a refused body away: closing on it would reach the phone as a
    broken connection instead of the answer. Bit by bit, kept nowhere."""
    if length > 2 * MAX_BODY:
        h.close_connection = True
        return
    while length > 0:
        got = h.rfile.read(min(length, 65536))
        if not got:
            return
        length -= len(got)


def _gone(h):
    """The other side of a held request hung up (nginx closes it when the
    app does)."""
    try:
        ready, _, _ = select.select([h.connection], [], [], 0)
        return bool(ready) and h.connection.recv(1, socket.MSG_PEEK) == b""
    except (OSError, ValueError):
        return True


def _calls_ok(h, clock):
    if assist_link._count("photo-call", assist_link._ip(h), CALLS_PER_HOUR, clock=clock):
        return True
    _drain(h, _length(h))
    _error(h, 429, "too-many", 600)
    return False


def _token_place(h):
    """The caller's own place, or None (an error already sent)."""
    token = h.headers.get("X-Photo-Token") or ""
    if TOKEN_RE.match(token):
        return _place(token)
    _drain(h, _length(h))
    _error(h, 403, "no-token")
    return None


def take(h, clock=time.time):
    """The TV waits for a message."""
    global _pollers
    place = _token_place(h)
    if place is None or not _calls_ok(h, clock):
        return
    message = None
    with _lock:
        box = _box(place, clock()) if _pollers < MAX_POLLERS else None
        if box is not None:
            _pollers += 1
            try:
                box.turn += 1
                turn = box.turn
                box.cond.notify_all()
                deadline = clock() + POLL_WAIT
                while box.turn == turn and not _gone(h):
                    box.seen = clock()
                    if box.queue:
                        message = box.queue.pop(0)
                        message.picked = True
                        body = message.body
                        box.cond.notify_all()
                        break
                    left = deadline - clock()
                    if left <= 0:
                        break
                    box.cond.wait(min(left, 5))
            finally:
                _pollers -= 1
    if box is None:
        return _error(h, 503, "busy", 60)
    if message is None:
        return assist_link._send(h, 204)
    try:
        assist_link._send(h, 200, body, "application/octet-stream",
                          [("X-Photo-Message", message.id)])
        h.wfile.flush()
    except OSError:
        # It hung up just then: the next poll gets it.
        h.close_connection = True
        with _lock:
            if message.id in box.waiting and message.reply is None:
                message.picked = False
                box.queue.insert(0, message)
                box.cond.notify_all()
        return
    with _lock:
        _release(message)
        box.seen = clock()


def send(h, place, clock=time.time):
    """A phone leaves a message at [place] and waits for the TV's answer."""
    global _photos, _bytes, _waiters
    length = _length(h)
    mid = h.headers.get("X-Photo-Message") or ""
    refused = None
    message = None
    ip = assist_link._ip(h)
    if length <= 0 or not MESSAGE_RE.match(mid):
        refused = (400, "bad-request", None)
    elif length > MAX_BODY:
        refused = (413, "too-large", None)
    elif not assist_link._count("photo-send", ip, SENDS_PER_HOUR, clock=clock):
        refused = (429, "too-many", 600)
    else:
        with _lock:
            box = _boxes.get(place)
            if box is None or clock() - box.seen >= ONLINE:
                refused = (409, "offline", None)
            elif (len(box.waiting) >= MAX_PENDING or mid in box.waiting
                  or _waiters >= MAX_WAITERS or _photos >= MAX_PHOTOS
                  or _bytes + length > MAX_BYTES):
                refused = (503, "busy", 5)
            else:
                message = box.waiting[mid] = _Message(mid, length)
                _photos += 1
                _bytes += length
                _waiters += 1
        if message is not None and not assist_link._count(
                "photo-place", place, SENDS_PER_HOUR, clock=clock):
            refused = (429, "too-many", 600)
    if message is None:
        _drain(h, length)
        return _error(h, *refused)
    try:
        if refused is not None:
            _drain(h, length)
            return _error(h, *refused)
        body = h.rfile.read(length)
        if len(body) != length:
            h.close_connection = True
            return
        with _lock:
            message.body = body
            del body
            box.queue.append(message)
            box.cond.notify_all()
            pick_by = clock() + TTL
            answer_by = None
            while message.reply is None:
                now = clock()
                if not message.picked:
                    answer_by = None
                    if now >= pick_by:
                        break
                    box.cond.wait(min(pick_by - now, 5))
                    continue
                if answer_by is None:
                    answer_by = now + WAIT
                if now >= answer_by:
                    break
                box.cond.wait(min(answer_by - now, 5))
            picked, reply = message.picked, message.reply
    finally:
        with _lock:
            _waiters -= 1
            _release(message)
            box.waiting.pop(mid, None)
            box.queue = [m for m in box.queue if m is not message]
    if reply is not None:
        return assist_link._send(h, 200, reply, "application/octet-stream")
    if picked:
        return _error(h, 504, "no-answer")
    return _error(h, 409, "offline")


def answer(h, clock=time.time):
    """The TV's sealed answer to one message."""
    place = _token_place(h)
    if place is None or not _calls_ok(h, clock):
        return
    length = _length(h)
    mid = h.headers.get("X-Photo-Message") or ""
    if length <= 0 or length > MAX_ANSWER or not MESSAGE_RE.match(mid):
        _drain(h, length)
        return _error(h, 400, "bad-request")
    body = h.rfile.read(length)
    with _lock:
        box = _boxes.get(place)
        message = box.waiting.get(mid) if box is not None else None
        if box is not None:
            box.seen = clock()
        if message is not None and message.picked and len(body) == length:
            message.reply = body
            box.cond.notify_all()
        else:
            message = None
    if message is None:
        return _error(h, 404, "late")
    assist_link._send(h, 204)


def who_is_on(h, clock=time.time):
    """Which of the asked places have VesperTV open."""
    if not _calls_ok(h, clock):
        return
    obj = assist_link._read_json(h)
    places = obj.get("p") if obj else None
    if (not isinstance(places, list) or len(places) > MAX_ASKED
            or not all(isinstance(p, str) and PLACE_RE.match(p) for p in places)):
        return _error(h, 400, "bad-request")
    with _lock:
        now = clock()
        on = [p for p in places
              if p in _boxes and now - _boxes[p].seen < ONLINE]
    assist_link._json(h, 200, {"on": on})


def route_get(h, path):
    """Answers a GET under /api/photo/."""
    if path == "/api/photo/take":
        take(h)
    elif not assist_link.route_get(h, path, kind="photo"):
        _error(h, 404, "no-route")


def route_post(h, path):
    """Answers a POST under /api/photo/."""
    to = TO_RE.match(path)
    if to:
        send(h, to.group(1))
    elif path == "/api/photo/answer":
        answer(h)
    elif path == "/api/photo/on":
        who_is_on(h)
    elif not assist_link.route_post(h, path, kind="photo"):
        _drain(h, _length(h))
        _error(h, 404, "no-route")


def stats():
    with _lock:
        return {"photos": _photos, "bytes": _bytes, "tvs": _pollers,
                "waiting": _waiters}
