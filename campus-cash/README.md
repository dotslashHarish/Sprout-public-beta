# Sprout

A budget app for a student in Germany that runs on your own computer. It pulls transactions from your bank through Plaid (or from a CSV export), tracks spending store by store, writes a report every week, and gives advice based on how you actually spend.

Your data stays in `data/sprout.db` on your machine. The only outside services it talks to are Plaid (for your bank) and, if you turn it on, Claude (for the written weekly note).

## 1. First run (try it with demo data)

```bash
cd campus-cash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python app.py --demo
```

Open http://127.0.0.1:5173. The demo uses 12 weeks of made-up transactions (REWE, Lidl, Mensa, Lieferando, BVG, dm…) kept in a separate `data/demo.db`.

## 2. Connect your bank with Plaid

1. Create a free account at https://dashboard.plaid.com/signup.
2. Under **Developers → Keys**, copy your `client_id` and your **Sandbox** secret.
3. Copy `.env.example` to `.env` and fill in `PLAID_CLIENT_ID` and `PLAID_SECRET`. Keep `PLAID_ENV=sandbox` for now.
4. Start the app without `--demo` (`.venv/bin/python app.py`) and open **Banks & settings → Connect a bank with Plaid**.

In sandbox mode Plaid shows test banks with fake data. Pick a German test bank and use the test login Plaid displays on that screen.

**Your real bank:** switch to `PLAID_ENV=production` with your production secret. Plaid has to approve your account for production access first. Plaid mainly approves companies, so an application for a personal project can take time or be turned down. If that happens, use the CSV import (step 3), which needs no approval.

Once a bank is connected, the app syncs every 6 hours while it's running. **Sync bank** in the header syncs right away.

## 3. Or import a CSV

In your banking app or online banking, open your account's transactions (Umsätze) and export them as CSV. Then drop the file on **Banks & settings → Import a CSV**. The importer reads semicolon files, decimal commas, DD.MM.YYYY dates and German column names (Buchungstag, Verwendungszweck, Begünstigter/Zahlungspflichtiger, Betrag). It skips rows you've already imported, so overlapping exports are fine.

## 4. Optional: weekly note from Claude

Add `ANTHROPIC_API_KEY` to `.env` (from https://console.anthropic.com). After each finished week, Claude reads that week's report and writes a short note. Each note is a single API call to Claude Opus 5.5, billed to your Anthropic account. Set `AUTO_COACH=0` to only write notes when you press the button in a report. Without a key, everything else (reports, advice, budget suggestions) still works.

## What it does

- **Stores:** about 100 German chains are recognized by name (REWE, EDEKA, Aldi, Lidl, Penny, Netto, Kaufland, dm, Rossmann, Lieferando, Wolt, Mensa/Studierendenwerk, DB, BVG/MVG/HVV, Deutschlandticket, Rundfunkbeitrag, Telekom, Vodafone, Zalando, PayPal purchases traced to the real shop…). Small local places keep their own name. If you change a store's category once on the **Stores** tab, every past and future purchase there follows.
- **Weekly reports:** each week runs Monday to Sunday, the German convention. A report is written for every finished week, with totals against your budget and last week, the stores and categories that mattered, your biggest purchase, and any new stores.
- **Advice:** based on your own numbers. It flags delivery orders, coffee runs, full-price supermarkets vs. discounters, Späti visits, rides and scooters, single transit tickets vs. a Deutschlandticket, categories spending too fast this month, and subscriptions. Where it can, it estimates the monthly saving.
- **Adjusting budgets:** the Budget tab compares each limit with what you've spent over the last 12 weeks. It suggests lower limits where you're under (and moving the difference to savings) and realistic stepping stones where you're over. Apply one suggestion or all of them.
- **Goals, investing basics, safe-to-spend per day, weekly allowance.** The investing material is general education, not personalized financial advice.

## Files

| File | What it does |
|---|---|
| `app.py` | Web server and API; background sync and weekly reports |
| `bank.py` | Plaid Link, token exchange, transaction sync |
| `categorize.py` | German store list, store-name cleaning, categories |
| `csv_import.py` | German bank CSV parsing |
| `insights.py` | Weekly reports, advice rules, budget suggestions, subscription detection |
| `coach.py` | Optional Claude-written weekly note |
| `ledger.py`, `db.py` | Storage and totals |
| `static/` | The web interface |

Security: the server only listens on 127.0.0.1, rejects requests addressed to any other host name, and needs a custom header on every change, so other websites can't send it requests. Your Plaid access tokens are stored in the local database. Keep `data/` and `.env` private; both are already in `.gitignore`.

## Enable Banking (recommended in Germany)

Free for your own accounts. Put your Application ID in `.env` as `ENABLEBANKING_APP_ID` and the key file you downloaded at registration in this folder as `enablebanking.pem`. Then open **Banks & settings**, pick your bank and click **Log in at my bank**. After you approve, the browser lands on a page that can't load; copy its address and paste it into Sprout. Access lasts up to 180 days, after which Sprout asks you to log in again. Banks allow a few automatic updates a day, so Sprout syncs every 6 hours.

## Cash

ATM withdrawals don't count as spending. They move money into your **cash wallet** on the Overview. Log cash purchases with the quick-add there (or choose "Paid with: Cash" when adding a transaction), and they count toward your budget like card purchases. Under **Banks & settings → Cash in my wallet right now**, enter what you've counted, and the wallet balance will match from then on. If you withdraw more than you log, the weekly advice tells you how much cash is still unaccounted for.

## Native apps (Mac + iPhone)

The Xcode project is in `apple/`. One codebase builds both apps.

**Sprout for Mac** runs Sprout's engine in the background (bank sync every 6 hours, weekly reports), sits in the menu bar with your balance and a quick cash logger, and can open at login (Settings → "Open Sprout when I log in"). Connect your bank once under **Banks**: the bank login opens inside the app and finishes by itself, no copying addresses. Access lasts up to 180 days.

1. Open `apple/Sprout.xcodeproj` in Xcode.
2. Select the **Sprout** target → Signing & Capabilities → Team: your Apple ID.
3. Choose **My Mac** as the destination and press Run. To keep it, use Product → Archive → Distribute → Copy App, and put Sprout.app in Applications.

**Sprout for iPhone** shows the same numbers by connecting to your Mac, and keeps the last numbers it saw for when you're away.

1. On the iPhone: Settings → Privacy & Security → Developer Mode → on (restart when asked).
2. Plug the iPhone into the Mac, choose it as the destination in Xcode, and press Run.
3. The first time, trust your developer profile on the iPhone: Settings → General → VPN & Device Management.
4. In Sprout on the Mac open **iPhone → Show pairing code**; on the phone pick your Mac and type the code.

With a free Apple ID the iPhone app stops opening after 7 days; plug in and press Run again to renew it. A paid Apple Developer account makes installs last a year.

Away from home, the iPhone can reach your Mac through a VPN such as Tailscale (install it on both and type the Mac's Tailscale address when pairing). Otherwise it shows the numbers from the last time it was home.

## Claude dashboard (live)

`mcp_server.py` is the **sprout** connector: a read-only Model Context Protocol server that gives Claude your balance, transactions, budgets, weekly totals and challenges. It's registered in `~/.claude.json` under `mcpServers.sprout` (a backup of the previous file is at `~/.claude.json.before-sprout`). The Sprout dashboard on claude.ai calls it as `host:sprout`, so it shows live numbers whenever you open it in the Claude desktop app while Sprout is running. Opened in a web browser, the dashboard can't reach your Mac and shows no data.

The Mac app opens at login (turn it off in Sprout → Settings), so the engine is always running and syncs your bank every 6 hours. Bank access itself lasts up to 180 days; Sprout tells you when to log in again.
