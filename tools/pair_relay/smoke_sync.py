"""Explicit, disposable sync smoke test (stdlib only).

Creates a random test-only blob, checks conditional requests, then deletes it.
No user data, sync secrets or ids are printed. Never run against production
without the owner's approval. Usage: python smoke_sync.py BASE_URL
"""
import base64
import hashlib
import json
import secrets
import sys
import threading
import urllib.error
import urllib.request

MAX_DEVICES = 6  # relay SYNC_MAX_DEVICES (4 until 2026-12-18)


def smoke(base):
    url = base.rstrip("/") + "/api/sync/" + secrets.token_urlsafe(24)
    token = secrets.token_urlsafe(32)
    device = secrets.token_urlsafe(16)
    # Opaque fixture bytes, not an app snapshot. >8 KB catches missing nginx
    # sync routing, where the generic pairing limit would reject the upload.
    blob = b"\x01" + secrets.token_bytes(16383)

    def request(method, data=None, *, suffix="", **headers):
        req = urllib.request.Request(url + suffix, data=data, method=method, headers={
            "X-VesperTV-App": "VesperTV", "X-Vault-Token": token,
            "X-Sync-Device": device, **headers})
        try:
            response = urllib.request.urlopen(req, timeout=30)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            return response.code, response.headers, response.read()

    created = False
    try:
        status, headers, _ = request("PUT", blob, **{"If-Match": '"0"'})
        if status != 204 or headers.get("ETag") != '"1"':
            raise RuntimeError(f"create: expected 204/version 1, got {status}")
        created = True
        if request("GET")[2] != blob:
            raise RuntimeError("GET did not return the test blob")
        if request("GET", **{"If-None-Match": '"1"'})[0] != 304:
            raise RuntimeError("conditional GET did not return 304")
        if request("PUT", blob, **{"If-Match": '"0"'})[0] != 412:
            raise RuntimeError("stale update did not return 412")
        if request("PUT", blob, **{"If-Match": '"1"'})[1].get("ETag") != '"2"':
            raise RuntimeError("update did not return version 2")
        # The relay allows MAX_DEVICES per sync; fill the rest, then one more.
        others = [secrets.token_urlsafe(16) for _ in range(MAX_DEVICES - 1)]
        second, extra = others[0], secrets.token_urlsafe(16)
        for other in others:
            if request("GET", **{"X-Sync-Device": other})[0] != 200:
                raise RuntimeError("could not fill the test device slots")
        status, headers, _ = request("GET", **{"X-Sync-Device": extra})
        if (status != 403 or headers.get("X-Sync-Error") != "device-limit"
                or headers.get("X-Sync-Max-Devices") != str(MAX_DEVICES)):
            raise RuntimeError("extra device GET was not refused")
        if request("PUT", blob, **{"If-Match": '"2"', "X-Sync-Device": extra})[0] != 403:
            raise RuntimeError("extra device PUT was not refused")
        if request("DELETE", suffix="/device", **{"X-Sync-Device": second})[0] != 204:
            raise RuntimeError("test device could not leave")
        if request("GET", **{"X-Sync-Device": extra})[0] != 200:
            raise RuntimeError("leaving did not free the test slot")
        # Devices on this sync: list the places, free one, that device is
        # told it was removed.
        status, _, body = request("GET", suffix="/devices")
        listing = json.loads(body) if status == 200 else {}
        if len(listing.get("devices", [])) != MAX_DEVICES:
            raise RuntimeError(f"device list: expected {MAX_DEVICES} places, got {status}")
        gone = hashlib.sha256(extra.encode("ascii")).hexdigest()[:32]
        if request("DELETE", suffix="/devices/" + gone)[0] != 204:
            raise RuntimeError("removing a test device failed")
        status, headers, _ = request("GET", **{"X-Sync-Device": extra})
        if status != 403 or headers.get("X-Sync-Error") != "device-removed":
            raise RuntimeError("removed test device was not refused")
        smoke_play(request, tv=device, phone=others[1])
        marker = b"\x01" + secrets.token_bytes(63)
        if request("PUT", marker, **{"If-Match": '"2"', "X-Sync-Revoke": "1"})[0] != 204:
            raise RuntimeError("test reset marker was not accepted")
        if request("GET")[2] != marker:
            raise RuntimeError("test reset did not replace the old snapshot")
        if request("PUT", blob, **{"If-Match": '"3"'})[0] != 410:
            raise RuntimeError("test reset still allowed an upload")
    finally:
        if created and request("DELETE")[0] != 204:
            raise RuntimeError("test blob cleanup failed")
    if request("GET")[0] != 404:
        raise RuntimeError("deleted test blob did not return 404")
    smoke_photo(base)
    smoke_web(base)
    print("Sync smoke passed: >8 KB, 304/412, device limit/leave, devices list/remove, "
          "Play on TV poll/send/answer, Family photos 1.5 MB, Manage on the web, reset/410, cleanup/404.")


def smoke_play(request, *, tv, phone):
    """Play on TV: one opaque message from the phone's place to the TV's
    long-poll and its answer back (play_link.py). Fixture bytes only."""
    tv_slot = hashlib.sha256(tv.encode("ascii")).hexdigest()[:32]
    status, headers, _ = request("POST", b"offline fixture", suffix="/play/" + tv_slot,
                                 **{"X-Sync-Device": phone})
    if status != 409 or headers.get("X-Play-Error") != "offline":
        raise RuntimeError(f"Play on TV: a TV not polling should be offline, got {status}")
    got = {}
    poll = threading.Thread(target=lambda: got.setdefault(
        "poll", request("GET", suffix="/play", **{"X-Sync-Device": tv})))
    poll.start()
    sent = {}
    message = b"" + secrets.token_bytes(31)
    answer = b"" + secrets.token_bytes(15)

    def phone_send():
        # The poll must be held open first: retry while "offline".
        for _ in range(20):
            result = request("POST", message, suffix="/play/" + tv_slot,
                             **{"X-Sync-Device": phone})
            if result[0] != 409:
                break
            threading.Event().wait(0.5)
        sent["send"] = result

    sender = threading.Thread(target=phone_send)
    sender.start()
    poll.join(70)
    status, _, body = got.get("poll", (0, None, b""))
    if status != 200:
        raise RuntimeError(f"Play on TV: the poll got {status}, not the message")
    item = json.loads(body)
    if base64.urlsafe_b64decode(item["b"] + "=" * (-len(item["b"]) % 4)) != message:
        raise RuntimeError("Play on TV: the TV got other bytes")
    reply = json.dumps({"id": item["id"],
                        "b": base64.urlsafe_b64encode(answer).decode()}).encode()
    if request("POST", reply, suffix="/play/reply", **{"X-Sync-Device": tv})[0] != 204:
        raise RuntimeError("Play on TV: the answer was refused")
    sender.join(40)
    if sent.get("send", (0, None, b""))[0] != 200 or sent["send"][2] != answer:
        raise RuntimeError("Play on TV: the phone did not get the answer")


def smoke_photo(base):
    """Family photos (photo_link.py): random bytes the size of the largest
    photo to a made-up TV's long-poll, and its answer back. A 413 here means
    the nginx location for /api/photo/ is missing."""
    root = base.rstrip("/") + "/api/photo/"
    token = secrets.token_urlsafe(32)
    place = hashlib.sha256(token.encode("ascii")).hexdigest()[:32]
    message = secrets.token_urlsafe(16)
    photo = secrets.token_bytes(1536 * 1024)
    answer = secrets.token_bytes(400)

    def call(method, path, data=None, **headers):
        req = urllib.request.Request(root + path, data=data, method=method, headers={
            "X-VesperTV-App": "VesperTV", "Content-Type": "application/octet-stream",
            **headers})
        try:
            response = urllib.request.urlopen(req, timeout=100)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            return response.code, response.headers, response.read()

    status, headers, _ = call("POST", "to/" + place, photo, **{"X-Photo-Message": message})
    if status != 409 or headers.get("X-Photo-Error") != "offline":
        raise RuntimeError(f"Family photos: a TV not polling should be offline, got {status}")
    got = {}
    poll = threading.Thread(target=lambda: got.setdefault(
        "poll", call("GET", "take", **{"X-Photo-Token": token})))
    poll.start()
    asked = json.dumps({"p": [place]}).encode()
    for _ in range(20):
        if json.loads(call("POST", "on", asked)[2]).get("on") == [place]:
            break
        threading.Event().wait(0.5)
    else:
        raise RuntimeError("Family photos: the TV's poll was never seen")
    sent = {}
    sender = threading.Thread(target=lambda: sent.setdefault(
        "send", call("POST", "to/" + place, photo, **{"X-Photo-Message": message})))
    sender.start()
    poll.join(90)
    status, headers, body = got.get("poll", (0, {}, b""))
    if status != 200 or headers.get("X-Photo-Message") != message or body != photo:
        raise RuntimeError(f"Family photos: the TV got {status}, not the photo")
    if call("POST", "answer", answer,
            **{"X-Photo-Token": token, "X-Photo-Message": message})[0] != 204:
        raise RuntimeError("Family photos: the answer was refused")
    sender.join(60)
    if sent.get("send", (0, None, b""))[0] != 200 or sent["send"][2] != answer:
        raise RuntimeError("Family photos: the phone did not get the answer")


def smoke_web(base):
    """Manage on the web (web_link.py): the page is there, a code finds a
    made-up mother ship, one question and a 300 KB answer go through."""
    base = base.rstrip("/")
    secret = secrets.token_urlsafe(32)
    question = secrets.token_urlsafe(9000)
    answer = secrets.token_urlsafe(225 * 1024)

    def call(method, path, data=None, host=False):
        headers = {"X-VesperTV-App": "VesperTV", "Content-Type": "application/json"}
        if host:
            headers["X-Web-Room"] = secret
        req = urllib.request.Request(
            base + path, method=method, headers=headers,
            data=None if data is None else json.dumps(data).encode())
        try:
            response = urllib.request.urlopen(req, timeout=60)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            body = response.read()
            return response.code, response.headers, body

    status, headers, body = call("GET", "/manage")
    if status != 200 or b"<html" not in body[:400].lower():
        raise RuntimeError(f"Manage on the web: the page answered {status}")
    if "default-src 'none'" not in headers.get("Content-Security-Policy", ""):
        raise RuntimeError("Manage on the web: the page has no CSP")
    status, _, body = call("POST", "/api/web/host/code", {}, host=True)
    if status != 200:
        raise RuntimeError(f"Manage on the web: no code ({status})")
    code = json.loads(body)["code"]
    got = {}

    def ship():
        for _ in range(3):
            status, _, body = call("GET", "/api/web/host/poll", host=True)
            if status == 200:
                got["question"] = json.loads(body)
                got["reply"] = call("POST", "/api/web/host/reply",
                                    {"id": got["question"]["id"], "m": answer}, host=True)[0]
                return

    ship_thread = threading.Thread(target=ship)
    ship_thread.start()
    for _ in range(20):
        status, _, body = call("POST", "/api/web/join", {"code": code})
        if status == 200:
            break
        threading.Event().wait(0.5)
    else:
        raise RuntimeError(f"Manage on the web: the code was refused ({status})")
    room = json.loads(body)["room"]
    if not json.loads(call("GET", f"/api/web/{room}/state")[2]).get("open"):
        raise RuntimeError("Manage on the web: the mother ship isn't open")
    status, _, body = call("POST", f"/api/web/{room}/ask", {"m": question})
    if status != 200 or json.loads(body)["m"] != answer:
        raise RuntimeError(f"Manage on the web: the page got {status}, not the answer")
    ship_thread.join(60)
    if got.get("question", {}).get("m") != question or got.get("reply") != 204:
        raise RuntimeError("Manage on the web: the mother ship got something else")
    if call("POST", "/api/web/host/nocode", {}, host=True)[0] != 204:
        raise RuntimeError("Manage on the web: the code could not be dropped")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python smoke_sync.py BASE_URL")
    smoke(sys.argv[1])
