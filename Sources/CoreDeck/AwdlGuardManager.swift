import Foundation
import AppKit
import Combine

@MainActor
public final class AwdlGuardManager: ObservableObject {
    public static let shared = AwdlGuardManager()

    @Published public private(set) var isAwdlUp: Bool = true
    @Published public private(set) var isGeForceNowRunning: Bool = false
    @Published public private(set) var isServiceRunning: Bool = false
    @Published public private(set) var isBusy: Bool = false
    @Published public private(set) var lastError: String? = nil

    private var timer: AnyCancellable?

    private init() {
        refreshStatus()
        timer = Timer.publish(every: 4.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refreshStatus()
            }
    }

    public func refreshStatus() {
        let gfnRunning = NSWorkspace.shared.runningApplications.contains {
            $0.localizedName == "GeForceNOW" || $0.bundleIdentifier?.contains("GeForceNOW") == true
        }
        self.isGeForceNowRunning = gfnRunning

        Task.detached(priority: .utility) {
            let awdlUp = Self.checkAwdlUp()
            let svcRunning = Self.checkServiceRunning()
            await MainActor.run {
                self.isAwdlUp = awdlUp
                self.isServiceRunning = svcRunning
            }
        }
    }

    public func toggle() {
        setAwdl(enabled: !isAwdlUp)
    }

    public func setAwdl(enabled: Bool) {
        guard !isBusy else { return }
        isBusy = true
        lastError = nil
        let action = enabled ? "up" : "down"

        Task.detached(priority: .userInitiated) {
            let script = "do shell script \"/sbin/ifconfig awdl0 \(action)\" with administrator privileges"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = FileHandle.nullDevice

            var errText: String? = nil
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus != 0 {
                    let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    errText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } catch {
                errText = error.localizedDescription
            }

            let awdlUp = Self.checkAwdlUp()
            let svcRunning = Self.checkServiceRunning()
            await MainActor.run {
                self.isAwdlUp = awdlUp
                self.isServiceRunning = svcRunning
                self.isBusy = false
                if let e = errText, !e.isEmpty, !e.contains("User canceled") {
                    self.lastError = e
                }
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

    nonisolated private static func checkAwdlUp() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
        proc.arguments = ["awdl0"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            let firstLine = out.split(separator: "\n").first.map(String.init) ?? ""
            return firstLine.contains("<UP,") || firstLine.contains(",UP,") || firstLine.contains(",UP>")
        } catch {
            return true
        }
    }

    nonisolated private static func checkServiceRunning() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-f", "awdl-guard watch"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }
}
