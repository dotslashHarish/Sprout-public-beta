import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

extension Color {
    /// One colour for light mode and another for dark mode.
    static func dynamic(light: Color, dark: Color) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #else
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light) })
        #endif
    }
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Mostly dark, with colour where it means something: a leaf green accent, a hue per category and per tile.
enum Theme {
    // Brand greens (logo).
    static let brand = Color(hex: 0x22C55E)
    static let brandLight = Color(hex: 0x4ADE80)
    static let brandDark = Color(hex: 0x15803D)
    // Status.
    static let warn = Color.dynamic(light: Color(hex: 0xD97706), dark: Color(hex: 0xFBBF24))
    static let bad = Color.dynamic(light: Color(hex: 0xDC2626), dark: Color(hex: 0xF87171))
    static let other = Color.gray.opacity(0.55)

    // Surfaces: pure black with plain dark-grey cards (light mode: system grey with white cards), like Apple's apps.
    static let bg = Color.dynamic(light: Color(hex: 0xF2F2F7), dark: .black)
    static let card = Color.dynamic(light: .white, dark: Color(hex: 0x1C1C1E))
    static let cardRaised = Color.dynamic(light: Color(hex: 0xF2F2F7), dark: Color(hex: 0x2C2C2E))
    static let border = Color.clear
    static let radius: CGFloat = 24         // every card


    // Accent and hues, a little brighter in dark mode so they glow on black.
    static let accent = Color.dynamic(light: Color(hex: 0x1A9E3F), dark: Color(hex: 0x30D158))
    static let blue = Color.dynamic(light: Color(hex: 0x2563EB), dark: Color(hex: 0x60A5FA))
    static let orange = Color.dynamic(light: Color(hex: 0xEA580C), dark: Color(hex: 0xFB923C))
    static let violet = Color.dynamic(light: Color(hex: 0x7C3AED), dark: Color(hex: 0xA78BFA))
    static let pink = Color.dynamic(light: Color(hex: 0xDB2777), dark: Color(hex: 0xF472B6))
    static let teal = Color.dynamic(light: Color(hex: 0x0D9488), dark: Color(hex: 0x2DD4BF))
    static let amber = Color.dynamic(light: Color(hex: 0xD97706), dark: Color(hex: 0xFBBF24))
    static let red = Color.dynamic(light: Color(hex: 0xDC2626), dark: Color(hex: 0xF87171))
    static let sky = Color.dynamic(light: Color(hex: 0x0284C7), dark: Color(hex: 0x38BDF8))

    // Chart slots for stores, in an order where neighbours stay easy to tell apart, colour-blind eyes included.
    static let slots: [Color] = [
        .dynamic(light: Color(hex: 0x0A7AFF), dark: Color(hex: 0x0A84FF)),
        .dynamic(light: Color(hex: 0xF58A00), dark: Color(hex: 0xFF9F0A)),
        .dynamic(light: Color(hex: 0xD81E80), dark: Color(hex: 0xF0379B)),
        .dynamic(light: Color(hex: 0x28B445), dark: Color(hex: 0x32D74B)),
        .dynamic(light: Color(hex: 0x9A3FEB), dark: Color(hex: 0xA34DFF)),
        .dynamic(light: Color(hex: 0x12A5B8), dark: Color(hex: 0x2CC9D9)),
        .dynamic(light: Color(hex: 0xEBB800), dark: Color(hex: 0xFFDE3B)),
    ]

    /// Colour and icon for each category: the same colour in every chart, every month.
    static func style(_ category: String) -> (color: Color, icon: String) {
        if let mine = Categorize.customInfo(category) { return (Color(hex: UInt32(mine.color, radix: 16) ?? 0x8E8E93), mine.icon) }
        switch category {
        case "housing": return (.dynamic(light: Color(hex: 0x0A7AFF), dark: Color(hex: 0x0A84FF)), "house.fill")
        case "groceries": return (.dynamic(light: Color(hex: 0x28B445), dark: Color(hex: 0x32D74B)), "cart.fill")
        case "drugstore": return (.dynamic(light: Color(hex: 0xF58BBF), dark: Color(hex: 0xFF9ECF)), "cross.case.fill")
        case "transport": return (.dynamic(light: Color(hex: 0x7585F2), dark: Color(hex: 0xA3B1FF)), "tram.fill")
        case "uni": return (.dynamic(light: Color(hex: 0xA0723A), dark: Color(hex: 0xBD8E57)), "graduationcap.fill")
        case "insurance": return (.dynamic(light: Color(hex: 0x12A5B8), dark: Color(hex: 0x2CC9D9)), "shield.fill")
        case "health": return (.dynamic(light: Color(hex: 0xE5352C), dark: Color(hex: 0xFF4B42)), "heart.fill")
        case "phone": return (.dynamic(light: Color(hex: 0x3CCDB4), dark: Color(hex: 0x9CF5E0)), "iphone")
        case "dining": return (.dynamic(light: Color(hex: 0xF58A00), dark: Color(hex: 0xFF9F0A)), "fork.knife")
        case "fun": return (.dynamic(light: Color(hex: 0xEBB800), dark: Color(hex: 0xFFDE3B)), "music.note")
        case "shopping": return (.dynamic(light: Color(hex: 0xD81E80), dark: Color(hex: 0xF0379B)), "bag.fill")
        case "subs": return (.dynamic(light: Color(hex: 0x9A3FEB), dark: Color(hex: 0xA34DFF)), "repeat")
        case "savings": return (accent, "leaf.fill")
        case "pending": return (.dynamic(light: Color(hex: 0xABABB2), dark: Color(hex: 0xC9C9CE)), "clock.fill")
        case "cashout": return (.gray, "banknote.fill")
        case "friends": return (accent, "person.2.fill")
        case "income": return (accent, "arrow.down.left")
        default: return (.gray, "square.grid.2x2.fill")
        }
    }
}

/// A category's icon in a softly tinted rounded square.
struct CategoryIcon: View {
    let category: String
    var size: CGFloat = 34
    var body: some View {
        let st = Theme.style(category)
        Image(systemName: st.icon)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(st.color)
            .bounceOnAppear(delay: 0.25)
            .symbolEffect(.pulse, options: .repeating, isActive: category == "pending")   // still on its way
            .frame(width: size, height: size)
            .background(st.color.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// Dark (default), Light, or follow the iPhone.
enum Appearance: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var title: String { switch self { case .dark: "Dark"; case .light: "Light"; case .system: "Match iPhone" } }
    var scheme: ColorScheme? { switch self { case .dark: .dark; case .light: .light; case .system: nil } }
    static let key = "appearance"
}

extension View {
    /// Every screen sits on the app's background (lists and forms included).
    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
    }
}

enum Money {
    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        f.locale = Locale(identifier: "en_IE")
        return f
    }()
    private static let whole: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        f.locale = Locale(identifier: "en_IE")
        f.maximumFractionDigits = 0
        return f
    }()
    static func format(_ v: Double, whole w: Bool = false) -> String {
        (w ? whole : formatter).string(from: NSNumber(value: v)) ?? "€\(v)"
    }
}

enum Dates {
    private static let iso: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    private static let short: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM"; f.locale = Locale(identifier: "en_GB"); return f }()
    private static let long: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE d MMMM"; f.locale = Locale(identifier: "en_GB"); return f }()
    private static let monthF: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; f.locale = Locale(identifier: "en_GB"); return f }()
    static func date(_ s: String) -> Date? { iso.date(from: String(s.prefix(10))) }
    static func short(_ s: String) -> String { date(s).map { short.string(from: $0) } ?? s }
    static func long(_ s: String) -> String { date(s).map { long.string(from: $0) } ?? s }
    static func month(_ ym: String) -> String { iso.date(from: ym + "-01").map { monthF.string(from: $0) } ?? ym }
}

/// The Sprout logo: a stem with a small leaf to the left and a large leaf to the right.
struct SproutLogo: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 64
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var stem = Path(); stem.move(to: p(32, 56)); stem.addLine(to: p(32, 31))
            ctx.stroke(stem, with: .color(Theme.brandDark), style: StrokeStyle(lineWidth: 4.5 * s, lineCap: .round))
            var small = Path()
            small.move(to: p(32, 37)); small.addCurve(to: p(13, 20), control1: p(22, 37), control2: p(14, 31))
            small.addCurve(to: p(32, 37), control1: p(24, 20), control2: p(31, 26)); small.closeSubpath()
            ctx.fill(small, with: .color(Theme.brandLight))
            var big = Path()
            big.move(to: p(32, 31)); big.addCurve(to: p(54, 8), control1: p(32, 18), control2: p(40, 9))
            big.addCurve(to: p(32, 31), control1: p(55, 22), control2: p(46, 31)); big.closeSubpath()
            ctx.fill(big, with: .color(Theme.brand))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Sprout")
    }
}

/// Any tappable row or card: a gentle press-down so taps feel physical.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let title { Text(title).font(.headline) }
                    Spacer()
                    if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// The filled part of a meter. Drawn as a shape so only the fraction animates, never the layout around it.
struct MeterFill: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    func path(in r: CGRect) -> Path {
        let f = min(1, max(0, fraction))
        guard f > 0.001 else { return Path() }
        return Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: max(r.height, r.width * f), height: r.height), cornerRadius: r.height / 2)
    }
}

/// Thin progress meter. Colour is data: green on track, amber close, red over. Fills smoothly when it
/// appears and whenever the value changes.
struct Meter: View {
    var fraction: Double
    var tint: Color = Theme.accent
    var height: CGFloat = 6
    @State private var shown = 0.0
    @State private var revealedOnce = false
    var body: some View {
        ZStack {
            Capsule().fill(Color.primary.opacity(0.08))
            MeterFill(fraction: shown).fill(tint.gradient)
        }
        .frame(height: height)
        .onReveal { revealedOnce = true; withAnimation(Motion.fill.delay(0.1)) { shown = fraction } } reset: { shown = 0; revealedOnce = false }
        .onChange(of: fraction) { _, v in if revealedOnce { withAnimation(Motion.fill) { shown = v } } }
    }
}

#if os(iOS)
/// A money field in a form: tapping anywhere on the row starts typing, not just on the small number.
struct AmountRow: View {
    let title: String
    @Binding var text: String
    var placeholder = "0.00"
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text(title).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            TextField(placeholder, text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                .focused($focused).frame(maxWidth: .infinity)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}
#endif

/// One set of motion curves for the whole app, so everything moves the same way.
enum Motion {
    static let spring = Animation.spring(response: 0.45, dampingFraction: 0.86)
    /// Bars and amounts. Eases out but ends on time, so a sum never lingers a few cents off.
    static let fill = Animation.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.8)
    static let quick = Animation.snappy(duration: 0.25)
}

extension EnvironmentValues {
    /// False while the launch screen or the Face ID lock covers the app, so entrance animations wait for you.
    @Entry var revealed = true
}

/// Plays an animation when a view can really be seen: when its screen opens, and when the launch screen or
/// lock goes away. Resets when it's hidden, so it plays again every time you come back.
struct RevealEffect: ViewModifier {
    @Environment(\.revealed) private var revealed
    @State private var onScreen = false
    var play: () -> Void
    var reset: () -> Void
    func body(content: Content) -> some View {
        content
            .onAppear { onScreen = true; if revealed { play() } }
            .onDisappear { onScreen = false; reset() }
            .onChange(of: revealed) { _, now in
                guard onScreen else { return }
                if now { play() } else { reset() }
            }
    }
}

/// Text that really counts through the amounts in between while its value animates.
struct CountingText: View, Animatable {
    var value: Double
    var whole = false
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(Money.format(value, whole: whole)).monospacedDigit() }
}

/// An amount that counts up from zero when you can see it, and counts on when it changes.
struct RollingMoney: View {
    let value: Double
    var whole = false
    @State private var shown: Double?
    var body: some View {
        // The finished amount holds the space, so counting never makes the page re-measure itself.
        Text(Money.format(value, whole: whole)).monospacedDigit().hidden()
            .overlay(alignment: .leading) { CountingText(value: shown ?? 0, whole: whole) }
            .onReveal { withAnimation(Motion.fill.delay(0.1)) { shown = value } } reset: { shown = nil }
            .onChange(of: value) { _, v in if shown != nil { withAnimation(Motion.fill) { shown = v } } }
            .accessibilityLabel(Money.format(value, whole: whole))
    }
}

/// Holds back the animations inside a card until you've scrolled to it. They play once per visit to the screen.
struct RevealWhenSeen: ViewModifier {
    @Environment(\.revealed) private var revealed
    @State private var visible = false
    @State private var seen = false
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .environment(\.revealed, revealed && seen)
            .onScrollVisibilityChange(threshold: 0.4) { v in visible = v; if v { seen = true } }
            .onAppear { if visible { seen = true } }
            .onDisappear { seen = false }
        #else
        content
        #endif
    }
}

/// Cards rise and fade in as a screen appears, one after another.
struct AppearEffect: ViewModifier {
    var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 26)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96, anchor: .top)
            .onReveal { withAnimation(Motion.spring.delay(Double(min(index, 8)) * 0.055)) { shown = true } } reset: { shown = false }
    }
}

extension View {
    /// A Done button above the keyboard that closes it, whichever field is typing.
    @ViewBuilder func keyboardDone() -> some View {
        #if os(iOS)
        self.toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }.fontWeight(.semibold)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        #else
        self
        #endif
    }

    func appear(_ index: Int = 0) -> some View { modifier(AppearEffect(index: index)) }
    func onReveal(_ play: @escaping () -> Void, reset: @escaping () -> Void = {}) -> some View { modifier(RevealEffect(play: play, reset: reset)) }

    /// Cards ease in as they scroll onto the screen. A card is fully sharp once a little of it shows, so cards
    /// taller than the screen never stay faded.
    func scrollFade() -> some View {
        visualEffect { content, g in
            let f = g.frame(in: .scrollView(axis: .vertical))
            let screen = g.bounds(of: .scrollView(axis: .vertical))?.height ?? .infinity
            let visible = min(f.maxY, screen) - max(f.minY, 0)
            let p = min(1, max(0, visible / max(1, min(f.height, 110))))
            return content
                .opacity(0.35 + 0.65 * p)
                .scaleEffect(1 - min(0.05, 14 / max(f.height, 1)) * (1 - p))
        }
    }

    /// iPhone: the zoom transition's source (the thing you tap) and destination. No-ops on the Mac.
    @ViewBuilder func zoomSource(_ id: some Hashable, in ns: Namespace.ID) -> some View {
        #if os(iOS)
        self.matchedTransitionSource(id: id, in: ns)
        #else
        self
        #endif
    }
    @ViewBuilder func zoomFrom(_ id: some Hashable, in ns: Namespace.ID) -> some View {
        #if os(iOS)
        self.navigationTransition(.zoom(sourceID: id, in: ns))
        #else
        self
        #endif
    }

    /// For cards further down a page: animations inside wait until the card is on screen.
    func revealWhenSeen() -> some View { modifier(RevealWhenSeen()) }

    /// SF Symbol bounces once each time it appears.
    func bounceOnAppear(delay: Double = 0.15) -> some View { modifier(BounceOnAppear(delay: delay)) }
}

struct BounceOnAppear: ViewModifier {
    var delay: Double
    @State private var tick = 0
    func body(content: Content) -> some View {
        content
            .symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: tick)
            .onReveal { Task { try? await Task.sleep(for: .seconds(delay)); tick += 1 } }
    }
}

/// One slice of a donut, drawn as an arc band. Its angles animate, so slices sweep in and morph between months.
struct DonutSlice: Shape {
    var start: Double   // 0...1 around the circle, from 12 o'clock
    var end: Double
    var thickness: CGFloat
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set { start = newValue.first; end = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let outer = min(rect.width, rect.height) / 2, inner = outer - thickness
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let full = (end - start) * 2 * .pi
        guard full > 0.0001 else { return Path() }
        // The same gap along the whole edge, and corners that shrink with the slice so slivers stay visible.
        let whole = end - start > 0.9999
        let gap: CGFloat = whole ? 0 : min(1.5, full * inner * 0.2)
        let from = start * 2 * .pi - .pi / 2, to = end * 2 * .pi - .pi / 2
        let o0 = from + gap / outer, o1 = to - gap / outer, i0 = from + gap / inner, i1 = to - gap / inner
        let k = whole ? 0 : max(0, min(6, thickness / 2, (i1 - i0) * inner * 0.45))
        func at(_ r: CGFloat, _ a: Double) -> CGPoint { CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        var p = Path()
        p.addArc(center: c, radius: outer, startAngle: .radians(o0 + k / outer), endAngle: .radians(o1 - k / outer), clockwise: false)
        p.addQuadCurve(to: at(outer - k, o1), control: at(outer, o1))
        p.addLine(to: at(inner + k, i1))
        p.addQuadCurve(to: at(inner, i1 - k / inner), control: at(inner, i1))
        p.addArc(center: c, radius: inner, startAngle: .radians(i1 - k / inner), endAngle: .radians(i0 + k / inner), clockwise: true)
        p.addQuadCurve(to: at(inner + k, i0), control: at(inner, i0))
        p.addLine(to: at(outer - k, o0))
        p.addQuadCurve(to: at(outer, o0 + k / outer), control: at(outer, o0))
        p.closeSubpath()
        return p
    }
}

/// A donut chart drawn with plain shapes (no Swift Charts layout to go wrong). Slices sweep in on appear.
struct DonutChart: View {
    struct Item: Identifiable { let id: String; let value: Double; let color: Color }
    var items: [Item]
    var highlighted: String?
    var thickness: CGFloat = 30
    var onPick: ((String) -> Void)? = nil   // tap a slice
    @State private var progress = 0.0

    var body: some View {
        let total = max(items.reduce(0) { $0 + $1.value }, 0.0001)
        var acc = 0.0
        let spans: [(Item, Double, Double)] = items.map { it in
            let s = acc; acc += it.value / total; return (it, s, acc)
        }
        ZStack {
            Circle().stroke(Color.primary.opacity(0.06), lineWidth: thickness).padding(thickness / 2).opacity(1 - progress)
            ForEach(spans, id: \.0.id) { it, s, e in
                DonutSlice(start: s * progress, end: e * progress, thickness: thickness)
                    .fill(it.color.gradient)
                    .opacity(highlighted == nil || highlighted == it.id ? 1 : 0.3)
                    .scaleEffect(highlighted == it.id ? 1.04 : 1)
            }
        }
        .animation(Motion.spring, value: highlighted)
        .onReveal { withAnimation(.spring(response: 0.9, dampingFraction: 0.88).delay(0.1)) { progress = 1 } } reset: { progress = 0 }
        .overlay {
            if let onPick {
                GeometryReader { g in
                    Color.clear.contentShape(Circle()).onTapGesture { p in
                        let dx = p.x - g.size.width / 2, dy = p.y - g.size.height / 2
                        // Only the ring itself counts, not the number in the middle.
                        guard hypot(dx, dy) > min(g.size.width, g.size.height) / 2 - thickness - 10 else { return }
                        var turn = atan2(dx, -dy) / (2 * .pi)   // 0 at 12 o'clock, clockwise
                        if turn < 0 { turn += 1 }
                        if let hit = spans.first(where: { turn >= $0.1 && turn < $0.2 }) { onPick(hit.0.id) }
                    }
                }
            }
        }
    }
}

struct Pill: View {
    var text: String
    var strong = false
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(strong ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
            .background(strong ? Color.primary : Color.primary.opacity(0.08), in: Capsule())
    }
}

/// Filled button in the app's ink colour: black with white text in light mode, white with black text in
/// dark mode. The label always uses the opposite of the fill, so it can never be white on white.
struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .foregroundStyle(.background)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension ButtonStyle where Self == InkButtonStyle {
    static var ink: InkButtonStyle { InkButtonStyle() }
}
