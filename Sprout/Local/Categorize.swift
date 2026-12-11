import Foundation

/// Turns messy German bank text into a store name and a category. A port of categorize.py:
/// known stores first, then a cleaned-up payee name so every store still gets its own row.
enum Categorize {
    /// Sprout's own categories. `categories` adds yours (CustomCategories.swift).
    static let base: [(id: String, label: String, group: String)] = [
        ("housing", "Rent & utilities", "needs"),
        ("groceries", "Groceries", "needs"),
        ("drugstore", "Drugstore", "needs"),
        ("transport", "Transport", "needs"),
        ("uni", "Uni & books", "needs"),
        ("insurance", "Insurance", "needs"),
        ("health", "Health & pharmacy", "needs"),
        ("phone", "Phone & internet", "needs"),
        ("dining", "Eating out & delivery", "wants"),
        ("fun", "Going out & fun", "wants"),
        ("shopping", "Shopping", "wants"),
        ("subs", "Subscriptions", "wants"),
        ("other", "Other", "wants"),
        ("pending", "Pending", "wants"),  // not booked by the bank yet; set by Sprout, never picked by hand
        ("savings", "Savings & investing", "save"),
        ("cashout", "Cash to or from wallet", "transfer"),  // ATM withdrawals and deposits: money moving, not spending
        ("friends", "Friends (paying back)", "transfer"),  // money to or from friends for shared costs: already counted where it was spent
        ("income", "Income", "income"),
    ]

    static let defaultBudgets: [String: Double] = [
        "housing": 450, "groceries": 200, "drugstore": 25, "transport": 30, "uni": 25, "insurance": 150, "health": 20,
        "phone": 20, "dining": 90, "fun": 70, "shopping": 50, "subs": 20, "other": 30, "savings": 100,
    ]

    // (store name, pattern, category, kind). Order matters: specific before general.
    // kind tags stores the advice engine cares about.
    static let merchants: [(String, String, String, String)] = [
        ("Cash deposit", #"einzahlung|bareinzahlung|cash deposit"#, "cashout", "cash"),
        ("Cash withdrawal", #"geldautomat|bargeldauszahlung|bargeld|\batm\b|auszahlung gaa|cash withdrawal|cashback|\bga\s?nr\b|\bga\b.*auszahlung"#, "cashout", "cash"),
        ("Trade Republic", #"trade republic"#, "savings", ""),
        ("Scalable Capital", #"scalable"#, "savings", ""),
        ("Savings plan", #"sparplan|tagesgeld|festgeld|depot|übertrag auf sparkonto|umbuchung.*spar"#, "savings", ""),
        ("Student aid (BAföG)", #"baf[öo]g|bundesverwaltungsamt|studienfinanzierung"#, "income", ""),
        ("Child benefit", #"kindergeld|familienkasse"#, "income", ""),
        ("Salary", #"\bgehalt\b|\blohn\b|lohn/gehalt|werkstudent|minijob|verg[üu]tung"#, "income", ""),
        ("Scholarship", #"stipendium|deutschlandstipendium|studienstiftung"#, "income", ""),
        ("Rent", #"\bmiete\b|\brent\b|mietzahlung|wohnheim|warmmiete|kaltmiete|hausverwaltung|wg[- ]?zimmer"#, "housing", ""),
        ("Rent deposit", #"kaution|reservierung"#, "housing", ""),
        ("Student housing", #"studierendenwerk.*(wohn|miete)|studentenwerk.*(wohn|miete)"#, "housing", ""),
        ("Broadcasting fee", #"rundfunk|beitragsservice|ard zdf"#, "housing", ""),
        ("Electricity & gas", #"stadtwerke|vattenfall|e\.on|eon energie|enbw|yello|lichtblick|ostrom|tibber|\bswm\b|strom"#, "housing", ""),
        ("Telekom", #"telekom"#, "phone", ""),
        ("Vodafone", #"vodafone"#, "phone", ""),
        ("O2", #"\bo2\b|telefonica"#, "phone", ""),
        ("1&1", #"1&1|1und1"#, "phone", ""),
        ("congstar", #"congstar"#, "phone", ""),
        ("Aldi Talk", #"aldi talk"#, "phone", ""),
        ("freenet", #"freenet|mobilcom|klarmobil|fraenk|winsim|drillisch|lebara|lidl connect"#, "phone", ""),
        ("REWE", #"\brewe\b"#, "groceries", "grocery_full"),
        ("EDEKA", #"edeka|marktkauf"#, "groceries", "grocery_full"),
        ("Kaufland", #"kaufland"#, "groceries", "grocery_full"),
        ("Aldi", #"\baldi\b"#, "groceries", "grocery_discount"),
        ("Lidl", #"\blidl\b"#, "groceries", "grocery_discount"),
        ("Penny", #"\bpenny\b"#, "groceries", "grocery_discount"),
        ("Netto", #"\bnetto\b"#, "groceries", "grocery_discount"),
        ("Norma", #"\bnorma\b"#, "groceries", "grocery_discount"),
        ("Alnatura", #"alnatura|denns|bio company|basic bio"#, "groceries", "grocery_full"),
        ("Globus", #"\bglobus\b|tegut|\bhit\b markt|nah ?& ?gut"#, "groceries", "grocery_full"),
        ("Flink", #"\bflink\b|getir|knuspr|picnic"#, "groceries", "grocery_delivery"),
        ("Late-night shop", #"sp[äa]ti|kiosk"#, "groceries", "kiosk"),
        ("dm", #"\bdm\b|dm[- ]drogerie|dm fil"#, "drugstore", ""),
        ("Rossmann", #"rossmann"#, "drugstore", ""),
        ("Müller", #"m[üu]ller drogerie|\bmueller\b|drogerie m[üu]ller"#, "drugstore", ""),
        ("Lieferando", #"lieferando|takeaway\.com|just eat"#, "dining", "delivery"),
        ("Wolt", #"\bwolt\b"#, "dining", "delivery"),
        ("Uber Eats", #"uber ?eats"#, "dining", "delivery"),
        ("University cafeteria", #"\bmensa\b|cafeteria|studierendenwerk|studentenwerk"#, "dining", "mensa"),
        ("Starbucks", #"starbucks"#, "dining", "coffee"),
        ("Coffee Fellows", #"coffee fellows|einstein kaffee|balzac|espresso house|tchibo"#, "dining", "coffee"),
        ("Café", #"\bcaf[eé]\b|kaffee|coffee|espresso"#, "dining", "coffee"),
        ("Bakery", #"backwerk|kamps|ditsch|\bb[äa]ckerei\b|wiener feinb[äa]cker|bäckerei|baecker"#, "dining", "bakery"),
        ("McDonald's", #"mc ?donald"#, "dining", "fastfood"),
        ("Burger King", #"burger king"#, "dining", "fastfood"),
        ("KFC", #"\bkfc\b"#, "dining", "fastfood"),
        ("Subway", #"\bsubway\b"#, "dining", "fastfood"),
        ("Kebab shop", #"d[öo]ner|kebab|imbiss"#, "dining", "fastfood"),
        ("Vapiano", #"vapiano|l'osteria|losteria|dean ?& ?david|hans im gl[üu]ck|block house"#, "dining", "restaurant"),
        ("Restaurant", #"restaurant|ristorante|pizzeria|trattoria|sushi|gastst[äa]tte|brauhaus"#, "dining", "restaurant"),
        ("Germany Ticket", #"deutschlandticket|d-ticket|deutschland-ticket"#, "transport", "dticket"),
        ("Deutsche Bahn", #"\bdb\b|db vertrieb|db fernverkehr|deutsche bahn|bahn\.de"#, "transport", "single_ticket"),
        ("Local transit", #"\bbvg\b|\bmvg\b|\bmvv\b|\bhvv\b|\bkvb\b|\bvbb\b|\brmv\b|\bvrr\b|\bvvs\b|\bkvv\b|\bvgn\b|üstra|rheinbahn|nahverkehr"#, "transport", "single_ticket"),
        ("FlixBus", #"flixbus|flixtrain|flixmobility"#, "transport", ""),
        ("E-scooter", #"\btier\b|\blime\b|\bbolt\b|\bvoi\b|dott"#, "transport", "scooter"),
        ("Uber", #"\buber\b|freenow|free now"#, "transport", "taxi"),
        ("Fuel", #"\baral\b|\bshell\b|\besso\b|\bjet\b|totalenergies|\bavia\b|tankstelle"#, "transport", ""),
        ("Semester fee", #"semesterbeitrag|r[üu]ckmeldung|studierendensekretariat|universit[äa]t|hochschule"#, "uni", ""),
        ("Bookstore", #"thalia|hugendubel|buchhandlung|lehmanns|copyshop|copy ?shop"#, "uni", ""),
        ("Health insurance", #"\btk\b|techniker krankenkasse|\baok\b|barmer|\bdak\b|krankenkasse|ikk"#, "insurance", ""),
        ("Pharmacy", #"apotheke|docmorris|shop apotheke"#, "health", ""),
        ("McFit", #"mcfit"#, "health", ""),
        ("FitX", #"fitx"#, "health", ""),
        ("Urban Sports Club", #"urban sports"#, "health", ""),
        ("University sports", #"unisport|hochschulsport|zentraleinrichtung.*sport"#, "health", ""),
        ("Gym", #"clever fit|john reed|fitness|\bgym\b"#, "health", ""),
        ("Spotify", #"spotify"#, "subs", "sub"),
        ("Netflix", #"netflix"#, "subs", "sub"),
        ("Disney+", #"disney"#, "subs", "sub"),
        ("Amazon Prime", #"prime video|amazon prime|primevideo"#, "subs", "sub"),
        ("Apple", #"apple\.com|itunes|icloud"#, "subs", "sub"),
        ("Google", #"google (one|play|storage)|youtube"#, "subs", "sub"),
        ("Claude", #"anthropic|claude\.ai|\bclaude\b"#, "subs", "sub"),
        ("ChatGPT", #"openai|chatgpt"#, "subs", "sub"),
        ("DAZN", #"dazn|sky deutschland|wow tv"#, "subs", "sub"),
        ("Audible", #"audible|kindle unlimited"#, "subs", "sub"),
        ("Cinema", #"cinemaxx|cineplex|\buci\b|kino|cinestar|yorck"#, "fun", ""),
        ("Tickets", #"eventim|ticketmaster|reservix|tixforgigs|resident advisor"#, "fun", ""),
        ("Gaming", #"steam|playstation|xbox|nintendo|epic games"#, "fun", ""),
        ("Bar & club", #"\bbar\b|kneipe|club|biergarten|cocktail|\bpub\b"#, "fun", ""),
        ("Amazon", #"amazon|amzn"#, "shopping", ""),
        ("Zalando", #"zalando"#, "shopping", ""),
        ("H&M", #"h ?& ?m\b|hennes"#, "shopping", ""),
        ("Primark", #"primark"#, "shopping", ""),
        ("About You", #"about ?you"#, "shopping", ""),
        ("MediaMarkt", #"media ?markt|saturn"#, "shopping", ""),
        ("IKEA", #"ikea"#, "shopping", ""),
        ("Decathlon", #"decathlon"#, "shopping", ""),
        ("TK Maxx", #"tk ?maxx"#, "shopping", ""),
        ("Apple Store", #"apple store|apple retail"#, "shopping", ""),
        ("Woolworth", #"woolworth"#, "shopping", ""),
        ("Action", #"\baction\b|\btedi\b"#, "shopping", ""),
        ("Otto", #"\botto\b"#, "shopping", ""),
        ("Vinted", #"vinted|kleinanzeigen"#, "shopping", ""),
        ("SHEIN / Temu", #"shein|temu"#, "shopping", ""),
    ]

    private static func rx(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }
    private static let compiled: [(name: String, re: NSRegularExpression, cat: String, kind: String)] =
        merchants.map { ($0.0, rx($0.1), $0.2, $0.3) }
    static let kindOfStore: [String: String] = Dictionary(merchants.map { ($0.0, $0.3) }, uniquingKeysWith: { a, _ in a })
    static let catOfKnown: [String: String] = Dictionary(merchants.map { ($0.0, $0.2) }, uniquingKeysWith: { a, _ in a })

    /// Patterns that describe a kind of place rather than one chain: the store keeps its own name.
    static let generic: Set<String> = ["Café", "Bakery", "Kebab shop", "Restaurant", "Bar & club", "Cinema", "Pharmacy", "Gym",
                                       "Bookstore", "Late-night shop", "Tickets"]

    private static let legal = rx(#"\b(gmbh|ag|se|kg|ohg|ug|e\.?k\.?|co\.?|sagt danke|s\.?a\.?r\.?l\.?|ltd|inc|b\.?v\.?|zw|fil(iale)?|mbh|haftungsbeschr[äa]nkt)\b\.?"#)
    private static let noise = rx(#"(\d{2,}[\d./:T-]*|//.*$|/de\b|debitk.*$|kartenzahlung|lastschrift|sepa|ec[- ]?karte|girocard|visa|mastercard|einkauf|vom|datum|uhr|ref\.?|end-to-end.*$|mandat.*$|glaeubiger.*$|gläubiger.*$)"#)
    private static let cardPrefix = rx(#"^\s*(abrechnung karte|kartenzahlung|kartenumsatz|ec[- ]?karte|girocard|debitkarte)\b[\s:/-]*"#)
    private static let paypalTarget = rx(#"(?:ihr einkauf bei|einkauf bei|purchase at|bei)\s+([^,./]+)"#)
    private static let processor = rx(#"paypal|klarna|sumup|adyen|stripe|visa|mastercard"#)

    static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func replace(_ re: NSRegularExpression, in s: String, with t: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    static func sub(_ pattern: String, _ s: String, _ t: String) -> String { replace(rx(pattern), in: s, with: t) }

    /// Best-effort store name for stores we don't know: "Pizzeria Da Mario GmbH//Köln/DE 12.11" -> "Pizzeria Da Mario".
    static func cleanPayee(_ text: String) -> String {
        var s = replace(noise, in: text, with: " ")
        s = replace(legal, in: s, with: " ")
        s = sub(#"[^\wäöüÄÖÜß&+' -]"#, s, " ")
        s = sub(#"\s+"#, s, " ").trimmingCharacters(in: CharacterSet(charactersIn: " -&"))
        let words = s.split(separator: " ").prefix(4)
        if words.isEmpty { return "Unknown" }
        let name = words.joined(separator: " ")
        let letters = name.filter(\.isLetter)
        let upper = !letters.isEmpty && letters == letters.uppercased()
        let lower = !letters.isEmpty && letters == letters.lowercased()
        return (upper || lower) ? name.capitalized : name
    }

    /// "ABRECHNUNG KARTE APPLE STORE R123//BERLIN/DE ..." -> "APPLE STORE R123". Other text is left alone.
    static func stripCard(_ s: String?) -> String? {
        guard let s, matches(cardPrefix, s) else { return s }
        let rest = replace(cardPrefix, in: s, with: "").components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }

    private static func text(_ raw: String, _ hint: String?) -> String {
        let raw = stripCard(raw), hint = stripCard(hint)
        let t = [hint, raw].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if t.range(of: "paypal", options: .caseInsensitive) != nil, let r = raw,
           let m = paypalTarget.firstMatch(in: r, range: NSRange(r.startIndex..., in: r)),
           let g = Range(m.range(at: 1), in: r) {
            return String(r[g]).trimmingCharacters(in: .whitespaces)
        }
        return t
    }

    private static func match(_ text: String, _ amount: Double) -> (String, String, String)? {
        for c in compiled where matches(c.re, text) {
            if c.cat == "income" && amount < 0 { continue }
            return (c.name, c.cat, c.kind)
        }
        return nil
    }

    /// Habit tag (delivery, coffee, grocery_discount...) used by the advice rules.
    static func kindOf(_ raw: String, _ amount: Double = -1) -> String {
        match(text(raw, nil), amount)?.2 ?? ""
    }

    /// Store name and category for one transaction.
    static func identify(_ raw: String, _ amount: Double, hint: String? = nil) -> (String, String) {
        let hint = stripCard(hint).flatMap { $0.isEmpty ? nil : $0 }
        let t = text(raw, hint)
        if let (name, cat, _) = match(t, amount) {
            if generic.contains(name) {
                let own = cleanPayee(hint ?? t)
                return (own != "Unknown" ? own : name, cat)
            }
            return (name, cat)
        }
        let store = hint.map(cleanPayee) ?? cleanPayee(t)
        return (store, amount > 0 ? "income" : "other")
    }

    /// Use a payee column as the store name unless it's empty or a payment processor.
    static func looksLikeStore(_ payee: String?) -> Bool {
        guard let p = payee, !p.isEmpty else { return false }
        return !matches(processor, p)
    }
}
