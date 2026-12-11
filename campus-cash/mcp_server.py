"""The "sprout" connector: lets Claude (and the Sprout dashboard on claude.ai) read your Sprout numbers live.

A minimal Model Context Protocol server over stdio (newline-delimited JSON-RPC 2.0), standard library only.
Every tool is read-only: nothing here can change your data, move money or reach your bank.
Claude starts it on demand; it reads Sprout's database and asks Sprout's engine for computed figures.
"""
from __future__ import annotations

import json
import os
import sys
import traceback

BASE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BASE)
os.chdir(BASE)

try:
    from dotenv import load_dotenv
    load_dotenv(os.path.join(BASE, ".env"))
except Exception:
    pass

# Battery and memory: Sprout's modules load on the first request, not when Claude starts the connector.
_ex = None


def ex():
    global _ex
    if _ex is None:
        import db
        import export_dashboard
        db.con()
        _ex = export_dashboard
    return _ex

PROTOCOL = "2025-06-18"
READ_ONLY = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}

TOOLS = {
    "get_overview": {
        "description": "Sprout's headline numbers right now: bank balance (and when it was updated), cash in wallet, "
                       "this week's budget and what's left, safe-to-spend per day, this month's income. One row.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().overview_rows(),
    },
    "get_transactions": {
        "description": "Transactions from your bank and logged cash, newest first: date, month, store, category, "
                       "group (needs/wants/save/income/transfer), amount (negative = money out), paid_with.",
        "inputSchema": {"type": "object", "properties": {
            "days": {"type": "integer", "minimum": 1, "maximum": 1095, "description": "How many days back (default 365)."}},
            "additionalProperties": False},
        "fn": lambda a: ex().transactions_rows(int(a.get("days") or 365)),
    },
    "get_budgets": {
        "description": "Your monthly budget per category as set in Sprout.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().budgets_rows(),
    },
    "get_challenges": {
        "description": "This week's three spending challenges with progress (value vs target) and status.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().challenges_rows(),
    },
    "get_goals": {
        "description": "Savings goals: target, saved so far, due date, and what to save per month to reach it.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().goals_rows(),
    },
    "get_wallet": {
        "description": "Cash wallet: balance, cash withdrawn and cash spent this month, and cash not yet logged.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().wallet_rows(),
    },
    "get_advice": {
        "description": "Sprout's spending tips for this week (where to improve), each with an estimated monthly saving.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().advice_rows(),
    },
    "get_budget_suggestions": {
        "description": "Budget changes Sprout suggests from the last 12 weeks of real spending.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().suggestions_rows(),
    },
    "get_subscriptions": {
        "description": "Subscriptions and contracts: stores paid about the same amount every month.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().recurring_rows(),
    },
    "get_weekly": {
        "description": "Spending per Monday-to-Sunday week against the weekly budget, including the current week so far.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "fn": lambda a: ex().weekly_rows(),
    },
}


def send(msg: dict) -> None:
    sys.stdout.write(json.dumps(msg, ensure_ascii=False, default=str) + "\n")
    sys.stdout.flush()


def handle(req: dict) -> dict | None:
    method, rid = req.get("method"), req.get("id")
    if rid is None:  # notification (e.g. notifications/initialized): no reply
        return None
    if method == "initialize":
        client = (req.get("params") or {}).get("protocolVersion") or PROTOCOL
        return {"jsonrpc": "2.0", "id": rid, "result": {
            "protocolVersion": client,
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": "sprout", "title": "Sprout", "version": "1.0.0"},
            "instructions": "Read-only access to the user's Sprout budget: balance, transactions, budgets, weekly challenges."}}
    if method == "ping":
        return {"jsonrpc": "2.0", "id": rid, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": rid, "result": {"tools": [
            {"name": n, "title": n.replace("_", " ").capitalize(), "description": t["description"],
             "inputSchema": t["inputSchema"], "annotations": READ_ONLY} for n, t in TOOLS.items()]}}
    if method == "tools/call":
        p = req.get("params") or {}
        tool = TOOLS.get(p.get("name"))
        if not tool:
            return {"jsonrpc": "2.0", "id": rid, "error": {"code": -32602, "message": f"Unknown tool {p.get('name')}"}}
        try:
            rows = tool["fn"](p.get("arguments") or {})
            payload = {"rows": rows}
            return {"jsonrpc": "2.0", "id": rid, "result": {
                "content": [{"type": "text", "text": json.dumps(payload, ensure_ascii=False, default=str)}],
                "structuredContent": payload}}
        except Exception as e:
            if type(e).__name__ != "EngineDown":  # a real bug: log it, but keep the connector alive
                traceback.print_exc(file=sys.stderr)
            msg = str(e) if type(e).__name__ == "EngineDown" else f"Sprout error: {e}"
            return {"jsonrpc": "2.0", "id": rid, "result": {"isError": True, "content": [{"type": "text", "text": msg}]}}
    return {"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": f"Method not found: {method}"}}


def main() -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}})
            continue
        reqs = req if isinstance(req, list) else [req]
        for r in reqs:
            out = handle(r)
            if out is not None:
                send(out)


if __name__ == "__main__":
    main()
