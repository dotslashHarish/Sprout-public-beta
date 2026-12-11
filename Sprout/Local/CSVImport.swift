import Foundation

/// CSV import for German bank exports (Sparkasse, Volksbank, DKB, ING, comdirect, N26...) and Wise's
/// transaction history. Port of csv_import.py.
enum CSVImport {
    struct Row { var date: String; var amount: Double; var raw: String; var payee: String?; var id: String? = nil; var fallback: String? = nil }

    static let dateCols = [#"^buchungstag$"#, #"^buchung$"#, #"^buchungsdatum$"#, #"^datum$"#, #"^date$"#, #"booking date"#, #"^wertstellung"#, #"^valuta"#, #"date"#]
    static let payeeCols = [#"beg[üu]nstigter|zahlungspflichtiger|auftraggeber|empf[äa]nger|^payee$|^partner name$|^name$|counterparty|merchant"#]
    static let textCols = [#"verwendungszweck"#, #"payment reference"#, #"^beschreibung$|^description$"#, #"details|memo"#, #"^buchungstext$"#, #"^vorgang|^umsatzart"#]
    static let amountCols = [#"^betrag|^amount|^umsatz|betrag \(eur\)|amount \(eur\)"#]
    static let debitCols = [#"^soll|^debit|^ausgang|^lastschrift"#]
    static let creditCols = [#"^haben|^credit|^eingang|^gutschrift"#]
    static let wiseCat = ["groceries": "groceries", "shopping": "shopping", "personal care": "drugstore", "eating out": "dining",
                          "transport": "transport", "bills": "other", "cash": "cashout", "money added": "income", "general": "other", "expenses": "other"]

    static func decode(_ d: Data) -> String {
        if let s = String(data: d, encoding: .utf8) { return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s }
        return String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
    }

    /// RFC 4180 CSV: quoted fields, doubled quotes, newlines inside quotes.
    static func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var it = Array(text).makeIterator()
        var pending: Character? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if quoted {
                if c == "\"" {
                    if let n = it.next() { if n == "\"" { field.append("\"") } else { quoted = false; pending = n } } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == delimiter { row.append(field); field = "" }
            else if c == "\n" || c == "\r\n" { row.append(field); rows.append(row); row = []; field = "" }
            else if c == "\r" { continue }
            else { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    static func find(_ header: [String], _ patterns: [String], skip: Set<Int> = []) -> Int {
        for p in patterns {
            let re = try! NSRegularExpression(pattern: p)
            for (i, h) in header.enumerated() where !skip.contains(i) && Categorize.matches(re, h) { return i }
        }
        return -1
    }

    static func parseDate(_ s: String) -> String? {
        let s = s.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.isLenient = false
        for fmt in ["dd.MM.yyyy", "dd.MM.yy", "yyyy-MM-dd", "dd/MM/yyyy", "MM/dd/yyyy", "dd-MM-yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: fmt == "yyyy-MM-dd" ? String(s.prefix(10)) : s) { return Day.string(d) }
        }
        return nil
    }

    /// "-1.234,56" → -1234.56 ; "1,234.56" → 1234.56 ; "12,50 €" → 12.5
    static func parseAmount(_ s: String) -> Double? {
        var s = s.trimmingCharacters(in: .whitespaces)
        for x in ["€", "EUR", " ", "\u{00A0}"] { s = s.replacingOccurrences(of: x, with: "") }
        if s.isEmpty { return nil }
        let neg = s.hasPrefix("-") || s.hasSuffix("-") || (s.hasPrefix("(") && s.hasSuffix(")"))
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "-+()"))
        if s.contains(","), s.contains(".") {
            let lc = s.range(of: ",", options: .backwards)!.lowerBound, ld = s.range(of: ".", options: .backwards)!.lowerBound
            s = lc > ld ? s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : s.replacingOccurrences(of: ",", with: "")
        } else if s.contains(",") { s = s.replacingOccurrences(of: ",", with: ".") }
        guard let v = Double(s) else { return nil }
        return neg ? -v : v
    }

    static func readWise(_ rows: [[String]]) throws -> [Row] {
        let h = rows[0].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func col(_ n: String) -> Int { h.firstIndex(of: n) ?? -1 }
        let need = ["status", "created on", "target name", "category", "source currency", "target currency",
                    "source amount (after fees)", "target amount (after fees)", "source fee amount", "id", "reference", "direction"]
        guard need.allSatisfy({ col($0) >= 0 }) else { throw APIError(message: "This Wise export is missing some columns.") }
        var out: [Row] = []
        for r in rows.dropFirst() {
            guard r.count >= h.count, r[col("status")].trimmingCharacters(in: .whitespaces).uppercased() == "COMPLETED" else { continue }
            let d = String(r[col("created on")].prefix(10))
            let name = r[col("target name")].trimmingCharacters(in: .whitespaces)
            let cat = wiseCat[r[col("category")].trimmingCharacters(in: .whitespaces).lowercased()] ?? "other"
            let srcCur = r[col("source currency")], tgtCur = r[col("target currency")]
            let srcAmt = parseAmount(r[col("source amount (after fees)")]) ?? 0
            let tgtAmt = parseAmount(r[col("target amount (after fees)")]) ?? 0
            let fee = parseAmount(r[col("source fee amount")]) ?? 0
            let tid = "wise:" + r[col("id")].trimmingCharacters(in: .whitespaces)
            let ref = r[col("reference")].trimmingCharacters(in: .whitespaces)
            if r[col("direction")].trimmingCharacters(in: .whitespaces).uppercased() == "IN" {
                let amt = tgtCur == "EUR" ? tgtAmt : 0
                if amt != 0 { out.append(Row(date: d, amount: r2(amt), raw: "Money added to Wise", payee: nil, id: tid, fallback: "income")) }
                continue
            }
            let amt = srcCur == "EUR" ? srcAmt : (tgtCur == "EUR" ? tgtAmt : 0)
            if amt == 0 { continue }
            if cat == "cashout" {
                out.append(Row(date: d, amount: -r2(amt), raw: "Cash withdrawal \(name)", payee: nil, id: tid, fallback: "cashout"))
            } else {
                out.append(Row(date: d, amount: -r2(amt), raw: [name, ref].filter { !$0.isEmpty }.joined(separator: " "), payee: name, id: tid, fallback: cat))
            }
            if fee != 0 && srcCur == "EUR" {
                out.append(Row(date: d, amount: -r2(fee), raw: "Wise fee", payee: nil, id: tid + ":fee", fallback: "other"))
            }
        }
        if out.isEmpty { throw APIError(message: "No completed transactions in this Wise export.") }
        return out
    }

    static func read(_ data: Data) throws -> [Row] {
        let text = decode(data)
        let first = parse(String(text.prefix(4000)), delimiter: ",").first ?? []
        if Set(["direction", "target name", "status"]).isSubset(of: Set(first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })) {
            return try readWise(parse(text, delimiter: ","))
        }
        let sample = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(40).joined(separator: "\n")
        let semi = sample.filter { $0 == ";" }.count, comma = sample.filter { $0 == "," }.count, tab = sample.filter { $0 == "\t" }.count
        let delim: Character = semi > comma ? ";" : (tab > comma ? "\t" : ",")
        let rows = parse(text, delimiter: delim)
        let headerRe = try! NSRegularExpression(pattern: "buchung|datum|date|valuta", options: .caseInsensitive)
        guard let hi = rows.prefix(40).firstIndex(where: { r in r.count >= 3 && r.contains { Categorize.matches(headerRe, $0) } }) else {
            throw APIError(message: "Couldn't find a header row with a date column. Is this a transactions export?")
        }
        let header = rows[hi].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let di = find(header, dateCols)
        let pi = find(header, payeeCols, skip: [di])
        let ti = find(header, textCols, skip: [di, pi])
        let ai = find(header, amountCols, skip: [di])
        let dbi = find(header, debitCols, skip: [di]), cri = find(header, creditCols, skip: [di])
        if di < 0 || (pi < 0 && ti < 0) || (ai < 0 && dbi < 0 && cri < 0) {
            throw APIError(message: "Found a header row but couldn't match the date, payee and amount columns.")
        }
        var out: [Row] = []
        for r in rows.dropFirst(hi + 1) {
            guard r.count > max(di, pi, ti, ai), let d = parseDate(r[di]) else { continue }
            var amt: Double
            if ai >= 0 { amt = parseAmount(r[ai]) ?? 0 }
            else {
                let deb = dbi >= 0 && dbi < r.count ? parseAmount(r[dbi]) : nil
                let cre = cri >= 0 && cri < r.count ? parseAmount(r[cri]) : nil
                amt = abs(cre ?? 0) - abs(deb ?? 0)
            }
            if amt == 0 { continue }
            let payee = pi >= 0 ? r[pi].trimmingCharacters(in: .whitespaces) : ""
            let purpose = ti >= 0 ? r[ti].trimmingCharacters(in: .whitespaces) : ""
            var raw = Categorize.sub(#"\s+"#, "\(payee) \(purpose)".trimmingCharacters(in: .whitespaces), " ")
            if raw.isEmpty { raw = "Transaction" }
            out.append(Row(date: d, amount: r2(amt), raw: raw, payee: payee.isEmpty ? nil : payee))
        }
        if out.isEmpty { throw APIError(message: "No transactions found below the header row.") }
        return out
    }
}

extension LocalEngine {
    /// Import a CSV file. Past ATM withdrawals don't change the cash you counted.
    func importCSV(_ file: Data) throws -> J {
        let rows = try CSVImport.read(file)
        let wallet = data.settings.cashBaseline != nil ? walletBalance() : nil
        var added = 0, skipped = 0
        for r in rows {
            if add(r.date, r.amount, r.raw, "csv", hint: Categorize.looksLikeStore(r.payee) ? r.payee : nil, txId: r.id, fallback: r.fallback) {
                added += 1
            } else { skipped += 1 }
        }
        if added > 0, let wallet { setCashOnHand(wallet) }
        try commit()
        return ["added": added, "skipped": skipped, "last_date": rows.map(\.date).max() ?? ""]
    }
}
