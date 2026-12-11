"""Enable Banking (PSD2 open banking): connect a German bank account and pull its transactions.

Flow: POST /auth gives a bank login URL -> you log in at your bank -> the bank sends your browser to
the redirect URL with ?code=... -> POST /sessions turns the code into access -> we read transactions.
Docs: https://enablebanking.com/docs/api/reference/
"""
from __future__ import annotations

import json
import os
import secrets
import time
from datetime import date, datetime, timedelta, timezone
from urllib.parse import parse_qs, urlparse

import requests

import db
import ledger

API = "https://api.enablebanking.com"
BASE = os.path.dirname(os.path.abspath(__file__))
APP_ID = os.environ.get("ENABLEBANKING_APP_ID", "")
KEY_PATH = os.path.join(BASE, os.environ.get("ENABLEBANKING_KEY_PATH", "enablebanking.pem"))
REDIRECT = os.environ.get("ENABLEBANKING_REDIRECT_URL", "https://localhost:5173/api/enablebanking/callback")

SCHEMA = """CREATE TABLE IF NOT EXISTS eb_accounts (
  uid TEXT PRIMARY KEY, session_id TEXT NOT NULL, bank TEXT, name TEXT, iban TEXT, currency TEXT,
  valid_until TEXT, last_sync TEXT, last_error TEXT, synced_until TEXT)"""

_token: tuple[str, float] | None = None


class EBError(Exception):
    pass


def configured() -> bool:
    return bool(APP_ID) and os.path.exists(KEY_PATH)


def _ensure_table() -> None:
    with db.tx() as c:
        c.execute(SCHEMA)
        cols = {r[1] for r in c.execute("PRAGMA table_info(eb_accounts)").fetchall()}
        for col, kind in (("balance", "REAL"), ("balance_type", "TEXT"), ("balance_at", "TEXT")):
            if col not in cols:
                c.execute(f"ALTER TABLE eb_accounts ADD COLUMN {col} {kind}")


# What you can spend first (available), then what has posted (booked).
BALANCE_ORDER = ["ITAV", "CLAV", "XPCD", "FWAV", "OPAV", "ITBD", "CLBD", "OPBD", "PRCD", "VALU", "INFO", "OTHR"]
BALANCE_LABEL = {"ITAV": "available", "CLAV": "available", "XPCD": "available", "FWAV": "available", "OPAV": "available"}


def _fetch_balance(uid: str) -> None:
    res = _call("GET", f"/accounts/{uid}/balances")
    bals = [b for b in res.get("balances", []) if (b.get("balance_amount") or {}).get("amount") not in (None, "")]
    if not bals:
        return
    best = min(bals, key=lambda b: BALANCE_ORDER.index(b.get("balance_type")) if b.get("balance_type") in BALANCE_ORDER else 99)
    amount = float(best["balance_amount"]["amount"])
    with db.tx() as c:
        c.execute("UPDATE eb_accounts SET balance=?, balance_type=?, balance_at=? WHERE uid=?",
                  (amount, best.get("balance_type"), datetime.now().isoformat(timespec="seconds"), uid))


def balances() -> dict:
    """Latest known balance per connected account and the total."""
    _ensure_table()
    rows = db.query("SELECT bank, name, iban, balance, balance_type, balance_at FROM eb_accounts WHERE balance IS NOT NULL ORDER BY bank, name")
    accts = [{"bank": r["bank"], "name": r["name"], "iban_end": (r["iban"] or "")[-4:], "amount": round(r["balance"], 2),
              "kind": BALANCE_LABEL.get(r["balance_type"], "booked"), "as_of": r["balance_at"]} for r in rows]
    return {"total": round(sum(a["amount"] for a in accts), 2) if accts else None, "accounts": accts,
            "as_of": max((a["as_of"] for a in accts if a["as_of"]), default=None)}


def _jwt() -> str:
    global _token
    if _token and _token[1] > time.time() + 60:
        return _token[0]
    import jwt
    now = int(time.time())
    with open(KEY_PATH) as f:
        key = f.read()
    tok = jwt.encode({"iss": "enablebanking.com", "aud": "api.enablebanking.com", "iat": now, "exp": now + 3600},
                     key, algorithm="RS256", headers={"kid": APP_ID})
    _token = (tok, now + 3600)
    return tok


def _call(method: str, path: str, **kw) -> dict:
    try:
        r = requests.request(method, API + path, headers={"Authorization": f"Bearer {_jwt()}"}, timeout=60, **kw)
    except requests.RequestException:
        raise EBError("Couldn't reach Enable Banking. Check your internet connection.")
    if r.ok:
        return r.json() if r.content else {}
    try:
        data = r.json()
    except ValueError:
        data = {}
    msg = data.get("message") or data.get("detail") or r.text[:200]
    code = data.get("error") or data.get("code")
    if r.status_code == 403 and "not active" in str(msg).lower():
        raise EBError("Your Enable Banking app isn't active yet. Finish “Activate by linking accounts” in the Enable Banking control panel, then try again.")
    if code == "ASPSP_RATE_LIMIT_EXCEEDED" or r.status_code == 429:
        raise EBError("Your bank only allows a few automatic updates per day. Sprout will try again later.")
    if r.status_code == 401:
        raise EBError("Enable Banking rejected the key. Check ENABLEBANKING_APP_ID and that enablebanking.pem is the file you downloaded.")
    raise EBError(f"Enable Banking error ({r.status_code}): {msg}")


def app_status() -> dict:
    a = _call("GET", "/application")
    return {"name": a.get("name"), "active": bool(a.get("active")), "environment": a.get("environment")}


def banks(country: str = "DE") -> list[dict]:
    res = _call("GET", "/aspsps", params={"country": country, "psu_type": "personal", "service": "AIS"})
    return sorted(({"name": a["name"], "country": a["country"], "max_days": int(a.get("maximum_consent_validity") or 0) // 86400}
                   for a in res.get("aspsps", [])), key=lambda b: b["name"].lower())


def start(bank: str, country: str = "DE") -> str:
    """Begin a bank login. Returns the URL to open in the browser."""
    info = next((b for b in banks(country) if b["name"] == bank), None)
    if not info:
        raise EBError("That bank isn't in Enable Banking's list for Germany.")
    days = min(info["max_days"] or 90, 180)
    valid_until = (datetime.now(timezone.utc) + timedelta(days=days) - timedelta(minutes=5)).isoformat()
    state = secrets.token_urlsafe(16)
    db.set_setting("eb_pending", {"state": state, "bank": bank, "country": country, "at": time.time()})
    res = _call("POST", "/auth", json={
        "access": {"valid_until": valid_until},
        "aspsp": {"name": bank, "country": country},
        "state": state,
        "redirect_url": REDIRECT,
        "psu_type": "personal",
        "language": "en",
    })
    return res["url"]


def finish(pasted: str) -> dict:
    """Finish the login with the address the bank redirected to (or just the code)."""
    pasted = (pasted or "").strip()
    q = parse_qs(urlparse(pasted).query) if "?" in pasted else {}
    if q.get("error"):
        raise EBError(f"The bank login was not completed: {q.get('error_description', q['error'])[0]}")
    code = (q.get("code") or [pasted if "?" not in pasted and "/" not in pasted else ""])[0]
    if not code:
        raise EBError("That address has no code in it. Copy the full address from the page your bank sent you to.")
    pending = db.get_setting("eb_pending") or {}
    if q.get("state") and pending.get("state") and q["state"][0] != pending["state"]:
        raise EBError("That link belongs to an older login attempt. Start the connection again.")
    s = _call("POST", "/sessions", json={"code": code})
    _ensure_table()
    bank = (s.get("aspsp") or {}).get("name") or pending.get("bank") or "Bank"
    valid_until = (s.get("access") or {}).get("valid_until")
    with db.tx() as c:
        for a in s.get("accounts", []):
            c.execute("""INSERT INTO eb_accounts(uid, session_id, bank, name, iban, currency, valid_until)
                         VALUES(?,?,?,?,?,?,?) ON CONFLICT(uid) DO UPDATE SET session_id=excluded.session_id,
                         valid_until=excluded.valid_until, last_error=NULL""",
                      (a["uid"], s["session_id"], bank, a.get("name") or a.get("product") or "Account",
                       (a.get("account_id") or {}).get("iban"), a.get("currency") or "EUR", valid_until))
    db.set_setting("eb_pending", None)
    return {"bank": bank, "accounts": len(s.get("accounts", [])), "sync": sync_all(first=True)}


def accounts() -> list[dict]:
    _ensure_table()
    rows = db.query("SELECT uid, bank, name, iban, valid_until, last_sync, last_error FROM eb_accounts ORDER BY bank, name")
    now = datetime.now(timezone.utc).isoformat()
    for r in rows:
        r["expired"] = bool(r["valid_until"] and r["valid_until"] < now)
        r["iban_end"] = (r["iban"] or "")[-4:]
        del r["iban"]
    return rows


def remove(uid: str) -> None:
    _ensure_table()
    with db.tx() as c:
        c.execute("DELETE FROM eb_accounts WHERE uid=?", (uid,))


def _store(uid: str, t: dict) -> bool:
    status = t.get("status")
    if status not in ("BOOK", "PDNG", None):
        return False  # cancelled, rejected, scheduled
    amt = abs(float((t.get("transaction_amount") or {}).get("amount") or 0))
    if not amt:
        return False
    out = t.get("credit_debit_indicator") == "DBIT"
    amount = -amt if out else amt
    party = (t.get("creditor") if out else t.get("debtor")) or {}
    name = (party.get("name") or "").strip()
    purpose = " ".join(x for x in (t.get("remittance_information") or []) if x).strip()
    raw = " ".join(x for x in (name, purpose) if x) or (t.get("bank_transaction_code") or {}).get("description") or "Transaction"
    # The day you paid when the bank says so; otherwise the booking day (ledger.add then reads the
    # card payment's own timestamp from the text).
    d = t.get("transaction_date") or t.get("booking_date") or t.get("value_date") or date.today().isoformat()
    ref = t.get("entry_reference") or f"{d}|{amount:.2f}|{raw[:40]}"
    from csv_import import _looks_like_store
    return ledger.add(d, amount, raw, "enablebanking", merchant_hint=name if _looks_like_store(name) else None,
                      tx_id=f"eb:{uid}:{ref}", currency=(t.get("transaction_amount") or {}).get("currency") or "EUR",
                      account_id=uid, pending=status == "PDNG")


def sync_all(first: bool = False) -> dict:
    """Pull transactions for every connected account. Banks allow only a few unattended pulls a day (PSD2),
    so the background job runs every 6 hours."""
    if not configured():
        return {"added": 0, "errors": []}
    _ensure_table()
    added, errors = 0, []
    for a in db.query("SELECT * FROM eb_accounts"):
        if a["valid_until"] and a["valid_until"] < datetime.now(timezone.utc).isoformat():
            errors.append(f"{a['bank']}: access expired. Reconnect to keep syncing.")
            continue
        start = date.fromisoformat(a["synced_until"]) - timedelta(days=7) if a["synced_until"] and not first \
            else date.today() - timedelta(days=365 if first else 90)
        try:
            # Pending items get a new reference once booked; clear them and let the bank resend.
            with db.tx() as c:
                c.execute("DELETE FROM transactions WHERE source='enablebanking' AND account_id=? AND pending=1", (a["uid"],))
            params = {"date_from": start.isoformat()}
            while True:
                res = _call("GET", f"/accounts/{a['uid']}/transactions", params=params)
                for t in res.get("transactions", []):
                    added += 1 if _store(a["uid"], t) else 0
                key = res.get("continuation_key")
                if not key:
                    break
                params = {"date_from": start.isoformat(), "continuation_key": key}
            try:
                _fetch_balance(a["uid"])
            except EBError as e:  # transactions still count as a successful sync
                errors.append(f"{a['bank']}: balance not updated ({e})")
            with db.tx() as c:
                c.execute("UPDATE eb_accounts SET last_sync=?, last_error=NULL, synced_until=? WHERE uid=?",
                          (datetime.now().isoformat(timespec="seconds"), date.today().isoformat(), a["uid"]))
        except EBError as e:
            errors.append(f"{a['bank']}: {e}")
            with db.tx() as c:
                c.execute("UPDATE eb_accounts SET last_error=? WHERE uid=?", (str(e), a["uid"]))
    return {"added": added, "errors": errors}
