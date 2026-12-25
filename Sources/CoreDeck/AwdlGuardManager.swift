import Foundation
import AppKit
import Combine
import Darwin

public enum AwdlToggleOutcome: Equatable, Sendable {
    case updated(isAwdlUp: Bool)
    case canceled
    case busy
    case failed(String)
}

@MainActor
public final class AwdlGuardManager: ObservableObject {
    public static let shared = AwdlGuardManager()

    @Published public private(set) var isAwdlUp: Bool = true
    @Published public private(set) var isGeForceNowRunning: Bool = false
    @Published public private(set) var isServiceRunning: Bool = false
    @Published public private(set) var isBusy: Bool = false
    @Published public private(set) var lastError: String? = nil

    private var popoverTimer: AnyCancellable?
    nonisolated(unsafe) private var launchObserver: NSObjectProtocol?
    nonisolated(unsafe) private var terminateObserver: NSObjectProtocol?
    private var isPopoverVisible: Bool = false
    private var isRefreshing: Bool = false

    private init() {
        self.isAwdlUp = Self.checkAwdlUpNative()
        self.isGeForceNowRunning = Self.detectGeForceNowRunning()

        // Event-driven GeForceNOW detection: zero background polling
        let wsCenter = NSWorkspace.shared.notificationCenter
        self.launchObserver = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if Self.isGeForceNowApp(app) {
                Task { @MainActor [weak self] in
                    self?.updateGeForceNowState(running: true)
                    self?.refreshStatus(includeServiceCheck: self?.isPopoverVisible ?? false)
                }
            }
        }

        self.terminateObserver = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if Self.isGeForceNowApp(app) {
                Task { @MainActor [weak self] in
                    self?.updateGeForceNowState(running: Self.detectGeForceNowRunning())
                    self?.refreshStatus(includeServiceCheck: self?.isPopoverVisible ?? false)
                }
            }
        }
    }

    deinit {
        if let obs = launchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    /// Popover-aware lifecycle: zero timers run while HUD popover is closed.
    public func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible

        if visible {
            refreshStatus(includeServiceCheck: true)
            popoverTimer?.cancel()
            popoverTimer = Timer.publish(every: 12.0, tolerance: 2.0, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in
                    self?.refreshStatus(includeServiceCheck: true)
                }
        } else {
            popoverTimer?.cancel()
            popoverTimer = nil
        }
    }

    private func updateGeForceNowState(running: Bool) {
        if isGeForceNowRunning != running {
            isGeForceNowRunning = running
        }
    }

    public func refreshStatus(includeServiceCheck: Bool = true) {
        updateGeForceNowState(running: Self.detectGeForceNowRunning())

        // Fast native POSIX check (~5 µs, zero subprocesses)
        let awdlUp = Self.checkAwdlUpNative()
        if self.isAwdlUp != awdlUp {
            self.isAwdlUp = awdlUp
        }

        guard includeServiceCheck, !isRefreshing else { return }
        isRefreshing = true

        Task { [weak self] in
            let svcRunning = await Task.detached(priority: .utility) {
                Self.checkServiceRunning()
            }.value
            guard let self else { return }
            if self.isServiceRunning != svcRunning {
                self.isServiceRunning = svcRunning
            }
            self.isRefreshing = false
        }
    }

    public func setAwdl(enabled: Bool, completion: ((AwdlToggleOutcome) -> Void)? = nil) {
        guard !isBusy else {
            completion?(.busy)
            return
        }
        isBusy = true
        lastError = nil
        let action = enabled ? "up" : "down"

        Task { [weak self] in
            let outcome: (awdlUp: Bool, svcRunning: Bool, result: SystemTelemetry.ProcessRunResult) = await Task.detached(priority: .userInitiated) {
                let script = "do shell script \"/sbin/ifconfig awdl0 \(action)\" with administrator privileges"
                let runResult = SystemTelemetry.runProcessWithTimeout(
                    executablePath: "/usr/bin/osascript",
                    arguments: ["-e", script],
                    timeoutSeconds: 30.0
                )
                return (Self.checkAwdlUpNative(), Self.checkServiceRunning(), runResult)
            }.value

            guard let self else { return }
            if self.isAwdlUp != outcome.awdlUp { self.isAwdlUp = outcome.awdlUp }
            if self.isServiceRunning != outcome.svcRunning { self.isServiceRunning = outcome.svcRunning }
            self.isBusy = false

            if outcome.result.timedOut {
                let err = "Authorization timed out"
                self.lastError = err
                completion?(.failed(err))
            } else if outcome.result.exitCode != 0 {
                let errText = String(data: outcome.result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if errText.contains("User canceled") || errText.contains("(-128)") {
                    completion?(.canceled)
                } else {
                    let msg = errText.isEmpty ? "Failed to update awdl0" : errText
                    self.lastError = msg
                    completion?(.failed(msg))
                }
            } else {
                completion?(.updated(isAwdlUp: outcome.awdlUp))
            }
        }
    }

    public func statusSubtitle(lang: AppLanguage) -> String {
        if isBusy {
            return lang == .en ? "Updating awdl0..." : "Przełączanie awdl0..."
        }
        if !isAwdlUp {
            if isServiceRunning {
                return lang == .en ? "awdl0 DOWN • Auto Service Active" : "awdl0 WYŁ. • Auto-Serwis Aktywny"
            }
            return lang == .en ? "awdl0 DOWN • Low-Latency Wi-Fi" : "awdl0 WYŁ. • Niski Ping Wi-Fi"
        }
        if isGeForceNowRunning {
            return lang == .en ? "awdl0 UP • GeForceNOW Detected!" : "awdl0 WŁ. • Wykryto GeForceNOW!"
        }
        return lang == .en ? "awdl0 UP • AirDrop Active" : "awdl0 WŁ. • AirDrop Aktywny"
    }

    nonisolated private static func isGeForceNowApp(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        return app.localizedName == "GeForceNOW" || app.bundleIdentifier?.contains("GeForceNOW") == true
    }

    private static func detectGeForceNowRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { isGeForceNowApp($0) }
    }

    /// Native POSIX `getifaddrs()` check for `awdl0` `IFF_UP` flag — zero subprocess forks.
    nonisolated public static func checkAwdlUpNative() -> Bool {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return true
        }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let namePtr = current.pointee.ifa_name,
               strcmp(namePtr, "awdl0") == 0 {
                return (Int32(current.pointee.ifa_flags) & IFF_UP) != 0
            }
            ptr = current.pointee.ifa_next
        }
        return false
    }

    /// Checks whether the root `awdl-guard` Homebrew LaunchDaemon is active via bounded `launchctl` / `pgrep`.
    nonisolated private static func checkServiceRunning() -> Bool {
        let launchdPlist = "/Library/LaunchDaemons/homebrew.mxcl.awdl-guard.plist"
        if FileManager.default.fileExists(atPath: launchdPlist) {
            let res = SystemTelemetry.runProcessWithTimeout(
                executablePath: "/bin/launchctl",
                arguments: ["print", "system/homebrew.mxcl.awdl-guard"],
                timeoutSeconds: 3.0
            )
            if res.exitCode == 0 {
                let text = String(data: res.stdout, encoding: .utf8) ?? ""
                return text.contains("state = running")
            }
        }
        let res = SystemTelemetry.runProcessWithTimeout(
            executablePath: "/usr/bin/pgrep",
            arguments: ["-u", "root", "-f", "awdl-guard watch"],
            timeoutSeconds: 3.0
        )
        return res.exitCode == 0
    }
}
