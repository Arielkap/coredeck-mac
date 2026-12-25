import Foundation
import SwiftUI
import AppKit
import Combine
import IOKit.pwr_mgt
import IOKit.ps

public struct PowerTelemetry: Sendable, Equatable {
    public let isPluggedIn: Bool
    public let batteryPercentage: Int?
    public let isCharging: Bool

    public init(isPluggedIn: Bool, batteryPercentage: Int?, isCharging: Bool) {
        self.isPluggedIn = isPluggedIn
        self.batteryPercentage = batteryPercentage
        self.isCharging = isCharging
    }
}

public func getSystemPowerTelemetry() -> PowerTelemetry {
    guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
        return PowerTelemetry(isPluggedIn: true, batteryPercentage: nil, isCharging: false)
    }
    guard let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
        return PowerTelemetry(isPluggedIn: true, batteryPercentage: nil, isCharging: false)
    }

    for ps in sources {
        if let info = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any] {
            let state = info[kIOPSPowerSourceStateKey as String] as? String
            let isPlugged = (state == (kIOPSACPowerValue as String))
            let curCap = info[kIOPSCurrentCapacityKey as String] as? Int
            let maxCap = info[kIOPSMaxCapacityKey as String] as? Int
            let isCharging = info[kIOPSIsChargingKey as String] as? Bool ?? false

            var pct: Int? = nil
            if let cur = curCap, let max = maxCap, max > 0 {
                pct = Int((Double(cur) / Double(max)) * 100.0)
            }
            return PowerTelemetry(isPluggedIn: isPlugged, batteryPercentage: pct, isCharging: isCharging)
        }
    }
    return PowerTelemetry(isPluggedIn: true, batteryPercentage: nil, isCharging: false)
}

public enum CoffeeDuration: String, CaseIterable, Sendable, Identifiable {
    case indefinite = "indefinite"
    case minutes15 = "15m"
    case minutes30 = "30m"
    case minutes60 = "1h"
    case minutes120 = "2h"

    public var id: String { rawValue }

    public var seconds: Int? {
        switch self {
        case .indefinite: return nil
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .minutes60: return 60 * 60
        case .minutes120: return 120 * 60
        }
    }

    public func title(lang: AppLanguage) -> String {
        switch self {
        case .indefinite:
            return lang == .en ? "Indefinite (Until toggled off)" : "Bez limitu (Do wyłączenia)"
        case .minutes15:
            return lang == .en ? "15 Minutes (Espresso)" : "15 Minut (Espresso)"
        case .minutes30:
            return lang == .en ? "30 Minutes" : "30 Minut"
        case .minutes60:
            return lang == .en ? "1 Hour" : "1 Godzina"
        case .minutes120:
            return lang == .en ? "2 Hours" : "2 Godziny"
        }
    }

    public var shortBadge: String {
        switch self {
        case .indefinite: return "∞"
        case .minutes15: return "15m"
        case .minutes30: return "30m"
        case .minutes60: return "1h"
        case .minutes120: return "2h"
        }
    }
}

private func coffeePowerSourceCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let manager = Unmanaged<CoffeeManager>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in
        manager.handlePowerSourceChanged()
    }
}

@MainActor
public final class CoffeeManager: ObservableObject {
    public static let shared = CoffeeManager()

    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var currentDuration: CoffeeDuration = .indefinite
    @Published public private(set) var remainingSeconds: Int? = nil
    @Published public var batterySafetyThreshold: Int = 30
    @Published public private(set) var currentPower: PowerTelemetry = getSystemPowerTelemetry()
    @Published public private(set) var guardAlertMessage: String? = nil

    private var assertionID: IOPMAssertionID = 0
    private var endDate: Date? = nil
    private var sessionEpoch: UInt64 = 0
    private var expirationWorkItem: DispatchWorkItem?
    private var uiCountdownTimer: AnyCancellable?
    nonisolated(unsafe) private var powerRunLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    private var isPopoverVisible: Bool = false
    private var activeLanguage: AppLanguage = .en

    private init() {
        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWake()
            }
        }
    }

    deinit {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
        }
    }

    /// Pure Battery Sentinel invariant:
    /// Coffee Mode is permitted iff plugged in, battery unknown (desktop Mac), or battery > threshold.
    public static func shouldAllowCoffee(power: PowerTelemetry, threshold: Int) -> Bool {
        if power.isPluggedIn { return true }
        guard let pct = power.batteryPercentage else { return true }
        return pct > threshold
    }

    /// Pure wall-clock expiration check across macOS sleep/wake transitions.
    public static func isExpired(endDate: Date?, now: Date) -> Bool {
        guard let endDate else { return false }
        return now >= endDate
    }

    /// Popover-aware UI countdown: zero 1-second timer wakes while popover is closed.
    public func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        syncUiCountdownTimer()
    }

    public func toggle(duration: CoffeeDuration = .indefinite, lang: AppLanguage = .en) {
        if isActive {
            stop()
        } else {
            _ = start(duration: duration, lang: lang)
        }
    }

    @discardableResult
    public func start(duration: CoffeeDuration = .indefinite, lang: AppLanguage = .en) -> Bool {
        self.activeLanguage = lang
        releaseAssertion()
        stopMonitoring()

        let pwr = getSystemPowerTelemetry()
        if self.currentPower != pwr {
            self.currentPower = pwr
        }

        // Battery Sentinel Guard: block activation on low battery without AC power
        if !Self.shouldAllowCoffee(power: pwr, threshold: batterySafetyThreshold) {
            let pct = pwr.batteryPercentage ?? 0
            self.guardAlertMessage = lang == .en
                ? "Battery \(pct)% (≤ \(batterySafetyThreshold)%). Connect power adapter."
                : "Bateria: \(pct)% (≤ \(batterySafetyThreshold)%). Podłącz zasilacz."
            self.isActive = false
            return false
        }
        self.guardAlertMessage = nil

        let reason = "CoreDeck: Coffee Mode Active" as CFString
        let success = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )

        if success == kIOReturnSuccess {
            self.sessionEpoch &+= 1
            self.isActive = true
            self.currentDuration = duration
            if let secs = duration.seconds {
                let targetDate = Date().addingTimeInterval(TimeInterval(secs))
                self.endDate = targetDate
                self.remainingSeconds = secs
                scheduleExpiration(at: targetDate, epoch: self.sessionEpoch)
            } else {
                self.endDate = nil
                self.remainingSeconds = nil
            }
            startPowerObserver()
            syncUiCountdownTimer()
            return true
        } else {
            self.isActive = false
            self.assertionID = 0
            return false
        }
    }

    public func stop() {
        self.sessionEpoch &+= 1
        stopMonitoring()
        releaseAssertion()
        self.endDate = nil
        if self.isActive {
            self.isActive = false
        }
        if self.remainingSeconds != nil {
            self.remainingSeconds = nil
        }
    }

    private func releaseAssertion() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }

    private func stopMonitoring() {
        expirationWorkItem?.cancel()
        expirationWorkItem = nil
        uiCountdownTimer?.cancel()
        uiCountdownTimer = nil
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            powerRunLoopSource = nil
        }
    }

    private func scheduleExpiration(at targetDate: Date, epoch: UInt64) {
        expirationWorkItem?.cancel()
        let delay = max(0.0, targetDate.timeIntervalSinceNow)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.sessionEpoch == epoch else { return }
                self.stop()
            }
        }
        expirationWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Reconciles wall-clock deadline and battery state immediately after macOS wakes from sleep
    /// (because `DispatchTime` pauses while the system sleeps).
    private func handleSystemWake() {
        guard isActive else { return }
        if Self.isExpired(endDate: endDate, now: Date()) {
            stop()
            return
        }
        if let targetDate = endDate {
            scheduleExpiration(at: targetDate, epoch: self.sessionEpoch)
            syncUiCountdownTimer()
        }
        handlePowerSourceChanged()
    }

    /// Event-driven kernel power callback via `IOPSNotificationCreateRunLoopSource` (0.0% polling CPU).
    private func startPowerObserver() {
        guard powerRunLoopSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let unmanagedSource = IOPSNotificationCreateRunLoopSource(coffeePowerSourceCallback, context) {
            let source = unmanagedSource.takeRetainedValue()
            powerRunLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    fileprivate func handlePowerSourceChanged() {
        guard isActive else { return }
        let pwr = getSystemPowerTelemetry()
        if self.currentPower != pwr {
            self.currentPower = pwr
        }
        if !Self.shouldAllowCoffee(power: pwr, threshold: batterySafetyThreshold) {
            let pct = pwr.batteryPercentage ?? 0
            self.stop()
            self.sendBatteryGuardNotification(batteryLevel: pct, lang: activeLanguage)
        }
    }

    private func syncUiCountdownTimer() {
        uiCountdownTimer?.cancel()
        uiCountdownTimer = nil

        guard isActive, let targetDate = endDate else { return }

        let rem = max(0, Int(ceil(targetDate.timeIntervalSinceNow)))
        if rem <= 0 {
            stop()
            return
        }
        if remainingSeconds != rem {
            remainingSeconds = rem
        }

        // Only tick once per second while popover UI is actually visible
        guard isPopoverVisible else { return }

        uiCountdownTimer = Timer.publish(every: 1.0, tolerance: 0.2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, self.isActive, let target = self.endDate else { return }
                let left = max(0, Int(ceil(target.timeIntervalSinceNow)))
                if left <= 0 {
                    self.stop()
                } else if self.remainingSeconds != left {
                    self.remainingSeconds = left
                }
            }
    }

    private func sendBatteryGuardNotification(batteryLevel: Int, lang: AppLanguage) {
        let title = "CoreDeck: Coffee Mode"
        let body = lang == .en
            ? "Battery Sentinel: sleep prevention disabled (battery dropped to \(batteryLevel)%). Display can now sleep."
            : "Ochrona baterii: wyłączono czuwanie (bateria spadła do \(batteryLevel)%). Ekran może teraz zasnąć."
        let script = "display notification \"\(body)\" with title \"☕️ \(title)\""

        Task.detached(priority: .utility) {
            _ = SystemTelemetry.runProcessWithTimeout(
                executablePath: "/usr/bin/osascript",
                arguments: ["-e", script],
                timeoutSeconds: 5.0
            )
        }
    }

    public func statusSubtitle(lang: AppLanguage) -> String {
        if !isActive {
            return lang == .en ? "Display sleep enabled (normal)" : "Uśpienie ekranu aktywne"
        }
        let guardNote = lang == .en ? " (Guard: \(batterySafetyThreshold)%)" : " (Ochrona: \(batterySafetyThreshold)%)"
        if let formatted = remainingSeconds {
            let mins = formatted / 60
            let secs = formatted % 60
            return lang == .en ? "Display awake for \(String(format: "%02d:%02d", mins, secs))\(guardNote)" : "Ekran nie zaśnie przez \(String(format: "%02d:%02d", mins, secs))\(guardNote)"
        } else {
            return lang == .en ? "Display & system awake (∞)\(guardNote)" : "Ekran i system nie zasną (∞)\(guardNote)"
        }
    }
}
