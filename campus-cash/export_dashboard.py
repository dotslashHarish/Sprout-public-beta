"""Sprout's numbers as rows, for the Claude dashboard.

Used two ways:
  - live, by mcp_server.py (the "sprout" connector the dashboard calls), and
  - as files: `.venv/bin/python export_dashboard.py` writes data/dashboard/*.csv|json.
No account numbers or IBANs are included. Balance, challenges and weekly totals come from
Sprout's engine (http://127.0.0.1:5173), so the Sprout app needs to be running.
"""
from __future__ import annotations

import csv
import hashlib
import json
import os
import urllib.request
from datetime import date, timedelta

import db
import ledger
from categorize import CATEGORIES, CAT_GROUP, CAT_LABEL

BASE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(BASE, "data", "dashboard")
API = "http://127.0.0.1:5173"


class EngineDown(Exception):
    pass


def _get(path: str):
    try:
        with urllib.request.urlopen(API + path, timeout=20) as r:
            return json.load(r)
    except OSError:
        raise EngineDown("Sprout isn't running on this Mac. Open the Sprout app and it will start.")


def transactions_rows(days: int = 365) -> list[dict]:
    """Every transaction in the last `days` days, newest first, with the category you'd see in Sprout."""
    today = date.today()
    rows = ledger.list_tx((today - timedelta(days=days)).isoformat(), today.isoformat())
    out = []
    for i, t in enumerate(sorted(rows, key=lambda t: (t["date"], t["id"]), reverse=True)):
        out.append({"id": hashlib.sha1(t["id"].encode()).hexdigest()[:12], "date": t["date"], "month": t["date"][:7], "store": t["merchant"],
                    "category": CAT_LABEL.get(t["category"], t["category"]), "category_id": t["category"],
                    "group": CAT_GROUP.get(t["category"], ""), "amount": round(t["amount"], 2),
                    "paid_with": "cash" if t["source"] == "cash" else "bank", "pending": "yes" if t["pending"] else "no"})
    return out


def budgets_rows() -> list[dict]:
    b = ledger.budgets()
    return [{"category_id": cid, "category": label, "group": group, "monthly_budget": round(b.get(cid, 0), 2)}
            for cid, label, group in CATEGORIES if group in ("needs", "wants", "save")]


def overview_rows() -> list[dict]:
    s = _get("/api/state")
    bal = s.get("balance") or {}
    return [{
        "export_date": date.today().isoformat(),
        "month": s["month"],
        "bank_balance": bal.get("total"),
        "balance_as_of": (bal.get("as_of") or "")[:16].replace("T", " ") or None,
        "cash_balance": s["cash"]["balance"],
        "cash_not_logged_30d": s["cash"]["unlogged_30d"],
        "safe_per_day": s.get("safe_per_day"),
        "days_left": s["days_left"],
        "spend_budget": s["spend_budget"],
        "week_start": s["week"]["start"],
        "week_spent": s["week"]["spent"],
        "week_allowance": s["week"]["allowance"],
        "week_left": round(s["week"]["allowance"] - s["week"]["spent"], 2),
        "month_income": s["summary"]["income"],
        "last_bank_sync": max((a.get("last_sync") or "" for a in (s.get("eb_accounts") or [])), default="") or None,
    }]


def challenges_rows() -> list[dict]:
    p = _get("/api/plan")["current"]
    return [{"challenge": c["title"], "detail": c["detail"], "value": c.get("value", 0), "target": c["target"],
             "unit": c["unit"], "type": c["type"], "status": c.get("status", ""), "week_start": p["start"]}
            for c in p["challenges"]]


def weekly_rows() -> list[dict]:
    weeks = [{"week": r["week"], "start": r["start"], "end": r["end"], "spent": r["spent"], "allowance": r["allowance"]}
             for r in sorted(_get("/api/reports"), key=lambda r: r["start"])]
    cur = _get("/api/reports/current")
    weeks.append({"week": cur["week"] + " (so far)", "start": cur["start"], "end": cur["end"],
                  "spent": cur["spent"], "allowance": cur["allowance"]})
    return weeks


def goals_rows() -> list[dict]:
    """Savings goals with progress and what to save per month to hit the date."""
    out = []
    today = date.today()
    for g in _get("/api/state")["goals"]:
        left = max(0.0, g["target"] - g["saved"])
        months = None
        if g.get("due"):
            y, m = map(int, g["due"][:7].split("-"))
            months = max(1, (y - today.year) * 12 + (m - today.month))
        out.append({"goal": g["name"], "target": round(g["target"], 2), "saved": round(g["saved"], 2), "due": g.get("due"),
                    "left": round(left, 2), "per_month": round(left / months, 2) if months and left else None})
    return out


def wallet_rows() -> list[dict]:
    c = _get("/api/state")["cash"]
    return [{"balance": c["balance"], "withdrawn_this_month": c["withdrawn"], "cash_spent_this_month": c["spent"],
             "not_logged_30d": c["unlogged_30d"], "counted": c["set"]}]


def advice_rows() -> list[dict]:
    """Sprout's tips for this week: where spending can improve, with estimated monthly savings."""
    return [{"level": a["level"], "title": a["title"], "detail": a["detail"], "saving_month": a["saving_month"]}
            for a in _get("/api/reports/current")["advice"]]


def suggestions_rows() -> list[dict]:
    """Budget changes Sprout suggests from the last 12 weeks of real spending."""
    return [{"category": s["label"], "current": s["current"], "suggested": s["suggested"], "avg": s["avg"], "reason": s["reason"]}
            for s in _get("/api/budget_suggestions")]


def recurring_rows() -> list[dict]:
    """Subscriptions and contracts: stores paid about the same amount every month."""
    return [{"store": r["merchant"], "monthly": r["monthly"], "category": CAT_LABEL.get(r["category"], r["category"]), "last": r["last"]}
            for r in _get("/api/recurring")]


def main() -> None:
    os.makedirs(OUT, exist_ok=True)
    tx = transactions_rows()
    with open(os.path.join(OUT, "transactions.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(tx[0].keys()) if tx else ["id"])
        w.writeheader(); w.writerows(tx)
    b = budgets_rows()
    with open(os.path.join(OUT, "budgets.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(b[0].keys())); w.writeheader(); w.writerows(b)
    for name, rows in (("overview", overview_rows()), ("challenges", challenges_rows()), ("weekly", weekly_rows())):
        json.dump({"rows": rows}, open(os.path.join(OUT, f"{name}.json"), "w"), indent=1)
    print(f"Exported {len(tx)} transactions to {OUT}")


if __name__ == "__main__":
    db.con()
    main()
