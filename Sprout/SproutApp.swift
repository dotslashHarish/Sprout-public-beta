import SwiftUI
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

@main
struct SproutApp: App {
    @StateObject private var model = AppModel()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    #endif
    #if os(macOS)
    @StateObject private var backend = Backend()
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Sprout", id: "main") {
            // Same interface as the website, running inside the app.
            MacWebRoot()
                .environmentObject(model)
                .environmentObject(backend)
                .overlay(alignment: .bottom) { Toast().environmentObject(model) }
                .frame(minWidth: 900, minHeight: 620)
                .task {
                    await backend.start()
                    await model.refresh()
                    WeeklyReminder.schedule()
                }
        }
        .defaultSize(width: 1200, height: 860)
        .windowToolbarStyle(.unifiedCompact)
        Settings {
            TabView {
                MacSettingsView().tabItem { Label("General", systemImage: "gearshape") }
                PairingView().tabItem { Label("iPhone", systemImage: "iphone") }
            }
            .environmentObject(model)
            .environmentObject(backend)
            .frame(width: 560, height: 480)
        }
        MenuBarExtra {
            MenuBarContent().environmentObject(model)
        } label: {
            Image(systemName: "leaf.fill")
        }
        .menuBarExtraStyle(.window)
        #else
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task { await model.launch(); WeeklyReminder.schedule(); Notifications.scheduleRecapReminder() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.cameBack(); Task { await model.openedSync(); model.checkRecap() }
            case .background:
                model.wentAway()
                Task { try? await model.shielded { await CloudBackup.shared.backUp(engine: model.engine); await GoogleSync.shared.save(engine: model.engine) } }   // a fresh copy whenever you leave
                BackgroundSync.schedule()
                if Prefs.on(Prefs.faceID) { AppRouter.shared.locked = true }  // locks again whenever you leave the app
            default: break
            }
        }
        .backgroundTask(.appRefresh(BackgroundSync.id)) {
            BackgroundSync.schedule()
            await model.syncIfDue()
        }
        #endif
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case overview, transactions, stores, reports, banks, phone, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .transactions: "Transactions"
        case .stores: "Stores"
        case .reports: "Weekly reports"
        case .banks: "Banks"
        case .phone: "iPhone"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .transactions: "list.bullet"
        case .stores: "storefront"
        case .reports: "calendar"
        case .banks: "building.columns"
        case .phone: "iphone"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: Pane? = .overview
    @State private var splash = true
    @AppStorage(Appearance.key) private var appearance = Appearance.dark.rawValue  // mostly dark by default
    #if os(iOS)
    @ObservedObject private var router = AppRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    #endif

    var body: some View {
        content
            .tint(Theme.accent)
            .scrollIndicators(.never)       // no scroll bars on any screen
            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            .preferredColorScheme((Appearance(rawValue: appearance) ?? .dark).scheme)
            .overlay(alignment: .bottom) { Toast().animation(Motion.spring, value: model.message) }
    }

    #if os(iOS)
    private var shield: Shield.Cover {
        if splash || !model.isPaired { return .none }
        if router.locked && Prefs.on(Prefs.faceID) { return .lock }
        return scenePhase == .active ? .none : .privacy
    }
    #endif

    private func endSplash() {
        guard splash else { return }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { splash = false }
    }

    @ViewBuilder var content: some View {
        #if os(macOS)
        NavigationSplitView {
            List(selection: $selection) {
                HStack(spacing: 8) {
                    SproutLogo().frame(width: 22, height: 22)
                    Text("Sprout").font(.title3.weight(.bold))
                }
                .padding(.bottom, 6)
                .selectionDisabled()
                ForEach(Pane.allCases) { s in Label(s.title, systemImage: s.icon).tag(s) }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            NavigationStack { detail(for: selection ?? .overview) }
                .toolbar {
                    ToolbarItemGroup {
                        Button { Task { await model.shiftMonth(-1) } } label: { Image(systemName: "chevron.left") }
                        Text(Dates.month(model.month)).font(.headline).frame(minWidth: 130)
                        Button { Task { await model.shiftMonth(1) } } label: { Image(systemName: "chevron.right") }
                        Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
        }
        #else
        if !model.isPaired {
            WelcomeView()
        } else {
            ZStack {
            TabView {
                Tab("Overview", systemImage: "square.grid.2x2") { NavigationStack { OverviewView() }.id(model.freshStart) }
                Tab("Transactions", systemImage: "list.bullet.rectangle") { NavigationStack { TransactionsTab() }.id(model.freshStart) }
                Tab("Insights", systemImage: "chart.bar.xaxis") { NavigationStack { InsightsTab() }.id(model.freshStart) }
                Tab("Budget", systemImage: "chart.pie") { NavigationStack { BudgetView() }.id(model.freshStart) }
                Tab("Cash", systemImage: "banknote") { NavigationStack { CashView() }.id(model.freshStart) }
            }
            .environment(\.revealed, !splash && !(router.locked && Prefs.on(Prefs.faceID)))
            .tabBarMinimizeBehavior(.onScrollDown)   // Liquid Glass tab bar shrinks while you scroll, returns when you scroll up
            .scaleEffect(splash ? 0.96 : 1)
            .opacity(splash ? 0 : 1)
            if splash {
                SplashView { endSplash() }
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .opacity.combined(with: .scale(scale: 1.12)).combined(with: .offset(y: -40))))
            }
            }
            // The lock sits in its own window, so it also covers open sheets and the recap.
            .onChange(of: shield, initial: true) { _, s in Shield.shared.show(s) }
            .overlay { Confetti(trigger: router.celebrations) }
            .animation(Motion.spring, value: router.locked)
            // Nothing opens over the launch screen: by the time it ends, the lock is up.
            .sheet(isPresented: Binding(get: { router.quickCash && !splash }, set: { router.quickCash = $0 })) { QuickCashSheet() }
            .fullScreenCover(item: Binding(get: { splash ? nil : router.recapMonth.map(RecapMonth.init) },
                                           set: { router.recapMonth = $0?.id })) { m in RecapView(month: m.id) }
            .task {
                try? await Task.sleep(for: .seconds(4))   // the launch animation ends it; this is only a safety net
                endSplash()
            }
        }
        #endif
    }

    #if os(macOS)
    @ViewBuilder func detail(for s: Pane) -> some View {
        switch s {
        case .overview: OverviewView()
        case .transactions: TransactionsView()
        case .stores: StoresView()
        case .reports: ReportsView()
        case .banks: BanksView()
        case .phone: PairingView()
        case .settings: MacSettingsView()
        }
    }
    #endif
}

/// Short confirmation or error at the bottom of the window.
struct Toast: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let m = model.message {
            Text(m)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 11)
                #if os(iOS)
                .glassEffect(.regular, in: Capsule())
                #else
                .background(.regularMaterial, in: Capsule())
                #endif
                .padding(.bottom, 90)
                .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.85)))
                .task(id: m) {
                    try? await Task.sleep(for: .seconds(4))
                    if model.message == m { withAnimation { model.message = nil } }
                }
        }
    }
}

/// A Monday-morning nudge to look at last week's report and this week's challenges.
enum WeeklyReminder {
    static func schedule() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Your week in Sprout"
            content.body = "See how last week went and your three challenges for this week."
            var when = DateComponents()
            when.weekday = 2  // Monday
            when.hour = 9
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
            center.add(UNNotificationRequest(identifier: "sprout.weekly", content: content, trigger: trigger))
        }
    }
}

#if os(iOS)
/// Asks iOS for a little background time about every 6 hours to pull new bank transactions.
/// iOS decides when (it favours times you usually open the app and when the phone is charging).
enum BackgroundSync {
    static let id = "local.sprout.public.refresh"
    static func schedule() {
        let req = BGAppRefreshTaskRequest(identifier: id)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(req)
    }
}
#endif

/// Launch: a soft glow blooms, the stem draws itself upward, the small leaf then the big leaf unfurl with a
/// gentle spring, "Sprout" writes in letter by letter, then everything lifts away as the app settles in.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false
    @State private var stem: CGFloat = 0
    @State private var smallLeaf = false
    @State private var bigLeaf = false
    @State private var letters = 0
    @State private var tagline = false
    private let word = Array("Sprout")
    var onFinished: () -> Void = {}

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            // Soft green light behind the logo.
            RadialGradient(colors: [Theme.brand.opacity(0.28), Theme.brandLight.opacity(0.10), .clear],
                           center: .center, startRadius: 4, endRadius: 190)
                .frame(width: 380, height: 380)
                .scaleEffect(glow ? 1 : 0.4)
                .opacity(glow ? 1 : 0)
                .blur(radius: 8)
                .offset(y: -34)

            VStack(spacing: 18) {
                ZStack {
                    LeafShape.stem.trim(from: 0, to: stem)
                        .stroke(Theme.brandDark, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    LeafShape.small.fill(Theme.brandLight)
                        .scaleEffect(smallLeaf ? 1 : 0.01, anchor: UnitPoint(x: 32 / 64, y: 37 / 64))
                        .rotationEffect(.degrees(smallLeaf ? 0 : 35), anchor: UnitPoint(x: 32 / 64, y: 37 / 64))
                        .opacity(smallLeaf ? 1 : 0)
                    LeafShape.big.fill(LinearGradient(colors: [Theme.brandLight, Theme.brand], startPoint: .topTrailing, endPoint: .bottomLeading))
                        .scaleEffect(bigLeaf ? 1 : 0.01, anchor: UnitPoint(x: 32 / 64, y: 31 / 64))
                        .rotationEffect(.degrees(bigLeaf ? 0 : -40), anchor: UnitPoint(x: 32 / 64, y: 31 / 64))
                        .opacity(bigLeaf ? 1 : 0)
                }
                .frame(width: 110, height: 110)
                .shadow(color: Theme.brand.opacity(bigLeaf ? 0.25 : 0), radius: 18, y: 8)

                HStack(spacing: 0) {
                    ForEach(Array(word.enumerated()), id: \.offset) { i, ch in
                        Text(String(ch))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .opacity(i < letters ? 1 : 0)
                            .offset(y: i < letters ? 0 : 12)
                            .blur(radius: i < letters ? 0 : 6)
                    }
                }
                Text("Watch your money grow")
                    .font(.footnote).foregroundStyle(.secondary)
                    .opacity(tagline ? 1 : 0)
                    .offset(y: tagline ? 0 : 6)
            }
            .offset(y: -20)
        }
        // Maker credit, like Anthropic under Claude: sits at the bottom while Sprout grows in the middle.
        .overlay(alignment: .bottom) { ParallaxCredit().padding(.bottom, 28) }
        .onAppear(perform: play)
    }

    private func play() {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { glow = true; stem = 1; smallLeaf = true; bigLeaf = true; letters = word.count; tagline = true } completion: { onFinished() }
            return
        }
        withAnimation(.easeOut(duration: 0.9)) { glow = true }
        withAnimation(.easeOut(duration: 0.45).delay(0.1)) { stem = 1 }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.62).delay(0.38)) { smallLeaf = true }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.6).delay(0.52)) { bigLeaf = true }
        for i in 1...word.count {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.62 + Double(i) * 0.06)) { letters = i }
        }
        // Ends when the last piece has really been drawn, so a slow launch never cuts it short.
        withAnimation(.easeOut(duration: 0.4).delay(1.05)) { tagline = true } completion: { onFinished() }
    }
}

/// The Parallax mark: three rounded layers that start stacked and slide apart at different speeds,
/// the way near and far things move in a parallax scroll.
struct ParallaxMark: View {
    var spread: CGFloat = 1          // 0 = stacked, 1 = fully apart
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            let side = s * 0.62, step = s * 0.19, r = s * 0.17
            ZStack {
                ForEach(0..<3) { i in
                    let depth = CGFloat(i - 1)                  // -1 far, 0 middle, 1 near
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(Color.primary.opacity([0.22, 0.5, 1][i]))
                        .frame(width: side, height: side)
                        .offset(x: depth * step * spread, y: -depth * step * spread)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The Parallax mark and wordmark, shown along the bottom of the launch screen.
struct ParallaxCredit: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var spread: CGFloat = 0

    var body: some View {
        HStack(spacing: 9) {
            ParallaxMark(spread: spread).frame(width: 24, height: 24)
            Text("Parallax")
                .font(.system(size: 19, weight: .semibold))
                .tracking(1.4)
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Parallax")
        .onAppear {
            if reduceMotion { shown = true; spread = 1; return }
            withAnimation(.easeOut(duration: 0.5).delay(0.2)) { shown = true }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.35)) { spread = 1 }
        }
    }
}

/// The Sprout logo's three parts in its 64×64 design grid, so each can animate on its own.
struct LeafShape: Shape {
    enum Part { case stem, small, big }
    let part: Part
    static let stem = LeafShape(part: .stem), small = LeafShape(part: .small), big = LeafShape(part: .big)

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 64
        let ox = rect.midX - 32 * s, oy = rect.midY - 32 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        switch part {
        case .stem:
            path.move(to: p(32, 56)); path.addLine(to: p(32, 31))
        case .small:
            path.move(to: p(32, 37)); path.addCurve(to: p(13, 20), control1: p(22, 37), control2: p(14, 31))
            path.addCurve(to: p(32, 37), control1: p(24, 20), control2: p(31, 26)); path.closeSubpath()
        case .big:
            path.move(to: p(32, 31)); path.addCurve(to: p(54, 8), control1: p(32, 18), control2: p(40, 9))
            path.addCurve(to: p(32, 31), control1: p(55, 22), control2: p(46, 31)); path.closeSubpath()
        }
        return path
    }
}

#if os(iOS)
struct RecapMonth: Identifiable { let id: String }
#endif
