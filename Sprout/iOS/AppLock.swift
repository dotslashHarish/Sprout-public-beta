#if os(iOS)
import CryptoKit
import LocalAuthentication
import SwiftUI
import UIKit

// Unlocking Sprout: Face ID first, then Sprout's own 4-digit passcode, typed right here in the app. (iOS doesn't let
// apps check the iPhone's passcode on their own screen.) The iPhone passcode is the way back in if you forget it.

/// Sprout's passcode. Only a salted hash is kept, in this iPhone's Keychain.
enum AppPasscode {
    static let length = 4
    static let maxFails = 5
    private static let item = "appPasscode", failItem = "appPasscodeFails"
    static let skipped = "passcodeSkipped"      // you chose "Not now"

    static var isSet: Bool { Keychain.get(item) != nil }
    /// Wrong codes in a row. Kept in the Keychain, so closing the app doesn't reset it.
    static var fails: Int {
        get { Int(Keychain.get(failItem) ?? "") ?? 0 }
        set { Keychain.set(newValue == 0 ? nil : String(newValue), for: failItem) }
    }

    private static func hash(_ code: String, _ salt: String) -> String {
        SHA256.hash(data: Data((salt + code).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func set(_ code: String) {
        let salt = UUID().uuidString
        Keychain.set(salt + ":" + hash(code, salt), for: item)
        fails = 0
    }
    static func matches(_ code: String) -> Bool {
        guard fails < maxFails, let parts = Keychain.get(item)?.split(separator: ":").map(String.init), parts.count == 2 else { return false }
        let ok = hash(code, parts[0]) == parts[1]
        fails = ok ? 0 : fails + 1
        return ok
    }
    static func clear() { Keychain.set(nil, for: item); fails = 0 }
}

/// Four dots and a number pad. Calls `onCode` once all four digits are in; return false to shake and start over.
struct PasscodePad: View {
    let title: String
    var message: String?
    var warn = false
    var faceID: (() -> Void)?
    let onCode: (String) -> Bool
    @State private var code = ""
    @State private var taps = 0
    @State private var wrong = 0
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: 30) {
            VStack(spacing: 10) {
                Text(title).font(.title3.weight(.semibold)).contentTransition(.opacity)
                Text(message ?? " ").font(.footnote).foregroundStyle(warn ? Theme.bad : .secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 22) {
                ForEach(0..<AppPasscode.length, id: \.self) { i in
                    Circle().fill(i < code.count ? Theme.accent : Color.primary.opacity(0.16)).frame(width: 15, height: 15)
                        .scaleEffect(i < code.count ? 1.15 : 1)
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: code)
            .keyframeAnimator(initialValue: 0.0, trigger: wrong) { v, x in v.offset(x: x) } keyframes: { _ in
                KeyframeTrack { for x in [-14.0, 12, -9, 6, 0] { CubicKeyframe(x, duration: 0.07) } }
            }
            .accessibilityElement().accessibilityLabel("\(code.count) of \(AppPasscode.length) digits entered")
            VStack(spacing: 16) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                    HStack(spacing: 24) { ForEach(row, id: \.self) { digit($0) } }
                }
                HStack(spacing: 24) {
                    side("faceid", "Use Face ID", shown: faceID != nil) { faceID?() }
                    digit("0")
                    side("delete.left", "Delete", shown: !code.isEmpty) { taps += 1; code.removeLast() }
                }
            }
            .opacity(enabled ? 1 : 0.35)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .sensoryFeedback(.error, trigger: wrong)
    }

    private func digit(_ d: String) -> some View {
        Button { add(d) } label: {
            Text(d).font(.system(size: 32, weight: .medium, design: .rounded)).foregroundStyle(Color.primary)
                .frame(width: 76, height: 76).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.press)
    }

    private func side(_ icon: String, _ label: String, shown: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.primary).frame(width: 76, height: 76).contentShape(Circle())
        }
        .buttonStyle(.press).opacity(shown ? 1 : 0).disabled(!shown).accessibilityLabel(label).accessibilityHidden(!shown)
    }

    private func add(_ d: String) {
        guard code.count < AppPasscode.length else { return }
        taps += 1
        code += d
        guard code.count == AppPasscode.length else { return }
        let full = code
        Task {
            try? await Task.sleep(for: .milliseconds(180))      // let the last dot fill in
            if !onCode(full) { wrong += 1 }
            code = ""
        }
    }
}

/// Choose a passcode, then type it again.
struct CreatePasscode: View {
    var onDone: () -> Void
    @State private var first: String?
    @State private var mismatch = false
    var body: some View {
        PasscodePad(title: first == nil ? "Create a Sprout passcode" : "Type it again",
                    message: mismatch ? "Those didn't match. Start again." : "You'll use it when Face ID doesn't recognise you.", warn: mismatch) { code in
            guard let f = first else { first = code; mismatch = false; return true }
            guard f == code else { first = nil; mismatch = true; return false }
            AppPasscode.set(code)
            onDone()
            return true
        }
    }
}

/// Covers the app until you unlock it: one Face ID try, then the passcode.
struct LockScreen: View {
    enum Stage { case face, code, create }
    @ObservedObject var router = AppRouter.shared
    @State private var stage = Stage.face
    @State private var fails = AppPasscode.fails
    @State private var busy = false
    @State private var asked = false            // Face ID asks by itself once
    @State private var noPhonePasscode = false
    private var blocked: Bool { fails >= AppPasscode.maxFails }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch stage {
            case .face:
                VStack(spacing: 18) {
                    SproutLogo().frame(width: 72, height: 72)
                    Text("Sprout is locked").font(.title3.weight(.semibold))
                    Button { faceID() } label: { Label("Unlock with Face ID", systemImage: "faceid") }.buttonStyle(.ink).disabled(busy)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            case .code:
                VStack(spacing: 22) {
                    PasscodePad(title: "Enter your passcode", message: codeMessage, warn: fails > 0, faceID: blocked ? nil : { faceID() }) { code in
                        let ok = AppPasscode.matches(code)
                        fails = AppPasscode.fails
                        if ok { open() }
                        return ok
                    }
                    .disabled(blocked)
                    if !noPhonePasscode {
                        Button(blocked ? "Use iPhone passcode" : "Forgot passcode?") { phonePasscode() }.font(.subheadline).disabled(busy)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            case .create:
                VStack(spacing: 22) {
                    CreatePasscode { open() }
                    Button("Not now") { UserDefaults.standard.set(true, forKey: AppPasscode.skipped); open() }.font(.subheadline)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 24)
        .background(Theme.bg.ignoresSafeArea())
        .animation(Motion.spring, value: stage)
        .onAppear { askOnce() }
        // Locked while you were away: Face ID can only ask once the app is in front again.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in askOnce() }
        // Only for an iPhone without a passcode: too many wrong codes means a minute's wait.
        .task(id: blocked && noPhonePasscode) {
            guard blocked && noPhonePasscode else { return }
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { AppPasscode.fails = AppPasscode.maxFails - 1; fails = AppPasscode.fails }
        }
    }

    private var codeMessage: String? {
        if blocked { return noPhonePasscode ? "Too many wrong codes. Wait a minute." : "Too many wrong codes. Use your iPhone passcode." }
        if fails > 0 { let n = AppPasscode.maxFails - fails; return "Wrong passcode. \(n) \(n == 1 ? "try" : "tries") left." }
        return nil
    }

    private func askOnce() {
        guard !asked, UIApplication.shared.applicationState == .active else { return }
        asked = true
        faceID()
    }

    /// Unlocks. The first time, you choose a passcode before going in.
    private func open() {
        AppPasscode.fails = 0
        if !AppPasscode.isSet && !UserDefaults.standard.bool(forKey: AppPasscode.skipped) { stage = .create; return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { router.locked = false }
    }

    private func usePasscode() {
        if AppPasscode.isSet { stage = .code } else { phonePasscode() }
    }

    private func faceID() {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = ""         // Sprout's own passcode screen comes next
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { usePasscode(); return }
        busy = true
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock your budget") { ok, error in
            Task { @MainActor in
                busy = false
                if ok { open(); return }
                switch (error as? LAError)?.code {
                case .systemCancel, .appCancel, .notInteractive: break      // interrupted by a call or leaving the app
                default: usePasscode()
                }
            }
        }
    }

    /// The iPhone's passcode, on Apple's screen: for a forgotten Sprout passcode, or before you've made one.
    private func phonePasscode() {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            guard (error as? LAError)?.code == .passcodeNotSet else { return }
            if AppPasscode.isSet { noPhonePasscode = true } else { open() }     // no passcode anywhere: nothing to check against
            return
        }
        guard let rule = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .devicePasscode, nil) else {
            standardCheck()
            return
        }
        busy = true
        ctx.evaluateAccessControl(rule, operation: .useItem, localizedReason: "Unlock your budget") { ok, error in
            Task { @MainActor in
                busy = false
                if ok { provedOwner(); return }
                switch (error as? LAError)?.code {
                case .userCancel, .systemCancel, .appCancel, .authenticationFailed: break
                default: standardCheck()        // never leave you locked out because that prompt couldn't open
                }
            }
        }
    }

    /// iOS's own unlock prompt: Face ID if it works, otherwise the iPhone passcode.
    private func standardCheck() {
        busy = true
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your budget") { ok, _ in
            Task { @MainActor in
                busy = false
                if ok { provedOwner() }
            }
        }
    }

    /// Forgot it? Then choose a new one.
    private func provedOwner() {
        if AppPasscode.isSet { AppPasscode.clear(); UserDefaults.standard.set(false, forKey: AppPasscode.skipped) }
        open()
    }
}

/// Settings: create the passcode, or change it after typing the current one.
struct PasscodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var proved = !AppPasscode.isSet
    @State private var fails = AppPasscode.fails
    var body: some View {
        NavigationStack {
            Group {
                if proved { CreatePasscode { dismiss() } } else {
                    PasscodePad(title: "Enter your current passcode",
                                message: fails > 0 ? "Wrong passcode. \(AppPasscode.maxFails - fails) left." : nil, warn: fails > 0) { code in
                        let ok = AppPasscode.matches(code)
                        fails = AppPasscode.fails
                        if ok { withAnimation(Motion.spring) { proved = true } }
                        else if fails >= AppPasscode.maxFails { dismiss(); AppRouter.shared.locked = true }
                        return ok
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}
#endif
