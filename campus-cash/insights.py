"""Weekly reports, spending advice, and budgets that adjust to how you actually spend.

Everything here is plain rules on your own numbers, so it works offline and costs nothing.
coach.py can add a written summary from Claude on top.
"""
from __future__ import annotations

import json
import math
from collections import defaultdict
from datetime import date, timedelta
from statistics import mean

import db
import ledger
from categorize import CAT_GROUP, CAT_LABEL, KIND_OF, kind_of

WEEKS_BACKFILL = 12


def _eur(v: float) -> str:
    return ("−" if v < 0 else "") + f"€{abs(v):,.2f}"


def _round5(v: float, up: bool = False) -> int:
    return int(math.ceil(v / 5) * 5) if up else int(round(v / 5) * 5)


def _settings() -> dict:
    return {"dticket_price": float(db.get_setting("dticket_price", 63)),
            "has_semesterticket": bool(db.get_setting("has_semesterticket", False))}


def _kind_stats(rows: list[dict]) -> dict[str, dict]:
    out: dict[str, dict] = defaultdict(lambda: {"count": 0, "total": 0.0, "stores": set()})
    for t in rows:
        kind = KIND_OF.get(t["merchant"]) or kind_of(t["raw_name"], t["amount"])
        if not kind or t["amount"] >= 0:
            continue
        k = out[kind]
        k["count"] += 1
        k["total"] += -t["amount"]
        k["stores"].add(t["merchant"])
    return out


def recurring(today: date | None = None) -> list[dict]:
    """Stores you pay roughly the same amount every month (subscriptions, contracts)."""
    today = today or date.today()
    rows = ledger.list_tx((today - timedelta(days=100)).isoformat(), today.isoformat())
    by_store: dict[str, list[dict]] = defaultdict(list)
    for t in rows:
        # Day-to-day categories (food, fun, shopping) can repeat by chance; contracts live in these.
        if t["amount"] < 0 and (t["category"] in ("housing", "phone", "subs", "health", "uni", "other")
                                or KIND_OF.get(t["merchant"]) == "sub"):
            by_store[t["merchant"]].append(t)
    found = []
    for store, ts in by_store.items():
        if "fee" in store.lower():
            continue  # bank or ATM fees repeat, but they aren't subscriptions
        months = {t["date"][:7] for t in ts}
        amts = [-t["amount"] for t in ts]
        avg = mean(amts)
        steady = (max(amts) - min(amts)) <= max(1.0, 0.15 * avg)
        is_sub = KIND_OF.get(store) == "sub"
        if (len(months) >= 2 and steady and len(ts) <= len(months) + 1) or (is_sub and steady):
            found.append({"merchant": store, "monthly": round(avg, 2), "category": ts[0]["category"],
                          "last": max(t["date"] for t in ts)})
    return sorted(found, key=lambda r: -r["monthly"])


def advice(start: date, end: date, today: date | None = None) -> list[dict]:
    """Specific, numbers-first tips for one week, plus month-to-date pace."""
    today = today or date.today()
    s = _settings()
    rows = ledger.list_tx(start.isoformat(), end.isoformat())
    summ = ledger.summarize(start.isoformat(), end.isoformat())
    b = ledger.budgets()
    allowance = ledger.weekly_allowance(b)
    kinds = _kind_stats(rows)
    tips: list[dict] = []

    def add(level, title, detail, saving=0.0):
        tips.append({"level": level, "title": title, "detail": detail, "saving_month": round(saving, 2)})

    if summ["spent"] > allowance * 1.05:
        add("warn", f"{_eur(summ['spent'] - allowance)} over your weekly budget",
            f"You spent {_eur(summ['spent'])} against about {_eur(allowance)} a week. The tips below show where it's easiest to win it back.")
    elif summ["spent"] > 0:
        left = allowance - summ["spent"]
        add("good", f"{_eur(left)} under budget this week",
            "Nice. Moving that to a savings goal now locks the win in before it gets spent.")

    d = kinds.get("delivery")
    if d and d["count"] >= 2:
        add("tip", f"Delivery {d['count']}× for {_eur(d['total'])}",
            f"From {', '.join(sorted(d['stores']))}. Cooking even half of those at home would save about {_eur(d['total'] / 2 * 52 / 12)} a month. "
            "Batch-cooking on Sunday makes the weeknight version easy.", d["total"] / 2 * 52 / 12)

    c = kinds.get("coffee")
    if c and c["count"] >= 4:
        avg = c["total"] / c["count"]
        add("tip", f"Coffee out {c['count']}× ({_eur(c['total'])})",
            f"Averaging {_eur(avg)} a cup. Bringing a thermos three days a week saves about {_eur(avg * 3 * 52 / 12)} a month, and coffee at the university cafeteria is usually far cheaper.",
            avg * 3 * 52 / 12)

    full, disc = kinds.get("grocery_full"), kinds.get("grocery_discount")
    full_t, disc_t = (full or {}).get("total", 0), (disc or {}).get("total", 0)
    if full_t > 25 and full_t > 0.6 * (full_t + disc_t):
        est = full_t * 0.15 * 52 / 12
        add("tip", f"{_eur(full_t)} at {', '.join(sorted(full['stores']))}",
            "Most of your groceries came from full-range supermarkets. Buying staples (pasta, rice, dairy, frozen veg) at Aldi, Lidl, Penny or Netto "
            f"and keeping REWE/EDEKA for the extras could save roughly {_eur(est)} a month (rough estimate).", est)

    k = kinds.get("kiosk")
    if k and k["count"] >= 3:
        add("tip", f"Late-night shops {k['count']}× ({_eur(k['total'])})",
            "Late-night shop prices add up fast. Keeping drinks and snacks at home from the supermarket usually costs half as much.", k["total"] * 0.5 * 52 / 12)

    g = kinds.get("grocery_delivery")
    if g and g["count"] >= 2:
        add("tip", f"Grocery delivery {g['count']}× ({_eur(g['total'])})",
            "Delivery apps charge fees and higher prices. One planned supermarket trip a week avoids both.", g["total"] * 0.25 * 52 / 12)

    taxi = (kinds.get("taxi") or {}).get("total", 0) + (kinds.get("scooter") or {}).get("total", 0)
    if taxi > 15:
        add("tip", f"{_eur(taxi)} on Uber, Bolt and e-scooters",
            "Short rides are convenient but pricey. A used bike often pays for itself within a couple of months.", taxi * 0.5 * 52 / 12)

    # Single transit tickets vs. the Deutschlandticket over the last 30 days.
    last30 = ledger.list_tx((today - timedelta(days=30)).isoformat(), today.isoformat())
    k30 = _kind_stats(last30)
    singles = (k30.get("single_ticket") or {}).get("total", 0)
    if singles > s["dticket_price"] and not k30.get("dticket"):
        msg = f"You spent {_eur(singles)} on single tickets in 30 days. A Germany Ticket costs about {_eur(s['dticket_price'])} a month for all local transport."
        if not s["has_semesterticket"]:
            msg += " First check whether your semester ticket already covers it, or offers an upgrade."
        add("tip", "A monthly ticket would be cheaper", msg, singles - s["dticket_price"])

    wallet = ledger.cash_wallet(start.isoformat(), end.isoformat())
    if wallet["unlogged_30d"] >= 20:
        add("info", f"{_eur(wallet['unlogged_30d'])} of cash not logged yet",
            "You withdrew more cash in the last 30 days than you've logged spending. Add your cash purchases "
            "(kebabs, late-night shops, flea markets…) with the quick-add on the Overview so they count toward your budget.")

    # Month-to-date pace for 'wants' categories.
    month = today.strftime("%Y-%m")
    ms, me = ledger.month_bounds(month)
    mtd = ledger.summarize(ms, min(me, today.isoformat()))
    dim = int(me[-2:])
    frac = today.day / dim
    for cat, spent in sorted(mtd["by_cat"].items(), key=lambda kv: -kv[1]):
        if CAT_GROUP.get(cat) != "wants" or not b.get(cat):
            continue
        pace = spent / frac if frac > 0 else spent
        if spent > b[cat] * 0.5 and pace > b[cat] * 1.15:
            left = b[cat] - spent
            fix = (f"Keeping it to {_eur(left / max(1, dim - today.day) * 7)} a week from here gets you back on track."
                   if left > 1 else
                   f"It's already {_eur(-left)} over. Pausing it until the 1st stops it growing, or raise the budget if it was unrealistic.")
            add("warn", f"{CAT_LABEL[cat]} on pace for {_eur(pace)}",
                f"{_eur(spent)} spent by day {today.day} of {dim}, against a {_eur(b[cat])} monthly budget. " + fix)

    subs = recurring(today)
    subs_total = sum(r["monthly"] for r in subs if r["category"] in ("subs", "phone"))
    if subs_total >= 25:
        names = ", ".join(r["merchant"] for r in subs if r["category"] in ("subs", "phone"))
        add("info", f"{_eur(subs_total)} a month in subscriptions and contracts",
            f"{names}. Cancel anything you haven't used this month, and check for student prices (Spotify, Apple Music, Amazon Prime and many phone plans have them).")

    goals = db.query("SELECT name, target, saved, due FROM goals WHERE saved < target")
    if goals and summ["spent"] < allowance:
        gname = goals[0]["name"]
        add("good", f"Put this week's surplus toward “{gname}”",
            f"Moving {_eur(allowance - summ['spent'])} now gets you to {_eur(goals[0]['saved'] + allowance - summ['spent'])} of {_eur(goals[0]['target'])}.")

    order = {"warn": 0, "tip": 1, "good": 2, "info": 3}
    return sorted(tips, key=lambda t: (order[t["level"]], -t["saving_month"]))


def build_week(start: date, today: date | None = None) -> dict:
    today = today or date.today()
    start, end = ledger.week_bounds(start)
    summ = ledger.summarize(start.isoformat(), end.isoformat())
    prev = ledger.summarize((start - timedelta(days=7)).isoformat(), (start - timedelta(days=1)).isoformat())
    hist = [ledger.summarize((start - timedelta(days=7 * i)).isoformat(), (start - timedelta(days=7 * i - 6)).isoformat())["spent"]
            for i in range(1, 5)]
    hist_nonzero = [h for h in hist if h > 0]
    b = ledger.budgets()
    allowance = ledger.weekly_allowance(b)
    rows = ledger.list_tx(start.isoformat(), end.isoformat())
    spend_rows = [t for t in rows if t["amount"] < 0 and t["category"] not in ("savings",)]
    biggest = min(spend_rows, key=lambda t: t["amount"], default=None)
    earlier = {r["merchant"] for r in ledger.list_tx((start - timedelta(days=56)).isoformat(), (start - timedelta(days=1)).isoformat())}
    new_stores = sorted({t["merchant"] for t in spend_rows if t["merchant"] not in earlier})
    cats = []
    for cat, v in sorted(summ["by_cat"].items(), key=lambda kv: -kv[1]):
        wb = b.get(cat, 0) * 12 / 52
        cats.append({"category": cat, "label": CAT_LABEL.get(cat, cat), "spent": v, "weekly_budget": round(wb, 2)})
    return {
        "week": ledger.iso_week(start), "start": start.isoformat(), "end": end.isoformat(),
        "complete": end < today,
        "income": summ["income"], "spent": summ["spent"], "saved": summ["saved"],
        "allowance": round(allowance, 2),
        "prev_spent": prev["spent"], "avg4_spent": round(mean(hist_nonzero), 2) if hist_nonzero else None,
        "categories": cats, "stores": summ["stores"][:8], "store_count": len(summ["stores"]),
        "biggest": {"merchant": biggest["merchant"], "amount": -biggest["amount"], "date": biggest["date"]} if biggest else None,
        "new_stores": new_stores[:8], "tx_count": summ["count"],
        "advice": advice(start, end, today=min(today, end + timedelta(days=1)) if end < today else today),
        "challenges": plan_progress(start, today),
    }


def save_week(start: date) -> dict:
    data = build_week(start)
    with db.tx() as c:
        c.execute("""INSERT INTO reports(week,start,end,data) VALUES(?,?,?,?)
                     ON CONFLICT(week) DO UPDATE SET data=excluded.data""",
                  (data["week"], data["start"], data["end"], json.dumps(data)))
    return data


def generate_reports(today: date | None = None) -> int:
    """Create reports for finished weeks that don't have one, and refresh the last two
    (late bank postings can still land in them). Returns how many were written."""
    today = today or date.today()
    first = db.one("SELECT MIN(date) AS d FROM transactions")
    if not first or not first["d"]:
        return 0
    this_monday, _ = ledger.week_bounds(today)
    start = max(ledger.week_bounds(date.fromisoformat(first["d"]))[0], this_monday - timedelta(weeks=WEEKS_BACKFILL))
    have = {r["week"] for r in db.query("SELECT week FROM reports")}
    n = 0
    wk = start
    while wk < this_monday:
        recent = wk >= this_monday - timedelta(weeks=2)
        if ledger.iso_week(wk) not in have or recent:
            save_week(wk)
            n += 1
        wk += timedelta(weeks=1)
    return n


def list_reports() -> list[dict]:
    out = []
    for r in db.query("SELECT week, start, end, data, coach IS NOT NULL AS has_coach FROM reports ORDER BY start DESC"):
        d = json.loads(r["data"])
        out.append({"week": r["week"], "start": r["start"], "end": r["end"], "spent": d["spent"],
                    "allowance": d["allowance"], "has_coach": bool(r["has_coach"])})
    return out


def get_report(week: str) -> dict | None:
    r = db.one("SELECT data, coach FROM reports WHERE week=?", (week,))
    if not r:
        return None
    d = json.loads(r["data"])
    d["coach"] = r["coach"]
    return d


def budget_suggestions(today: date | None = None) -> list[dict]:
    """Compare each budget with what you've really spent over the last 12 weeks and propose a better number."""
    today = today or date.today()
    first = db.one("SELECT MIN(date) AS d FROM transactions")
    if not first or not first["d"]:
        return []
    start = max(date.fromisoformat(first["d"]), today - timedelta(days=84))
    days = (today - start).days + 1
    if days < 28:
        return []
    summ = ledger.summarize(start.isoformat(), today.isoformat())
    b = ledger.budgets()
    # One-off big purchases (a laptop, a deposit) shouldn't reset an everyday budget: leave out any single
    # purchase over 4x the category's monthly budget (and over €300) when working out the usual spend.
    usual: dict[str, float] = defaultdict(float)
    one_offs: dict[str, float] = defaultdict(float)
    for t in ledger.list_tx(start.isoformat(), today.isoformat()):
        c, out_amt = t["category"], -t["amount"]
        if CAT_GROUP.get(c) not in ("needs", "wants"):
            continue
        if out_amt > max(300.0, 4 * b.get(c, 0)):
            one_offs[c] += out_amt
        else:
            usual[c] += out_amt
    out, freed = [], 0.0
    for cat, budget in b.items():
        if CAT_GROUP.get(cat) not in ("needs", "wants"):
            continue
        avg = max(0.0, usual.get(cat, 0)) * 30.44 / days
        # Trimming needs a real pattern: some spending in the category (none usually means it's paid
        # from another account, like rent) and at least 8 weeks of history.
        if budget > 0 and avg > 0 and days >= 56 and avg < budget * 0.75 and budget - avg >= 10:
            new = max(5, _round5(avg * 1.1, up=True))
            if new < budget:
                freed += budget - new
                out.append({"category": cat, "label": CAT_LABEL[cat], "current": budget, "suggested": new, "avg": round(avg, 2),
                            "reason": f"You've averaged {_eur(avg)} a month. Trimming the budget to {_eur(new)} frees {_eur(budget - new)} for savings."})
        elif avg > budget * 1.15 and avg - budget >= 10:
            new = _round5((avg + budget) / 2, up=True)
            out.append({"category": cat, "label": CAT_LABEL[cat], "current": budget, "suggested": new, "avg": round(avg, 2),
                        "reason": f"You've averaged {_eur(avg)} a month, well over {_eur(budget)}. {_eur(new)} is a realistic next step; lower it again once you hit it."})
    if freed >= 10:
        cur = b.get("savings", 0)
        out.append({"category": "savings", "label": CAT_LABEL["savings"], "current": cur, "suggested": _round5(cur + freed),
                    "avg": round(summ["by_cat"].get("savings", 0) * 30.44 / days, 2),
                    "reason": f"Send the {_eur(freed)} freed up above straight to savings each month."})
    return out


# ---------- weekly challenges: three concrete habits to work on, picked from last week ----------
PLANS_SCHEMA = "CREATE TABLE IF NOT EXISTS plans (week TEXT PRIMARY KEY, data TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (datetime('now')))"


def _metric(key: str, start: date, end: date) -> float:
    rows = ledger.list_tx(start.isoformat(), end.isoformat())
    out = [t for t in rows if t["amount"] < 0]
    kind = lambda t: KIND_OF.get(t["merchant"]) or kind_of(t["raw_name"], t["amount"])
    if key in ("delivery", "coffee", "kiosk"):
        return sum(1 for t in out if kind(t) == key)
    if key == "rides":
        return round(sum(-t["amount"] for t in out if kind(t) in ("taxi", "scooter")), 2)
    if key.startswith("cat:"):
        return round(sum(-t["amount"] for t in out if t["category"] == key[4:]), 2)
    if key == "spent":
        return ledger.summarize(start.isoformat(), end.isoformat())["spent"]
    if key == "saved":
        return round(sum(-t["amount"] for t in out if t["category"] == "savings"), 2)
    if key == "cashlog":
        return sum(1 for t in out if t["source"] == "cash")
    if key == "nospend":
        spend_days = {t["date"] for t in out if CAT_GROUP.get(t["category"]) in ("needs", "wants")
                      and t["category"] not in ("housing", "phone", "health", "subs")}  # bills don't break a no-spend day
        last = min(end, date.today())
        days = [(start + timedelta(days=i)).isoformat() for i in range((last - start).days + 1)]
        return sum(1 for d in days if d not in spend_days)
    return 0


def _pick_challenges(week_start: date) -> list[dict]:
    """Choose up to three habits from last week's numbers, most impactful first."""
    ps, pe = week_start - timedelta(days=7), week_start - timedelta(days=1)
    b = ledger.budgets()
    allowance = ledger.weekly_allowance(b)
    cands = []
    spent = _metric("spent", ps, pe)
    if spent > allowance * 1.05:
        cands.append({"key": "spent", "type": "max", "target": round(allowance), "unit": "eur", "last": spent,
                      "title": f"Keep total spending under {_eur(round(allowance))}",
                      "detail": f"Last week you spent {_eur(spent)}. Staying under your weekly budget gets the month back on track."})
    d = _metric("delivery", ps, pe)
    if d >= 2:
        t = max(0, int(d // 2))
        cands.append({"key": "delivery", "type": "max", "target": t, "unit": "count", "last": d,
                      "title": f"Order delivery at most {t} time{'s' if t != 1 else ''}" if t else "No delivery orders this week",
                      "detail": f"Last week: {int(d)} orders. Cook a big batch on Sunday so there's always something ready."})
    dining_wb = b.get("dining", 0) * 12 / 52
    dining = _metric("cat:dining", ps, pe)
    if dining > dining_wb * 1.2 and dining_wb > 0:
        cands.append({"key": "cat:dining", "type": "max", "target": round(dining_wb), "unit": "eur", "last": dining,
                      "title": f"Spend under {_eur(round(dining_wb))} eating out",
                      "detail": f"Last week: {_eur(dining)}. Pack lunch two days, or eat at the university cafeteria."})
    c = _metric("coffee", ps, pe)
    if c >= 4:
        cands.append({"key": "coffee", "type": "max", "target": int(c - 2), "unit": "count", "last": c,
                      "title": f"Buy coffee out at most {int(c - 2)} times",
                      "detail": f"Last week: {int(c)} coffees. Bring a thermos on your longest uni days."})
    k = _metric("kiosk", ps, pe)
    if k >= 3:
        cands.append({"key": "kiosk", "type": "max", "target": 1, "unit": "count", "last": k,
                      "title": "Late-night shop at most once",
                      "detail": f"Last week: {int(k)} visits. Stock drinks and snacks from the supermarket instead."})
    r = _metric("rides", ps, pe)
    if r > 15:
        cands.append({"key": "rides", "type": "max", "target": round(r / 2), "unit": "eur", "last": r,
                      "title": f"Keep rides and scooters under {_eur(round(r / 2))}",
                      "detail": f"Last week: {_eur(r)}. Walk or take the bus for trips under 2 km."})
    if ledger.cash_wallet(ps.isoformat(), pe.isoformat())["unlogged_30d"] >= 20:
        cands.append({"key": "cashlog", "type": "min", "target": 3, "unit": "count", "last": _metric("cashlog", ps, pe),
                      "title": "Log every cash purchase (at least 3)",
                      "detail": "Some of your withdrawn cash isn't tracked yet. Use “Log cash” on the Overview right after paying."})
    goal = db.one("SELECT name FROM goals WHERE saved < target ORDER BY due IS NULL, due LIMIT 1")
    save_amt = max(10, _round5(allowance * 0.1))
    cands.append({"key": "saved", "type": "min", "target": save_amt, "unit": "eur", "last": _metric("saved", ps, pe),
                  "title": f"Move {_eur(save_amt)} to savings" + (f" for “{goal['name']}”" if goal else ""),
                  "detail": "Transfer it early in the week, before it gets spent. Small, regular amounts add up fastest."})
    cands.append({"key": "nospend", "type": "min", "target": 2, "unit": "days", "last": _metric("nospend", ps, pe),
                  "title": "Have 2 no-spend days",
                  "detail": "Days where you buy nothing beyond your bills. Plan them for days you're home or on campus all day."})
    picked = cands[:3]
    for i, ch in enumerate(picked):
        ch["id"] = f"{ch['key']}-{i}"
        ch["last"] = round(ch["last"], 2)
    return picked


def plan_for(week_start: date, create: bool = True) -> list[dict] | None:
    """The fixed challenges for a week, created on first look so targets don't move during the week."""
    with db.tx() as c:
        c.execute(PLANS_SCHEMA)
    wk = ledger.iso_week(week_start)
    row = db.one("SELECT data FROM plans WHERE week=?", (wk,))
    if row:
        return json.loads(row["data"])
    if not create or not db.one("SELECT 1 AS x FROM transactions WHERE date < ? LIMIT 1", (week_start.isoformat(),)):
        return None
    plan = _pick_challenges(week_start)
    with db.tx() as c:
        c.execute("INSERT OR IGNORE INTO plans(week, data) VALUES(?,?)", (wk, json.dumps(plan)))
    return plan


def plan_progress(week_start: date, today: date | None = None) -> dict:
    today = today or date.today()
    start, end = ledger.week_bounds(week_start)
    plan = plan_for(start, create=start <= today <= end)  # never invent challenges for weeks already past
    if not plan:
        return {"week": ledger.iso_week(start), "start": start.isoformat(), "end": end.isoformat(), "challenges": []}
    done = end < today
    out = []
    for ch in plan:
        v = _metric(ch["key"], start, end)
        if ch["type"] == "max":
            status = ("missed" if v > ch["target"] else "met") if done else ("over" if v > ch["target"] else "on_track")
        else:
            status = "met" if v >= ch["target"] else ("missed" if done else "in_progress")
        out.append({**ch, "value": round(v, 2), "status": status})
    met = sum(1 for c in out if c["status"] == "met" or (not done and c["status"] == "on_track"))
    return {"week": ledger.iso_week(start), "start": start.isoformat(), "end": end.isoformat(), "complete": done,
            "challenges": out, "met": sum(1 for c in out if c["status"] == "met"), "on_track": met}
