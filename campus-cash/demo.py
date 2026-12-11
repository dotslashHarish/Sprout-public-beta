"""Made-up German student data for trying the app without a bank. Only used with --demo."""
from __future__ import annotations

import random
import uuid
from datetime import date, timedelta

import db
import ledger


def seed(weeks: int = 12) -> None:
    rnd = random.Random(42)
    today = date.today()
    start = today - timedelta(weeks=weeks)
    d = start
    while d <= today:
        def add(raw, amt, payee=None):
            ledger.add(d.isoformat(), round(amt, 2), raw, "demo", merchant_hint=payee, tx_id=uuid.uuid4().hex)

        if d.day == 1:
            add("Hausverwaltung Schmidt Miete WG-Zimmer", -420, "Hausverwaltung Schmidt")
            add("Studierendenwerk BAföG Bundesverwaltungsamt", 610)
            add("Familienkasse Kindergeld", 255)
            add("Trade Republic Sparplan", -50)
        if d.day == 3:
            add("Vodafone GmbH Mobilfunk", -14.99)
            add("Spotify AB Premium Student", -5.99)
            add("Netflix.com", -8.99)
        if d.day == 15:
            add("Rundfunkbeitrag ARD ZDF Beitragsservice", -18.36)
            add("Stadtwerke Strom Abschlag", -34)
            add("Lohn/Gehalt Werkstudent Musterfirma GmbH", 520)
        if d.day == 20:
            add("McFit GmbH Mitgliedsbeitrag", -24.90)
        wd = d.weekday()
        if wd in (0, 3) or rnd.random() < 0.15:
            store = rnd.choice(["REWE Markt GmbH-Zw//Berlin/DE", "EDEKA Center", "Lidl Dienstleistung GmbH", "ALDI SUED", "Penny Markt"])
            add(f"{store} Debitk.12 {d:%d.%m}", -rnd.uniform(9, 38))
        if wd < 5 and rnd.random() < 0.55:
            add("Studierendenwerk Mensa Kartenaufladung", -rnd.choice([3.2, 3.9, 4.5]))
        if rnd.random() < 0.35:
            add(rnd.choice(["Starbucks Coffee", "Coffee Fellows", "Backwerk"]), -rnd.uniform(2.8, 5.6))
        if wd in (4, 5) and rnd.random() < 0.6:
            add(rnd.choice(["Lieferando.de", "Wolt Enterprises", "Uber Eats"]), -rnd.uniform(14, 29))
        if wd in (4, 5) and rnd.random() < 0.4:
            add(rnd.choice(["Bar Freiheit", "Club Tresor Eintritt", "Späti am Eck", "Kino CinemaxX"]), -rnd.uniform(6, 22))
        if rnd.random() < 0.18:
            add(rnd.choice(["BVG Einzelfahrschein", "DB Vertrieb GmbH", "TIER Mobility", "Bolt Operations"]), -rnd.uniform(3.2, 12))
        if rnd.random() < 0.12:
            add(rnd.choice(["dm-drogerie markt", "Rossmann", "Amazon EU S.a.r.l.", "PayPal Europe Ihr Einkauf bei Zalando SE", "Primark"]),
                -rnd.uniform(6, 45))
        if rnd.random() < 0.03:
            add("Thalia Buchhandlung", -rnd.uniform(12, 30))
        if wd == 5 and d.isocalendar()[1] % 2 == 0:
            add("Geldautomat Sparkasse Bargeldauszahlung", -50)
        if rnd.random() < 0.2:  # cash purchases logged by hand
            what = rnd.choice(["Kebab at Mustafa's", "Late-night shop drinks", "Flea market", "Bakery", "Cafeteria lunch"])
            ledger.add(d.isoformat(), -round(rnd.uniform(3, 12), 2), what, "cash", merchant_hint=what, tx_id=uuid.uuid4().hex)
        d += timedelta(days=1)
    with db.tx() as c:
        c.execute("INSERT OR IGNORE INTO goals(id,name,target,saved,due) VALUES(?,?,?,?,?)",
                  (uuid.uuid4().hex, "Emergency fund", 1000, 380, None))
        c.execute("INSERT OR IGNORE INTO goals(id,name,target,saved,due) VALUES(?,?,?,?,?)",
                  (uuid.uuid4().hex, "Summer trip", 700, 150, f"{today.year + 1}-06-15"))
