#if os(macOS)
import AppKit
import Foundation
import ServiceManagement

/// Runs Sprout's Python engine (bank sync, reports, data) in the background while the Mac app is open,
/// and announces it on the local network so the iPhone app can find it.
@MainActor
final class Backend: ObservableObject {
    static let port: Int32 = 5173
    /// Folder that holds app.py and .venv. Set once in Settings; defaults to ~/Sprout/campus-cash.
    static let defaultFolder = (NSHomeDirectory() as NSString).appendingPathComponent("Sprout/campus-cash")

    enum Status: Equatable { case starting, running(network: Bool), failed(String) }

    @Published var status: Status = .starting
    @Published var folder: String { didSet { UserDefaults.standard.set(folder, forKey: "backendFolder") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    private var process: Process?
    private var bonjour: NetService?
    private let logURL: URL

    init() {
        folder = UserDefaults.standard.string(forKey: "backendFolder") ?? Backend.defaultFolder
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Sprout")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        logURL = logs.appendingPathComponent("engine.log")
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        // Open at login by default, so the engine is always running and syncing without you doing anything.
        // Turning it off in Settings is remembered and never undone here.
        if !UserDefaults.standard.bool(forKey: "loginItemDecided") {
            UserDefaults.standard.set(true, forKey: "loginItemDecided")
            setLaunchAtLogin(true)
        }
    }

    var logPath: String { logURL.path }

    func start() async {
        status = .starting
        if let lan = await probe() {
            // Already running (started by a previous launch or by hand): reuse it.
            status = .running(network: lan)
            publish()
            return
        }
        let python = URL(fileURLWithPath: folder).appendingPathComponent(".venv/bin/python")
        let script = URL(fileURLWithPath: folder).appendingPathComponent("app.py")
        guard FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: script.path) else {
            status = .failed("Couldn't find Sprout's engine in \(folder). Choose the Sprout folder in Settings.")
            return
        }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-W", "ignore", script.path, "--lan"]
        p.currentDirectoryURL = URL(fileURLWithPath: folder)
        var env = ProcessInfo.processInfo.environment
        env["PORT"] = String(Backend.port)
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        // Battery: run the engine as low-priority work, so macOS keeps it on the efficiency cores
        // and lets it wait behind anything you're actually doing.
        p.qualityOfService = .utility
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let h = try? FileHandle(forWritingTo: logURL) { p.standardOutput = h; p.standardError = h }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                self.process = nil
                self.status = .failed("Sprout's engine stopped (code \(proc.terminationStatus)). See the log for details.")
            }
        }
        do { try p.run() } catch {
            status = .failed("Couldn't start Sprout's engine: \(error.localizedDescription)")
            return
        }
        process = p
        for _ in 0..<40 {  // up to ~10 s
            try? await Task.sleep(for: .milliseconds(250))
            if let lan = await probe() { status = .running(network: lan); publish(); return }
        }
        status = .failed("Sprout's engine didn't answer. See the log for details.")
    }

    func restart() async {
        stop()
        try? await Task.sleep(for: .milliseconds(800))
        await start()
    }

    func stop() {
        bonjour?.stop(); bonjour = nil
        if let p = process, p.isRunning { p.terminate() }
        process = nil
    }

    /// Returns nil if nothing answers; otherwise whether the engine accepts paired phones over the network.
    private func probe() async -> Bool? {
        guard let url = URL(string: "http://127.0.0.1:\(Backend.port)/api/pair/status") else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 1.5
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["lan"] as? Bool ?? false
    }

    private func publish() {
        guard bonjour == nil else { return }
        let name = Host.current().localizedName ?? "Mac"
        let s = NetService(domain: "local.", type: "_sprout._tcp.", name: "Sprout on \(name)", port: Backend.port)
        s.publish()
        bonjour = s
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Login item change failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// The Mac's addresses on the local network, to type into the iPhone if Bonjour can't find it.
    static func localAddresses() -> [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") { out.append("\(ip):\(port)") }
            }
        }
        return out
    }
}
#endif
