import SwiftUI
import AppKit

/// Reliably tracks MenuBarExtra popover window visibility via AppKit window occlusion/close notifications
/// so background process & AWDL scanning pauses completely whenever the HUD popover is closed.
private struct PopoverVisibilityObserver: NSViewRepresentable {
    let onVisibilityChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onVisibilityChange = onVisibilityChange
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.onVisibilityChange = onVisibilityChange
    }

    final class ObserverNSView: NSView {
        var onVisibilityChange: ((Bool) -> Void)?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        private var lastReported: Bool?

        private func report(_ visible: Bool) {
            guard lastReported != visible else { return }
            lastReported = visible
            onVisibilityChange?(visible)
        }

        private func clearObservers() {
            let nc = NotificationCenter.default
            for obs in observers {
                nc.removeObserver(obs)
            }
            observers.removeAll()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            clearObservers()

            guard let win = window else {
                report(false)
                return
            }

            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win, queue: .main) { [weak self, weak win] _ in
                MainActor.assumeIsolated {
                    guard let self, let win else { return }
                    self.report(win.isVisible && win.occlusionState.contains(.visible))
                }
            })
            observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.report(false)
                }
            })
            observers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self, weak win] _ in
                MainActor.assumeIsolated {
                    guard let self, let win else { return }
                    self.report(win.isVisible)
                }
            })

            report(win.isVisible && win.occlusionState.contains(.visible))
        }

        deinit {
            let nc = NotificationCenter.default
            for obs in observers {
                nc.removeObserver(obs)
            }
        }
    }
}

public struct CoreDeckView: View {
    @ObservedObject var state: AppState
    @ObservedObject var license = LicenseManager.shared
    @ObservedObject var coffee = CoffeeManager.shared
    @ObservedObject var awdlGuard = AwdlGuardManager.shared
    @Environment(\.openWindow) private var openWindow

    public init(state: AppState) {
        self.state = state
    }

    private func openServerManager(startAdding: Bool = false) {
        if startAdding || state.servers.isEmpty {
            state.startAddServerForm()
        } else {
            state.cancelServerForm()
        }
        openWindow(id: "vps-manager")
        NSApp.activate(ignoringOtherApps: true)
    }

    public var body: some View {
        VStack(spacing: 12) {
            // MARK: Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.shield.fill")
                            .foregroundColor(.cyan)
                        Text("COREDECK")
                            .font(.system(size: 13, weight: .heavy, design: .monospaced))

                        if license.isPro {
                            Text("PRO")
                                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.yellow.opacity(0.2))
                                .foregroundColor(.yellow)
                                .clipShape(Capsule())
                        }
                    }
                    Text(state.t(.fleetHudSubtitle))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Pro Upgrade Button or Status
                if !license.isPro {
                    Button {
                        withAnimation {
                            license.showActivationSheet.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                            Text(state.t(.upgradeBtn))
                                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            LinearGradient(colors: [.orange, .red], startPoint: .leading, endPoint: .trailing)
                        )
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Status Pill with Hover/Click Advice Popover
                let (icon, color, label) = state.reactorStatus
                let advice = state.reactorAdvice
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .bold))
                    Text(label)
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(color.opacity(0.15))
                .foregroundColor(color)
                .clipShape(Capsule())
                .onHover { hovering in
                    state.showReactorPopover = hovering
                }
                .onTapGesture {
                    state.showReactorPopover.toggle()
                }
                .popover(isPresented: $state.showReactorPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: icon)
                                .foregroundColor(color)
                                .font(.system(size: 12, weight: .bold))
                            Text(advice.title)
                                .font(.system(size: 11, weight: .bold))
                        }

                        Text("RAM: \(Int(state.stats.ramPercent))%  •  Swap: \(String(format: "%.2f GB", state.stats.usedSwapGB))")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(color)

                        Text(advice.body)
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(width: 250, alignment: .leading)
                }

                // Refresh Button
                Button {
                    state.refreshLocal(forceDisk: true, includeProcesses: true)
                    state.refreshVps()
                    awdlGuard.refreshStatus(includeServiceCheck: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)

                // Quit Button
                Button {
                    state.quitApp()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 2)

            // MARK: License Activation Drawer
            if license.showActivationSheet {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "key.fill")
                            .foregroundColor(.yellow)
                        Text(state.t(.activateProTitle))
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        Spacer()
                        Button {
                            withAnimation {
                                license.showActivationSheet = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(state.t(.activateProDesc))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        TextField(state.t(.licenseKeyPlaceholder), text: $license.inputKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))

                        Button {
                            Task {
                                _ = await license.activate(key: license.inputKey, lang: state.language)
                                if license.isPro {
                                    state.refreshLocal(forceDisk: false, includeProcesses: true)
                                    state.refreshVps()
                                }
                            }
                        } label: {
                            if license.isActivating {
                                ProgressView()
                                    .scaleEffect(0.5)
                                    .frame(width: 40)
                            } else {
                                Text(state.t(.activateBtn))
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.yellow.opacity(0.9))
                                    .foregroundColor(.black)
                                    .cornerRadius(5)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if let err = license.activationError {
                        Text(err)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.red)
                    }

                    HStack {
                        Spacer()
                        Button {
                            if let url = URL(string: "https://armako.co.uk/coredeck/#pricing") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Text(state.t(.buyLicensePrompt))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.cyan)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(Color.yellow.opacity(0.08))
                .cornerRadius(8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.yellow.opacity(0.3), lineWidth: 1)
                )
            }

            // MARK: Toast Message if any
            if let msg = state.statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.cyan)
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                }
                .padding(6)
                .background(Color.cyan.opacity(0.12))
                .cornerRadius(6)
            }

            // MARK: Mac Core Stats Card
            VStack(alignment: .leading, spacing: 8) {
                // RAM Gauge
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(state.t(.unifiedMemory), systemImage: "memorychip")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("\(String(format: "%.1f", state.stats.usedRamGB)) / \(Int(state.stats.totalRamGB)) GB")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                        Text("(\(Int(state.stats.ramPercent))%)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    // Progress Bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.2))
                                .frame(height: 6)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: state.stats.ramPercent > 85 ? [.orange, .red] : [.cyan, .blue],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(state.stats.ramPercent / 100.0))), height: 6)
                        }
                    }
                    .frame(height: 6)
                }

                // Swap & Disk Split
                HStack(spacing: 8) {
                    // Swap Box
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13))
                            .foregroundColor(state.stats.usedSwapGB > 0.5 ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.t(.swapMemory))
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(.secondary)
                            Text(String(format: "%.2f GB", state.stats.usedSwapGB))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(state.stats.usedSwapGB > 1.0 ? .red : .primary)
                        }
                        Spacer()
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(6)

                    // Disk Box
                    HStack {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 13))
                            .foregroundColor(.cyan)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.t(.diskApfs))
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(.secondary)
                            Text(String(format: "%.1f GB", state.stats.freeDiskGB))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        Spacer()
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(6)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.05))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )

            // MARK: Top Memory Consumers
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(license.isPro ? state.t(.topMemoryHogsPro) : state.t(.topMemoryHogsFree))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(license.isPro ? state.t(.actionsHeader) : state.t(.actionsPro))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(license.isPro ? .secondary : .yellow)
                }

                if state.hogs.isEmpty {
                    Text(state.t(.noHogsFound))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(state.hogs) { hog in
                        let sevColor: Color = {
                            switch hog.severity {
                            case .critical: return .red
                            case .elevated: return .orange
                            case .normal: return .cyan
                            }
                        }()
                        let sevHelp: String = {
                            switch hog.severity {
                            case .critical:
                                return state.language == .en
                                    ? "Heavy RAM usage (\(hog.formattedMem)) — close (TERM/KILL) if not needed"
                                    : "Pożera dużo RAM (\(hog.formattedMem)) — lepiej zamknąć (TERM/KILL), jeśli nie jest używany"
                            case .elevated:
                                return state.language == .en
                                    ? "Elevated RAM usage (\(hog.formattedMem)) — consider closing if memory is tight"
                                    : "Podwyższone zużycie RAM (\(hog.formattedMem)) — warto zamknąć przy braku pamięci"
                            case .normal:
                                return state.language == .en
                                    ? "Normal RAM usage (\(hog.formattedMem))"
                                    : "Normalne zużycie RAM (\(hog.formattedMem))"
                            }
                        }()

                        HStack(spacing: 8) {
                            Image(systemName: hog.statusIcon)
                                .font(.system(size: 12, weight: hog.severity == .critical ? .bold : .regular))
                                .foregroundColor(sevColor)
                                .frame(width: 16)
                                .help(sevHelp)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(hog.displayName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Text("PID \(hog.id)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Text(hog.formattedMem)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(hog.severity == .normal ? .secondary : sevColor)

                            if license.isPro {
                                Button {
                                    state.killHog(pid: hog.id, name: hog.name, force: false)
                                } label: {
                                    Text(state.t(.term))
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.2))
                                        .cornerRadius(4)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    state.killHog(pid: hog.id, name: hog.name, force: true)
                                } label: {
                                    Text(state.t(.kill))
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.red.opacity(0.8))
                                        .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    withAnimation {
                                        license.showActivationSheet = true
                                    }
                                } label: {
                                    HStack(spacing: 2) {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 8))
                                        Text(state.t(.kill))
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15))
                                    .foregroundColor(.secondary)
                                    .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.05))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )

            // MARK: Emergency Quick Actions
            HStack(spacing: 8) {
                Button {
                    state.purgeMemory()
                } label: {
                    HStack(spacing: 4) {
                        if state.activeMaintenanceAction == .flushCache {
                            ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: license.isPro ? "trash.fill" : "lock.fill")
                        }
                        Text(license.isPro ? state.t(.flushCache) : state.t(.flushCachePro))
                    }
                    .font(.system(size: 10, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(license.isPro ? Color.secondary.opacity(0.12) : Color.secondary.opacity(0.06))
                    .foregroundColor(license.isPro ? .primary : .secondary)
                    .cornerRadius(6)
                    .opacity(state.activeMaintenanceAction == .purgeVram ? 0.5 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(state.isMaintenanceBusy)

                Button {
                    state.unloadAIModels()
                } label: {
                    HStack(spacing: 4) {
                        if state.activeMaintenanceAction == .purgeVram {
                            ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: license.isPro ? "cpu.fill" : "lock.fill")
                        }
                        Text(license.isPro ? state.t(.ejectAi) : state.t(.ejectAiPro))
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(license.isPro ? .cyan : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(license.isPro ? Color.cyan.opacity(0.12) : Color.secondary.opacity(0.06))
                    .cornerRadius(6)
                    .opacity(state.activeMaintenanceAction == .flushCache ? 0.5 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(state.isMaintenanceBusy)
            }

            // MARK: Coffee Mode (Anti-Sleep)
            HStack(spacing: 8) {
                Button {
                    state.toggleCoffee()
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(coffee.isActive ? Color.orange.opacity(0.2) : Color.secondary.opacity(0.1))
                                .frame(width: 24, height: 24)
                            Image(systemName: coffee.isActive ? "cup.and.saucer.fill" : (license.isPro ? "cup.and.saucer" : "lock.fill"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(coffee.isActive ? .orange : (license.isPro ? .primary : .secondary))
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(license.isPro ? state.t(.coffeeTitle) : state.t(.coffeeTitlePro))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(coffee.isActive ? .orange : .primary)

                                if coffee.isActive {
                                    Text(coffee.currentDuration.shortBadge)
                                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.25))
                                        .foregroundColor(.orange)
                                        .clipShape(Capsule())
                                }
                            }

                            Text(coffee.statusSubtitle(lang: state.language))
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if license.isPro {
                    Menu {
                        ForEach(CoffeeDuration.allCases) { dur in
                            Button {
                                state.startCoffee(duration: dur)
                            } label: {
                                HStack {
                                    Text(dur.title(lang: state.language))
                                    if coffee.isActive && coffee.currentDuration == dur {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        if coffee.isActive {
                            Divider()
                            Button(role: .destructive) {
                                state.stopCoffee()
                            } label: {
                                Label(state.language == .en ? "Turn Off" : "Wyłącz", systemImage: "xmark.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                            .foregroundColor(coffee.isActive ? .orange : .secondary)
                            .padding(4)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(8)
            .background(coffee.isActive ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.05))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(coffee.isActive ? Color.orange.opacity(0.4) : Color.secondary.opacity(0.12), lineWidth: 1)
            )

            // MARK: AWDL Guard (Gaming Wi-Fi)
            HStack(spacing: 8) {
                Button {
                    state.toggleAwdl()
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(!awdlGuard.isAwdlUp ? Color.cyan.opacity(0.2) : (awdlGuard.isGeForceNowRunning ? Color.yellow.opacity(0.2) : Color.secondary.opacity(0.1)))
                                .frame(width: 24, height: 24)
                            Image(systemName: !awdlGuard.isAwdlUp ? "wifi.exclamationmark" : "wifi")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(!awdlGuard.isAwdlUp ? .cyan : (awdlGuard.isGeForceNowRunning ? .yellow : .primary))
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(state.t(.awdlGuardTitle))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(!awdlGuard.isAwdlUp ? .cyan : .primary)

                                if !awdlGuard.isAwdlUp {
                                    Text("LOW PING")
                                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.cyan.opacity(0.25))
                                        .foregroundColor(.cyan)
                                        .clipShape(Capsule())
                                } else if awdlGuard.isGeForceNowRunning {
                                    Text("GFN")
                                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.yellow.opacity(0.25))
                                        .foregroundColor(.yellow)
                                        .clipShape(Capsule())
                                }
                            }

                            Text(awdlGuard.statusSubtitle(lang: state.language))
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        state.setAwdl(enabled: false)
                    } label: {
                        Label(state.language == .en ? "Disable AWDL (Gaming)" : "Wyłącz AWDL (Gaming)", systemImage: "bolt.shield.fill")
                    }
                    Button {
                        state.setAwdl(enabled: true)
                    } label: {
                        Label(state.language == .en ? "Restore AWDL / AirDrop" : "Przywróć AWDL / AirDrop", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Divider()
                    Button {
                        state.copyAwdlServiceCommand()
                    } label: {
                        Label(state.language == .en ? "Copy Auto-Service Command" : "Kopiuj komendę Auto-Serwisu", systemImage: "doc.on.doc")
                    }
                    Button {
                        awdlGuard.refreshStatus(includeServiceCheck: true)
                    } label: {
                        Label(state.language == .en ? "Refresh Status" : "Odśwież status", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundColor(!awdlGuard.isAwdlUp ? .cyan : .secondary)
                        .padding(4)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(8)
            .background(!awdlGuard.isAwdlUp ? Color.cyan.opacity(0.12) : (awdlGuard.isGeForceNowRunning ? Color.yellow.opacity(0.08) : Color.secondary.opacity(0.05)))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(!awdlGuard.isAwdlUp ? Color.cyan.opacity(0.4) : (awdlGuard.isGeForceNowRunning ? Color.yellow.opacity(0.35) : Color.secondary.opacity(0.12)), lineWidth: 1)
            )

            // MARK: Remote Server / VPS Telemetry Card & Configuration Table
            VStack(alignment: .leading, spacing: 8) {
                // Header
                HStack {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(state.activeServer != nil ? (license.isPro ? ((state.vps?.isOnline == true) ? Color.green : Color.red) : Color.yellow) : Color.secondary)
                            .frame(width: 7, height: 7)

                        Text(state.activeServer != nil ? state.activeServer!.name.uppercased() : state.t(.vpsTelemetryTitle))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                    }

                    Spacer()

                    // Buttons
                    if state.activeServer != nil && license.isPro {
                        if state.isVpsLoading {
                            ProgressView()
                                .scaleEffect(0.5)
                                .frame(width: 12, height: 12)
                        } else {
                            Button {
                                state.refreshVps()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9))
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                        }
                    }

                    // Open Dedicated Server Manager Window
                    Button {
                        openServerManager(startAdding: state.servers.isEmpty)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 9, weight: .bold))
                            Text(state.servers.isEmpty ? state.t(.configureBtn) : state.t(.serversBtn))
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12))
                        .foregroundColor(.primary)
                        .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                }

                // Telemetry Display
                if let server = state.activeServer {
                    // Multi-server switcher pills if more than 1 server
                    if state.servers.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(state.servers) { s in
                                    let isSelected = (state.selectedServerId == s.id)
                                    Button {
                                        state.selectServer(id: s.id)
                                    } label: {
                                        Text(s.name)
                                            .font(.system(size: 8, weight: isSelected ? .bold : .regular, design: .monospaced))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(isSelected ? Color.cyan.opacity(0.2) : Color.secondary.opacity(0.1))
                                            .foregroundColor(isSelected ? Color.cyan : Color.secondary)
                                            .cornerRadius(3)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if license.isPro {
                        if let vps = state.vps {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("RAM")
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Text(vps.ram != nil ? "\(Int(vps.ram!.used_mb))/\(Int(vps.ram!.total_mb))M" : "--")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                }
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("LOAD")
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Text(vps.load?.first != nil ? String(format: "%.2f", vps.load!.first!) : "--")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                }
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("DISK")
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Text(vps.disk != nil ? "\(Int(vps.disk!.used_gb))/\(Int(vps.disk!.total_gb))G" : "--")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                }
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("UPTIME")
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Text(vps.uptime ?? "--")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .lineLimit(1)
                                }
                            }
                            .padding(6)
                            .background(Color.secondary.opacity(0.08))
                            .cornerRadius(6)
                        } else {
                            HStack {
                                Text("\(state.t(.connectingTo)) \(server.name)...")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button(state.t(.checkBtn)) {
                                    state.refreshVps()
                                }
                                .font(.system(size: 9, weight: .bold))
                                .buttonStyle(.plain)
                                .foregroundColor(.cyan)
                            }
                            .padding(6)
                        }
                    } else {
                        // Locked Promo Box
                        VStack(alignment: .leading, spacing: 6) {
                            Text(state.t(.vpsPromoDesc))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)

                            Button {
                                withAnimation {
                                    license.showActivationSheet = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.open.fill")
                                    Text(state.t(.unlockVpsPro))
                                }
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.yellow)
                                .frame(maxWidth: .infinity)
                                .padding(6)
                                .background(Color.yellow.opacity(0.1))
                                .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(6)
                        .background(Color.secondary.opacity(0.04))
                        .cornerRadius(6)
                    }
                } else {
                    // Empty State: No Server Configured
                    VStack(spacing: 6) {
                        HStack {
                            Image(systemName: "server.rack")
                                .foregroundColor(.cyan)
                            Text(state.t(.noServerEmptyTitle))
                                .font(.system(size: 10, weight: .semibold))
                            Spacer()
                        }
                        Text(state.t(.noServerEmptyDesc))
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)

                        Button {
                            openServerManager(startAdding: true)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                Text(state.t(.configureVpsBtn))
                            }
                            .font(.system(size: 10, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(6)
                            .background(Color.cyan.opacity(0.15))
                            .foregroundColor(.cyan)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(6)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.05))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )

            // MARK: Footer Settings
            VStack(spacing: 6) {
                HStack {
                    Toggle(isOn: $state.isCompact) {
                        Text(state.t(.compactBar))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .toggleStyle(.checkbox)

                    Spacer()

                    Toggle(isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { _ in state.toggleLaunchAtLogin() }
                    )) {
                        Text(state.t(.launchAtLogin))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .toggleStyle(.checkbox)
                }

                HStack {
                    if license.isPro {
                        Text(state.t(.proActive))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)
                    } else {
                        Text(state.t(.freeEvaluation))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.8))
                    }

                    Spacer()

                    // Language Switcher Flag Button
                    Button {
                        state.toggleLanguage()
                    } label: {
                        HStack(spacing: 3) {
                            Text(state.language.flag)
                                .font(.system(size: 11))
                            Text(state.language.code)
                                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(4)
                    }
                    .buttonStyle(.plain)

                    Text("v2.3 Native Swift")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.5))
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 350)
        .background(
            PopoverVisibilityObserver { visible in
                state.setPopoverVisible(visible)
            }
        )
        .onAppear {
            state.setPopoverVisible(true)
        }
        .onDisappear {
            state.setPopoverVisible(false)
        }
    }
}
