"""SQLite storage. One file on your machine; nothing leaves it except Plaid and (optionally) Claude calls."""
from __future__ import annotations

import json
import os
import sqlite3
import threading
from contextlib import contextmanager

DB_PATH = os.environ.get("SPROUT_DB", os.path.join(os.path.dirname(__file__), "data", "sprout.db"))
_lock = threading.RLock()

SCHEMA = """
CREATE TABLE IF NOT EXISTS transactions (
  id TEXT PRIMARY KEY,
  date TEXT NOT NULL,
  amount REAL NOT NULL,              -- negative = money out, positive = money in
  currency TEXT NOT NULL DEFAULT 'EUR',
  raw_name TEXT NOT NULL,            -- what the bank sent
  merchant TEXT NOT NULL,            -- cleaned store name, e.g. "REWE"
  auto_category TEXT NOT NULL,
  category_override TEXT,            -- set when you change one transaction by hand
  source TEXT NOT NULL,              -- plaid | csv | manual | demo
  account_id TEXT,
  pending INTEGER NOT NULL DEFAULT 0,
  dedupe_key TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS tx_date ON transactions(date);
CREATE INDEX IF NOT EXISTS tx_dedupe ON transactions(dedupe_key);
CREATE TABLE IF NOT EXISTS merchant_rules (merchant TEXT PRIMARY KEY, category TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS budgets (category TEXT PRIMARY KEY, monthly REAL NOT NULL);
CREATE TABLE IF NOT EXISTS goals (id TEXT PRIMARY KEY, name TEXT NOT NULL, target REAL NOT NULL, saved REAL NOT NULL DEFAULT 0, due TEXT);
CREATE TABLE IF NOT EXISTS items (item_id TEXT PRIMARY KEY, access_token TEXT NOT NULL, institution TEXT, cursor TEXT, last_sync TEXT, last_error TEXT);
CREATE TABLE IF NOT EXISTS reports (week TEXT PRIMARY KEY, start TEXT NOT NULL, end TEXT NOT NULL, data TEXT NOT NULL, coach TEXT, created_at TEXT NOT NULL DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""

# Effective category: your per-transaction choice, then your rule for that store, then the automatic guess.
EFFECTIVE = "COALESCE(t.category_override, r.category, t.auto_category)"
TX_SELECT = f"""SELECT t.id, t.date, t.amount, t.currency, t.raw_name, t.merchant, t.source, t.pending,
  {EFFECTIVE} AS category, t.auto_category, t.category_override
  FROM transactions t LEFT JOIN merchant_rules r ON r.merchant = t.merchant"""


def _connect() -> sqlite3.Connection:
    os.makedirs(os.path.dirname(DB_PATH), exist_ok=True)
    con = sqlite3.connect(DB_PATH, check_same_thread=False)
    con.row_factory = sqlite3.Row
    return con


_con: sqlite3.Connection | None = None


def con() -> sqlite3.Connection:
    global _con
    if _con is None:
        _con = _connect()
        _con.executescript(SCHEMA)
    return _con


@contextmanager
def tx():
    with _lock:
        c = con()
        try:
            yield c
            c.commit()
        except Exception:
            c.rollback()
            raise


def query(sql: str, args: tuple = ()) -> list[dict]:
    with _lock:
        return [dict(r) for r in con().execute(sql, args).fetchall()]


def one(sql: str, args: tuple = ()) -> dict | None:
    rows = query(sql, args)
    return rows[0] if rows else None


def get_setting(key: str, default=None):
    row = one("SELECT value FROM settings WHERE key=?", (key,))
    return json.loads(row["value"]) if row else default


def set_setting(key: str, value) -> None:
    with tx() as c:
        c.execute("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                  (key, json.dumps(value)))
