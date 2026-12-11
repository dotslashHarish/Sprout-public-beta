"""Plaid connection: Link token, token exchange, and incremental transaction sync.

Plaid sends amounts with spending as POSITIVE numbers; we flip them so spending is negative everywhere else.
"""
from __future__ import annotations

import os
from datetime import datetime

import db
import ledger

PLAID_ENV = os.environ.get("PLAID_ENV", "sandbox").lower()
CLIENT_ID = os.environ.get("PLAID_CLIENT_ID", "")
SECRET = os.environ.get("PLAID_SECRET", "")
COUNTRY = os.environ.get("PLAID_COUNTRY_CODES", "DE")
LANGUAGE = os.environ.get("PLAID_LANGUAGE", "en")

_client = None


def configured() -> bool:
    return bool(CLIENT_ID and SECRET)


def client():
    global _client
    if _client is None:
        import plaid
        from plaid.api import plaid_api
        host = plaid.Environment.Production if PLAID_ENV == "production" else plaid.Environment.Sandbox
        cfg = plaid.Configuration(host=host, api_key={"clientId": CLIENT_ID, "secret": SECRET})
        _client = plaid_api.PlaidApi(plaid.ApiClient(cfg))
    return _client


def plaid_error(e: Exception) -> str:
    """Readable message from a Plaid ApiException (its body is JSON with error_message)."""
    import json
    body = getattr(e, "body", None)
    try:
        data = json.loads(body) if body else {}
        return f"{data.get('error_code', 'PLAID_ERROR')}: {data.get('error_message', str(e))}"
    except Exception:
        return str(e)


def create_link_token() -> str:
    from plaid.model.country_code import CountryCode
    from plaid.model.link_token_create_request import LinkTokenCreateRequest
    from plaid.model.link_token_create_request_user import LinkTokenCreateRequestUser
    from plaid.model.products import Products
    req = LinkTokenCreateRequest(
        user=LinkTokenCreateRequestUser(client_user_id="sprout-local-user"),
        client_name="Sprout",
        products=[Products("transactions")],
        country_codes=[CountryCode(c.strip()) for c in COUNTRY.split(",") if c.strip()],
        language=LANGUAGE,
    )
    return client().link_token_create(req)["link_token"]


def exchange(public_token: str, institution: str | None) -> str:
    from plaid.model.item_public_token_exchange_request import ItemPublicTokenExchangeRequest
    res = client().item_public_token_exchange(ItemPublicTokenExchangeRequest(public_token=public_token))
    with db.tx() as c:
        c.execute("INSERT OR REPLACE INTO items(item_id, access_token, institution, cursor) VALUES(?,?,?,NULL)",
                  (res["item_id"], res["access_token"], institution or "Bank"))
    return res["item_id"]


def items() -> list[dict]:
    return db.query("SELECT item_id, institution, last_sync, last_error FROM items ORDER BY institution")


def remove_item(item_id: str) -> None:
    from plaid.model.item_remove_request import ItemRemoveRequest
    row = db.one("SELECT access_token FROM items WHERE item_id=?", (item_id,))
    if row:
        try:
            client().item_remove(ItemRemoveRequest(access_token=row["access_token"]))
        except Exception:
            pass  # remove locally even if Plaid already forgot it
        with db.tx() as c:
            c.execute("DELETE FROM items WHERE item_id=?", (item_id,))


def _store(t: dict) -> None:
    pfc = (t.get("personal_finance_category") or {}).get("primary")
    d = t.get("authorized_date") or t.get("date")
    ledger.add(str(d), -float(t["amount"]), t.get("name") or t.get("merchant_name") or "Transaction", "plaid",
               merchant_hint=t.get("merchant_name"), pfc=pfc, tx_id=t["transaction_id"],
               currency=t.get("iso_currency_code") or "EUR", account_id=t.get("account_id"), pending=bool(t.get("pending")))


def sync_all() -> dict:
    """Pull new, changed and removed transactions for every connected bank. Safe to call repeatedly."""
    from plaid.model.transactions_sync_request import TransactionsSyncRequest
    added = modified = removed = 0
    errors = []
    for item in db.query("SELECT item_id, access_token, cursor, institution FROM items"):
        cursor = item["cursor"]
        try:
            while True:
                kwargs = {"access_token": item["access_token"]}
                if cursor:
                    kwargs["cursor"] = cursor
                res = client().transactions_sync(TransactionsSyncRequest(**kwargs)).to_dict()
                for t in res.get("added", []):
                    _store(t); added += 1
                for t in res.get("modified", []):
                    _store(t); modified += 1
                gone = [r["transaction_id"] for r in res.get("removed", [])]
                if gone:
                    with db.tx() as c:
                        c.executemany("DELETE FROM transactions WHERE id=?", [(g,) for g in gone])
                    removed += len(gone)
                cursor = res.get("next_cursor")
                if not res.get("has_more"):
                    break
            with db.tx() as c:
                c.execute("UPDATE items SET cursor=?, last_sync=?, last_error=NULL WHERE item_id=?",
                          (cursor, datetime.now().isoformat(timespec="seconds"), item["item_id"]))
        except Exception as e:  # keep syncing other banks; show the error in the app
            msg = plaid_error(e)
            errors.append(f"{item['institution']}: {msg}")
            with db.tx() as c:
                c.execute("UPDATE items SET last_error=? WHERE item_id=?", (msg, item["item_id"]))
    return {"added": added, "modified": modified, "removed": removed, "errors": errors}
