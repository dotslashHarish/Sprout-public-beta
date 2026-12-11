#if os(iOS)
import SwiftUI

/// Beta: a rough estimate of German income tax for the year, and whether a tax return might pay you back.
/// Only an estimate. Sprout never takes it off your income or spending figures.
struct TaxView: View {
    @AppStorage("tax.job") private var job = TaxEstimate.Job.student.rawValue
    @AppStorage("tax.gross") private var gross = ""
    @AppStorage("tax.months") private var months = 12
    @AppStorage("tax.withheld") private var withheld = ""
    @AppStorage("tax.health") private var health = ""
    @AppStorage("tax.costs") private var costs = ""
    @AppStorage("tax.church") private var church = false

    private func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private var e: TaxEstimate {
        TaxEstimate(job: TaxEstimate.Job(rawValue: job) ?? .student, grossPerMonth: num(gross), months: Double(months),
                    withheld: num(withheld), ownHealthInsurance: num(health), workCosts: num(costs), church: church)
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Tax for \(String(TaxEstimate.year))").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Text("BETA").font(.caption2.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3)
                            .foregroundStyle(Theme.orange).background(Theme.orange.opacity(0.16), in: Capsule())
                    }
                    RollingMoney(value: e.totalTax).font(.system(size: 40, weight: .bold, design: .rounded))
                    Text(e.gross == 0 ? "Enter your gross pay below to see an estimate." : e.isMinijob ? "A minijob up to €\(Int(TaxEstimate.minijobLimit)) a month: your employer pays a flat tax, so you pay none."
                                     : "\(Money.format(e.totalTax / 12)) a month · you'd keep about \(Money.format(e.net / 12)) a month")
                        .font(.footnote).foregroundStyle(.secondary)
                    if num(withheld) > 0 && !e.isMinijob {
                        let r = e.refund
                        Label(r >= 0 ? "A tax return could pay you back about \(Money.format(r))" : "You may owe about \(Money.format(-r)) more",
                              systemImage: r >= 0 ? "arrow.down.circle.fill" : "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(r >= 0 ? Theme.accent : Theme.orange)
                    }
                }
                .padding(.vertical, 6)
            }
            Section {
                Picker("Type", selection: $job) {
                    Text("Working student").tag(TaxEstimate.Job.student.rawValue)
                    Text("Minijob").tag(TaxEstimate.Job.minijob.rawValue)
                    Text("Employee").tag(TaxEstimate.Job.employee.rawValue)
                }
                field("Gross pay a month", $gross)
                Stepper(value: $months, in: 1...12) { Text("Months this year: \(months)") }
                field("Tax taken off so far", $withheld)
            } header: { Text("Your job") } footer: { Text("Gross pay and tax taken off are on your payslips. Your bank only shows what you got after tax.") }
            Section {
                field("Own health insurance /month", $health)
                field("Work costs this year", $costs)
                Toggle("Church tax", isOn: $church)
            } header: { Text("Optional") } footer: {
                Text("Work costs only count above €\(Int(TaxEstimate.workAllowance)), which everyone gets anyway: travel to work, a laptop, work clothes.")
            }
            Section("How it's worked out") {
                row("Gross for the year", e.gross)
                row("Social insurance", -e.social)
                row("Taxable income", e.taxableIncome)
                row("Income tax", -e.incomeTax)
                if e.soli > 0 { row("Solidarity surcharge", -e.soli) }
                if e.churchTax > 0 { row("Church tax", -e.churchTax) }
            }
            Section {
                Text("Beta: a rough estimate for a single person without children, using the 2026 rates. It isn't tax advice, and Sprout doesn't take it off your income anywhere. Check your real tax with ELSTER or a tax adviser.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Tax estimate")
        .screenBackground()
        .keyboardDone()
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        AmountRow(title: title, text: value, placeholder: "€0")
    }

    private func row(_ title: String, _ v: Double) -> some View {
        LabeledContent(title) { Text(Money.format(v)).monospacedDigit() }
    }
}
#endif
