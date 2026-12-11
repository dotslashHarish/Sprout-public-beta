"""Move Sprout to your iPhone: writes one file with everything the phone app needs.

    .venv/bin/python export_for_phone.py

Makes data/sprout-transfer.json with your transactions, store rules, budgets, goals, weekly challenges,
cash wallet, and your bank connection: the Enable Banking app ID, the access your bank granted (valid
until it expires) and the Enable Banking private key, so the phone can sync without you logging in again.

The file contains your private key and full history: AirDrop it straight to your iPhone, save it to Files,
choose it in Sprout's Welcome screen, then delete it from the Mac and the phone's Files app.
"""
from __future__ import annotations

import base64
import json
import os
import subprocess
import sys

BASE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BASE)
os.chdir(BASE)

try:
    from dotenv import load_dotenv
    load_dotenv(os.path.join(BASE, ".env"))
except Exception:
    pass

import db  # noqa: E402

OUT = os.path.join(BASE, "data", "sprout-transfer.json")


def key_pkcs1_der_b64(path: str) -> str:
    """iOS reads RSA private keys as PKCS#1 DER; the downloaded .pem is PKCS#8."""
    der = subprocess.run(["openssl", "rsa", "-in", path, "-traditional", "-outform", "DER"], capture_output=True, check=False)
    if der.returncode != 0 or not der.stdout.startswith(b"\x30"):
        der = subprocess.run(["openssl", "rsa", "-in", path, "-outform", "DER"], capture_output=True, check=True)
    if not der.stdout.startswith(b"\x30"):
        raise SystemExit("Couldn't convert the Enable Banking key.")
    return base64.b64encode(der.stdout).decode()


def main() -> None:
    db.con()
    tables = {r["name"] for r in db.query("SELECT name FROM sqlite_master WHERE type='table'")}
    settings = {r["key"]: json.loads(r["value"]) for r in db.query("SELECT key, value FROM settings")}
    out = {
        "format": "sprout-transfer-1",
        "transactions": db.query("SELECT id, date, amount, currency, raw_name, merchant, auto_category, category_override, source, "
                                 "account_id, pending, dedupe_key, created_at FROM transactions"),
        "merchant_rules": {r["merchant"]: r["category"] for r in db.query("SELECT merchant, category FROM merchant_rules")},
        "budgets": {r["category"]: r["monthly"] for r in db.query("SELECT category, monthly FROM budgets")},
        "goals": db.query("SELECT id, name, target, saved, due FROM goals"),
        "settings": {k: settings.get(k) for k in ("cash_baseline", "dticket_price", "has_semesterticket", "expected_income", "last_auto_run")},
        "eb_accounts": db.query("SELECT * FROM eb_accounts") if "eb_accounts" in tables else [],
        "plans": {r["week"]: json.loads(r["data"]) for r in db.query("SELECT week, data FROM plans")} if "plans" in tables else {},
    }
    app_id = os.environ.get("ENABLEBANKING_APP_ID", "")
    key_path = os.path.join(BASE, os.environ.get("ENABLEBANKING_KEY_PATH", "enablebanking.pem"))
    if app_id and os.path.exists(key_path):
        out["enablebanking"] = {"app_id": app_id, "key_pkcs1_der_b64": key_pkcs1_der_b64(key_path)}
    fd = os.open(OUT, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False)
    print(f"Wrote {OUT}")
    print(f"  {len(out['transactions'])} transactions, {len(out['eb_accounts'])} bank account(s), "
          f"bank key {'included' if 'enablebanking' in out else 'NOT included'}.")
    print("AirDrop it to your iPhone, choose it in Sprout, then delete it here and in Files.")


if __name__ == "__main__":
    main()
