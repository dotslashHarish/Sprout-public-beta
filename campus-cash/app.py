"""Sprout: a local budget app with Plaid bank sync, store-level tracking, weekly reports and advice.

Run:  python app.py           (your data in data/sprout.db)
      python app.py --demo    (made-up German student data in data/demo.db, no bank needed)
Then open http://127.0.0.1:5173
"""
from __future__ import annotations

import os
import sys
import threading
import time
import uuid
from datetime import date, datetime, timedelta

from dotenv import load_dotenv

BASE = os.path.dirname(os.path.abspath(__file__))
load_dotenv(os.path.join(BASE, ".env"))
DEMO = "--demo" in sys.argv
if DEMO:
    os.environ["SPROUT_DB"] = os.path.join(BASE, "data", "demo.db")

from flask import Flask, abort, jsonify, request, send_from_directory  # noqa: E402

import bank  # noqa: E402
import coach  # noqa: E402
import csv_import  # noqa: E402
import db  # noqa: E402
import enablebanking as eb  # noqa: E402
import insights  # noqa: E402
import ledger  # noqa: E402
import pairing  # noqa: E402
from categorize import CATEGORIES, CAT_IDS, CAT_GROUP  # noqa: E402

PORT = int(os.environ.get("PORT", "5173"))
app = Flask(__name__, static_folder=os.path.join(BASE, "static"), static_url_path="/static")
app.config["MAX_CONTENT_LENGTH"] = 10 * 1024 * 1024
ALLOWED_HOSTS = {f"127.0.0.1:{PORT}", f"localhost:{PORT}"}
DEMO_BALANCE = {"total": 1243.18, "as_of": None,
                "accounts": [{"bank": "Demo Sparkasse", "name": "Girokonto", "iban_end": "4821", "amount": 1243.18, "kind": "available", "as_of": None}]}


LAN = "--lan" in sys.argv or os.environ.get("SPROUT_LAN") == "1"


def _is_local() -> bool:
    return request.remote_addr in ("127.0.0.1", "::1") and request.host in ALLOWED_HOSTS


@app.before_request
def guard():
    # Paired iPhones: a valid device token works from any address on the network.
    auth = request.headers.get("Authorization", "")
    if auth.startswith("Bearer ") and pairing.verify(auth[7:]):
        return
    # Pairing itself (rate-limited inside) and a data-free health check are open on the network.
    if request.path in ("/api/pair", "/api/health"):
        return
    # Everything else only for this Mac: blocks other devices, DNS rebinding (Host check) and
    # cross-site form posts (other sites can't send this custom header without a CORS preflight we never allow).
    if not _is_local():
        abort(403)
    if request.method in ("POST", "PUT", "PATCH", "DELETE") and request.headers.get("X-Sprout") != "1":
        abort(403)


@app.get("/api/health")
def health():
    return jsonify({"app": "sprout", "version": 2, "demo": DEMO})


@app.post("/api/pair")
def pair_device():
    b = body()
    token = pairing.pair(b.get("code", ""), b.get("name", "iPhone"))
    if not token:
        return err("That code is wrong or has expired. Open “Pair iPhone” on your Mac to get a new one.", 401)
    return jsonify({"token": token})


@app.post("/api/pair/open")
def pair_open():
    if not _is_local():
        abort(403)
    return jsonify(pairing.open_window())


@app.get("/api/pair/status")
def pair_status():
    if not _is_local():
        abort(403)
    return jsonify({**pairing.window_status(), "devices": pairing.devices(), "lan": LAN})


@app.delete("/api/devices/<device_id>")
def remove_device(device_id):
    if not _is_local():
        abort(403)
    pairing.remove(device_id)
    return jsonify({"ok": True})


@app.after_request
def no_cache(resp):
    # Local app that changes often: always load the newest page and scripts.
    resp.headers["Cache-Control"] = "no-store"
    return resp


def body() -> dict:
    return request.get_json(silent=True) or {}


def err(msg: str, code: int = 400):
    return jsonify({"error": msg}), code


@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


# ---------- overview ----------
@app.get("/api/state")
def state():
    month = request.args.get("month") or date.today().strftime("%Y-%m")
    start, end = ledger.month_bounds(month)
    s = ledger.summarize(start, end)
    b = ledger.budgets()
    today = date.today()
    cur = month == today.strftime("%Y-%m")
    dim = int(end[-2:])
    days_left = dim - today.day + 1 if cur else (dim if month > today.strftime("%Y-%m") else 0)
    spend_budget = ledger.spend_budget_total(b)
    remaining = spend_budget - s["spent"]
    wk_start, wk_end = ledger.week_bounds(today)
    week = ledger.summarize(wk_start.isoformat(), wk_end.isoformat())
    return jsonify({
        "demo": DEMO, "month": month, "today": today.isoformat(),
        "categories": [{"id": c, "label": l, "group": g} for c, l, g in CATEGORIES],
        "summary": s, "budgets": b, "spend_budget": spend_budget,
        "days_left": days_left, "safe_per_day": round(max(0, remaining) / days_left, 2) if days_left > 0 else None,
        "remaining": round(remaining, 2),
        "week": {"start": wk_start.isoformat(), "end": wk_end.isoformat(), "spent": week["spent"],
                 "allowance": round(ledger.weekly_allowance(b), 2)},
        "goals": db.query("SELECT * FROM goals ORDER BY due IS NULL, due"),
        "banks": bank.items(), "plaid_configured": bank.configured(), "plaid_env": bank.PLAID_ENV,
        "eb_configured": eb.configured(), "eb_accounts": eb.accounts() if not DEMO else [],
        "coach_available": coach.available(),
        "settings": {"dticket_price": db.get_setting("dticket_price", 63),
                     "has_semesterticket": db.get_setting("has_semesterticket", False),
                     "expected_income": db.get_setting("expected_income", 0)},
        "has_data": bool(db.one("SELECT 1 AS x FROM transactions LIMIT 1")),
        "cash": ledger.cash_wallet(start, end),
        "balance": DEMO_BALANCE if DEMO else eb.balances(),
    })


@app.post("/api/cash/on_hand")
def cash_on_hand():
    try:
        ledger.set_cash_on_hand(max(0.0, float(body().get("amount"))))
    except (TypeError, ValueError):
        return err("Enter how much cash you have, in euros.")
    return jsonify({"ok": True})


# ---------- transactions ----------
@app.get("/api/transactions")
def transactions():
    month = request.args.get("month") or date.today().strftime("%Y-%m")
    start, end = ledger.month_bounds(month)
    return jsonify(ledger.list_tx(start, end, request.args.get("q", ""), request.args.get("cat", ""), request.args.get("merchant", "")))


@app.post("/api/transactions")
def add_tx():
    b = body()
    try:
        amount = abs(float(b["amount"])) * (1 if b.get("type") == "in" else -1)
        d = date.fromisoformat(b.get("date") or date.today().isoformat()).isoformat()
    except (KeyError, ValueError, TypeError):
        return err("Enter an amount and a valid date.")
    desc = (b.get("description") or "").strip() or ("Cash" if b.get("paid") == "cash" else "Transaction")
    source = "cash" if b.get("paid", "cash") == "cash" else "manual"
    ledger.add(d, amount, desc, source, merchant_hint=desc, category=b.get("category") or None, tx_id=uuid.uuid4().hex)
    return jsonify({"ok": True})


@app.patch("/api/transactions/<tx_id>")
def edit_tx(tx_id):
    cat = body().get("category")
    if cat not in CAT_IDS:
        return err("Unknown category.")
    with db.tx() as c:
        c.execute("UPDATE transactions SET category_override=? WHERE id=?", (cat, tx_id))
    return jsonify({"ok": True})


@app.delete("/api/transactions/<tx_id>")
def delete_tx(tx_id):
    with db.tx() as c:
        c.execute("DELETE FROM transactions WHERE id=?", (tx_id,))
    return jsonify({"ok": True})


# ---------- stores ----------
@app.get("/api/stores")
def stores():
    days = int(request.args.get("days", 30))
    end = date.today()
    start = date.fromordinal(end.toordinal() - days + 1)
    s = ledger.summarize(start.isoformat(), end.isoformat())
    rules = {r["merchant"]: r["category"] for r in db.query("SELECT * FROM merchant_rules")}
    for st in s["stores"]:
        st["has_rule"] = st["merchant"] in rules
    return jsonify({"start": start.isoformat(), "end": end.isoformat(), "spent": s["spent"], "stores": s["stores"]})


@app.get("/api/recurring")
def recurring():
    return jsonify(insights.recurring())


@app.post("/api/stores/rule")
def store_rule():
    b = body()
    merchant, cat = (b.get("merchant") or "").strip(), b.get("category")
    if not merchant or cat not in CAT_IDS:
        return err("Pick a store and a category.")
    with db.tx() as c:
        c.execute("INSERT INTO merchant_rules(merchant,category) VALUES(?,?) ON CONFLICT(merchant) DO UPDATE SET category=excluded.category",
                  (merchant, cat))
        if b.get("apply_to_past", True):
            c.execute("UPDATE transactions SET category_override=NULL WHERE merchant=?", (merchant,))
    insights.generate_reports()
    return jsonify({"ok": True})


# ---------- import ----------
@app.post("/api/import")
def import_csv():
    f = request.files.get("file")
    if not f:
        return err("Choose a CSV file.")
    raw = f.read()
    res = csv_import.commit(raw) if request.form.get("commit") == "1" else csv_import.preview(raw)
    if "error" in res:
        return err(res["error"])
    if request.form.get("commit") == "1":
        insights.generate_reports()
    return jsonify(res)


# ---------- budgets, goals, settings ----------
@app.put("/api/budgets")
def put_budgets():
    with db.tx() as c:
        for cat, v in body().items():
            if cat in CAT_IDS and CAT_GROUP.get(cat) != "income":
                c.execute("INSERT INTO budgets(category,monthly) VALUES(?,?) ON CONFLICT(category) DO UPDATE SET monthly=excluded.monthly",
                          (cat, max(0.0, float(v or 0))))
    return jsonify({"ok": True})


@app.get("/api/budget_suggestions")
def suggestions():
    return jsonify(insights.budget_suggestions())


@app.post("/api/goals")
def add_goal():
    b = body()
    name = (b.get("name") or "").strip()
    try:
        target = float(b.get("target") or 0)
        saved = float(b.get("saved") or 0)
    except ValueError:
        return err("Target must be a number.")
    if not name or target <= 0:
        return err("Give the goal a name and a target.")
    with db.tx() as c:
        c.execute("INSERT INTO goals(id,name,target,saved,due) VALUES(?,?,?,?,?)",
                  (uuid.uuid4().hex, name, target, max(0, saved), b.get("due") or None))
    return jsonify({"ok": True})


@app.patch("/api/goals/<gid>")
def edit_goal(gid):
    add = float(body().get("add") or 0)
    with db.tx() as c:
        c.execute("UPDATE goals SET saved = MAX(0, saved + ?) WHERE id=?", (add, gid))
    return jsonify({"ok": True})


@app.delete("/api/goals/<gid>")
def delete_goal(gid):
    with db.tx() as c:
        c.execute("DELETE FROM goals WHERE id=?", (gid,))
    return jsonify({"ok": True})


@app.put("/api/settings")
def put_settings():
    b = body()
    if "dticket_price" in b:
        db.set_setting("dticket_price", max(0.0, float(b["dticket_price"] or 0)))
    if "has_semesterticket" in b:
        db.set_setting("has_semesterticket", bool(b["has_semesterticket"]))
    if "expected_income" in b:
        db.set_setting("expected_income", max(0.0, float(b["expected_income"] or 0)))
    return jsonify({"ok": True})


# ---------- reports & advice ----------
@app.get("/api/reports")
def reports():
    insights.generate_reports()
    return jsonify(insights.list_reports())


@app.get("/api/plan")
def plan():
    today = date.today()
    this_monday, _ = ledger.week_bounds(today)
    return jsonify({"current": insights.plan_progress(this_monday, today),
                    "last": insights.plan_progress(this_monday - timedelta(days=7), today)})


@app.get("/api/reports/current")
def report_current():
    return jsonify(insights.build_week(date.today()))


@app.get("/api/reports/<week>")
def report(week):
    r = insights.get_report(week)
    return jsonify(r) if r else err("No report for that week.", 404)


@app.post("/api/reports/<week>/coach")
def report_coach(week):
    try:
        return jsonify({"coach": coach.write_for_week(week)})
    except (RuntimeError, ValueError) as e:
        return err(str(e))


# ---------- Plaid ----------
@app.post("/api/plaid/link_token")
def link_token():
    if not bank.configured():
        return err("Add PLAID_CLIENT_ID and PLAID_SECRET to your .env file, then restart.")
    try:
        return jsonify({"link_token": bank.create_link_token()})
    except Exception as e:
        return err(bank.plaid_error(e))


@app.post("/api/plaid/exchange")
def plaid_exchange():
    b = body()
    try:
        bank.exchange(b["public_token"], b.get("institution"))
        res = bank.sync_all()
    except KeyError:
        return err("Missing token from Plaid Link.")
    except Exception as e:
        return err(bank.plaid_error(e))
    insights.generate_reports()
    return jsonify(res)


@app.post("/api/sync")
def sync():
    if not bank.configured() and not eb.configured():
        return err("No bank connection is set up yet.")
    res = {"added": 0, "modified": 0, "removed": 0, "errors": []}
    if bank.configured() and bank.items():
        p = bank.sync_all()
        res = {**p, "added": p["added"]}
    if eb.configured():
        e = eb.sync_all()
        res["added"] += e["added"]
        res["errors"] += e["errors"]
    insights.generate_reports()
    return jsonify(res)


# ---------- Enable Banking ----------
@app.get("/api/eb/status")
def eb_status():
    if not eb.configured():
        return err("Add ENABLEBANKING_APP_ID to .env and put enablebanking.pem in the app folder.")
    try:
        return jsonify(eb.app_status())
    except eb.EBError as e:
        return err(str(e))


@app.get("/api/eb/banks")
def eb_banks():
    try:
        return jsonify(eb.banks(request.args.get("country", "DE")))
    except eb.EBError as e:
        return err(str(e))


@app.post("/api/eb/start")
def eb_start():
    try:
        return jsonify({"url": eb.start(body().get("bank", ""), body().get("country", "DE"))})
    except eb.EBError as e:
        return err(str(e))


@app.post("/api/eb/finish")
def eb_finish():
    try:
        res = eb.finish(body().get("url", ""))
    except eb.EBError as e:
        return err(str(e))
    insights.generate_reports()
    return jsonify(res)


@app.get("/api/enablebanking/callback")
def eb_callback():
    # Used when the bank can redirect straight back to Sprout (an http redirect URL).
    try:
        eb.finish(request.url)
        insights.generate_reports()
        return '<meta http-equiv="refresh" content="0;url=/#banks">Connected. Returning to Sprout…'
    except eb.EBError as e:
        return f"<p>{e}</p><p><a href='/#banks'>Back to Sprout</a></p>", 400


@app.delete("/api/eb/accounts/<uid>")
def eb_remove(uid):
    eb.remove(uid)
    return jsonify({"ok": True})


@app.delete("/api/plaid/items/<item_id>")
def remove_bank(item_id):
    bank.remove_item(item_id)
    return jsonify({"ok": True})


# ---------- background: sync + weekly reports ----------
SYNC_EVERY = 6 * 3600


def background():
    """Every 6 hours: pull new bank transactions, write reports for finished weeks,
    and (if Claude is set up) add a written note to the newest finished week.

    Battery: the thread sleeps between checks, waking every 30 minutes only to read the clock
    (a Mac's sleep pauses timers, so a single 6-hour sleep could run days late). The last run is
    remembered, so restarting Sprout or logging in doesn't sync again within 6 hours."""
    while True:
        last = db.get_setting("last_auto_run")
        age = (datetime.now() - datetime.fromisoformat(last)).total_seconds() if last else SYNC_EVERY
        if age < SYNC_EVERY:
            time.sleep(min(1800, SYNC_EVERY - age))
            continue
        try:
            if bank.configured() and bank.items():
                bank.sync_all()
            if eb.configured() and not DEMO:
                eb.sync_all()
            insights.generate_reports()
            insights.plan_for(ledger.week_bounds(date.today())[0])  # this week's challenges, ready on Monday
            if os.environ.get("ANTHROPIC_API_KEY") and os.environ.get("AUTO_COACH", "1") == "1":
                latest = db.one("SELECT week, coach FROM reports ORDER BY start DESC LIMIT 1")
                if latest and not latest["coach"]:
                    coach.write_for_week(latest["week"])
        except Exception as e:
            print(f"[{datetime.now():%H:%M}] background job: {e}", file=sys.stderr)
        db.set_setting("last_auto_run", datetime.now().isoformat(timespec="seconds"))


if __name__ == "__main__":
    db.con()
    fixed = ledger.reapply_rules()  # apply improved store rules to past transactions
    ledger.redate_all()  # card payments on the day you paid, not the day they posted
    if fixed:
        print(f"Re-sorted {fixed} transactions with the latest store rules.")
    if DEMO and not db.one("SELECT 1 AS x FROM transactions LIMIT 1"):
        import demo
        demo.seed()
        print("Seeded demo data.")
    threading.Thread(target=background, daemon=True).start()
    print(f"Sprout running at http://127.0.0.1:{PORT}" + ("  (demo data)" if DEMO else "")
          + ("  · paired iPhones can connect over the network" if LAN else ""))
    # --lan listens on the network so a paired iPhone can reach it; without it, only this Mac can.
    # Battery: the standard server wakes twice a second to check for a shutdown request. Sprout is
    # stopped by ending the process, so it only needs to wake when a request actually arrives.
    from werkzeug.serving import make_server
    server = make_server("0.0.0.0" if LAN else "127.0.0.1", PORT, app, threaded=True)
    server.serve_forever(poll_interval=3600)
