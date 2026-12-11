"""Turn messy German bank text into a store name and a category.

German statements look like "REWE Markt GmbH-Zw//Berlin/DE 2026-11-03T18:22 Debitk.12"
or "PayPal Europe S.a.r.l. et Cie S.C.A ... Ihr Einkauf bei Zalando SE". We match known
stores first, then fall back to a cleaned-up payee name so every store still gets its own row.
"""
from __future__ import annotations

import re

CATEGORIES = [
    # id, label, group (needs | wants | save | income)
    ("housing", "Rent & utilities", "needs"),
    ("groceries", "Groceries", "needs"),
    ("drugstore", "Drugstore", "needs"),
    ("transport", "Transport", "needs"),
    ("uni", "Uni & books", "needs"),
    ("health", "Health & insurance", "needs"),
    ("phone", "Phone & internet", "needs"),
    ("dining", "Eating out & delivery", "wants"),
    ("fun", "Going out & fun", "wants"),
    ("shopping", "Shopping", "wants"),
    ("subs", "Subscriptions", "wants"),
    ("other", "Other", "wants"),
    ("savings", "Savings & investing", "save"),
    ("cashout", "Cash to or from wallet", "transfer"),  # ATM withdrawals and cash deposits: money moving, not spending
    ("income", "Income", "income"),
]
CAT_IDS = [c[0] for c in CATEGORIES]
CAT_LABEL = {c[0]: c[1] for c in CATEGORIES}
CAT_GROUP = {c[0]: c[2] for c in CATEGORIES}

DEFAULT_BUDGETS = {
    "housing": 450, "groceries": 200, "drugstore": 25, "transport": 30, "uni": 25, "health": 20,
    "phone": 20, "dining": 90, "fun": 70, "shopping": 50, "subs": 20, "other": 30, "savings": 100,
}

# (store name, pattern, category, kind). Order matters: specific before general
# (Amazon Prime before Amazon, Uber Eats before Uber). kind tags stores the advice engine cares about.
MERCHANTS: list[tuple[str, str, str, str]] = [
    # cash moving between your bank and your wallet (not spending, not income)
    ("Cash deposit", r"einzahlung|bareinzahlung|cash deposit", "cashout", "cash"),
    ("Cash withdrawal", r"geldautomat|bargeldauszahlung|bargeld|\batm\b|auszahlung gaa|cash withdrawal|cashback|\bga\s?nr\b|\bga\b.*auszahlung", "cashout", "cash"),
    # savings / investing
    ("Trade Republic", r"trade republic", "savings", ""),
    ("Scalable Capital", r"scalable", "savings", ""),
    ("Savings plan", r"sparplan|tagesgeld|festgeld|depot|übertrag auf sparkonto|umbuchung.*spar", "savings", ""),
    # income
    ("Student aid (BAföG)", r"baf[öo]g|bundesverwaltungsamt|studienfinanzierung", "income", ""),
    ("Child benefit", r"kindergeld|familienkasse", "income", ""),
    ("Salary", r"\bgehalt\b|\blohn\b|lohn/gehalt|werkstudent|minijob|verg[üu]tung", "income", ""),
    ("Scholarship", r"stipendium|deutschlandstipendium|studienstiftung", "income", ""),
    # housing & utilities
    ("Rent", r"\bmiete\b|mietzahlung|wohnheim|warmmiete|kaltmiete|hausverwaltung|wg[- ]?zimmer", "housing", ""),
    ("Rent deposit", r"kaution|reservierung", "housing", ""),
    ("Student housing", r"studierendenwerk.*(wohn|miete)|studentenwerk.*(wohn|miete)", "housing", ""),
    ("Broadcasting fee", r"rundfunk|beitragsservice|ard zdf", "housing", ""),
    ("Electricity & gas", r"stadtwerke|vattenfall|e\.on|eon energie|enbw|yello|lichtblick|ostrom|tibber|\bswm\b|strom", "housing", ""),
    # phone & internet
    ("Telekom", r"telekom", "phone", ""),
    ("Vodafone", r"vodafone", "phone", ""),
    ("O2", r"\bo2\b|telefonica", "phone", ""),
    ("1&1", r"1&1|1und1", "phone", ""),
    ("congstar", r"congstar", "phone", ""),
    ("Aldi Talk", r"aldi talk", "phone", ""),
    ("freenet", r"freenet|mobilcom|klarmobil|fraenk|winsim|drillisch|lebara|lidl connect", "phone", ""),
    # groceries
    ("REWE", r"\brewe\b", "groceries", "grocery_full"),
    ("EDEKA", r"edeka|marktkauf", "groceries", "grocery_full"),
    ("Kaufland", r"kaufland", "groceries", "grocery_full"),
    ("Aldi", r"\baldi\b", "groceries", "grocery_discount"),
    ("Lidl", r"\blidl\b", "groceries", "grocery_discount"),
    ("Penny", r"\bpenny\b", "groceries", "grocery_discount"),
    ("Netto", r"\bnetto\b", "groceries", "grocery_discount"),
    ("Norma", r"\bnorma\b", "groceries", "grocery_discount"),
    ("Alnatura", r"alnatura|denns|bio company|basic bio", "groceries", "grocery_full"),
    ("Globus", r"\bglobus\b|tegut|\bhit\b markt|nah ?& ?gut", "groceries", "grocery_full"),
    ("Flink", r"\bflink\b|getir|knuspr|picnic", "groceries", "grocery_delivery"),
    ("Late-night shop", r"sp[äa]ti|kiosk", "groceries", "kiosk"),
    # drugstore
    ("dm", r"\bdm\b|dm[- ]drogerie|dm fil", "drugstore", ""),
    ("Rossmann", r"rossmann", "drugstore", ""),
    ("Müller", r"m[üu]ller drogerie|\bmueller\b|drogerie m[üu]ller", "drugstore", ""),
    # dining & delivery
    ("Lieferando", r"lieferando|takeaway\.com|just eat", "dining", "delivery"),
    ("Wolt", r"\bwolt\b", "dining", "delivery"),
    ("Uber Eats", r"uber ?eats", "dining", "delivery"),
    ("University cafeteria", r"\bmensa\b|cafeteria|studierendenwerk|studentenwerk", "dining", "mensa"),
    ("Starbucks", r"starbucks", "dining", "coffee"),
    ("Coffee Fellows", r"coffee fellows|einstein kaffee|balzac|espresso house|tchibo", "dining", "coffee"),
    ("Café", r"\bcaf[eé]\b|kaffee|coffee|espresso", "dining", "coffee"),
    ("Bakery", r"backwerk|kamps|ditsch|\bb[äa]ckerei\b|wiener feinb[äa]cker|bäckerei|baecker", "dining", "bakery"),
    ("McDonald's", r"mc ?donald", "dining", "fastfood"),
    ("Burger King", r"burger king", "dining", "fastfood"),
    ("KFC", r"\bkfc\b", "dining", "fastfood"),
    ("Subway", r"\bsubway\b", "dining", "fastfood"),
    ("Kebab shop", r"d[öo]ner|kebab|imbiss", "dining", "fastfood"),
    ("Vapiano", r"vapiano|l'osteria|losteria|dean ?& ?david|hans im gl[üu]ck|block house", "dining", "restaurant"),
    ("Restaurant", r"restaurant|ristorante|pizzeria|trattoria|sushi|gastst[äa]tte|brauhaus", "dining", "restaurant"),
    # transport
    ("Germany Ticket", r"deutschlandticket|d-ticket|deutschland-ticket", "transport", "dticket"),
    ("Deutsche Bahn", r"\bdb\b|db vertrieb|db fernverkehr|deutsche bahn|bahn\.de", "transport", "single_ticket"),
    ("Local transit", r"\bbvg\b|\bmvg\b|\bmvv\b|\bhvv\b|\bkvb\b|\bvbb\b|\brmv\b|\bvrr\b|\bvvs\b|\bkvv\b|\bvgn\b|üstra|rheinbahn|nahverkehr", "transport", "single_ticket"),
    ("FlixBus", r"flixbus|flixtrain|flixmobility", "transport", ""),
    ("E-scooter", r"\btier\b|\blime\b|\bbolt\b|\bvoi\b|dott", "transport", "scooter"),
    ("Uber", r"\buber\b|freenow|free now", "transport", "taxi"),
    ("Fuel", r"\baral\b|\bshell\b|\besso\b|\bjet\b|totalenergies|\bavia\b|tankstelle", "transport", ""),
    # uni
    ("Semester fee", r"semesterbeitrag|r[üu]ckmeldung|studierendensekretariat|universit[äa]t|hochschule", "uni", ""),
    ("Bookstore", r"thalia|hugendubel|buchhandlung|lehmanns|copyshop|copy ?shop", "uni", ""),
    # health
    ("Health insurance", r"\btk\b|techniker krankenkasse|\baok\b|barmer|\bdak\b|krankenkasse|ikk", "health", ""),
    ("Pharmacy", r"apotheke|docmorris|shop apotheke", "health", ""),
    ("McFit", r"mcfit", "health", ""),
    ("FitX", r"fitx", "health", ""),
    ("Urban Sports Club", r"urban sports", "health", ""),
    ("University sports", r"unisport|hochschulsport|zentraleinrichtung.*sport", "health", ""),
    ("Gym", r"clever fit|john reed|fitness|\bgym\b", "health", ""),
    # subscriptions (before Amazon)
    ("Spotify", r"spotify", "subs", "sub"),
    ("Netflix", r"netflix", "subs", "sub"),
    ("Disney+", r"disney", "subs", "sub"),
    ("Amazon Prime", r"prime video|amazon prime|primevideo", "subs", "sub"),
    ("Apple", r"apple\.com|itunes|icloud", "subs", "sub"),
    ("Google", r"google (one|play|storage)|youtube", "subs", "sub"),
    ("ChatGPT / Claude", r"openai|chatgpt|anthropic|claude\.ai", "subs", "sub"),
    ("DAZN", r"dazn|sky deutschland|wow tv", "subs", "sub"),
    ("Audible", r"audible|kindle unlimited", "subs", "sub"),
    # fun
    ("Cinema", r"cinemaxx|cineplex|\buci\b|kino|cinestar|yorck", "fun", ""),
    ("Tickets", r"eventim|ticketmaster|reservix|tixforgigs|resident advisor", "fun", ""),
    ("Gaming", r"steam|playstation|xbox|nintendo|epic games", "fun", ""),
    ("Bar & club", r"\bbar\b|kneipe|club|biergarten|cocktail|\bpub\b", "fun", ""),
    # shopping
    ("Amazon", r"amazon|amzn", "shopping", ""),
    ("Zalando", r"zalando", "shopping", ""),
    ("H&M", r"h ?& ?m\b|hennes", "shopping", ""),
    ("Primark", r"primark", "shopping", ""),
    ("About You", r"about ?you", "shopping", ""),
    ("MediaMarkt", r"media ?markt|saturn", "shopping", ""),
    ("IKEA", r"ikea", "shopping", ""),
    ("Decathlon", r"decathlon", "shopping", ""),
    ("TK Maxx", r"tk ?maxx", "shopping", ""),
    ("Apple Store", r"apple store|apple retail", "shopping", ""),
    ("Woolworth", r"woolworth", "shopping", ""),
    ("Action", r"\baction\b|\btedi\b", "shopping", ""),
    ("Otto", r"\botto\b", "shopping", ""),
    ("Vinted", r"vinted|kleinanzeigen", "shopping", ""),
    ("SHEIN / Temu", r"shein|temu", "shopping", ""),
]
_COMPILED = [(name, re.compile(pat, re.I), cat, kind) for name, pat, cat, kind in MERCHANTS]
KIND_OF = {name: kind for name, _, _, kind in MERCHANTS}
CAT_OF_KNOWN = {name: cat for name, _, cat, _ in MERCHANTS}

# Plaid's personal_finance_category.primary → ours, used only when no store matched.
PLAID_PFC = {
    "INCOME": "income", "TRANSFER_IN": "income", "FOOD_AND_DRINK": "dining", "GENERAL_MERCHANDISE": "shopping",
    "RENT_AND_UTILITIES": "housing", "TRANSPORTATION": "transport", "TRAVEL": "transport", "MEDICAL": "health",
    "PERSONAL_CARE": "drugstore", "ENTERTAINMENT": "fun", "GENERAL_SERVICES": "other", "LOAN_PAYMENTS": "other",
    "BANK_FEES": "other", "HOME_IMPROVEMENT": "shopping", "GOVERNMENT_AND_NON_PROFIT": "other", "TRANSFER_OUT": "other",
}

_LEGAL = re.compile(r"\b(gmbh|ag|se|kg|ohg|ug|e\.?k\.?|co\.?|sagt danke|s\.?a\.?r\.?l\.?|ltd|inc|b\.?v\.?|zw|fil(iale)?|mbh|haftungsbeschr[äa]nkt)\b\.?", re.I)
_NOISE = re.compile(r"(\d{2,}[\d./:T-]*|//.*$|/de\b|debitk.*$|kartenzahlung|lastschrift|sepa|ec[- ]?karte|girocard|visa|mastercard|einkauf|vom|datum|uhr|ref\.?|end-to-end.*$|mandat.*$|glaeubiger.*$|gläubiger.*$)", re.I)


def clean_payee(text: str) -> str:
    """Best-effort store name for stores we don't know: 'Pizzeria Da Mario GmbH//Köln/DE 12.11' -> 'Pizzeria Da Mario'."""
    s = _NOISE.sub(" ", text)
    s = _LEGAL.sub(" ", s)
    s = re.sub(r"[^\wäöüÄÖÜß&+' -]", " ", s)
    s = re.sub(r"\s+", " ", s).strip(" -&")
    words = s.split()[:4]
    if not words:
        return "Unknown"
    name = " ".join(words)
    return name.title() if name.isupper() or name.islower() else name


def _paypal_target(text: str) -> str | None:
    m = re.search(r"(?:ihr einkauf bei|einkauf bei|purchase at|bei)\s+([^,./]+)", text, re.I)
    return m.group(1).strip() if m else None


# Patterns that describe a kind of place rather than one chain: the store keeps its own
# name ("Pizzeria Da Mario"), only the category and habit tag come from the pattern.
GENERIC = {"Café", "Bakery", "Kebab shop", "Restaurant", "Bar & club", "Cinema", "Pharmacy", "Gym", "Bookstore", "Late-night shop", "Tickets"}


CARD_PREFIX = re.compile(r"^\s*(abrechnung karte|kartenzahlung|kartenumsatz|ec[- ]?karte|girocard|debitkarte)\b[\s:/-]*", re.I)


def _strip_card(s: str | None) -> str | None:
    """'ABRECHNUNG KARTE APPLE STORE R123//BERLIN/DE ...' -> 'APPLE STORE R123'. Other text is left alone."""
    if not s or not CARD_PREFIX.match(s):
        return s
    rest = CARD_PREFIX.sub("", s).split("//")[0].strip()
    return rest or None


def _text(raw: str, merchant_hint: str | None) -> str:
    raw, merchant_hint = _strip_card(raw), _strip_card(merchant_hint)
    text = " ".join(x for x in (merchant_hint, raw) if x)
    if re.search(r"paypal", text, re.I):
        target = _paypal_target(raw or "")
        if target:
            return target
    return text


def _match(text: str, amount: float):
    for name, pat, cat, kind in _COMPILED:
        if pat.search(text):
            if cat == "income" and amount < 0:
                continue
            return name, cat, kind
    return None


def kind_of(raw: str, amount: float = -1) -> str:
    """Habit tag (delivery, coffee, grocery_discount...) used by the advice rules."""
    m = _match(_text(raw, None), amount)
    return m[2] if m else ""


def identify(raw: str, amount: float, merchant_hint: str | None = None, plaid_pfc: str | None = None) -> tuple[str, str]:
    """Return (store name, category) for one transaction."""
    merchant_hint = _strip_card(merchant_hint)
    text = _text(raw, merchant_hint)
    m = _match(text, amount)
    if m:
        name, cat, _ = m
        if name in GENERIC:
            own = clean_payee(merchant_hint or text)
            return (own if own != "Unknown" else name), cat
        # A refund from a store keeps the store's category, so it offsets spending there.
        return name, cat
    store = clean_payee(merchant_hint) if merchant_hint else clean_payee(text)
    if plaid_pfc and plaid_pfc in PLAID_PFC:
        cat = PLAID_PFC[plaid_pfc]
        if cat == "income" and amount < 0:
            cat = "other"
        return store, cat
    return store, ("income" if amount > 0 else "other")
