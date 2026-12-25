import Foundation
import Testing
@testable import CoreDeck

private let docHost = "vps.example.com"
private let docHostAlt = "node-02.example.com"

// MARK: - SSH Magic Paste & Security Validation (Hostile Inputs)

@Test func sshInputParserHandlesCommonFormats() {
    let simple = SshInputParser.parse(docHost)
    #expect(simple.isValid)
    #expect(simple.host == docHost)
    #expect(simple.user == nil)
    #expect(simple.port == nil)

    let cmd = SshInputParser.parse("ssh -p 2222 -i ~/.ssh/id_ed25519 deploy@\(docHostAlt)")
    #expect(cmd.isValid)
    #expect(cmd.host == docHostAlt)
    #expect(cmd.user == "deploy")
    #expect(cmd.port == 2222)
    #expect(cmd.keyPath == "~/.ssh/id_ed25519")

    let compactPort = SshInputParser.parse("ssh -p2200 -l ops -D 1080 -o StrictHostKeyChecking=no \(docHost)")
    #expect(compactPort.isValid)
    #expect(compactPort.host == docHost)
    #expect(compactPort.user == "ops")
    #expect(compactPort.port == 2200)

    let uri = SshInputParser.parse("ssh://ubuntu@\(docHost):2200/home/ubuntu")
    #expect(uri.isValid)
    #expect(uri.host == docHost)
    #expect(uri.user == "ubuntu")
    #expect(uri.port == 2200)

    let ipv6 = SshInputParser.parse("root@[2001:db8::1]:2222")
    #expect(ipv6.isValid)
    #expect(ipv6.host == "2001:db8::1")
    #expect(ipv6.user == "root")
    #expect(ipv6.port == 2222)
}

@Test func sshInputParserRejectsHostileAndMalformedInputs() {
    // OpenSSH ProxyCommand / leading dash injection attempts
    let optHost = SshInputParser.parse("-oProxyCommand=id")
    #expect(!optHost.isValid)
    #expect(optHost.host.isEmpty)

    let dashAfterSeparator = SshInputParser.parse("ssh -- -oProxyCommand=touch")
    #expect(!dashAfterSeparator.isValid)

    let semicolonHost = SshInputParser.parse("root@\(docHost);rm")
    #expect(!semicolonHost.isValid)
    #expect(semicolonHost.user == nil)

    let backtickHost = SshInputParser.parse("root@`whoami`.example.com")
    #expect(!backtickHost.isValid)

    // Credential-bearing user:pass@ and invalid usernames must not leak into ParsedSshInput.user
    let userPass = SshInputParser.parse("ssh://admin:secret@\(docHost)") // # opsec-ignore
    #expect(!userPass.isValid)
    #expect(userPass.user == nil)

    let badUser = SshInputParser.parse("-oProxyCommand=id@\(docHost)")
    #expect(!badUser.isValid)
    #expect(badUser.user == nil)

    // Out-of-range ports must be rejected rather than leaking `:99999` into `host`
    let portOverflow = SshInputParser.parse("root@\(docHost):99999")
    #expect(!portOverflow.isValid)
    #expect(portOverflow.host.isEmpty)

    let portZero = SshInputParser.parse("\(docHost):0")
    #expect(!portZero.isValid)

    let flagPortBad = SshInputParser.parse("ssh -p 70000 root@\(docHost)")
    #expect(!flagPortBad.isValid)

    // Multiline clipboard paste keeps only first line safely
    let multiline = SshInputParser.parse("root@\(docHost)\nrm -rf /")
    #expect(multiline.host == docHost)
    #expect(multiline.user == "root")
}

@Test func sshTargetValidatorEnforcesStrictBoundsAndIpv6() {
    #expect(SystemTelemetry.validateSshTarget(host: docHost, user: "root", port: 22))
    #expect(SystemTelemetry.validateSshTarget(host: "2001:db8::1", user: "ubuntu_ops", port: 65535))
    #expect(SystemTelemetry.validateSshTarget(host: String(repeating: "a", count: 253), user: String(repeating: "u", count: 64), port: 1))

    // Length bounds
    #expect(!SystemTelemetry.validateSshTarget(host: String(repeating: "a", count: 254), user: "root", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: docHost, user: String(repeating: "u", count: 65), port: 22))

    // Bogus colon host:port sneaking through as IPv6 must fail
    #expect(!SystemTelemetry.validateSshTarget(host: "\(docHost):99999", user: "root", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: "host with space", user: "root", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: "-oProxyCommand=sh", user: "root", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: docHost, user: "-oProxyCommand=sh", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: docHost, user: "root", port: 0))
    #expect(!SystemTelemetry.validateSshTarget(host: docHost, user: "root", port: 65536))
    #expect(!SystemTelemetry.validateSshTarget(host: "\(docHost)/etc/passwd", user: "root", port: 22))
    #expect(!SystemTelemetry.validateSshTarget(host: "\(docHost)\nwhoami", user: "root", port: 22))
}

@Test func posixSingleQuotedNeutralizesShellMetacharacters() {
    let nasty = "p'a\"s$s`id`\\n!$(whoami)"
    let quoted = SystemTelemetry.posixSingleQuoted(nasty)
    #expect(quoted == "'p'\\''a\"s$s`id`\\n!$(whoami)'")
}

@Test func httpTelemetryUrlRejectsNonHttpAndMalformedSchemes() {
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "http://\(docHost):9123/stats")?.scheme == "http")
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "\(docHost):9123/stats")?.scheme == "https")
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "[::1]:9123/stats")?.scheme == "https")
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "https://user:pass@\(docHost)/stats") == nil) // # opsec-ignore
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "file:///etc/passwd") == nil)
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "ftp://example.com/stats") == nil)
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "javascript:alert(1)") == nil)
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "http://") == nil)
    #expect(SystemTelemetry.normalizedHttpTelemetryURL(from: "   ") == nil)
}

// MARK: - Telemetry, Categorization, Metal Runner Matching & Purge Safety Caps

@Test func localTelemetryAndNativeLibprocScannerSucceed() {
    let stats = SystemTelemetry.shared.fetchLocalStats(forceDiskRefresh: true)
    #expect(stats.totalRamGB > 0)
    #expect(stats.usedRamGB >= 0 && stats.usedRamGB <= stats.totalRamGB)
    #expect(stats.ramPercent >= 0 && stats.ramPercent <= 100.0)
    #expect(stats.totalDiskGB > 0)

    let hogs = SystemTelemetry.shared.fetchTopProcesses(limit: 5)
    #expect(hogs.count <= 5)
    for i in 1..<hogs.count {
        #expect(hogs[i - 1].memMB >= hogs[i].memMB)
    }
}

@Test func processCategorizationAvoidsFalsePositives() {
    let searchd = SystemTelemetry.categorize(path: "/System/Library/CoreServices/searchpartyuseragent", fileName: "searchpartyuseragent")
    #expect(searchd.displayName != "Arc Browser")

    let discord = SystemTelemetry.categorize(path: "/Applications/Discord.app/Contents/MacOS/Discord", fileName: "Discord")
    #expect(discord.displayName == "Discord")
    #expect(discord.category == "Chat")

    let brave = SystemTelemetry.categorize(
        path: "/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/Helpers/Brave Browser Helper (Renderer)",
        fileName: "Brave Browser Helper (Renderer)"
    )
    #expect(brave.displayName == "Brave Browser")

    let ollama = SystemTelemetry.categorize(path: "/Users/test/.ollama/runners/ollama_llama_server", fileName: "ollama_llama_server")
    #expect(ollama.category == "AI / LLM")

    let vscode = SystemTelemetry.categorize(path: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", fileName: "Electron")
    #expect(vscode.displayName == "VS Code")
}

@Test func metalRunnerMatcherProtectsUnrelatedProcesses() {
    // True positives
    #expect(SystemTelemetry.isMatchForMetalRunner(executablePath: "/Users/test/.ollama/runners/metal/ollama_llama_server", argv: []))
    #expect(SystemTelemetry.isMatchForMetalRunner(executablePath: "/opt/homebrew/bin/llama-server", argv: []))
    #expect(SystemTelemetry.isMatchForMetalRunner(executablePath: "/opt/homebrew/bin/python3.12", argv: ["python3.12", "-m", "mlx_lm.server"]))
    #expect(SystemTelemetry.isMatchForMetalRunner(executablePath: "/usr/bin/python3", argv: ["python3", "/opt/ComfyUI/main.py"]))

    // False-positive protection (editors, browsers, grep, ssh, or trailing args referencing AI names)
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/usr/bin/vim", argv: ["vim", "vllm_notes.md"]))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/opt/homebrew/bin/rg", argv: ["rg", "llama-server"]))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser", argv: ["Brave Browser", "https://example.com/comfyui"]))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/Applications/CoreDeck.app/Contents/MacOS/CoreDeck", argv: []))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/usr/bin/python3", argv: ["python3", "backup.py", "--note", "vllm"]))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/usr/bin/python3", argv: ["python3", "backup.py", "/opt/models/vllm"]))
    #expect(!SystemTelemetry.isMatchForMetalRunner(executablePath: "/usr/bin/python3", argv: ["python3", "--preset=comfyui.py", "backup.py"]))
}

@Test func killProcessRejectsProtectedPidsAndTimeoutRunnerEnforcesCap() {
    // Prevent kill(0) / kill(-1) / kill(1) catastrophic signals
    #expect(!SystemTelemetry.shared.killProcess(pid: 0, force: true))
    #expect(!SystemTelemetry.shared.killProcess(pid: -1, force: true))
    #expect(!SystemTelemetry.shared.killProcess(pid: 1, force: false))

    let okRes = SystemTelemetry.runProcessWithTimeout(
        executablePath: "/bin/echo",
        arguments: ["coredeck-ok"],
        timeoutSeconds: 2.0
    )
    #expect(okRes.exitCode == 0)
    #expect(!okRes.timedOut)
    #expect(String(data: okRes.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "coredeck-ok")

    let timeoutRes = SystemTelemetry.runProcessWithTimeout(
        executablePath: "/bin/sleep",
        arguments: ["5"],
        timeoutSeconds: 0.2
    )
    #expect(timeoutRes.timedOut)
}

@Test func vmPurgeAllocationIsStrictlyBounded() {
    // At and below minimum inactive threshold (256 MB) -> 0 MB allocated
    #expect(SystemTelemetry.computeSafePurgeMB(freeMB: 500, inactiveMB: 100) == 0.0)
    #expect(SystemTelemetry.computeSafePurgeMB(freeMB: 500, inactiveMB: 256.0) == 0.0)
    #expect(SystemTelemetry.computeSafePurgeMB(freeMB: 100, inactiveMB: 257.0) > 0.0)

    // Even with huge RAM, never exceeds maxPurgeAllocationMB (2048 MB)
    let capped = SystemTelemetry.computeSafePurgeMB(freeMB: 4000, inactiveMB: 32000)
    #expect(capped <= SystemTelemetry.maxPurgeAllocationMB)
    #expect(capped == SystemTelemetry.maxPurgeAllocationMB)
}

@Test func sshStderrClassificationMatchesExpectedErrors() {
    #expect(SystemTelemetry.classifySshStderr("Permission denied (publickey,password).") == .authFailed)
    #expect(SystemTelemetry.classifySshStderr("ssh: connect to host x port 22: Operation timed out") == .timeout)
    #expect(SystemTelemetry.classifySshStderr("ssh: connect to host x port 22: Connection refused") == .connectionRefused)
    #expect(SystemTelemetry.classifySshStderr("ssh: Could not resolve hostname bad.host: nodename nor servname") == .dnsFailed)
    #expect(SystemTelemetry.classifySshStderr("WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!") == .hostKeyChanged)
    #expect(SystemTelemetry.classifySshStderr("Permissions 0644 for 'key' are too open. UNPROTECTED PRIVATE KEY FILE!") == .keyPermissions)
}

// MARK: - Coffee Battery Sentinel, Sleep Expiration, License Crypto & Concurrency Guards

@Test @MainActor func batterySentinelGuardAndSleepExpirationEnforceInvariants() {
    #expect(!CoffeeManager.shouldAllowCoffee(power: PowerTelemetry(isPluggedIn: false, batteryPercentage: 30, isCharging: false), threshold: 30))
    #expect(!CoffeeManager.shouldAllowCoffee(power: PowerTelemetry(isPluggedIn: false, batteryPercentage: 12, isCharging: false), threshold: 30))
    #expect(CoffeeManager.shouldAllowCoffee(power: PowerTelemetry(isPluggedIn: false, batteryPercentage: 31, isCharging: false), threshold: 30))
    #expect(CoffeeManager.shouldAllowCoffee(power: PowerTelemetry(isPluggedIn: true, batteryPercentage: 15, isCharging: true), threshold: 30))
    #expect(CoffeeManager.shouldAllowCoffee(power: PowerTelemetry(isPluggedIn: true, batteryPercentage: nil, isCharging: false), threshold: 30))

    let now = Date()
    #expect(!CoffeeManager.isExpired(endDate: nil, now: now))
    #expect(!CoffeeManager.isExpired(endDate: now.addingTimeInterval(60), now: now))
    #expect(CoffeeManager.isExpired(endDate: now, now: now))
    #expect(CoffeeManager.isExpired(endDate: now.addingTimeInterval(-10), now: now))
}

@Test func vpsEpochAndFormSessionGuardsRejectStaleState() {
    let srvA = UUID()
    let srvB = UUID()
    #expect(AppState.shouldAcceptVpsResult(requestEpoch: 5, currentEpoch: 5, requestServerId: srvA, activeServerId: srvA))
    #expect(!AppState.shouldAcceptVpsResult(requestEpoch: 4, currentEpoch: 5, requestServerId: srvA, activeServerId: srvA))
    #expect(!AppState.shouldAcceptVpsResult(requestEpoch: 5, currentEpoch: 5, requestServerId: srvA, activeServerId: srvB))
    #expect(!AppState.shouldAcceptVpsResult(requestEpoch: 5, currentEpoch: 5, requestServerId: srvA, activeServerId: nil))

    #expect(AppState.shouldCommitFormSession(capturedEpoch: 3, currentEpoch: 3))
    #expect(!AppState.shouldCommitFormSession(capturedEpoch: 2, currentEpoch: 3))
}

@Test @MainActor func serverFormStateTracksEpochsAndClampsPorts() {
    let form = ServerFormState()
    let e0 = form.formSessionEpoch
    form.resetForAdd()
    #expect(form.formSessionEpoch == e0 + 1)

    form.applyMagicPaste("ssh -p 2222 deploy@\(docHost)")
    #expect(form.host == docHost)
    #expect(form.user == "deploy")
    #expect(form.port == "2222")

    // Invalid port & blank user fall back safely in buildDraftConfig
    form.port = "99999"
    form.user = "   "
    let draft = form.buildDraftConfig()
    #expect(draft.port == 22)
    #expect(draft.user == "root")

    let eBeforeCancel = form.formSessionEpoch
    form.cancelEdit()
    #expect(form.formSessionEpoch == eBeforeCancel + 1)
    #expect(!form.isShowingAddServer)
}

@Test func vpsServerConfigCodableMigrationAndTelemetryOnline() throws {
    // Legacy HTTP entry without explicit connectionType infers .http
    let legacyHttpJson = #"{"name":"Legacy","urlString":"https://vps.example.com/stats"}"#.data(using: .utf8)!
    let decodedHttp = try JSONDecoder().decode(VpsServerConfig.self, from: legacyHttpJson)
    #expect(decodedHttp.connectionType == .http)
    #expect(decodedHttp.port == 22)
    #expect(decodedHttp.isEnabled)

    // Legacy SSH entry without connectionType infers .ssh
    let legacySshJson = #"{"name":"Node1","host":"vps.example.com"}"#.data(using: .utf8)!
    let decodedSsh = try JSONDecoder().decode(VpsServerConfig.self, from: legacySshJson)
    #expect(decodedSsh.connectionType == .ssh)

    let onlineByStatus = VpsTelemetry(status: "online", hostname: "n1", ram: nil, load: nil, uptime: nil, disk: nil, timestamp: nil)
    let onlineByRam = VpsTelemetry(status: nil, hostname: "n1", ram: VpsRamStats(total_mb: 1024, used_mb: 512, percent: 50), load: nil, uptime: nil, disk: nil, timestamp: nil)
    let offline = VpsTelemetry(status: "offline", hostname: nil, ram: nil, load: nil, uptime: nil, disk: nil, timestamp: nil)
    #expect(onlineByStatus.isOnline)
    #expect(onlineByRam.isOnline)
    #expect(!offline.isOnline)
}

@Test @MainActor func licenseSignatureAndHexValidation() {
    #expect(LicenseManager.hexToData("deadbeef") == Data([0xde, 0xad, 0xbe, 0xef]))
    #expect(LicenseManager.hexToData("abc") == nil)       // odd length rejected
    #expect(LicenseManager.hexToData("") == nil)          // empty rejected
    #expect(LicenseManager.hexToData("zzzz") == nil)      // non-hex rejected

    #expect(!LicenseManager.verifyLicenseSignature(key: ""))
    #expect(!LicenseManager.verifyLicenseSignature(key: "CORE-PRO-FAKE.notavalidsig"))
    #expect(!LicenseManager.verifyLicenseSignature(key: "CORE-PRO-EXTRA.part1.part2"))
    #expect(!LicenseManager.verifyLicenseSignature(key: "CORE-PRO-B64URL.AAAA-BBBB_CCCC"))
    #expect(!LicenseManager.verifyLicenseSignature(key: "WRONG-PREFIX." + String(repeating: "0", count: 128)))
    #expect(!LicenseManager.verifyLicenseSignature(key: "CORE-PRO-TEST." + String(repeating: "0", count: 128)))
}

@Test func localizationCoversAllKeysInBothLanguages() {
    for key in L10nKey.allCases {
        let en = L10n.text(key, lang: .en)
        let pl = L10n.text(key, lang: .pl)
        #expect(!en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!pl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

@Test func modelsSeverityAndReactorThresholds() {
    let normal = ProcessHog(id: 1, name: "a", displayName: "a", memMB: 200, icon: "bolt.fill", category: "System")
    let elevated = ProcessHog(id: 2, name: "b", displayName: "b", memMB: 700, icon: "bolt.fill", category: "System")
    let critical = ProcessHog(id: 3, name: "c", displayName: "c", memMB: 2048, icon: "bolt.fill", category: "System")
    #expect(normal.severity == .normal)
    #expect(elevated.severity == .elevated)
    #expect(critical.severity == .critical)
    #expect(critical.formattedMem == "2.00 GB")
    #expect(normal.formattedMem == "200 MB")

    let opt = SystemTelemetry.LocalStats(totalRamGB: 16, usedRamGB: 8, freeRamGB: 8, ramPercent: 50, usedSwapGB: 0.1, totalSwapGB: 2, freeDiskGB: 50, totalDiskGB: 500)
    let elev = SystemTelemetry.LocalStats(totalRamGB: 16, usedRamGB: 12.5, freeRamGB: 3.5, ramPercent: 78, usedSwapGB: 0.2, totalSwapGB: 2, freeDiskGB: 50, totalDiskGB: 500)
    let crit = SystemTelemetry.LocalStats(totalRamGB: 16, usedRamGB: 14.5, freeRamGB: 1.5, ramPercent: 91, usedSwapGB: 2.0, totalSwapGB: 4, freeDiskGB: 50, totalDiskGB: 500)
    #expect(AppState.reactorLevel(for: opt) == 0)
    #expect(AppState.reactorLevel(for: elev) == 1)
    #expect(AppState.reactorLevel(for: crit) == 2)
}

@Test func awdlNativeCheckDoesNotCrash() {
    _ = AwdlGuardManager.checkAwdlUpNative()
}
