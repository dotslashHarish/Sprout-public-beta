#if os(iOS)
import SwiftUI
import UIKit

// The touches that make Sprout feel alive: the spending line you can drag along, budget rings, the cash
// keypad and confetti. Confetti is only for rare moments, so everyday screens stay calm.

// MARK: Spending line

/// Everyday spending so far this month, drawn against last month. Drag along it to see any day.
struct SpendLineCard: View {
    @EnvironmentObject var model: AppModel
    @State private var now: [Double] = []       // running total per day, up to today
    @State private var before: [Double] = []    // running total per day, all of last month
    @State private var drawn = 0.0
    @State private var picked: Int?             // index of the day under your finger

    private var days: Int { max(now.count, before.count, 28) }
    private var today: Int { max(0, now.count - 1) }
    private var day: Int { picked ?? today }
    private var isFuture: Bool { day > today }
    private var value: Double { isFuture ? (before[safe: day] ?? before.last ?? 0) : (now[safe: day] ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Everyday spending").font(.headline)
                CountingText(value: drawn > 0 ? value : 0).font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(isFuture ? .secondary : .primary)
                comparison.font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .animation(Motion.quick, value: picked)
            GeometryReader { g in chart(g.size) }
                .frame(height: 130)
            HStack {
                Text("1"); Spacer(); Text("\(days / 2)"); Spacer(); Text("\(days)")
            }
            .font(.caption2).monospacedDigit().foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .sensoryFeedback(.selection, trigger: picked) { _, new in new != nil }
        .task(id: model.lastUpdated) { await load() }
        .onReveal { withAnimation(Motion.fill.delay(0.2)) { drawn = 1 } } reset: { drawn = 0; picked = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Everyday spending this month: \(Money.format(now.last ?? 0))")
    }

    private var comparison: Text {
        let label = "Day \(day + 1)"
        if isFuture { return Text("\(label) of last month") }
        guard let last = before[safe: day] ?? before.last else { return Text(label) }
        let diff = value - last
        if abs(diff) < 0.5 { return Text("\(label) · same as last month") }
        let amount = Text("\(Money.format(abs(diff), whole: true)) \(diff < 0 ? "less" : "more")")
            .foregroundStyle(diff < 0 ? Theme.accent : Theme.orange).fontWeight(.semibold)
        return Text("\(label) · \(amount) than last month")
    }

    private func chart(_ size: CGSize) -> some View {
        let top = max(now.max() ?? 0, before.max() ?? 0, 1) * 1.06
        let step = size.width / CGFloat(max(days - 1, 1))
        func point(_ i: Int, _ v: Double) -> CGPoint { CGPoint(x: CGFloat(i) * step, y: size.height * (1 - max(0, v) / top)) }
        return ZStack {
            SpendLine(values: before, top: top, days: days)
                .trim(from: 0, to: drawn)
                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
            SpendLine(values: now, top: top, days: days, closed: true)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.28), Theme.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
                .opacity(drawn)
            SpendLine(values: now, top: top, days: days)
                .trim(from: 0, to: drawn)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            if picked != nil {
                Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1, height: size.height)
                    .position(x: CGFloat(day) * step, y: size.height / 2)
            }
            if !now.isEmpty {
                Circle().fill(isFuture ? Color.secondary : Theme.accent)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(Theme.card, lineWidth: 2.5))
                    .scaleEffect(picked != nil ? 1.35 : 1)
                    .position(point(day, value))
                    .opacity(drawn)
                    .animation(Motion.quick, value: day)
            }
        }
        .contentShape(Rectangle())
        .gesture(SidewaysDrag { x in
            let i = min(days - 1, max(0, Int((x / step).rounded())))
            if picked != i { withAnimation(Motion.quick) { picked = i } }
        } onEnd: { withAnimation(Motion.spring) { picked = nil } })
    }

    private func load() async {
        let cal = Calendar.current, date = Date()
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: date)),
              let last = cal.date(byAdding: .month, value: -1, to: first) else { return }
        do {
            let a = try await totals(AppModel.monthString(first), days: cal.component(.day, from: date))
            let b = try await totals(AppModel.monthString(last), days: cal.range(of: .day, in: .month, for: last)?.count ?? 30)
            if now.isEmpty { now = a; before = b }   // first time: nothing to move from
            else { withAnimation(Motion.spring) { now = a; before = b } }
        } catch { }   // keeps the last line; the Overview already shows loading problems
    }

    /// The same everyday spending as the "Everyday left" tile: rent and other bills are left out.
    private func totals(_ month: String, days: Int) async throws -> [Double] {
        let txs: [Transaction] = try await model.api.get("api/transactions", query: ["month": month])
        var perDay = [Double](repeating: 0, count: days)
        for t in txs where Spending.isEveryday(t.category) {
            perDay[min(days, max(1, Day.day(t.date))) - 1] -= t.amount
        }
        var sum = 0.0
        return perDay.map { sum += $0; return sum }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// A smooth line through one value per day. It never dips below or overshoots the real numbers.
struct SpendLine: Shape {
    var values: [Double]
    var top: Double
    var days: Int
    var closed = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard !values.isEmpty else { return p }
        let step = r.width / CGFloat(max(days - 1, 1))
        let pts = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: r.height * (1 - max(0, $0.element) / top)) }
        p.move(to: pts[0])
        // Slope at each day: the average of its two sides, or flat at a turn (monotone cubic).
        let slope = zip(pts, pts.dropFirst()).map { ($1.y - $0.y) / step }
        let tangent: [CGFloat] = pts.indices.map { i in
            guard i > 0, i < slope.count else { return slope.isEmpty ? 0 : slope[min(i, slope.count - 1)] }
            let (a, b) = (slope[i - 1], slope[i])
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        for i in slope.indices {
            p.addCurve(to: pts[i + 1], control1: CGPoint(x: pts[i].x + step / 3, y: pts[i].y + tangent[i] * step / 3),
                       control2: CGPoint(x: pts[i + 1].x - step / 3, y: pts[i + 1].y - tangent[i + 1] * step / 3))
        }
        if closed {
            p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: r.height))
            p.addLine(to: CGPoint(x: pts[0].x, y: r.height))
            p.closeSubpath()
        }
        return p
    }
}

/// Follows a finger moving sideways, and leaves up-and-down drags to the page so it still scrolls.
struct SidewaysDrag: UIGestureRecognizerRepresentable {
    var onMove: (CGFloat) -> Void
    var onEnd: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        switch g.state {
        case .began, .changed: onMove(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: onEnd()
        default: break
        }
    }
}

// MARK: Latest payments

/// Your last few transactions on the Overview. Tap one to open it.
struct LatestCard: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [Transaction] = []
    @State private var editing: Transaction?
    @Namespace private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Latest").font(.headline).padding([.top, .horizontal], 18).padding(.bottom, 6)
            if items.isEmpty {
                Text("Your payments appear here after a bank sync.").font(.subheadline).foregroundStyle(.secondary).padding([.horizontal, .bottom], 18)
            }
            ForEach(items) { t in
                Button { editing = t } label: { TxLine(t: t).padding(.horizontal, 4) }.buttonStyle(.press).zoomSource(t.id, in: zoom)
            }
        }
        .padding(.bottom, items.isEmpty ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .task(id: model.lastUpdated) { await load() }
        .sheet(item: $editing) { t in CategorizeSheet(t: t) { await load() }.zoomFrom(t.id, in: zoom) }
    }

    private func load() async {
        guard let all: [Transaction] = try? await model.api.get("api/transactions", query: ["month": "all"]), !Task.isCancelled else { return }
        withAnimation(Motion.spring) { items = Array(all.prefix(5)) }
    }
}

// MARK: Cash keypad

/// A big amount whose digits roll as you type.
struct BigAmount: View {
    let amount: String
    let caption: String
    var body: some View {
        VStack(spacing: 6) {
            Text(caption).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("€").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                Text(amount.isEmpty ? "0" : amount)
                    .font(.system(size: 60, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(amount.isEmpty ? .tertiary : .primary)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .animation(Motion.quick, value: amount)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Amount: \(amount.isEmpty ? "0" : amount) euros")
    }
}

/// Number keys for cash amounts. Keys that wouldn't make a valid amount give a small warning buzz.
struct AmountKeypad: View {
    @Binding var amount: String
    @State private var taps = 0
    @State private var refused = 0
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(keys, id: \.self) { k in
                Button { press(k) } label: {
                    Group {
                        if k == "⌫" { Image(systemName: "delete.left").font(.title3.weight(.medium)) }
                        else { Text(k).font(.system(size: 26, weight: .medium, design: .rounded)) }
                    }
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(k == "⌫" ? "Delete" : (k == "." ? "Decimal point" : k))
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .sensoryFeedback(.warning, trigger: refused)
    }

    private func press(_ k: String) {
        guard let next = Self.next(amount, k) else { refused += 1; return }
        taps += 1
        amount = next
    }

    /// The amount after pressing a key, or nil if that key doesn't fit (at most 5 digits and 2 decimals).
    static func next(_ a: String, _ k: String) -> String? {
        if k == "⌫" { return a.isEmpty ? nil : String(a.dropLast()) }
        if k == "." { return a.contains(".") ? nil : (a.isEmpty ? "0." : a + ".") }
        if let dot = a.firstIndex(of: ".") { return a.distance(from: dot, to: a.endIndex) > 2 ? nil : a + k }
        if a == "0" { return k == "0" ? nil : k }
        return a.count >= 5 ? nil : a + k
    }
}

// MARK: Budget rings

/// Part of a circle from the top, clockwise. Only the fraction animates.
struct RingArc: Shape {
    var fraction: Double
    var inset: CGFloat
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let f = min(1, max(0, fraction))
        guard f > 0.001 else { return p }
        p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2 - inset,
                 startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * f), clockwise: false)
        return p
    }
}

/// One ring per kind of spending, closing as the budget is used. Red once it's over.
struct BudgetRings: View {
    struct Ring: Identifiable { let id: String; let used: Double; let budget: Double; let color: Color
        var fraction: Double { budget > 0 ? used / budget : (used > 0 ? 1 : 0) }
        var tint: Color { used > budget ? Theme.bad : color }
    }
    let rings: [Ring]
    var size: CGFloat = 104
    var width: CGFloat = 13
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            ForEach(Array(rings.enumerated()), id: \.element.id) { i, r in
                let inset = CGFloat(i) * (width + 4) + width / 2
                Circle().inset(by: inset).stroke(r.tint.opacity(0.18), lineWidth: width)
                RingArc(fraction: r.fraction * shown, inset: inset)
                    .stroke(r.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .onReveal { withAnimation(.spring(response: 0.75, dampingFraction: 0.72).delay(0.1)) { shown = 1 } } reset: { shown = 0 }
        .accessibilityElement()
        .accessibilityLabel(rings.map { "\($0.id): \(Int(($0.fraction * 100).rounded())) percent of budget used" }.joined(separator: ", "))
    }
}

// MARK: Confetti

/// A short burst of confetti each time `trigger` changes. Nothing moves if Reduce Motion is on.
struct Confetti: View {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    private static let colors = [Theme.accent, Theme.sky, Theme.orange, Theme.pink, Theme.amber, Theme.violet]
    private static let length = 2.8

    var body: some View {
        ZStack {
            if let start {
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(&ctx, size, tl.date.timeIntervalSince(start)) }
                }
                .ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.success, trigger: trigger)
        .onChange(of: trigger) { _, _ in if !reduceMotion { start = Date() } }
        .task(id: start) {
            guard start != nil else { return }
            try? await Task.sleep(for: .seconds(Self.length))
            if !Task.isCancelled { start = nil }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        func rnd(_ i: Int, _ k: Double) -> Double { let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453; return v - v.rounded(.down) }
        for i in 0..<110 {
            let angle = -Double.pi / 2 + (rnd(i, 1) - 0.5) * 2.0
            let speed = size.height * (0.55 + rnd(i, 2) * 0.75)
            let drag = (1 - exp(-2.2 * t)) / 2.2     // shoots up fast, then floats
            let x = size.width / 2 + cos(angle) * speed * drag + sin(t * 3 + rnd(i, 3) * 6) * 10
            let y = size.height * 0.62 + sin(angle) * speed * drag + 190 * t * t
            var c = ctx
            c.opacity = max(0, min(1, (Self.length - 0.3 - t) / 0.7))
            c.translateBy(x: x, y: y)
            c.rotate(by: .radians(rnd(i, 4) * 6 + t * (rnd(i, 5) - 0.5) * 12))
            c.scaleBy(x: 1, y: cos(t * (5 + rnd(i, 6) * 6)))   // tumbles
            c.fill(Path(roundedRect: CGRect(x: -4, y: -6, width: 8, height: 12), cornerRadius: 2), with: .color(Self.colors[i % Self.colors.count]))
        }
    }
}
#endif
