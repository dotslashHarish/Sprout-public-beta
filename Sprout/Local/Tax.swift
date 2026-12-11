import Foundation

/// A rough German income tax estimate for one year (2026 rules, single, no children). Beta: it leaves out a lot,
/// and Sprout never takes it off your income figures.
struct TaxEstimate {
    enum Job: String, CaseIterable { case minijob, student, employee }

    var job: Job = .student
    var grossPerMonth = 0.0
    var months = 12.0
    var withheld = 0.0              // income tax already taken off your pay this year (payslips)
    var ownHealthInsurance = 0.0    // per month, if you pay it yourself (student insurance)
    var workCosts = 0.0             // per year: travel, laptop, work clothes...
    var church = false

    static let year = 2026
    static let basicAllowance = 12_348.0        // Grundfreibetrag
    static let workAllowance = 1_230.0          // Arbeitnehmer-Pauschbetrag
    static let specialAllowance = 36.0          // Sonderausgaben-Pauschbetrag
    static let soliFree = 20_350.0              // Solidaritätszuschlag Freigrenze
    static let minijobLimit = 603.0             // per month

    var gross: Double { max(0, grossPerMonth) * max(0, min(12, months)) }
    var isMinijob: Bool { job == .minijob || (grossPerMonth > 0 && grossPerMonth <= Self.minijobLimit) }

    /// Your share of social insurance. Students working part time only pay pension insurance.
    var social: Double {
        if isMinijob { return 0 }
        switch job {
        case .minijob: return 0
        case .student: return gross * 0.093
        case .employee: return gross * (0.093 + 0.0875 + 0.024 + 0.013)   // pension, health, care (no children), unemployment
        }
    }

    /// What can come off before tax: pension, basic health and care insurance, your own health insurance.
    var precaution: Double {
        if isMinijob { return 0 }
        let own = max(0, ownHealthInsurance) * 12
        switch job {
        case .minijob: return 0
        case .student: return gross * 0.093 + own
        case .employee: return gross * (0.093 + 0.0875 * 0.96 + 0.024) + own
        }
    }

    var taxableIncome: Double {
        if isMinijob { return 0 }
        return max(0, gross - max(Self.workAllowance, workCosts) - Self.specialAllowance - precaution)
    }

    /// § 32a EStG, 2026.
    static func incomeTax(_ income: Double) -> Double {
        let x = floor(income)
        let t: Double
        switch x {
        case ...basicAllowance: t = 0
        case ...17_799: let y = (x - basicAllowance) / 10_000; t = (914.51 * y + 1_400) * y
        case ...69_878: let z = (x - 17_799) / 10_000; t = (173.10 * z + 2_397) * z + 1_034.87
        case ...277_825: t = 0.42 * x - 11_135.63
        default: t = 0.45 * x - 19_470.38
        }
        return floor(max(0, t))
    }

    var incomeTax: Double { Self.incomeTax(taxableIncome) }
    /// 5.5 %, only above the allowance, phased in gently.
    var soli: Double { let t = incomeTax; return t <= Self.soliFree ? 0 : min(t * 0.055, (t - Self.soliFree) * 0.119) }
    var churchTax: Double { church ? incomeTax * 0.09 : 0 }
    var totalTax: Double { incomeTax + soli + churchTax }
    var net: Double { gross - social - totalTax }
    /// Positive: you'd likely get money back with a tax return.
    var refund: Double { withheld - incomeTax - soli - churchTax }
}
