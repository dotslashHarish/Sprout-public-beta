"""Transactions in, numbers out."""
from __future__ import annotations

import calendar
import re
import uuid
from collections import defaultdict
from datetime import date, timedelta

import db
from categorize import CAT_GROUP, CAT_IDS, DEFAULT_BUDGETS, identify


def month_bounds(month: str) -> tuple[str, str]:
    y, m = map(int, month.split("-"))
    return f"{y:04d}-{m:02d}-01", f"{y:04d}-{m:02d}-{calendar.monthrange(y, m)[1]:02d}"


def week_bounds(d: date) -> tuple[date, date]:
    start = d - timedelta(days=d.weekday())  # Monday, as in Germany
    return start, start + timedelta(days=6)


def iso_week(d: date) -> str:
    y, w, _ = d.isocalendar()
    return f"{y}-W{w:02d}"


_STAMP = re.compile(r"\b(?:(\d{2})[-.](\d{2})[-.](\d{4})|(\d{4})-(\d{2})-(\d{2}))T\d{2}:\d{2}")


def purchase_date(raw: str, booked: str) -> str:
    """The day you actually paid. Card payments post 1-4 days later ("ABRECHNUNG KARTE Lidl//Berlin/DE
    28-11-2026T15:21:32 ..." booked on 1 Dec); the bank text carries the real time, so use it when it's
    plausible (on or up to 14 days before the booking date)."""
    m = _STAMP.search(raw or "")
    if not m:
        return booked
    try:
        d = date(int(m[3]), int(m[2]), int(m[1])) if m[1] else date(int(m[4]), int(m[5]), int(m[6]))
        b = date.fromisoformat(booked)
    except ValueError:
        return booked
    return d.isoformat() if timedelta(0) <= b - d <= timedelta(days=14) else booked


def redate_all() -> int:
    """Move stored card payments to the day they were paid. Returns how many changed."""
    changed = 0
    for t in db.query("SELECT id, date, raw_name FROM transactions"):
        d = purchase_date(t["raw_name"], t["date"])
        if d != t["date"]:
            with db.tx() as c:
                c.execute("UPDATE transactions SET date=? WHERE id=?", (d, t["id"]))
            changed += 1
    return changed


def _dedupe_key(d: str, amount: float, raw: str) -> str:
    return f"{d}|{amount:.2f}|{re.sub(r'[^a-z0-9]', '', raw.lower())[:32]}"


def add(d: str, amount: float, raw: str, source: str, *, merchant_hint: str | None = None, pfc: str | None = None,
        tx_id: str | None = None, currency: str = "EUR", account_id: str | None = None, pending: bool = False,
        category: str | None = None, fallback: str | None = None) -> bool:
    """Insert one transaction. Returns False when it's a duplicate of something already stored."""
    amount = round(float(amount), 2)
    d = purchase_date(raw, d)
    merchant, auto = identify(raw, amount, merchant_hint, pfc)
    if fallback in CAT_IDS and auto in ('other', 'income') and not (auto == 'income' and fallback != 'income' and amount > 0):
        auto = fallback  # the bank's own category, when Sprout doesn't know the store
    key = _dedupe_key(d, amount, raw)
    with db.tx() as c:
        # Bank feeds carry their own IDs and update in place; files and hand entries are matched by content.
        if source in ("csv", "demo") and c.execute("SELECT 1 FROM transactions WHERE dedupe_key=?", (key,)).fetchone():
            return False
        existed = bool(tx_id) and c.execute("SELECT 1 FROM transactions WHERE id=?", (tx_id,)).fetchone() is not None
        c.execute(
            """INSERT INTO transactions(id,date,amount,currency,raw_name,merchant,auto_category,category_override,source,account_id,pending,dedupe_key)
               VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
               ON CONFLICT(id) DO UPDATE SET date=excluded.date, amount=excluded.amount, raw_name=excluded.raw_name,
                 merchant=excluded.merchant, auto_category=excluded.auto_category, pending=excluded.pending""",
            (tx_id or uuid.uuid4().hex, d, amount, currency, raw, merchant, auto,
             category if category in CAT_IDS else None, source, account_id, int(pending), key))
    return not existed


def list_tx(start: str, end: str, q: str = "", cat: str = "", merchant: str = "") -> list[dict]:
    sql = db.TX_SELECT + " WHERE t.date BETWEEN ? AND ?"
    args: list = [start, end]
    if q:
        sql += " AND (t.raw_name LIKE ? OR t.merchant LIKE ?)"
        args += [f"%{q}%", f"%{q}%"]
    if merchant:
        sql += " AND t.merchant = ?"
        args.append(merchant)
    rows = db.query(sql + " ORDER BY t.date DESC, t.created_at DESC", tuple(args))
    return [r for r in rows if not cat or r["category"] == cat]


def summarize(start: str, end: str) -> dict:
    rows = list_tx(start, end)
    by_cat: dict[str, float] = defaultdict(float)
    stores: dict[str, dict] = {}
    income = spent = saved = withdrawn = 0.0
    for t in rows:
        c = t["category"]
        if c == "income":
            income += t["amount"]
            continue
        out = -t["amount"]
        if CAT_GROUP.get(c) == "transfer":
            withdrawn += out  # cash moved to your wallet, not spent yet
            continue
        by_cat[c] += out
        if c == "savings":
            saved += out
            continue
        spent += out
        s = stores.setdefault(t["merchant"], {"merchant": t["merchant"], "category": c, "total": 0.0, "count": 0, "largest": 0.0})
        s["total"] += out
        s["count"] += 1 if out > 0 else 0
        s["largest"] = max(s["largest"], out)
    store_list = sorted(stores.values(), key=lambda s: -s["total"])
    for s in store_list:
        s["total"] = round(s["total"], 2)
        s["avg"] = round(s["total"] / s["count"], 2) if s["count"] else 0
        s["share"] = round(s["total"] / spent, 4) if spent > 0 else 0
    return {"income": round(income, 2), "spent": round(spent, 2), "saved": round(saved, 2), "withdrawn": round(withdrawn, 2),
            "by_cat": {k: round(v, 2) for k, v in by_cat.items()}, "stores": store_list, "count": len(rows)}


def _cash_totals(start: str = "0000-01-01", end: str = "9999-12-31") -> tuple[float, float, float]:
    """(withdrawn from bank, cash spent, cash received) over a period."""
    withdrawn = spent = received = 0.0
    for t in list_tx(start, end):
        if CAT_GROUP.get(t["category"]) == "transfer":
            withdrawn += -t["amount"]
        elif t["source"] == "cash":
            if t["amount"] < 0:
                spent += -t["amount"]
            else:
                received += t["amount"]
    return withdrawn, spent, received


def cash_wallet(start: str, end: str) -> dict:
    """Cash in your pocket = your starting point + ATM withdrawals + cash received − cash you logged spending."""
    baseline = float(db.get_setting("cash_baseline", 0) or 0)
    w, s, r = _cash_totals()
    pw, ps, _ = _cash_totals(start, end)
    today = date.today()
    w30, s30, _ = _cash_totals((today - timedelta(days=30)).isoformat(), today.isoformat())
    return {"balance": round(baseline + w + r - s, 2), "withdrawn": round(pw, 2), "spent": round(ps, 2),
            "unlogged_30d": round(max(0.0, w30 - s30), 2), "set": db.get_setting("cash_baseline") is not None}


def set_cash_on_hand(amount: float) -> None:
    """You counted your cash: store the baseline so the wallet balance matches it from now on."""
    w, s, r = _cash_totals()
    db.set_setting("cash_baseline", round(float(amount) - (w + r - s), 2))


def reapply_rules() -> int:
    """Re-sort stored transactions with the current store rules, so rule improvements reach the past too.
    Only rows that now match a known store (or still show a raw card-payment label) change, and anything
    you set by hand (a transaction's category or a store rule) wins as before. The cash wallet keeps the
    amount it shows, since re-sorting ATM moves would otherwise shift it."""
    from categorize import CAT_OF_KNOWN, GENERIC
    baseline_set = db.get_setting("cash_baseline") is not None
    w, s, r = _cash_totals()
    wallet_before = float(db.get_setting("cash_baseline", 0) or 0) + w + r - s
    changed = 0
    for t in db.query("SELECT id, raw_name, amount, merchant, auto_category FROM transactions"):
        merchant, cat = identify(t["raw_name"], t["amount"])
        known = merchant in CAT_OF_KNOWN and merchant not in GENERIC
        card_label = t["merchant"].lower().startswith("abrechnung")
        if (known or card_label) and (merchant != t["merchant"] or cat != t["auto_category"]):
            with db.tx() as c:
                c.execute("UPDATE transactions SET merchant=?, auto_category=? WHERE id=?", (merchant, cat, t["id"]))
            changed += 1
    if changed and baseline_set:
        set_cash_on_hand(wallet_before)
    return changed


def budgets() -> dict[str, float]:
    b = dict(DEFAULT_BUDGETS)
    for r in db.query("SELECT category, monthly FROM budgets"):
        b[r["category"]] = r["monthly"]
    return b


def spend_budget_total(b: dict[str, float] | None = None) -> float:
    b = b or budgets()
    return sum(v for k, v in b.items() if CAT_GROUP.get(k) in ("needs", "wants"))


def weekly_allowance(b: dict[str, float] | None = None, cats: tuple[str, ...] | None = None) -> float:
    """A month's budget spread evenly over weeks (52 weeks / 12 months)."""
    b = b or budgets()
    total = sum(b.get(c, 0) for c in cats) if cats else spend_budget_total(b)
    return total * 12 / 52
