"""CSV import for when Plaid can't reach a bank. Handles German exports
(Sparkasse, Volksbank, DKB, ING, comdirect, N26, Commerzbank, Postbank...):
semicolon separators, decimal commas, DD.MM.YYYY dates, and German column names.
"""
from __future__ import annotations

import csv
import io
import re
from datetime import datetime

import ledger
from categorize import identify, CAT_LABEL

DATE_COLS = [r"^buchungstag$", r"^buchung$", r"^buchungsdatum$", r"^datum$", r"^date$", r"booking date", r"^wertstellung", r"^valuta", r"date"]
PAYEE_COLS = [r"beg[üu]nstigter|zahlungspflichtiger|auftraggeber|empf[äa]nger|^payee$|^partner name$|^name$|counterparty|merchant"]
TEXT_COLS = [r"verwendungszweck", r"payment reference", r"^beschreibung$|^description$", r"details|memo", r"^buchungstext$", r"^vorgang|^umsatzart"]
AMOUNT_COLS = [r"^betrag|^amount|^umsatz|betrag \(eur\)|amount \(eur\)"]
DEBIT_COLS = [r"^soll|^debit|^ausgang|^lastschrift"]
CREDIT_COLS = [r"^haben|^credit|^eingang|^gutschrift"]


def _decode(raw: bytes) -> str:
    for enc in ("utf-8-sig", "cp1252", "latin-1"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    return raw.decode("utf-8", errors="replace")


def _find(header: list[str], patterns: list[str], skip: set[int] = frozenset()) -> int:
    for pat in patterns:
        for i, h in enumerate(header):
            if i not in skip and re.search(pat, h):
                return i
    return -1


def parse_date(s: str) -> str | None:
    s = (s or "").strip()
    for fmt in ("%d.%m.%Y", "%d.%m.%y", "%Y-%m-%d", "%d/%m/%Y", "%m/%d/%Y", "%d-%m-%Y"):
        try:
            return datetime.strptime(s[:10] if fmt == "%Y-%m-%d" else s, fmt).date().isoformat()
        except ValueError:
            continue
    return None


def parse_amount(s: str) -> float | None:
    """'-1.234,56' → -1234.56 ; '1,234.56' → 1234.56 ; '12,50 €' → 12.5"""
    s = (s or "").strip().replace("€", "").replace("EUR", "").replace(" ", "").replace(" ", "")
    if not s:
        return None
    neg = s.startswith("-") or s.endswith("-") or (s.startswith("(") and s.endswith(")"))
    s = s.strip("-+()")
    if "," in s and "." in s:
        s = s.replace(".", "").replace(",", ".") if s.rfind(",") > s.rfind(".") else s.replace(",", "")
    elif "," in s:
        s = s.replace(",", ".")
    try:
        v = float(s)
    except ValueError:
        return None
    return -v if neg else v


WISE_CAT = {"groceries": "groceries", "shopping": "shopping", "personal care": "drugstore", "eating out": "dining",
            "transport": "transport", "bills": "other", "cash": "cashout", "money added": "income", "general": "other", "expenses": "other"}


def _read_wise(rows: list[list[str]]) -> dict:
    """Wise "transaction-history.csv": one row per payment, with Direction, Status and Wise's own category."""
    h = [c.strip().lower() for c in rows[0]]
    col = lambda name: h.index(name)
    out = []
    for r in rows[1:]:
        if len(r) < len(h) or r[col("status")].strip().upper() != "COMPLETED":
            continue  # refunded, cancelled or pending
        d = r[col("created on")][:10]
        name = r[col("target name")].strip()
        cat = WISE_CAT.get(r[col("category")].strip().lower(), "other")
        src_cur, tgt_cur = r[col("source currency")], r[col("target currency")]
        src_amt = parse_amount(r[col("source amount (after fees)")]) or 0
        tgt_amt = parse_amount(r[col("target amount (after fees)")]) or 0
        fee = parse_amount(r[col("source fee amount")]) or 0
        tid = "wise:" + r[col("id")].strip()
        ref = r[col("reference")].strip()
        if r[col("direction")].strip().upper() == "IN":
            amt = tgt_amt if tgt_cur == "EUR" else 0
            if amt:
                out.append({"date": d, "amount": round(amt, 2), "raw": "Money added to Wise", "payee": None, "id": tid, "fallback": "income"})
            continue
        amt = src_amt if src_cur == "EUR" else (tgt_amt if tgt_cur == "EUR" else 0)
        if not amt:
            continue
        if cat == "cashout":
            out.append({"date": d, "amount": -round(amt, 2), "raw": f"Cash withdrawal {name}", "payee": None, "id": tid, "fallback": "cashout"})
        else:
            out.append({"date": d, "amount": -round(amt, 2), "raw": " ".join(x for x in (name, ref) if x), "payee": name, "id": tid, "fallback": cat})
        if fee and src_cur == "EUR":
            out.append({"date": d, "amount": -round(fee, 2), "raw": "Wise fee", "payee": None, "id": tid + ":fee", "fallback": "other"})
    return {"rows": out} if out else {"error": "No completed transactions in this Wise export."}


def read(raw: bytes) -> dict:
    text = _decode(raw)
    first = next(csv.reader(io.StringIO(text)), [])
    if {"direction", "target name", "status"} <= {c.strip().lower() for c in first}:
        return _read_wise([r for r in csv.reader(io.StringIO(text)) if any(c.strip() for c in r)])
    lines = text.splitlines()
    sample = "\n".join(lines[:40])
    delim = ";" if sample.count(";") > sample.count(",") else ("\t" if sample.count("\t") > sample.count(",") else ",")
    rows = [r for r in csv.reader(io.StringIO(text), delimiter=delim) if any(c.strip() for c in r)]
    hi = next((i for i, r in enumerate(rows[:40]) if any(re.search(r"buchung|datum|date|valuta", c, re.I) for c in r)
               and len(r) >= 3), -1)
    if hi < 0:
        return {"error": "Couldn't find a header row with a date column. Is this a transactions export?"}
    header = [c.strip().lower() for c in rows[hi]]
    di = _find(header, DATE_COLS)
    pi = _find(header, PAYEE_COLS, {di})
    ti = _find(header, TEXT_COLS, {di, pi})
    ai = _find(header, AMOUNT_COLS, {di})
    dbi, cri = _find(header, DEBIT_COLS, {di}), _find(header, CREDIT_COLS, {di})
    if di < 0 or (pi < 0 and ti < 0) or (ai < 0 and dbi < 0 and cri < 0):
        return {"error": "Found a header row but couldn't match the date, payee and amount columns.", "header": rows[hi]}
    out = []
    for r in rows[hi + 1:]:
        if len(r) <= max(di, pi, ti, ai):
            continue
        d = parse_date(r[di])
        if not d:
            continue
        if ai >= 0:
            amt = parse_amount(r[ai])
        else:
            deb = parse_amount(r[dbi]) if dbi >= 0 and dbi < len(r) else None
            cre = parse_amount(r[cri]) if cri >= 0 and cri < len(r) else None
            amt = (abs(cre) if cre else 0) - (abs(deb) if deb else 0)
        if not amt:
            continue
        payee = r[pi].strip() if pi >= 0 else ""
        purpose = r[ti].strip() if ti >= 0 else ""
        raw_name = re.sub(r"\s+", " ", f"{payee} {purpose}".strip()) or "Transaction"
        out.append({"date": d, "amount": round(amt, 2), "raw": raw_name, "payee": payee or None})
    if not out:
        return {"error": "No transactions found below the header row."}
    return {"rows": out}


def preview(raw: bytes) -> dict:
    res = read(raw)
    if "error" in res:
        return res
    rows = res["rows"]
    dates = sorted(r["date"] for r in rows)
    sample = []
    for r in rows[:8]:
        store, cat = identify(r["raw"], r["amount"], r["payee"])
        sample.append({**r, "merchant": store, "category": CAT_LABEL.get(cat, cat)})
    return {"count": len(rows), "from": dates[0], "to": dates[-1], "sample": sample}


def commit(raw: bytes) -> dict:
    res = read(raw)
    if "error" in res:
        return res
    added = skipped = 0
    import db
    wallet_set = db.get_setting("cash_baseline") is not None
    w, s, rc = ledger._cash_totals()
    wallet_before = float(db.get_setting("cash_baseline", 0) or 0) + w + rc - s
    for r in res["rows"]:
        if ledger.add(r["date"], r["amount"], r["raw"], "csv", merchant_hint=r["payee"] if _looks_like_store(r["payee"]) else None,
                      tx_id=r.get("id"), fallback=r.get("fallback")):
            added += 1
        else:
            skipped += 1
    if added and wallet_set:
        ledger.set_cash_on_hand(wallet_before)  # past ATM withdrawals don't change the cash you counted
    return {"added": added, "skipped": skipped, "last_date": max(r["date"] for r in res["rows"])}


def _looks_like_store(payee: str | None) -> bool:
    # Use the payee column as the store name unless it's empty or a payment processor.
    return bool(payee) and not re.search(r"paypal|klarna|sumup|adyen|stripe|visa|mastercard", payee, re.I)
