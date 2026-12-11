#if os(iOS)
import AppIntents
import LocalAuthentication
import SwiftUI
import UIKit
import UserNotifications

// Face ID lock, spending alerts, the month recap and quick cash logging (Siri, Action Button, app icon).

/// One engine for the whole app, shared by the screens and by Siri / Action Button cash logging.
enum SharedEngine {
    static let engine = LocalEngine(store: LocalStore())

    static func logCash(_ amount: Double, _ note: String, category: String? = nil) async throws {
        let desc = note.trimmingCharacters(in: .whitespaces).isEmpty ? "Cash" : note.trimmingCharacters(in: .whitespaces)
        await engine.add(Day.today, -abs(amount), desc, "cash", hint: desc, txId: UUID().uuidString.lowercased(), category: category)
        try await engine.commit()
        await MainActor.run { NotificationCenter.default.post(name: .sproutDataChanged, object: nil) }
    }
}

extension Notification.Name { static let sproutDataChanged = Notification.Name("sproutDataChanged") }

enum Prefs {
    static let faceID = "faceIDLock"
    static let purchaseAlerts = "alertsPurchases"
    static let budgetAlerts = "alertsBudgets"
    static let recapReminder = "recapReminder"
    static let recapShown = "recapShownFor"
    static func on(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// App-wide things any part of the app (or Siri, or a notification) can ask for.
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var locked = Prefs.on(Prefs.faceID)
    @Published var quickCash = false
    @Published var recapMonth: String?
    @Published var celebrations = 0         // confetti, for rare wins like a bill being fully paid back
}

// MARK: Notifications

enum Notifications {
    static func post(id: String, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    /// 9:00 on the 1st of every month: "Your monthly recap is ready".
    static func scheduleRecapReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["recap-monthly"])
        guard Prefs.on(Prefs.recapReminder) else { return }
        let c = UNMutableNotificationContent()
        c.title = "Your month in Sprout"
        c.body = "Your recap is ready: what you spent, where it went and which budgets you kept."
        c.sound = .default
        var when = DateComponents(); when.day = 1; when.hour = 9
        center.add(UNNotificationRequest(identifier: "recap-monthly", content: c,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    // Show alerts even while Sprout is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard r.notification.request.identifier.hasPrefix("recap") else { return }
        await MainActor.run {
            AppRouter.shared.recapMonth = AppModel.monthString(Calendar.current.date(byAdding: .month, value: -1, to: Date())!)
        }
    }
}

// MARK: App icon quick action ("Log cash" when you long-press Sprout)

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        application.shortcutItems = [UIApplicationShortcutItem(type: QuickActions.logCash, localizedTitle: "Log cash",
                                                               localizedSubtitle: "Add a cash purchase",
                                                               icon: UIApplicationShortcutIcon(systemImageName: "banknote"))]
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.handle(item) }
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        QuickActions.handle(item)
        completionHandler(true)
    }
}

enum QuickActions {
    static let logCash = "local.sprout.logcash"
    static func handle(_ item: UIApplicationShortcutItem) {
        guard item.type == logCash else { return }
        Task { @MainActor in AppRouter.shared.quickCash = true }
    }
}

// MARK: Siri and the Action Button

/// "Log cash in Sprout": opens straight to the quick cash screen. Put it on the Action Button:
/// Settings → Action Button → Shortcut → Sprout → Log cash.
struct OpenLogCashIntent: AppIntent {
    static var title: LocalizedStringResource = "Log cash"
    static var description = IntentDescription("Open Sprout's quick cash screen.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        AppRouter.shared.quickCash = true
        return .result()
    }
}

/// "Add a cash purchase in Sprout": Siri asks how much, and it's logged without opening the app.
struct LogCashIntent: AppIntent {
    static var title: LocalizedStringResource = "Add cash purchase"
    static var description = IntentDescription("Log a cash purchase in Sprout without opening the app.")
    @Parameter(title: "Amount (€)", requestValueDialog: "How much did you pay in cash?") var amount: Double
    @Parameter(title: "What for") var note: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard amount > 0, amount <= 5000 else { throw $amount.needsValueError("Say an amount between 1 and 5,000 euros.") }
        try await SharedEngine.logCash(amount, note ?? "Cash")
        return .result(dialog: "Logged \(Money.format(amount)) cash\(note.map { " for \($0)" } ?? "").")
    }
}

struct SproutShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenLogCashIntent(), phrases: ["Log cash in \(.applicationName)", "Quick cash in \(.applicationName)"],
                    shortTitle: "Log cash", systemImageName: "banknote")
        AppShortcut(intent: LogCashIntent(), phrases: ["Add a cash purchase in \(.applicationName)", "I paid cash in \(.applicationName)"],
                    shortTitle: "Add cash purchase", systemImageName: "eurosign.circle")
    }
}

// MARK: Quick cash screen

struct QuickCashSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var note = ""
    @State private var category: String?
    @State private var logged = 0
    @FocusState private var noteFocused: Bool
    private let quick: [(String, String, String)] = [("dining", "Eating out", "fork.knife"), ("groceries", "Groceries", "cart"),
                                                     ("fun", "Going out", "music.note"), ("transport", "Transport", "tram"),
                                                     ("shopping", "Shopping", "bag"), ("other", "Other", "ellipsis")]
    var value: Double { Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                VStack(spacing: 4) {
                    BigAmount(amount: amount, caption: "Cash spent")
                    if let c = model.state?.cash, !noteFocused {
                        Text("In your wallet: \(Money.format(c.balance))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)

                TextField("What for? e.g. kebab", text: $note).focused($noteFocused).submitLabel(.done)
                    .padding(12).background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(quick, id: \.0) { id, label, icon in
                        let on = category == id
                        Button { withAnimation(Motion.quick) { category = on ? nil : id } } label: {
                            VStack(spacing: 6) {
                                Image(systemName: icon).font(.body).frame(height: 22)
                                Text(label).font(.caption).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .foregroundStyle(on ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
                            .background(on ? Color.primary : Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.press)
                    }
                }
                Spacer(minLength: 0)
                if !noteFocused { AmountKeypad(amount: $amount).transition(.move(edge: .bottom).combined(with: .opacity)) }
                Button {
                    Task {
                        try? await SharedEngine.logCash(value, note, category: category)
                        logged += 1
                        model.message = "Logged \(Money.format(value)) cash\(note.isEmpty ? "" : " · \(note)")"
                        dismiss()
                    }
                } label: { Text("Log \(value > 0 ? Money.format(value) : "cash")").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .disabled(!(value > 0 && value <= 5000))
            }
            .padding(20)
            .animation(Motion.spring, value: noteFocused)
            .navigationTitle("Log cash").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sensoryFeedback(.success, trigger: logged)
        }
        .presentationDetents([.large])
    }
}

// MARK: Face ID lock

/// Holds the lock and the app-switcher cover in a window above the whole app. A cover inside the app's own
/// screens would sit underneath any open sheet.
@MainActor
final class Shield: ObservableObject {
    enum Cover { case none, privacy, lock }
    static let shared = Shield()
    @Published private(set) var cover = Cover.none
    private var window: UIWindow?

    func show(_ c: Cover) {
        guard c != cover else { return }
        cover = c
        if c == .none {
            guard let w = window else { return }
            UIView.animate(withDuration: 0.35, delay: 0, options: .curveEaseOut) { w.alpha = 0 } completion: { _ in
                if self.cover == .none { w.isHidden = true; self.window = nil }
            }
            return
        }
        if window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1
            let host = UIHostingController(rootView: ShieldView())
            host.view.backgroundColor = .clear
            w.rootViewController = host
            w.accessibilityViewIsModal = true
            window = w
        }
        if c == .lock {   // the keyboard floats above every window, so put it away
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        window?.layer.removeAllAnimations()
        window?.alpha = 1
        window?.isHidden = false
    }
}

struct ShieldView: View {
    @ObservedObject private var shield = Shield.shared
    @State private var last = Shield.Cover.privacy     // stays drawn while the window fades out
    @AppStorage(Appearance.key) private var appearance = Appearance.dark.rawValue
    var body: some View {
        ZStack {
            if (shield.cover == .none ? last : shield.cover) == .lock { LockScreen() } else { PrivacyCover() }
        }
        .onChange(of: shield.cover, initial: true) { _, c in if c != .none { last = c } }
        .tint(Theme.accent)
        .preferredColorScheme((Appearance(rawValue: appearance) ?? .dark).scheme)
    }
}

/// Hides your numbers in the app switcher.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            SproutLogo().frame(width: 64, height: 64)
        }
    }
}

// MARK: Month recap

struct Recap: Codable {
    struct Cat: Codable, Hashable { let id: String; let label: String; let amount: Double }
    struct Over: Codable, Hashable { let label: String; let over: Double }
    struct Store: Codable { let name: String; let amount: Double; let count: Int }
    struct Big: Codable { let name: String; let amount: Double; let date: String }
    let month: String, spent: Double, income: Double, saved: Double
    let prevMonth: String, prevSpent: Double, bills: Double, everyday: Double, budget: Double
    let kept: Int, budgeted: Int, over: [Over], categories: [Cat]
    let purchases: Int, spendDays: Int, noSpendDays: Int, days: Int, stores: Int
    let topStore: Store?, biggest: Big?
}

/// A number that rolls up from zero when its page appears.
struct CountUp: View {
    let value: Double
    var font: Font = .system(size: 54, weight: .bold, design: .rounded)
    @State private var shown = 0.0
    var body: some View {
        CountingText(value: shown, whole: true).font(font)
            .onAppear { shown = 0; withAnimation(Motion.fill.delay(0.2)) { shown = value } }
            .onDisappear { shown = 0 }
    }
}

struct RecapView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let month: String
    @State private var recap: Recap?
    @State private var page = 0
    @State private var wins = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let r = recap {
                TabView(selection: $page) {
                    page1(r).tag(0)
                    page2(r).tag(1)
                    page3(r).tag(2)
                    page4(r).tag(3)
                    page5(r).tag(4)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .sensoryFeedback(.selection, trigger: page)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).padding(10).background(.white.opacity(0.15), in: Circle())
            }
            .padding(.trailing, 16).padding(.top, 8)
            .accessibilityLabel("Close recap")
        }
        .foregroundStyle(.white)
        .overlay { Confetti(trigger: wins) }
        .onChange(of: page) { _, p in if p == 3, let r = recap, r.budgeted > 0, r.over.isEmpty { wins += 1 } }
        .preferredColorScheme(.dark)
        .task { recap = try? await model.api.get("api/recap", query: ["month": month]) }
    }

    func pageShell<C: View>(_ kicker: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(kicker).font(.headline).foregroundStyle(Theme.accent).appear(0)
            content()
            Spacer(); Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func page1(_ r: Recap) -> some View {
        pageShell("Your \(Dates.month(r.month))") {
            Text("You spent").font(.title2.weight(.semibold)).appear(1)
            CountUp(value: r.spent).appear(2)
            if r.prevSpent > 0 {
                let d = r.spent - r.prevSpent
                Label("\(Money.format(abs(d), whole: true)) \(d > 0 ? "more" : "less") than \(Dates.month(r.prevMonth).components(separatedBy: " ")[0])",
                      systemImage: d > 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.headline).foregroundStyle(d > 0 ? Color.white.opacity(0.85) : Theme.brandLight).appear(3)
            }
            HStack(spacing: 24) {
                stat("Bills", r.bills); stat("Everyday", r.everyday)
            }.appear(4)
            if r.income > 0 { Text("\(Money.format(r.income, whole: true)) came in.").font(.subheadline).opacity(0.8).appear(5) }
        }
    }

    func page2(_ r: Recap) -> some View {
        pageShell("Where it went") {
            let items = r.categories.map { c in DonutChart.Item(id: c.id, value: c.amount, color: Theme.style(c.id).color) }
            DonutChart(items: items, highlighted: nil, thickness: 26).frame(width: 190, height: 190)
                .frame(maxWidth: .infinity).appear(1)
            VStack(spacing: 10) {
                ForEach(Array(r.categories.enumerated()), id: \.element) { i, c in
                    HStack {
                        Circle().fill(Theme.style(c.id).color).frame(width: 10, height: 10)
                        Text(c.label); Spacer()
                        Text(Money.format(c.amount, whole: true)).monospacedDigit()
                    }
                    .font(.subheadline).appear(i + 2)
                }
            }
        }
    }

    func page3(_ r: Recap) -> some View {
        pageShell("Your favourite store") {
            if let s = r.topStore {
                HStack(spacing: 14) {
                    StoreMark(store: s.name, category: "shopping", size: 56)
                    Text(s.name).font(.system(size: 34, weight: .bold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.6)
                }.appear(1)
                Text("\(Money.format(s.amount, whole: true)) over \(s.count) visit\(s.count == 1 ? "" : "s")").font(.title3).appear(2)
            }
            if let b = r.biggest {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Biggest purchase").font(.caption.weight(.semibold)).opacity(0.7)
                    Text("\(Money.format(b.amount)) at \(b.name), \(Dates.short(b.date))").font(.headline)
                }.padding(.top, 12).appear(3)
            }
            Text("You shopped at \(r.stores) different places.").font(.subheadline).opacity(0.8).appear(4)
        }
    }

    func page4(_ r: Recap) -> some View {
        pageShell("Budgets") {
            if r.budgeted > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(r.kept)").font(.system(size: 64, weight: .bold, design: .rounded))
                    Text("of \(r.budgeted) kept").font(.title2.weight(.semibold))
                }.appear(1)
                Meter(fraction: Double(r.kept) / Double(max(1, r.budgeted)), tint: Theme.brandLight, height: 10).appear(2)
                if r.over.isEmpty {
                    Text("Every category stayed within budget. Brilliant.").font(.headline).appear(3)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Went over").font(.caption.weight(.semibold)).opacity(0.7)
                        ForEach(r.over.prefix(4), id: \.self) { o in
                            HStack { Text(o.label); Spacer(); Text("+\(Money.format(o.over, whole: true))").monospacedDigit() }.font(.subheadline)
                        }
                    }.appear(3)
                }
            } else {
                Text("Set your budgets in the Budget tab to see how you did each month.").font(.headline).appear(1)
            }
        }
    }

    func page5(_ r: Recap) -> some View {
        pageShell("Habits") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(r.noSpendDays)").font(.system(size: 64, weight: .bold, design: .rounded))
                Text("no-spend days").font(.title2.weight(.semibold))
            }.appear(1)
            Text("\(r.purchases) purchases on \(r.spendDays) of \(r.days) days.").font(.title3).appear(2)
            if r.saved > 0 { Text("You moved \(Money.format(r.saved, whole: true)) to savings.").font(.headline).foregroundStyle(Theme.brandLight).appear(3) }
            Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(InkOnDarkStyle()).padding(.top, 24).appear(4)
        }
    }

    func stat(_ label: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).opacity(0.7)
            Text(Money.format(v, whole: true)).font(.title3.weight(.semibold)).monospacedDigit()
        }
    }
}

/// White button with black text, for the dark recap.
struct InkOnDarkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.vertical, 14)
            .foregroundStyle(.black).background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(Motion.quick, value: configuration.isPressed)
    }
}

/// A store's initial in a rounded square (the recap's "favourite store").
struct StoreLogo: View {
    let name: String
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)
            .overlay(Text(String(name.prefix(1)).uppercased()).font(.title.weight(.bold)).foregroundStyle(Theme.brandDark))
    }
}

// MARK: Settings sections

struct SecurityAlertsSettings: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Prefs.faceID) private var faceID = true
    @AppStorage(Prefs.purchaseAlerts) private var purchases = true
    @AppStorage(Prefs.budgetAlerts) private var budgetWarn = true
    @AppStorage(Prefs.recapReminder) private var recapReminder = true
    @State private var hasPasscode = AppPasscode.isSet
    @State private var editPasscode = false

    var body: some View {
        Section {
            Toggle("Lock with Face ID", isOn: $faceID)
            if faceID { Button(hasPasscode ? "Change passcode" : "Create passcode") { editPasscode = true } }
        } header: { Text("Security") } footer: {
            Text("Sprout asks for Face ID when you open it, or your Sprout passcode if it doesn't recognise you. It also hides your numbers in the app switcher.")
        }
        .sheet(isPresented: $editPasscode, onDismiss: { hasPasscode = AppPasscode.isSet }) { PasscodeSheet() }
        Section {
            Toggle("New purchases", isOn: $purchases)
            Toggle("Budget warnings (80% and 100%)", isOn: $budgetWarn)
            Toggle("Monthly recap on the 1st", isOn: $recapReminder)
                .onChange(of: recapReminder) { _, _ in Notifications.scheduleRecapReminder() }
        } header: { Text("Alerts") } footer: {
            Text("Purchase alerts arrive when Sprout syncs with your bank: when you open it, pull to refresh, or when iOS gives it background time.")
        }
        Section {
            NavigationLink { InstantStoresGuide() } label: { Label("Instant store names", systemImage: "bolt.fill") }
        } footer: { Text("See the store the moment you pay with Apple Pay, instead of days later.") }
        Section {
            Button { AppRouter.shared.quickCash = true } label: { Label("Log cash now", systemImage: "banknote") }
            Button {
                let last = AppModel.monthString(Calendar.current.date(byAdding: .month, value: -1, to: Date())!)
                AppRouter.shared.recapMonth = last
            } label: { Label("See last month's recap", systemImage: "sparkles") }
        } header: { Text("Quick cash & recap") } footer: {
            Text("Action Button: open Settings → Action Button → Shortcut → Sprout → Log cash. You can also say “Log cash in Sprout” to Siri, or long-press the Sprout icon.")
        }
    }
}
#endif
