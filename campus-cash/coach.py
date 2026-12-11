"""Optional: Claude writes a short personal summary for each weekly report.

Needs ANTHROPIC_API_KEY in .env (or an `ant auth login` profile). Without it the
rule-based advice in insights.py still works; only this written summary is skipped.
"""
from __future__ import annotations

import json

import db

MODEL = "claude-opus-5-5"

SYSTEM = """You are a friendly, practical money coach for a university student living in Germany.
Amounts are in euros. You'll get one week's spending report as JSON: totals, budget, categories,
the stores they bought from, and rule-based tips already shown to them.

Write a short weekly note (120-200 words) in plain English:
- Open with one sentence on how the week went versus their budget and the previous weeks.
- Name the 2-3 stores or habits that mattered most, with euro amounts, and one concrete change for next week for each.
- If they did well, say so plainly and suggest moving the surplus to a savings goal.
- End with one cheap way to have fun next week (German student life: the university cafeteria, the semester ticket, free uni events, parks and late-night shops are fine to mention).
Write everything in English. Use English terms, not German ones (say "emergency fund", not "Notgroschen").
Don't repeat the rule-based tips word for word; build on them. No headings, no bold, short paragraphs or a few "- " bullets.
Never recommend specific stocks, ETFs, funds, crypto or other securities, and don't give personalized investment advice.
General concepts like an emergency fund, an instant-access savings account or the idea of a monthly savings plan are fine."""


def available() -> bool:
    try:
        import anthropic  # noqa: F401
        return True
    except ImportError:
        return False


def write_for_week(week: str) -> str:
    import anthropic
    row = db.one("SELECT data FROM reports WHERE week=?", (week,))
    if not row:
        raise ValueError("No report for that week yet.")
    data = json.loads(row["data"])
    goals = db.query("SELECT name, target, saved, due FROM goals")
    payload = {"report": data, "savings_goals": goals}

    client = anthropic.Anthropic()
    try:
        resp = client.beta.messages.create(
            model=MODEL,
            max_tokens=16000,
            system=SYSTEM,
            output_config={"effort": "medium"},
            betas=["server-side-fallback-2026-07-01"],
            fallbacks="default",
            messages=[{"role": "user", "content": "Here is this week's report:\n\n" + json.dumps(payload, ensure_ascii=False)}],
        )
    except anthropic.AuthenticationError:
        raise RuntimeError("Claude isn't set up. Add ANTHROPIC_API_KEY to your .env file and restart.")
    except anthropic.RateLimitError:
        raise RuntimeError("Claude is rate-limited right now. Try again in a minute.")
    except anthropic.APIStatusError as e:
        raise RuntimeError(f"Claude returned an error ({e.status_code}): {e.message}")
    except anthropic.APIConnectionError:
        raise RuntimeError("Couldn't reach Claude. Check your internet connection.")

    if resp.stop_reason == "refusal":
        raise RuntimeError("Claude declined to write this summary. The rule-based tips are still above.")
    text = "".join(b.text for b in resp.content if b.type == "text").strip()
    if not text:
        raise RuntimeError("Claude returned an empty summary. Try again.")
    with db.tx() as c:
        c.execute("UPDATE reports SET coach=? WHERE week=?", (text, week))
    return text
