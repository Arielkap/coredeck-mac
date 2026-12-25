import Foundation
import Darwin
import os

/// Rejects HTTP redirects so `X-API-Key` / `Authorization` headers can never be forwarded to third-party hosts.
private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public final class SystemTelemetry: @unchecked Sendable {
    public static let shared = SystemTelemetry()

    private static let bytesPerMB: Double = 1024.0 * 1024.0
    private static let bytesPerGB: Double = 1024.0 * 1024.0 * 1024.0
    public static let maxHttpResponseBytes: Int = 65_536

    /// Hard upper bound for gentle VM pressure purge (prevents 5 GB spike / SSD swap thrashing)
    public static let maxPurgeAllocationMB: Double = 2048.0
    public static let minInactiveForPurgeMB: Double = 256.0
    public static let maxSwapGrowthDuringPurgeMB: Double = 16.0

    private let hostPort: mach_port_t
    private let pageSize: UInt64
    private let totalRamGB: Double

    private struct DiskCache {
        var freeGB: Double = 0.0
        var totalGB: Double = 0.0
        var lastFetched: Date = .distantPast
    }

    private let diskCacheLock = OSAllocatedUnfairLock(initialState: DiskCache())
    private static let diskCacheTTL: TimeInterval = 60.0

    private struct ActiveResources {
        var childPids: Set<Int32> = []
        var tempFiles: Set<String> = []
    }
    private static let activeResourcesLock = OSAllocatedUnfairLock(initialState: ActiveResources())

    private let noRedirectDelegate = NoRedirectSessionDelegate()

    /// Ephemeral URLSession: zero disk cache, zero cookies, no redirects, short timeouts
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.0
        cfg.timeoutIntervalForResource = 6.0
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: cfg, delegate: noRedirectDelegate, delegateQueue: nil)
    }()

    private init() {
        let port = mach_host_self()
        self.hostPort = port

        var vmPageSize: vm_size_t = 0
        if host_page_size(port, &vmPageSize) == KERN_SUCCESS, vmPageSize > 0 {
            self.pageSize = UInt64(vmPageSize)
        } else {
            self.pageSize = UInt64(getpagesize())
        }

        self.totalRamGB = Double(ProcessInfo.processInfo.physicalMemory) / Self.bytesPerGB
    }

    /// Terminates any in-flight child subprocesses and deletes temporary askpass files on app exit.
    public static func cleanupActiveResources() {
        let snapshot = activeResourcesLock.withLock { res -> (Set<Int32>, Set<String>) in
            let copy = (res.childPids, res.tempFiles)
            res.childPids.removeAll()
            res.tempFiles.removeAll()
            return copy
        }
        for pid in snapshot.0 where pid > 1 {
            _ = Darwin.kill(pid, SIGTERM)
        }
        for path in snapshot.1 {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    public struct LocalStats: Equatable, Sendable {
        public let totalRamGB: Double
        public let usedRamGB: Double
        public let freeRamGB: Double
        public let ramPercent: Double
        public let usedSwapGB: Double
        public let totalSwapGB: Double
        public let freeDiskGB: Double
        public let totalDiskGB: Double

        public init(
            totalRamGB: Double,
            usedRamGB: Double,
            freeRamGB: Double,
            ramPercent: Double,
            usedSwapGB: Double,
            totalSwapGB: Double,
            freeDiskGB: Double,
            totalDiskGB: Double
        ) {
            self.totalRamGB = totalRamGB
            self.usedRamGB = usedRamGB
            self.freeRamGB = freeRamGB
            self.ramPercent = ramPercent
            self.usedSwapGB = usedSwapGB
            self.totalSwapGB = totalSwapGB
            self.freeDiskGB = freeDiskGB
            self.totalDiskGB = totalDiskGB
        }
    }

    public func fetchLocalStats(forceDiskRefresh: Bool = false) -> LocalStats {
        // 1. RAM via cached Mach host port (Activity Monitor formula: App + Wired + Compressed)
        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let ret = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        let usedRamGB: Double
        if ret == KERN_SUCCESS {
            let internalPages = UInt64(vmStat.internal_page_count)
            let purgeablePages = UInt64(vmStat.purgeable_count)
            let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
            let wiredPages = UInt64(vmStat.wire_count)
            let compressedPages = UInt64(vmStat.compressor_page_count)
            let usedBytes = (appPages + wiredPages + compressedPages) &* pageSize
            usedRamGB = min(totalRamGB, Double(usedBytes) / Self.bytesPerGB)
        } else {
            usedRamGB = totalRamGB * 0.5
        }

        let freeRamGB = max(0.0, totalRamGB - usedRamGB)
        let ramPercent = totalRamGB > 0 ? (usedRamGB / totalRamGB) * 100.0 : 0.0

        // 2. Swap via sysctl vm.swapusage
        let (usedSwapGB, totalSwapGB) = readSwapUsageGB()

        // 3. APFS Disk space (cached for 60s to avoid hammering CacheDelete XPC every tick)
        let (freeDiskGB, totalDiskGB) = fetchDiskCapacityGB(forceRefresh: forceDiskRefresh)

        return LocalStats(
            totalRamGB: totalRamGB,
            usedRamGB: usedRamGB,
            freeRamGB: freeRamGB,
            ramPercent: ramPercent,
            usedSwapGB: usedSwapGB,
            totalSwapGB: totalSwapGB,
            freeDiskGB: freeDiskGB,
            totalDiskGB: totalDiskGB
        )
    }

    private func readSwapUsageGB() -> (usedGB: Double, totalGB: Double) {
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            return (
                Double(swap.xsu_used) / Self.bytesPerGB,
                Double(swap.xsu_total) / Self.bytesPerGB
            )
        }
        return (0.0, 0.0)
    }

    private func fetchDiskCapacityGB(forceRefresh: Bool) -> (freeGB: Double, totalGB: Double) {
        let now = Date()
        let cached: (free: Double, total: Double, fresh: Bool) = diskCacheLock.withLock { cache in
            let isFresh = !forceRefresh && now.timeIntervalSince(cache.lastFetched) < Self.diskCacheTTL && cache.totalGB > 0
            return (cache.freeGB, cache.totalGB, isFresh)
        }
        if cached.fresh {
            return (cached.free, cached.total)
        }

        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            let freeVal = Double(values.volumeAvailableCapacityForImportantUsage ?? 0) / Self.bytesPerGB
            let totalVal = Double(values.volumeTotalCapacity ?? 0) / Self.bytesPerGB
            diskCacheLock.withLock { cache in
                cache.freeGB = freeVal
                cache.totalGB = totalVal
                cache.lastFetched = now
            }
            return (freeVal, totalVal)
        }
        return (cached.free, cached.total)
    }

    private static func listAllPids() -> [pid_t] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }

        var pids = [pid_t](repeating: 0, count: Int(estimatedCount) + 64)
        let bufferBytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let bytesReturned = proc_listallpids(&pids, bufferBytes)
        guard bytesReturned > 0 else { return [] }

        let pidCount = min(pids.count, Int(bytesReturned) / MemoryLayout<pid_t>.stride)
        return Array(pids.prefix(pidCount))
    }

    /// Native libproc top memory scanner: zero subprocess forks, Activity Monitor physical footprint
    /// (captures compressed & Metal/GPU RAM accurately on Apple Silicon).
    public func fetchTopProcesses(limit: Int = 5) -> [ProcessHog] {
        guard limit > 0 else { return [] }

        let pids = Self.listAllPids()
        guard !pids.isEmpty else { return [] }

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let pathBufferSize = UInt32(pathBuffer.count)

        var hogs: [ProcessHog] = []
        hogs.reserveCapacity(32)

        for pid in pids {
            guard pid > 0 else { continue }

            var footprintBytes: UInt64 = 0
            var rusage = rusage_info_v4()
            let rusageRet = withUnsafeMutablePointer(to: &rusage) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { opaque in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, opaque)
                }
            }

            if rusageRet == 0 && rusage.ri_phys_footprint > 0 {
                footprintBytes = rusage.ri_phys_footprint
            } else {
                var taskInfo = proc_taskinfo()
                let taskRet = proc_pidinfo(
                    pid,
                    PROC_PIDTASKINFO,
                    0,
                    &taskInfo,
                    Int32(MemoryLayout<proc_taskinfo>.size)
                )
                guard taskRet == Int32(MemoryLayout<proc_taskinfo>.size) else { continue }
                footprintBytes = taskInfo.pti_resident_size
            }

            let memMB = Double(footprintBytes) / Self.bytesPerMB
            guard memMB >= 40.0 else { continue }

            let pathLen = proc_pidpath(pid, &pathBuffer, pathBufferSize)
            let rawPath: String
            if pathLen > 0 {
                rawPath = pathBuffer.withUnsafeBufferPointer { buf in
                    String(cString: buf.baseAddress!)
                }
            } else {
                var nameBuf = [CChar](repeating: 0, count: 256)
                let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
                guard nameLen > 0 else { continue }
                rawPath = nameBuf.withUnsafeBufferPointer { buf in
                    String(cString: buf.baseAddress!)
                }
            }

            let fileName = (rawPath as NSString).lastPathComponent
            guard !fileName.isEmpty else { continue }

            let (category, icon, displayName) = Self.categorize(path: rawPath, fileName: fileName)
            hogs.append(ProcessHog(
                id: pid,
                name: fileName,
                displayName: displayName,
                memMB: memMB,
                icon: icon,
                category: category
            ))
        }

        hogs.sort {
            if $0.memMB == $1.memMB { return $0.id < $1.id }
            return $0.memMB > $1.memMB
        }
        return Array(hogs.prefix(limit))
    }

    public static func categorize(path: String, fileName: String) -> (category: String, icon: String, displayName: String) {
        let p = path.lowercased()
        let f = fileName.lowercased()

        // 1. AI / LLM / Local Inference
        if p.contains("ollama") || f.contains("ollama") ||
           f.contains("llama-server") || f.contains("llama-cli") || p.contains(".ollama/runners") ||
           p.contains("mlx_lm") || f.contains("mlx") || p.contains("comfyui") ||
           f.contains("lms-server") || p.contains("lm studio.app") ||
           p.contains("draw things.app") || f.contains("whisper-metal") || f.contains("vllm") {
            return ("AI / LLM", "cpu.fill", "AI / LLM Runner (\(fileName))")
        }

        // 2. Browsers (strict app-bundle / executable matching)
        if p.contains("/brave browser.app/") || f == "brave browser" || f.hasPrefix("brave browser helper") {
            return ("Browser", "globe", "Brave Browser")
        }
        if p.contains("/arc.app/") || f == "arc" || f.hasPrefix("arc helper") {
            return ("Browser", "globe", "Arc Browser")
        }
        if p.contains("/google chrome.app/") || f == "google chrome" || f.hasPrefix("google chrome helper") {
            return ("Browser", "globe", "Google Chrome")
        }
        if p.contains("/firefox.app/") || f == "firefox" {
            return ("Browser", "flame.fill", "Firefox")
        }
        if p.contains("/safari.app/") || f.hasPrefix("com.apple.webkit") {
            return ("Browser", "safari.fill", "Safari")
        }

        // 3. Chat & Media (checked BEFORE generic Electron/Code rules)
        if p.contains("/slack.app/") || f == "slack" || f.hasPrefix("slack helper") {
            return ("Chat", "message.fill", "Slack")
        }
        if p.contains("/discord.app/") || f == "discord" || f.hasPrefix("discord helper") {
            return ("Chat", "message.fill", "Discord")
        }
        if p.contains("/telegram.app/") || f == "telegram" {
            return ("Chat", "message.fill", "Telegram")
        }
        if p.contains("/whatsapp.app/") || f == "whatsapp" {
            return ("Chat", "message.fill", "WhatsApp")
        }
        if p.contains("/spotify.app/") || f == "spotify" {
            return ("Media", "music.note", "Spotify")
        }
        if p.contains("/obsidian.app/") || f == "obsidian" {
            return ("Notes", "book.closed.fill", "Obsidian")
        }

        // 4. DevOps & Development Tools
        if p.contains("/docker.app/") || p.contains("/orbstack.app/") || f.contains("docker") || f.contains("colima") {
            return ("DevOps", "shippingbox.fill", "Docker Engine")
        }
        if p.contains("/xcode.app/") || f == "xcode" || f == "swift-frontend" || f == "sourcekit-lsp" {
            return ("Development", "hammer.fill", f == "xcode" ? "Xcode" : "Xcode / \(fileName)")
        }
        if p.contains("/antigravity.app/") || f == "agy" || f == "antigravity" {
            return ("AI / Dev", "sparkles", "Antigravity")
        }
        if p.contains("/cursor.app/") || f == "cursor" || f.hasPrefix("cursor helper") {
            return ("Development", "chevron.left.forwardslash.chevron.right", "Cursor")
        }
        if p.contains("/visual studio code.app/") || f == "code" || f.hasPrefix("code helper") {
            return ("Development", "chevron.left.forwardslash.chevron.right", "VS Code")
        }
        if p.contains("/iterm.app/") || f == "iterm2" {
            return ("Terminal", "terminal.fill", "iTerm2")
        }
        if p.contains("/terminal.app/") || p.contains("/ghostty.app/") || p.contains("/warp.app/") {
            return ("Terminal", "terminal.fill", fileName)
        }

        return ("System / App", "bolt.fill", fileName)
    }

    public func killProcess(pid: Int32, force: Bool = false) -> Bool {
        guard pid > 1 else { return false }
        let sig = force ? SIGKILL : SIGTERM
        return Darwin.kill(pid, sig) == 0
    }

    /// Computes bounded VM pressure purge size (never exceeds `maxPurgeAllocationMB`).
    public static func computeSafePurgeMB(freeMB: Double, inactiveMB: Double) -> Double {
        guard inactiveMB > minInactiveForPurgeMB else { return 0.0 }
        let rawTarget = freeMB + min(inactiveMB * 0.35, 1024.0)
        return max(0.0, min(rawTarget, maxPurgeAllocationMB))
    }

    /// Purges inactive file-backed cache via bounded VM pressure without triggering SSD swap thrashing.
    /// Must be invoked off the MainActor.
    @discardableResult
    public func purgeInactiveMemory() -> Double {
        let getMemoryMB: () -> (free: Double, inactive: Double) = {
            var vmStat = vm_statistics64()
            var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
            let kr = withUnsafeMutablePointer(to: &vmStat) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics64(self.hostPort, HOST_VM_INFO64, $0, &count)
                }
            }
            guard kr == KERN_SUCCESS else { return (0.0, 0.0) }
            let free = Double(UInt64(vmStat.free_count) &* self.pageSize) / Self.bytesPerMB
            let inact = Double(UInt64(vmStat.inactive_count) &* self.pageSize) / Self.bytesPerMB
            return (free, inact)
        }

        let (freeBefore, inactiveMB) = getMemoryMB()
        let swapBeforeMB = readSwapUsageGB().usedGB * 1024.0

        // Only invoke /usr/sbin/purge when running with root privileges (bounded timeout)
        if geteuid() == 0 {
            _ = Self.runProcessWithTimeout(
                executablePath: "/usr/sbin/purge",
                arguments: [],
                timeoutSeconds: 10.0
            )
        }

        let targetMB = Self.computeSafePurgeMB(freeMB: freeBefore, inactiveMB: inactiveMB)
        guard targetMB >= 128.0 else {
            Darwin.sync()
            let (freeAfter, _) = getMemoryMB()
            return max(0.0, freeAfter - freeBefore)
        }

        let strideStep = Int(pageSize)
        let chunkSize = 128 * 1024 * 1024 // 128 MB chunks
        let totalChunks = max(1, Int(targetMB / 128.0))

        var allocations: [vm_address_t] = []
        allocations.reserveCapacity(totalChunks)
        defer {
            for addr in allocations {
                vm_deallocate(mach_task_self_, addr, vm_size_t(chunkSize))
            }
        }

        for _ in 0..<totalChunks {
            // Abort immediately if macOS begins pushing pages to SSD swap
            let currentSwapMB = readSwapUsageGB().usedGB * 1024.0
            if currentSwapMB - swapBeforeMB > Self.maxSwapGrowthDuringPurgeMB {
                break
            }

            var addr: vm_address_t = 0
            let kr = vm_allocate(mach_task_self_, &addr, vm_size_t(chunkSize), VM_FLAGS_ANYWHERE)
            guard kr == KERN_SUCCESS, let ptr = UnsafeMutableRawPointer(bitPattern: addr) else {
                break
            }
            allocations.append(addr)
            for offset in stride(from: 0, to: chunkSize, by: strideStep) {
                ptr.storeBytes(of: 1, toByteOffset: offset, as: UInt8.self)
            }
        }

        for addr in allocations {
            vm_deallocate(mach_task_self_, addr, vm_size_t(chunkSize))
        }
        allocations.removeAll(keepingCapacity: false)

        Darwin.sync()

        let (freeAfter, _) = getMemoryMB()
        return max(0.0, freeAfter - freeBefore)
    }

    /// Reads argv entries of a same-user process safely via `KERN_PROCARGS2` without whitespace-splitting `ps`.
    private static func readProcessArgv(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size, size <= 262_144 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0, argc < 256 else { return [] }

        var idx = MemoryLayout<Int32>.size
        // Skip exec_path C-string
        while idx < size && buffer[idx] != 0 { idx += 1 }
        // Skip NUL padding
        while idx < size && buffer[idx] == 0 { idx += 1 }

        var args: [String] = []
        args.reserveCapacity(Int(argc))
        while idx < size && args.count < Int(argc) {
            let start = idx
            while idx < size && buffer[idx] != 0 { idx += 1 }
            if idx > start, let s = String(bytes: buffer[start..<idx], encoding: .utf8) {
                args.append(s)
            }
            idx += 1
        }
        return args
    }

    /// Strict matcher for AI/Metal runner processes: checks executable basename/path and exact Python module/script argv
    /// (prevents false-positive SIGKILL of editors, terminals, grep, or browsers).
    public static func isMatchForMetalRunner(executablePath: String, argv: [String]) -> Bool {
        let lowerPath = executablePath.lowercased()
        let baseName = (executablePath as NSString).lastPathComponent.lowercased()

        // Hard guard against system binaries, CoreDeck, terminals, IDEs, and editors
        if lowerPath.hasPrefix("/system/") || lowerPath.hasPrefix("/usr/libexec/") ||
           baseName.contains("coredeck") || baseName.contains("antigravity") ||
           baseName == "agy" || baseName.contains("xcode") || baseName.contains("swift") ||
           baseName == "iterm2" || baseName == "terminal" || baseName == "zsh" || baseName == "bash" ||
           baseName == "ssh" || baseName == "vim" || baseName == "nvim" || baseName == "rg" {
            return false
        }

        let exactRunnerBinaries: Set<String> = [
            "ollama_llama_server",
            "llama-server",
            "llama-cli",
            "llama-bench",
            "lms-server",
            "whisper-metal",
            "whisper-cli",
            "vllm"
        ]
        if exactRunnerBinaries.contains(baseName) || lowerPath.contains("/.ollama/runners/") {
            return true
        }

        // Python AI runners: inspect only `-m <module>` or the executed script path (first non-option positional arg)
        let isPython = baseName == "python" || baseName == "python3" || baseName.hasPrefix("python3.")
        if isPython && argv.count >= 2 {
            let pythonRunnerModules = ["mlx_lm", "vllm", "llama_cpp"]
            let optionsWithArg: Set<String> = ["-c", "-W", "-X", "--check-hash-based-pycs"]
            var i = 1
            while i < argv.count {
                let arg = argv[i].lowercased()
                if arg == "-m", i + 1 < argv.count {
                    let mod = argv[i + 1].lowercased()
                    return pythonRunnerModules.contains(where: { mod == $0 || mod.hasPrefix("\($0).") })
                }
                if optionsWithArg.contains(arg) {
                    i += 2
                    continue
                }
                if arg.hasPrefix("-") {
                    i += 1
                    continue
                }
                // First non-option positional argument is the executed Python script path
                if arg.contains("comfyui") && arg.hasSuffix(".py") {
                    return true
                }
                if arg.hasSuffix("/mlx_lm") || arg.hasSuffix("/vllm") {
                    return true
                }
                break
            }
        }

        return false
    }

    /// Scans running processes natively via `libproc` + `KERN_PROCARGS2` and terminates lingering AI / Metal runners.
    /// Must be invoked off the MainActor.
    public func killHangingMetalRunners() -> [String] {
        let pids = Self.listAllPids()
        guard !pids.isEmpty else { return [] }

        let myPid = ProcessInfo.processInfo.processIdentifier
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let pathBufferSize = UInt32(pathBuffer.count)

        var killedNames: [String] = []
        for pid in pids {
            guard pid > 1, pid != myPid else { continue }

            let pathLen = proc_pidpath(pid, &pathBuffer, pathBufferSize)
            guard pathLen > 0 else { continue }

            let execPath = pathBuffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            let baseName = (execPath as NSString).lastPathComponent
            let lowerBase = baseName.lowercased()

            let argv: [String]
            if lowerBase == "python" || lowerBase == "python3" || lowerBase.hasPrefix("python3.") {
                argv = Self.readProcessArgv(pid: pid)
            } else {
                argv = []
            }

            if Self.isMatchForMetalRunner(executablePath: execPath, argv: argv) {
                if Darwin.kill(pid, SIGTERM) == 0 {
                    usleep(120_000)
                    if Darwin.kill(pid, 0) == 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                    killedNames.append(baseName)
                }
            }
        }
        return killedNames
    }

    public func unloadOllamaModels() async -> Int {
        guard let url = URL(string: "http://127.0.0.1:11434/api/ps") else { return 0 }
        var psReq = URLRequest(url: url)
        psReq.timeoutInterval = 3.0
        psReq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        do {
            let (data, response) = try await session.data(for: psReq)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  data.count <= Self.maxHttpResponseBytes,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json["models"] as? [[String: Any]] else { return 0 }

            var count = 0
            for m in models {
                guard let name = (m["model"] as? String) ?? (m["name"] as? String),
                      let genUrl = URL(string: "http://127.0.0.1:11434/api/generate") else { continue }
                var req = URLRequest(url: genUrl)
                req.httpMethod = "POST"
                req.timeoutInterval = 3.0
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let body: [String: Any] = ["model": name, "keep_alive": 0]
                req.httpBody = try? JSONSerialization.data(withJSONObject: body)

                if let (_, unloadResp) = try? await session.data(for: req),
                   let unloadHttp = unloadResp as? HTTPURLResponse,
                   (200...299).contains(unloadHttp.statusCode) {
                    count += 1
                }
            }
            return count
        } catch {
            return 0
        }
    }

    public enum SshErrorKind: Equatable, Sendable {
        case authFailed
        case timeout
        case connectionRefused
        case dnsFailed
        case hostKeyChanged
        case keyPermissions
        case keyMissing
        case invalidTarget
        case unknown
    }

    public struct ServerTestResult: Sendable {
        public let telemetry: VpsTelemetry?
        public let errorKind: SshErrorKind?
        public let rawError: String?
    }

    public func fetchVpsTelemetry(server: VpsServerConfig) async -> VpsTelemetry? {
        switch server.connectionType {
        case .ssh:
            return await fetchSshTelemetry(server: server)
        case .http:
            return await fetchHttpTelemetry(server: server)
        }
    }

    /// Validates an HTTP(S) telemetry URL: blocks non-HTTP schemes (`file://`, `javascript:`),
    /// rejects embedded `user:pass@` credentials (never persisted in UserDefaults), and supports bracketed IPv6.
    public static func normalizedHttpTelemetryURL(from raw: String) -> URL? {
        var urlStr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlStr.isEmpty else { return nil }
        if !urlStr.contains("://") {
            if urlStr.hasPrefix("[") {
                // Bracketed IPv6 literal with optional :port and /path
                guard let closeIdx = urlStr.firstIndex(of: "]") else { return nil }
                let rest = urlStr[urlStr.index(after: closeIdx)...]
                if rest.hasPrefix(":") {
                    let portPart = rest.dropFirst().split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                    guard let port = Int(portPart), (1...65535).contains(port) else { return nil }
                }
            } else if urlStr.contains(":") {
                // Reject scheme-like prefixes without `://` such as `javascript:alert(1)` unless it is host:port
                let parts = urlStr.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2 {
                    let afterColon = String(parts[1]).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                    guard let port = Int(afterColon), (1...65535).contains(port) else {
                        return nil
                    }
                }
            }
            urlStr = "https://" + urlStr
        }
        guard let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            return nil
        }
        return url
    }

    public func fetchHttpTelemetryWithDiagnostics(server: VpsServerConfig) async -> (telemetry: VpsTelemetry?, statusCode: Int?) {
        guard let url = Self.normalizedHttpTelemetryURL(from: server.urlString) else {
            return (nil, nil)
        }

        let cleanKey = server.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("CoreDeckNative/2.2", forHTTPHeaderField: "User-Agent")
        if !cleanKey.isEmpty {
            req.setValue(cleanKey, forHTTPHeaderField: "X-API-Key")
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let http: HTTPURLResponse
        do {
            let (respData, response) = try await session.data(for: req)
            guard let httpResp = response as? HTTPURLResponse else { return (nil, nil) }
            data = respData
            http = httpResp
        } catch {
            return (nil, nil)
        }

        guard (200...299).contains(http.statusCode), data.count <= Self.maxHttpResponseBytes else {
            return (nil, http.statusCode)
        }
        let decoded = try? JSONDecoder().decode(VpsTelemetry.self, from: data)
        return (decoded, http.statusCode)
    }

    public func fetchHttpTelemetry(server: VpsServerConfig) async -> VpsTelemetry? {
        return await fetchHttpTelemetryWithDiagnostics(server: server).telemetry
    }

    public func fetchSshTelemetry(server: VpsServerConfig) async -> VpsTelemetry? {
        return await fetchSshTelemetryWithDiagnostics(server: server).telemetry
    }

    public static func classifySshStderr(_ stderr: String) -> SshErrorKind {
        let lower = stderr.lowercased()
        if lower.contains("permission denied") || lower.contains("authentication failed") || lower.contains("too many authentication failures") {
            return .authFailed
        }
        if lower.contains("operation timed out") || lower.contains("connection timed out") || lower.contains("timed out") {
            return .timeout
        }
        if lower.contains("connection refused") || lower.contains("no route to host") || lower.contains("network is unreachable") {
            return .connectionRefused
        }
        if lower.contains("could not resolve hostname") || lower.contains("nodename nor servname") || lower.contains("name or service not known") {
            return .dnsFailed
        }
        if lower.contains("host key verification failed") || lower.contains("remote host identification has changed") {
            return .hostKeyChanged
        }
        if lower.contains("unprotected private key") || lower.contains("bad permissions") {
            return .keyPermissions
        }
        if lower.contains("no such file or directory") || lower.contains("invalid format") {
            return .keyMissing
        }
        return .unknown
    }

    public static func validateSshUser(_ user: String) -> Bool {
        guard !user.isEmpty, user.count <= 64, !user.hasPrefix("-") else { return false }
        let userAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return user.unicodeScalars.allSatisfy { userAllowed.contains($0) }
    }

    /// Strict validation preventing OpenSSH option/argument injection and malformed `host:port` leaks.
    public static func validateSshTarget(host: String, user: String, port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        guard !host.isEmpty, host.count <= 253, !host.hasPrefix("-"), !host.contains("\0") else { return false }
        guard validateSshUser(user) else { return false }

        if host.contains(":") {
            // Only permit colons when `host` is a genuine IPv6 address literal
            var addr6 = in6_addr()
            return host.withCString { inet_pton(AF_INET6, $0, &addr6) == 1 }
        }

        let hostAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return host.unicodeScalars.allSatisfy { hostAllowed.contains($0) }
    }

    /// Shell-safe POSIX single-quote escaping (immune to `$`, `` ` ``, `\`, `"`, `!`, newlines).
    public static func posixSingleQuoted(_ value: String) -> String {
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Atomically creates a `0700` executable askpass script inside per-user `$TMPDIR` with `O_NOFOLLOW`.
    private static func createSecureAskpassScript(password: String) -> String? {
        let dir = FileManager.default.temporaryDirectory
        let fileName = "coredeck_askpass_\(UUID().uuidString).sh"
        let fullPath = dir.appendingPathComponent(fileName).path

        let fd = Darwin.open(fullPath, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o700)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        let script = "#!/bin/sh\nprintf '%s\\n' \(posixSingleQuoted(password))\n"
        guard let bytes = script.data(using: .utf8) else {
            try? FileManager.default.removeItem(atPath: fullPath)
            return nil
        }

        let wroteAll = bytes.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            var total = 0
            while total < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: total), rawBuf.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }

        guard wroteAll else {
            try? FileManager.default.removeItem(atPath: fullPath)
            return nil
        }
        activeResourcesLock.withLock { _ = $0.tempFiles.insert(fullPath) }
        return fullPath
    }

    private static func removeSecureAskpassScript(_ path: String) {
        activeResourcesLock.withLock { _ = $0.tempFiles.remove(path) }
        try? FileManager.default.removeItem(atPath: path)
    }

    public struct ProcessRunResult: Sendable {
        public let exitCode: Int32
        public let stdout: Data
        public let stderr: Data
        public let timedOut: Bool
    }

    private static let maxPipeCaptureBytes = 65_536

    private static func readBoundedData(from handle: FileHandle, maxBytes: Int) -> Data {
        var collected = Data()
        while collected.count < maxBytes {
            let remaining = maxBytes - collected.count
            guard let chunk = try? handle.read(upToCount: min(8192, remaining)), !chunk.isEmpty else {
                break
            }
            collected.append(chunk)
        }
        return collected
    }

    /// Deadlock-free synchronous subprocess runner with bounded concurrent pipe capture,
    /// hard timeout, clean SIGKILL cancellation, and timed `ioGroup` wait.
    public static func runProcessWithTimeout(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval,
        pidRegistration: ((Int32) -> Void)? = nil
    ) -> ProcessRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let env = environment {
            process.environment = env
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ProcessRunResult(exitCode: -1, stdout: Data(), stderr: Data(error.localizedDescription.utf8), timedOut: false)
        }

        let pid = process.processIdentifier
        activeResourcesLock.withLock { _ = $0.childPids.insert(pid) }
        pidRegistration?(pid)

        let controlLock = OSAllocatedUnfairLock(initialState: (timedOut: false, exited: false))
        let killEscalationItem = DispatchWorkItem {
            let shouldKill = controlLock.withLock { !$0.exited }
            if shouldKill && process.isRunning {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
        let timeoutItem = DispatchWorkItem {
            let shouldTerminate = controlLock.withLock { state -> Bool in
                guard !state.exited else { return false }
                state.timedOut = true
                return true
            }
            if shouldTerminate && process.isRunning {
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: killEscalationItem)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutItem)

        let ioGroup = DispatchGroup()
        let stdoutBox = OSAllocatedUnfairLock(initialState: Data())
        let stderrBox = OSAllocatedUnfairLock(initialState: Data())

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = readBoundedData(from: stdoutPipe.fileHandleForReading, maxBytes: maxPipeCaptureBytes)
            stdoutBox.withLock { $0 = data }
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = readBoundedData(from: stderrPipe.fileHandleForReading, maxBytes: maxPipeCaptureBytes)
            stderrBox.withLock { $0 = data }
            ioGroup.leave()
        }

        process.waitUntilExit()
        controlLock.withLock { $0.exited = true }
        timeoutItem.cancel()
        killEscalationItem.cancel()
        activeResourcesLock.withLock { _ = $0.childPids.remove(pid) }

        // Timed wait prevents permanent deadlock if a grandchild kept pipe write FDs open
        if ioGroup.wait(timeout: .now() + 1.5) == .timedOut {
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
        }

        let wasTimedOut = controlLock.withLock { $0.timedOut }
        let outData = stdoutBox.withLock { $0 }
        let errData = stderrBox.withLock { $0 }
        return ProcessRunResult(exitCode: process.terminationStatus, stdout: outData, stderr: errData, timedOut: wasTimedOut)
    }

    public func fetchSshTelemetryWithDiagnostics(server: VpsServerConfig) async -> ServerTestResult {
        guard !Task.isCancelled else {
            return ServerTestResult(telemetry: nil, errorKind: .timeout, rawError: "Cancelled")
        }

        let cleanHost = server.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            return ServerTestResult(telemetry: nil, errorKind: .dnsFailed, rawError: "Empty host")
        }

        let rawUser = server.user.trimmingCharacters(in: .whitespacesAndNewlines)
        let userStr = rawUser.isEmpty ? "root" : rawUser
        guard Self.validateSshTarget(host: cleanHost, user: userStr, port: server.port) else {
            return ServerTestResult(telemetry: nil, errorKind: .invalidTarget, rawError: "Invalid SSH host, user, or port")
        }

        let portStr = "\(server.port)"
        let target = "\(userStr)@\(cleanHost)"
        let remoteCmd = "LOAD=$(awk '{print $1,$2,$3}' /proc/loadavg) && RAM=$(awk '/^MemTotal:/{t=$2}/^MemAvailable:/{a=$2}END{u=t-a; printf \"%.1f %.1f %.1f\", t/1024, u/1024, (t>0?(u/t)*100:0)}' /proc/meminfo) && DISK=$(df -m / | tail -n 1 | awk '{t=$2/1024; u=$3/1024; f=$4/1024; p=$5; sub(/%/,\"\",p); printf \"%.1f %.1f %.1f %.1f\", t, u, f, p}') && UP=$(awk '{d=int($1/86400); h=int(($1%86400)/3600); if(d>0) printf \"%dd %dh\", d, h; else printf \"%dh\", h}' /proc/uptime) && HOST=$(hostname) && echo \"$HOST|$LOAD|$RAM|$DISK|$UP\""

        let cancelState = OSAllocatedUnfairLock(initialState: (pid: Int32(0), askpass: String?.none, cancelled: false))

        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { () -> ServerTestResult in
                if cancelState.withLock({ $0.cancelled }) {
                    return ServerTestResult(telemetry: nil, errorKind: .timeout, rawError: "Cancelled")
                }

                var args = [
                    "-p", portStr,
                    "-o", "StrictHostKeyChecking=accept-new",
                    "-o", "ConnectTimeout=6",
                    "-o", "ServerAliveInterval=3",
                    "-o", "ServerAliveCountMax=1"
                ]

                var tempAskpassPath: String? = nil
                defer {
                    if let temp = tempAskpassPath {
                        Self.removeSecureAskpassScript(temp)
                    }
                }

                var environment = ProcessInfo.processInfo.environment

                if server.authType == "password" && !server.password.isEmpty {
                    if let askpassFile = Self.createSecureAskpassScript(password: server.password) {
                        tempAskpassPath = askpassFile
                        cancelState.withLock { $0.askpass = askpassFile }
                        environment["SSH_ASKPASS"] = askpassFile
                        environment["SSH_ASKPASS_REQUIRE"] = "force"
                        environment["DISPLAY"] = "coredeck:0"
                        args.append(contentsOf: ["-o", "BatchMode=no", "-o", "NumberOfPasswordPrompts=1"])
                    } else {
                        args.append(contentsOf: ["-o", "BatchMode=yes"])
                    }
                } else {
                    args.append(contentsOf: ["-o", "BatchMode=yes"])
                    if server.authType == "key" && !server.keyPath.isEmpty {
                        let expandedKey = (server.keyPath as NSString).expandingTildeInPath
                        if !FileManager.default.fileExists(atPath: expandedKey) {
                            return ServerTestResult(telemetry: nil, errorKind: .keyMissing, rawError: "Key file not found: \(server.keyPath)")
                        }
                        args.append(contentsOf: ["-i", expandedKey])
                    }
                }

                args.append("--")
                args.append(target)
                args.append(remoteCmd)

                if cancelState.withLock({ $0.cancelled }) {
                    return ServerTestResult(telemetry: nil, errorKind: .timeout, rawError: "Cancelled")
                }

                let runRes = Self.runProcessWithTimeout(
                    executablePath: "/usr/bin/ssh",
                    arguments: args,
                    environment: environment,
                    timeoutSeconds: 10.0
                ) { spawnedPid in
                    let alreadyCancelled = cancelState.withLock { state -> Bool in
                        state.pid = spawnedPid
                        return state.cancelled
                    }
                    if alreadyCancelled && spawnedPid > 1 {
                        _ = Darwin.kill(spawnedPid, SIGTERM)
                    }
                }
                // Clear PID immediately after child is reaped to eliminate PID-reuse kill races
                cancelState.withLock {
                    $0.pid = 0
                    $0.askpass = nil
                }

                if runRes.timedOut || cancelState.withLock({ $0.cancelled }) {
                    return ServerTestResult(telemetry: nil, errorKind: .timeout, rawError: "SSH process timed out or cancelled")
                }

                let stderrText = String(data: runRes.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                guard runRes.exitCode == 0 else {
                    let kind = Self.classifySshStderr(stderrText)
                    return ServerTestResult(telemetry: nil, errorKind: kind, rawError: stderrText)
                }

                guard let output = String(data: runRes.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !output.isEmpty else {
                    return ServerTestResult(telemetry: nil, errorKind: .unknown, rawError: "Empty response")
                }

                let parts = output.components(separatedBy: "|")
                guard parts.count >= 5 else {
                    return ServerTestResult(telemetry: nil, errorKind: .unknown, rawError: "Unexpected output format")
                }

                let hostName = parts[0]
                let loadParts = parts[1].components(separatedBy: " ").compactMap { Double($0) }

                let ramParts = parts[2].components(separatedBy: " ").compactMap { Double($0) }
                let ramStats = VpsRamStats(
                    total_mb: ramParts.count > 0 ? ramParts[0] : 0,
                    used_mb: ramParts.count > 1 ? ramParts[1] : 0,
                    percent: ramParts.count > 2 ? ramParts[2] : nil
                )

                let diskParts = parts[3].components(separatedBy: " ").compactMap { Double($0) }
                let diskStats = VpsDiskStats(
                    total_gb: diskParts.count > 0 ? diskParts[0] : 0,
                    used_gb: diskParts.count > 1 ? diskParts[1] : 0,
                    free_gb: diskParts.count > 2 ? diskParts[2] : nil,
                    percent: diskParts.count > 3 ? diskParts[3] : nil
                )

                let upTime = parts[4]

                let tele = VpsTelemetry(
                    status: "online",
                    hostname: hostName,
                    ram: ramStats,
                    load: loadParts,
                    uptime: upTime,
                    disk: diskStats,
                    timestamp: "\(Date().timeIntervalSince1970)"
                )
                return ServerTestResult(telemetry: tele, errorKind: nil, rawError: nil)
            }.value
        } onCancel: {
            let snap = cancelState.withLock { state -> (Int32, String?) in
                state.cancelled = true
                return (state.pid, state.askpass)
            }
            if snap.0 > 1 {
                _ = Darwin.kill(snap.0, SIGTERM)
            }
            if let path = snap.1 {
                Self.removeSecureAskpassScript(path)
            }
        }
    }

    public func testServerConnection(server: VpsServerConfig, lang: AppLanguage = .en) async -> (success: Bool, message: String, telemetry: VpsTelemetry?) {
        if server.connectionType == .ssh {
            let result = await fetchSshTelemetryWithDiagnostics(server: server)
            if let tele = result.telemetry {
                let host = tele.hostname ?? (server.name.isEmpty ? server.host : server.name)
                let ramPct = Int(tele.ram?.percent ?? 0)
                let prefix = L10n.text(.connectedSummary, lang: lang)
                return (true, "\(prefix) \(host) • RAM \(ramPct)%", tele)
            } else {
                let errKey: L10nKey
                switch result.errorKind ?? .unknown {
                case .authFailed: errKey = .sshErrAuth
                case .timeout: errKey = .sshErrTimeout
                case .connectionRefused: errKey = .sshErrRefused
                case .dnsFailed, .invalidTarget: errKey = .sshErrDns
                case .hostKeyChanged: errKey = .sshErrHostKey
                case .keyPermissions: errKey = .sshErrKeyPerm
                case .keyMissing: errKey = .sshErrKeyMissing
                case .unknown: errKey = .sshErrGeneric
                }
                return (false, L10n.text(errKey, lang: lang), nil)
            }
        } else {
            let res = await fetchHttpTelemetryWithDiagnostics(server: server)
            if let tele = res.telemetry {
                let host = tele.hostname ?? (server.name.isEmpty ? server.urlString : server.name)
                let ramPct = Int(tele.ram?.percent ?? 0)
                let prefix = L10n.text(.connectedSummary, lang: lang)
                return (true, "\(prefix) \(host) (HTTP) • RAM \(ramPct)%", tele)
            } else if let code = res.statusCode {
                let detail = lang == .en
                    ? "HTTP \(code) from agent endpoint. Verify API token and URL."
                    : "Błąd HTTP \(code) z agenta. Sprawdź token API i adres URL."
                return (false, detail, nil)
            } else {
                return (false, L10n.text(.httpErrGeneric, lang: lang), nil)
            }
        }
    }
}
