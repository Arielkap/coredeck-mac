import Foundation
import SwiftUI
import AppKit
import Combine
import ServiceManagement

/// Isolated ObservableObject for VPS Manager form fields so typing in the window
/// never re-renders the MenuBarExtra HUD or menu bar label.
@MainActor
public final class ServerFormState: ObservableObject {
    @Published public var connectionType: ServerConnectionType = .ssh
    @Published public var quickConnect: String = ""
    @Published public var parsedQuickConnect: ParsedSshInput = ParsedSshInput(host: "", user: nil, port: nil, keyPath: nil, wasSmartParsed: false)
    @Published public var name: String = ""
    @Published public var host: String = ""
    @Published public var port: String = "22"
    @Published public var user: String = "root"
    @Published public var authType: String = "password" // "password" or "key"
    @Published public var password: String = ""
    @Published public var keyPath: String = "~/.ssh/id_ed25519"
    @Published public var url: String = ""
    @Published public var apiKey: String = ""
    @Published public var editingServerId: UUID? = nil
    @Published public var isShowingAddServer: Bool = false
    @Published public var lastTestFailed: Bool = false
    @Published public var showAdvancedOptions: Bool = false
    @Published public var discoveredSshKeys: [String] = []
    @Published public var testMessage: String? = nil
    @Published public var isTesting: Bool = false

    /// Monotonic form-session epoch preventing TOCTOU races between async test and Cancel/Edit switches.
    public private(set) var formSessionEpoch: UInt64 = 0

    public init() {}

    public func refreshDiscoveredKeys() {
        let keys = SshInputParser.discoverLocalSshKeys()
        if discoveredSshKeys != keys {
            discoveredSshKeys = keys
        }
    }

    public func applyMagicPaste(_ raw: String) {
        let parsed = SshInputParser.parse(raw)
        self.parsedQuickConnect = parsed
        self.host = parsed.host
        if let u = parsed.user {
            self.user = u
        } else if self.user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.user = "root"
        }
        if let p = parsed.port {
            self.port = "\(p)"
        }
        if let k = parsed.keyPath {
            self.keyPath = k
            self.authType = "key"
        }
        self.lastTestFailed = false
    }

    public func buildDraftConfig() -> VpsServerConfig {
        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPort = Int(port.trimmingCharacters(in: .whitespacesAndNewlines))
        let safePort = parsedPort.flatMap { (1...65535).contains($0) ? $0 : nil } ?? 22

        return VpsServerConfig(
            id: editingServerId ?? UUID(),
            name: finalName,
            connectionType: connectionType,
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: safePort,
            user: cleanUser.isEmpty ? "root" : cleanUser,
            authType: authType,
            password: password,
            keyPath: keyPath.trimmingCharacters(in: .whitespacesAndNewlines),
            urlString: url.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public func resetForAdd() {
        formSessionEpoch &+= 1
        self.editingServerId = nil
        self.connectionType = .ssh
        self.quickConnect = ""
        self.parsedQuickConnect = ParsedSshInput(host: "", user: nil, port: nil, keyPath: nil, wasSmartParsed: false)
        self.name = ""
        self.host = ""
        self.port = "22"
        self.user = "root"
        self.authType = "password"
        self.password = ""
        refreshDiscoveredKeys()
        self.keyPath = discoveredSshKeys.first ?? "~/.ssh/id_ed25519"
        self.url = ""
        self.apiKey = ""
        self.isShowingAddServer = true
        self.testMessage = nil
        self.lastTestFailed = false
        self.isTesting = false
    }

    public func populateForEdit(_ server: VpsServerConfig) {
        formSessionEpoch &+= 1
        self.editingServerId = server.id
        self.connectionType = server.connectionType
        self.name = server.name
        self.host = server.host
        self.port = "\(server.port)"
        self.user = server.user
        let qc = server.port == 22 ? "\(server.user)@\(server.host)" : "ssh -p \(server.port) \(server.user)@\(server.host)"
        self.quickConnect = qc
        self.parsedQuickConnect = SshInputParser.parse(qc)
        self.authType = server.authType
        self.password = server.password
        self.keyPath = server.keyPath.isEmpty ? "~/.ssh/id_ed25519" : server.keyPath
        self.url = server.urlString
        self.apiKey = server.apiKey
        self.isShowingAddServer = true
        self.testMessage = nil
        self.lastTestFailed = false
        self.isTesting = false
        self.showAdvancedOptions = (server.connectionType == .http || server.port != 22 || server.authType == "key")
    }

    public func cancelEdit() {
        formSessionEpoch &+= 1
        self.editingServerId = nil
        self.isShowingAddServer = false
        self.testMessage = nil
        self.lastTestFailed = false
        self.isTesting = false
    }
}

public enum MaintenanceAction: Equatable, Sendable {
    case flushCache
    case purgeVram
}

@MainActor
public final class AppState: ObservableObject {
    @Published public private(set) var stats: SystemTelemetry.LocalStats
    @Published public private(set) var hogs: [ProcessHog] = []
    @Published public private(set) var menuBarText: String = ""

    // Server / VPS Telemetry & Management
    @Published public var servers: [VpsServerConfig] = []
    @Published public var selectedServerId: UUID? = nil
    @Published public var vps: VpsTelemetry?
    @Published public var isVpsLoading: Bool = false
    @Published public var activeMaintenanceAction: MaintenanceAction? = nil

    public var isMaintenanceBusy: Bool { activeMaintenanceAction != nil }

    // Isolated VPS form state (non-@Published reference -> zero HUD re-renders while typing)
    public let serverForm = ServerFormState()

    @Published public var isCompact: Bool {
        didSet {
            UserDefaults.standard.set(isCompact, forKey: compactStorageKey)
            recomputeMenuBarText()
        }
    }
    @Published public var launchAtLogin: Bool = false
    @Published public var statusMessage: String?
    @Published public var showReactorPopover: Bool = false

    // Localization
    @Published public var language: AppLanguage = .en

    private let languageStorageKey = "com.arielkap.CoreDeck.language"
    private let compactStorageKey = "com.arielkap.CoreDeck.isCompact"
    private let serversStorageKey = "com.arielkap.CoreDeck.servers"
    private let selectedServerStorageKey = "com.arielkap.CoreDeck.selectedServerId"

    private var localTimer: AnyCancellable?
    private var vpsTimer: AnyCancellable?
    private var coffeeCancellable: AnyCancellable?
    private var licenseCancellable: AnyCancellable?
    nonisolated(unsafe) private var workspaceObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var terminateObserver: NSObjectProtocol?

    private var isPopoverVisible: Bool = false
    private var isSystemAsleep: Bool = false
    private var isLocalRefreshing: Bool = false
    private var pendingForceDisk: Bool = false
    private var pendingIncludeProcesses: Bool = false
    private var hasPendingLocalRefresh: Bool = false
    private var latestBackgroundStats: SystemTelemetry.LocalStats

    private var vpsRequestEpoch: UInt64 = 0
    private var vpsTask: Task<Void, Never>?
    private var serverTestTask: Task<Void, Never>?
    private var statusDismissTask: Task<Void, Never>?
    private var unloadedKeychainServerIds: Set<UUID> = []

    public init() {
        let initialStats = SystemTelemetry.shared.fetchLocalStats(forceDiskRefresh: true)
        self.stats = initialStats
        self.latestBackgroundStats = initialStats
        self.isCompact = UserDefaults.standard.bool(forKey: compactStorageKey)

        if #available(macOS 13.0, *) {
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }

        if let savedLang = UserDefaults.standard.string(forKey: languageStorageKey),
           let lang = AppLanguage(rawValue: savedLang) {
            self.language = lang
        } else {
            self.language = .en
        }

        self.loadServers()
        self.recomputeMenuBarText()
        self.setupLifecycleObservers()
        self.startTimers()
        self.refreshVps()

        // Coffee Mode menu bar emoji sync (deduplicated)
        self.coffeeCancellable = CoffeeManager.shared.$isActive
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.recomputeMenuBarText()
            }

        // License changes may enable/disable VPS polling
        self.licenseCancellable = LicenseManager.shared.$isPro
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncVpsTimer()
                self?.recomputeMenuBarText()
            }
    }

    deinit {
        vpsTask?.cancel()
        serverTestTask?.cancel()
        statusDismissTask?.cancel()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - Popover & Sleep Lifecycle

    public func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        AwdlGuardManager.shared.setPopoverVisible(visible)
        CoffeeManager.shared.setPopoverVisible(visible)

        if visible {
            if self.stats != self.latestBackgroundStats {
                self.stats = self.latestBackgroundStats
            }
            self.refreshLocal(forceDisk: false, includeProcesses: true)
        }
    }

    private func setupLifecycleObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        for name in sleepNames {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemSleep()
                }
            }
            workspaceObservers.append(obs)
        }

        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification
        ]
        for name in wakeNames {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemWake()
                }
            }
            workspaceObservers.append(obs)
        }

        // Guarantee child SSH processes & temporary askpass scripts are cleaned on quit
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            SystemTelemetry.cleanupActiveResources()
        }
    }

    private func handleSystemSleep() {
        isSystemAsleep = true
        localTimer?.cancel()
        localTimer = nil
        vpsTimer?.cancel()
        vpsTimer = nil
        vpsTask?.cancel()
        vpsTask = nil
        if isVpsLoading {
            isVpsLoading = false
        }
    }

    private func handleSystemWake() {
        guard isSystemAsleep else { return }
        isSystemAsleep = false
        startTimers()
        refreshLocal(forceDisk: true, includeProcesses: isPopoverVisible)
        refreshVps()
    }

    private func startTimers() {
        guard !isSystemAsleep else { return }

        // Local stats every 5.0s with 1.5s tolerance for macOS Timer Coalescing & low energy impact
        localTimer?.cancel()
        localTimer = Timer.publish(every: 5.0, tolerance: 1.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshLocal(forceDisk: false, includeProcesses: self.isPopoverVisible)
            }

        syncVpsTimer()
    }

    private func syncVpsTimer() {
        vpsTimer?.cancel()
        vpsTimer = nil

        guard !isSystemAsleep, LicenseManager.shared.isPro, activeServer != nil else {
            return
        }

        // VPS stats every 30.0s with 5.0s tolerance — only scheduled when Pro + active server exists
        vpsTimer = Timer.publish(every: 30.0, tolerance: 5.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refreshVps()
            }
    }

    // MARK: - Localization & Formatting

    public func t(_ key: L10nKey) -> String {
        return L10n.text(key, lang: language)
    }

    public func toggleLanguage() {
        setLanguage(language == .en ? .pl : .en)
    }

    public func setLanguage(_ lang: AppLanguage) {
        self.language = lang
        UserDefaults.standard.set(lang.rawValue, forKey: languageStorageKey)
    }

    public var activeServer: VpsServerConfig? {
        if let id = selectedServerId, let found = servers.first(where: { $0.id == id && $0.isEnabled }) {
            return found
        }
        return servers.first(where: { $0.isEnabled })
    }

    nonisolated public static func reactorLevel(for stats: SystemTelemetry.LocalStats) -> Int {
        if stats.usedSwapGB > 1.5 || stats.ramPercent > 88.0 {
            return 2 // critical
        } else if stats.usedSwapGB > 0.5 || stats.ramPercent > 75.0 {
            return 1 // elevated
        } else {
            return 0 // optimal
        }
    }

    public var reactorStatus: (icon: String, color: Color, label: String) {
        switch Self.reactorLevel(for: stats) {
        case 2: return ("flame.fill", .red, t(.criticalLoad))
        case 1: return ("bolt.fill", .orange, t(.elevated))
        default: return ("checkmark.circle.fill", .green, t(.optimal))
        }
    }

    public var reactorAdvice: (title: String, body: String) {
        switch Self.reactorLevel(for: stats) {
        case 2: return (t(.reactorCriticalTitle), t(.reactorCriticalBody))
        case 1: return (t(.reactorElevatedTitle), t(.reactorElevatedBody))
        default: return (t(.reactorOptimalTitle), t(.reactorOptimalBody))
        }
    }

    private func computeMenuBarText(using s: SystemTelemetry.LocalStats) -> String {
        let coffeeEmoji = CoffeeManager.shared.isActive ? "☕️ " : ""
        let level = Self.reactorLevel(for: s)
        let iconEmoji = level == 2 ? "🔥" : (level == 1 ? "⚡" : "🟢")

        let serverPart: String
        if let server = activeServer {
            let isOnline = (vps?.isOnline == true)
            let sEmoji = isOnline ? "🟢" : "🔴"
            serverPart = " | \(sEmoji) \(server.name)"
        } else {
            serverPart = ""
        }

        if isCompact {
            return "\(coffeeEmoji)\(iconEmoji) \(Int(s.ramPercent))% | 🔄 \(String(format: "%.1fG", s.usedSwapGB))\(serverPart)"
        } else {
            return "\(coffeeEmoji)\(iconEmoji) \(String(format: "%.1f", s.usedRamGB))/\(Int(s.totalRamGB))G | 💾 \(Int(s.freeDiskGB))G | 🔄 \(String(format: "%.1fG", s.usedSwapGB))\(serverPart)"
        }
    }

    private func recomputeMenuBarText(using overrideStats: SystemTelemetry.LocalStats? = nil) {
        let newText = computeMenuBarText(using: overrideStats ?? latestBackgroundStats)
        if self.menuBarText != newText {
            self.menuBarText = newText
        }
    }

    // MARK: - Telemetry Refresh (Off-MainActor + Request Coalescing + Stale-Result Guard)

    public func refreshLocal(forceDisk: Bool = false, includeProcesses: Bool? = nil) {
        let scanProcesses = includeProcesses ?? isPopoverVisible
        if isLocalRefreshing {
            // Coalesce foreground/manual refreshes instead of dropping them
            hasPendingLocalRefresh = true
            pendingForceDisk = pendingForceDisk || forceDisk
            pendingIncludeProcesses = pendingIncludeProcesses || scanProcesses
            return
        }
        isLocalRefreshing = true

        let limit = LicenseManager.shared.isPro ? 5 : 3

        Task.detached(priority: .utility) {
            let newStats = SystemTelemetry.shared.fetchLocalStats(forceDiskRefresh: forceDisk)
            let newHogs: [ProcessHog]? = scanProcesses
                ? SystemTelemetry.shared.fetchTopProcesses(limit: limit)
                : nil

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.latestBackgroundStats = newStats
                let newBarText = self.computeMenuBarText(using: newStats)

                if self.isPopoverVisible || newBarText != self.menuBarText {
                    if self.stats != newStats {
                        self.stats = newStats
                    }
                }
                if self.menuBarText != newBarText {
                    self.menuBarText = newBarText
                }
                if let hogsResult = newHogs, self.hogs != hogsResult {
                    self.hogs = hogsResult
                }
                self.isLocalRefreshing = false

                if self.hasPendingLocalRefresh {
                    let nextForce = self.pendingForceDisk
                    let nextProcs = self.pendingIncludeProcesses
                    self.hasPendingLocalRefresh = false
                    self.pendingForceDisk = false
                    self.pendingIncludeProcesses = false
                    self.refreshLocal(forceDisk: nextForce, includeProcesses: nextProcs)
                }
            }
        }
    }

    /// Pure stale-response guard preventing slow superseded VPS polls from overwriting active server state.
    nonisolated public static func shouldAcceptVpsResult(
        requestEpoch: UInt64,
        currentEpoch: UInt64,
        requestServerId: UUID,
        activeServerId: UUID?
    ) -> Bool {
        return requestEpoch == currentEpoch && activeServerId == requestServerId
    }

    public func refreshVps() {
        vpsTask?.cancel()
        vpsTask = nil
        vpsRequestEpoch &+= 1
        let epoch = vpsRequestEpoch

        guard LicenseManager.shared.isPro else {
            if self.vps != nil { self.vps = nil }
            if self.isVpsLoading { self.isVpsLoading = false }
            recomputeMenuBarText()
            return
        }
        guard let server = activeServer else {
            if self.vps != nil { self.vps = nil }
            if self.isVpsLoading { self.isVpsLoading = false }
            recomputeMenuBarText()
            return
        }

        let targetServerId = server.id
        if isPopoverVisible && !isVpsLoading {
            isVpsLoading = true
        }

        vpsTask = Task { [weak self] in
            let res = await SystemTelemetry.shared.fetchVpsTelemetry(server: server)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled, Self.shouldAcceptVpsResult(
                    requestEpoch: epoch,
                    currentEpoch: self.vpsRequestEpoch,
                    requestServerId: targetServerId,
                    activeServerId: self.activeServer?.id
                ) else {
                    if self.vpsRequestEpoch == epoch && self.isVpsLoading {
                        self.isVpsLoading = false
                    }
                    return
                }

                if self.vps != res {
                    self.vps = res
                }
                if self.isVpsLoading {
                    self.isVpsLoading = false
                }
                self.recomputeMenuBarText()
            }
        }
    }

    // MARK: - Status Toast Helper (Race-Free)

    public func showStatus(_ message: String, duration: TimeInterval = 3.0) {
        statusDismissTask?.cancel()
        self.statusMessage = message
        let nanos = UInt64(max(0.5, duration) * 1_000_000_000)
        statusDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    private static func formatFreedMemory(mb: Double) -> String {
        if mb >= 1024.0 {
            return String(format: "%.1f GB", mb / 1024.0)
        } else {
            return String(format: "%.0f MB", mb)
        }
    }

    // MARK: - VPS Server Persistence (Keychain-backed, Fail-Closed on Keychain Error)

    private func keychainPasswordKey(for id: UUID) -> String { "vps_\(id.uuidString)_password" }
    private func keychainApiKeyKey(for id: UUID) -> String { "vps_\(id.uuidString)_apikey" }

    public func loadServers() {
        var needsMigrationSave = false
        unloadedKeychainServerIds.removeAll()
        if let data = UserDefaults.standard.data(forKey: serversStorageKey),
           var decoded = try? JSONDecoder().decode([VpsServerConfig].self, from: data) {
            for i in decoded.indices {
                let sid = decoded[i].id
                if !decoded[i].password.isEmpty {
                    if KeychainHelper.save(key: keychainPasswordKey(for: sid), value: decoded[i].password) {
                        needsMigrationSave = true
                    }
                } else {
                    switch KeychainHelper.loadResult(key: keychainPasswordKey(for: sid)) {
                    case .found(let kcPass):
                        decoded[i].password = kcPass
                    case .notFound:
                        break
                    case .error:
                        // Keychain locked/unavailable: never delete stored secret on later saveServers()
                        unloadedKeychainServerIds.insert(sid)
                    }
                }

                if !decoded[i].apiKey.isEmpty {
                    if KeychainHelper.save(key: keychainApiKeyKey(for: sid), value: decoded[i].apiKey) {
                        needsMigrationSave = true
                    }
                } else {
                    switch KeychainHelper.loadResult(key: keychainApiKeyKey(for: sid)) {
                    case .found(let kcKey):
                        decoded[i].apiKey = kcKey
                    case .notFound:
                        break
                    case .error:
                        unloadedKeychainServerIds.insert(sid)
                    }
                }
            }
            self.servers = decoded
            if needsMigrationSave {
                _ = self.saveServers()
            }
        }
        if let savedIdStr = UserDefaults.standard.string(forKey: selectedServerStorageKey),
           let savedUUID = UUID(uuidString: savedIdStr) {
            self.selectedServerId = savedUUID
        } else {
            self.selectedServerId = self.servers.first?.id
        }
    }

    @discardableResult
    public func saveServers() -> Bool {
        var sanitized: [VpsServerConfig] = []
        sanitized.reserveCapacity(servers.count)

        for srv in servers {
            let preserveUnloaded = unloadedKeychainServerIds.contains(srv.id)
            let pwOk: Bool
            if preserveUnloaded && srv.password.isEmpty {
                pwOk = true // Preserve locked Keychain item rather than wiping it
            } else {
                pwOk = KeychainHelper.save(key: keychainPasswordKey(for: srv.id), value: srv.password)
            }

            let keyOk: Bool
            if preserveUnloaded && srv.apiKey.isEmpty {
                keyOk = true
            } else {
                keyOk = KeychainHelper.save(key: keychainApiKeyKey(for: srv.id), value: srv.apiKey)
            }

            guard pwOk && keyOk else {
                showStatus(
                    language == .en
                        ? "Keychain locked — credentials could not be saved"
                        : "Pęk Kluczy zablokowany — nie zapisano poświadczeń",
                    duration: 4.0
                )
                return false
            }

            if preserveUnloaded && (!srv.password.isEmpty || !srv.apiKey.isEmpty) {
                unloadedKeychainServerIds.remove(srv.id)
            }

            var copy = srv
            copy.password = ""
            copy.apiKey = ""
            sanitized.append(copy)
        }

        if let data = try? JSONEncoder().encode(sanitized) {
            UserDefaults.standard.set(data, forKey: serversStorageKey)
        }
        if let id = selectedServerId {
            UserDefaults.standard.set(id.uuidString, forKey: selectedServerStorageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: selectedServerStorageKey)
        }
        return true
    }

    public func addOrUpdateServer(config: VpsServerConfig, targetId: UUID? = nil) {
        let cleanName = config.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHost = config.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = config.connectionType == .ssh
            ? (cleanHost.isEmpty ? (language == .en ? "SSH Server" : "Serwer SSH") : cleanHost)
            : (language == .en ? "HTTP Server" : "Serwer HTTP")
        let finalName = cleanName.isEmpty ? fallbackName : cleanName

        let normalized = VpsServerConfig(
            id: targetId ?? config.id,
            name: finalName,
            connectionType: config.connectionType,
            host: cleanHost,
            port: (1...65535).contains(config.port) ? config.port : 22,
            user: config.user.trimmingCharacters(in: .whitespacesAndNewlines),
            authType: config.authType,
            password: config.password,
            keyPath: config.keyPath.trimmingCharacters(in: .whitespacesAndNewlines),
            urlString: config.urlString.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            isEnabled: config.isEnabled
        )

        if let existingId = targetId, let idx = servers.firstIndex(where: { $0.id == existingId }) {
            servers[idx] = normalized
        } else {
            servers.append(normalized)
            selectedServerId = normalized.id
        }
        _ = saveServers()
        syncVpsTimer()
        recomputeMenuBarText()
        refreshVps()
    }

    public func deleteServer(id: UUID) {
        KeychainHelper.delete(key: keychainPasswordKey(for: id))
        KeychainHelper.delete(key: keychainApiKeyKey(for: id))
        servers.removeAll(where: { $0.id == id })
        if selectedServerId == id {
            selectedServerId = servers.first?.id
            self.vps = nil
        }
        _ = saveServers()
        syncVpsTimer()
        recomputeMenuBarText()
        refreshVps()
    }

    public func selectServer(id: UUID) {
        guard selectedServerId != id else { return }
        selectedServerId = id
        self.vps = nil
        _ = saveServers()
        syncVpsTimer()
        recomputeMenuBarText()
        refreshVps()
    }

    public func cancelServerForm() {
        serverTestTask?.cancel()
        serverTestTask = nil
        serverForm.cancelEdit()
    }

    public func startAddServerForm() {
        serverTestTask?.cancel()
        serverTestTask = nil
        serverForm.resetForAdd()
    }

    public func startEditServerForm(_ server: VpsServerConfig) {
        serverTestTask?.cancel()
        serverTestTask = nil
        serverForm.populateForEdit(server)
    }

    /// Pure TOCTOU guard: accepts async test completion only if the form session epoch has not advanced.
    nonisolated public static func shouldCommitFormSession(capturedEpoch: UInt64, currentEpoch: UInt64) -> Bool {
        return capturedEpoch == currentEpoch
    }

    public func connectAndSaveServer() {
        serverTestTask?.cancel()

        // Snapshot all form values + monotonic session epoch BEFORE awaiting network/SSH I/O
        let capturedEpoch = serverForm.formSessionEpoch
        let capturedEditingId = serverForm.editingServerId
        let capturedName = serverForm.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = serverForm.buildDraftConfig()

        serverForm.isTesting = true
        serverForm.lastTestFailed = false
        serverForm.testMessage = t(.testingConnection)

        let lang = self.language
        serverTestTask = Task { [weak self] in
            let result = await SystemTelemetry.shared.testServerConnection(server: draft, lang: lang)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled,
                      Self.shouldCommitFormSession(capturedEpoch: capturedEpoch, currentEpoch: self.serverForm.formSessionEpoch) else {
                    return
                }

                self.serverForm.isTesting = false
                self.serverForm.lastTestFailed = !result.success
                self.serverForm.testMessage = (result.success ? "🟢 " : "🔴 ") + result.message
                guard result.success else { return }

                var resolvedConfig = draft
                let autoName = result.telemetry?.hostname
                resolvedConfig.name = capturedName.isEmpty ? (autoName ?? draft.host) : capturedName

                self.addOrUpdateServer(config: resolvedConfig, targetId: capturedEditingId)
                if LicenseManager.shared.isPro, let tele = result.telemetry {
                    self.vps = tele
                    self.recomputeMenuBarText()
                }
                self.serverForm.cancelEdit()
            }
        }
    }

    public func saveCurrentServerIgnoringTest() {
        let targetId = serverForm.editingServerId
        let draft = serverForm.buildDraftConfig()
        addOrUpdateServer(config: draft, targetId: targetId)
        cancelServerForm()
    }

    // MARK: - Actions

    public func killHog(pid: Int32, name: String, force: Bool) {
        guard LicenseManager.shared.isPro else {
            LicenseManager.shared.showActivationSheet = true
            return
        }
        let ok = SystemTelemetry.shared.killProcess(pid: pid, force: force)
        if ok {
            showStatus(language == .en ? "Terminated \(name) (PID: \(pid))" : "Zabito \(name) (PID: \(pid))")
        } else {
            showStatus(language == .en ? "Permission denied for PID \(pid)" : "Brak uprawnień do zabicia PID \(pid)")
        }
        refreshLocal(forceDisk: false, includeProcesses: true)
    }

    public func purgeMemory() {
        guard LicenseManager.shared.isPro else {
            LicenseManager.shared.showActivationSheet = true
            return
        }
        guard activeMaintenanceAction == nil else { return }
        activeMaintenanceAction = .flushCache

        let lang = self.language
        Task.detached(priority: .userInitiated) {
            let freedMB = SystemTelemetry.shared.purgeInactiveMemory()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeMaintenanceAction = nil
                if freedMB > 30.0 {
                    let formatted = Self.formatFreedMemory(mb: freedMB)
                    self.showStatus(
                        lang == .en ? "Purged cache (freed \(formatted))" : "Wyczyszczono cache (zwolniono \(formatted))",
                        duration: 3.5
                    )
                } else {
                    self.showStatus(
                        lang == .en ? "Memory cache is optimal (sync)" : "Pamięć podręczna jest optymalna (sync)",
                        duration: 3.5
                    )
                }
                self.refreshLocal(forceDisk: true, includeProcesses: true)
            }
        }
    }

    public func unloadAIModels() {
        guard LicenseManager.shared.isPro else {
            LicenseManager.shared.showActivationSheet = true
            return
        }
        guard activeMaintenanceAction == nil else { return }
        activeMaintenanceAction = .purgeVram

        let lang = self.language
        Task.detached(priority: .userInitiated) {
            let ollamaCount = await SystemTelemetry.shared.unloadOllamaModels()
            let killedRunners = SystemTelemetry.shared.killHangingMetalRunners()
            let freedMB = SystemTelemetry.shared.purgeInactiveMemory()

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeMaintenanceAction = nil

                var details: [String] = []
                if ollamaCount > 0 {
                    details.append(lang == .en ? "Unloaded \(ollamaCount) Ollama models" : "Wyładowano \(ollamaCount) modeli Ollama")
                }
                if !killedRunners.isEmpty {
                    let unique = Array(Set(killedRunners)).sorted()
                    let label = lang == .en ? "Killed \(killedRunners.count) Metal runners" : "Ubito \(killedRunners.count) runnerów Metal"
                    details.append("\(label) (\(unique.prefix(2).joined(separator: ", ")))")
                }
                if freedMB > 30.0 {
                    let formatted = Self.formatFreedMemory(mb: freedMB)
                    details.append(lang == .en ? "Freed \(formatted) memory" : "Zwolniono \(formatted) pamięci")
                }

                if details.isEmpty {
                    self.showStatus(
                        lang == .en ? "Unified Memory & VRAM optimal" : "Pamięć Unified i VRAM zoptymalizowane",
                        duration: 3.5
                    )
                } else {
                    self.showStatus(details.joined(separator: " • "), duration: 3.5)
                }

                self.refreshLocal(forceDisk: true, includeProcesses: true)
            }
        }
    }

    public func toggleCoffee(duration: CoffeeDuration = .indefinite) {
        guard LicenseManager.shared.isPro else {
            LicenseManager.shared.showActivationSheet = true
            return
        }
        CoffeeManager.shared.toggle(duration: duration, lang: language)
        reportCoffeeStatus()
    }

    public func startCoffee(duration: CoffeeDuration) {
        guard LicenseManager.shared.isPro else {
            LicenseManager.shared.showActivationSheet = true
            return
        }
        _ = CoffeeManager.shared.start(duration: duration, lang: language)
        reportCoffeeStatus()
    }

    public func stopCoffee() {
        CoffeeManager.shared.stop()
        reportCoffeeStatus()
    }

    private func reportCoffeeStatus() {
        if CoffeeManager.shared.isActive {
            showStatus(language == .en ? "Coffee Mode Active (Display Awake)" : "Tryb Kawki Aktywny (Ekran nie zaśnie)")
        } else if let guardMsg = CoffeeManager.shared.guardAlertMessage {
            showStatus(guardMsg, duration: 4.0)
        } else {
            showStatus(language == .en ? "Coffee Mode Disabled" : "Tryb Kawki Wyłączony")
        }
    }

    public func toggleAwdl() {
        setAwdl(enabled: !AwdlGuardManager.shared.isAwdlUp)
    }

    public func setAwdl(enabled: Bool) {
        AwdlGuardManager.shared.setAwdl(enabled: enabled) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .updated(let isAwdlUp):
                self.showStatus(
                    !isAwdlUp
                        ? (self.language == .en ? "awdl0 disabled (Gaming Wi-Fi)" : "awdl0 wyłączony (Gaming Wi-Fi)")
                        : (self.language == .en ? "awdl0 restored (AirDrop active)" : "awdl0 przywrócony (AirDrop aktywny)")
                )
            case .canceled, .busy:
                break
            case .failed(let err):
                self.showStatus("AWDL: \(err)", duration: 4.0)
            }
        }
    }

    public func copyAwdlServiceCommand() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("sudo brew services start arielkap/tap/awdl-guard", forType: .string)
        showStatus(t(.commandCopied).replacingOccurrences(of: "🟢 ", with: ""))
    }

    public func toggleLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                    self.launchAtLogin = false
                    showStatus(language == .en ? "Launch at login disabled" : "Wyłączono autostart")
                } else {
                    try SMAppService.mainApp.register()
                    self.launchAtLogin = true
                    showStatus(language == .en ? "Launch at login enabled" : "Włączono autostart przy logowaniu")
                }
            } catch {
                showStatus("\(language == .en ? "Launch at login" : "Autostart"): \(error.localizedDescription)")
            }
        }
    }

    public func quitApp() {
        SystemTelemetry.cleanupActiveResources()
        NSApplication.shared.terminate(nil)
    }
}
