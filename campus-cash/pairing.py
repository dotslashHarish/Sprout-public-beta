"""Pairing for the iPhone app.

The Mac shows a 6-digit code for 10 minutes. The phone sends it once and gets a long random
token back; after that every request carries the token. Only a SHA-256 hash of each token is
stored, so the file can't be used to impersonate a phone. Five wrong codes close the window.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
import threading
import time
from datetime import datetime

BASE = os.path.dirname(os.path.abspath(__file__))
PATH = os.path.join(BASE, "data", "devices.json")
_lock = threading.Lock()
_window: dict | None = None  # {"code", "expires", "attempts"}


def _load() -> list[dict]:
    try:
        with open(PATH) as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return []


def _save(devices: list[dict]) -> None:
    os.makedirs(os.path.dirname(PATH), exist_ok=True)
    tmp = PATH + ".tmp"
    with open(tmp, "w") as f:
        json.dump(devices, f, indent=1)
    os.chmod(tmp, 0o600)
    os.replace(tmp, PATH)


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def open_window() -> dict:
    global _window
    with _lock:
        _window = {"code": f"{secrets.randbelow(1_000_000):06d}", "expires": time.time() + 600, "attempts": 0}
        return {"code": _window["code"], "expires_in": 600}


def window_status() -> dict:
    with _lock:
        if not _window or _window["expires"] < time.time():
            return {"open": False}
        return {"open": True, "code": _window["code"], "expires_in": int(_window["expires"] - time.time())}


def pair(code: str, device_name: str) -> str | None:
    """Exchange a valid code for a device token. Returns None for a wrong or expired code."""
    global _window
    with _lock:
        if not _window or _window["expires"] < time.time():
            return None
        _window["attempts"] += 1
        if not hmac.compare_digest(str(code).strip(), _window["code"]):
            if _window["attempts"] >= 5:
                _window = None
            return None
        _window = None
        token = secrets.token_urlsafe(32)
        devices = _load()
        devices.append({"id": secrets.token_hex(6), "name": (device_name or "iPhone")[:60],
                        "token_sha256": _hash(token), "paired": datetime.now().isoformat(timespec="seconds")})
        _save(devices)
        return token


def verify(token: str) -> bool:
    if not token:
        return False
    h = _hash(token)
    return any(hmac.compare_digest(h, d["token_sha256"]) for d in _load())


def devices() -> list[dict]:
    return [{"id": d["id"], "name": d["name"], "paired": d["paired"]} for d in _load()]


def remove(device_id: str) -> None:
    with _lock:
        _save([d for d in _load() if d["id"] != device_id])
