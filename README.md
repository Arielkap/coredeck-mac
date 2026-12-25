# CoreDeck for macOS (Native Apple Silicon)

> **The Ultimate Power-User HUD for Apple Silicon & Cloud Fleet.**  
> Built with pure native Swift 6 and SwiftUI. Zero external dependencies. ~840 KB stripped binary footprint.

![CoreDeck Menu Bar HUD Showcase](website/coredeck-hud-showcase.jpg)

---

## ⚡ Features

### 1. Dynamic Menu Bar HUD
* **Dynamic Reactor Indicator:**
  * `🟢` Optimal state (RAM < 75%, Swap < 0.5 GB)
  * `⚡` Elevated memory pressure
  * `🔥` Critical Swap thrashing / Memory overload (>88%)
  * `🟢 VPS` / `🔴 VPS`: Live heartbeat of your configured remote server infrastructure.
* **Toggleable Modes:** Switch between Detailed View (`🟢 11.2/16G | 💾 35G | 🔄 0.2G | 🟢 VPS`) and Compact Minimalist View.

### 2. Rich Popover Dashboard (SwiftUI Window)
* **Unified Memory (RAM) Gauge:** Live animated gradient progress bar showing Wired, Active, and Compressed pages via Darwin Mach kernel calls (`host_statistics64`).
* **Swap Memory Card:** Instantly highlights when macOS begins swapping unified memory to the SSD.
* **Disk Space Monitor:** Real-time APFS volume available capacity.

### 3. Top Memory Consumers (Hogs) with Instant Kill
* Real-time native `libproc` (`ri_phys_footprint`) extraction of top memory-hungry processes (**Free: Top 3**, **Pro: Top 5**) — zero subprocess forks and zero polling while the popover is closed.
* Smart recognition of AI models (Ollama, MLX, Draw Things, LM Studio), browsers (Brave, Arc, Chrome, Firefox, Safari), and dev tools (Docker, Xcode, VS Code, Cursor, Antigravity).
* Direct **TERM** (graceful) and **KILL** (forced `SIGKILL`) buttons per process (Pro).

### 4. Emergency Action Controls (AI VRAM & Cache Purge)
* **Flush Cache:** Runs filesystem sync (`Darwin.sync()`) and bounded gentle VM pressure (capped at 2 GB with swap-growth abort guard) off the main thread.
* **Purge VRAM & Cache (Runner Killer):** Connects to local Ollama API (`127.0.0.1:11434`, `keep_alive: 0`) and cleanly terminates runaway local AI runners via native `libproc` + `KERN_PROCARGS2` matching (`ollama_llama_server`, `llama-server`, `llama-cli`, `llama-bench`, `mlx_lm`, `lms-server`, `whisper-metal`, `whisper-cli`, `comfyui`, `vllm`, `llama_cpp`).

### 5. Native Coffee Mode + 30% Battery Sentinel Guard
* Zero-CPU anti-sleep via native Darwin `IOPMAssertionCreateWithName` (`15m`, `30m`, `1h`, `2h`, `∞`).
* **Battery Sentinel (`IOKit.ps`):** Automatically releases the sleep assertion and sends a macOS notification if battery drops to `<= 30%` on battery power.

### 6. Fleet Telemetry & Multi-Server VPS Manager (Dual Mode)
* **Dedicated VPS Manager Window:** Manage unlimited Linux VPS nodes with **Magic Paste**, macOS **Keychain** credential storage, live `stderr` diagnostics, and English/Polish (`EN`/`PL`) switching.
* **Mode 1: Direct SSH Connection (Zero-Setup):** Connects over native OpenSSH (Hetzner / AWS / DigitalOcean / Ubuntu / Debian) and reads `/proc` in ~15ms with zero remote software required.
* **Mode 2: HTTP Agent (1-Liner Script):** One-command installer (`tools/install_agent.sh`) deploying a hardened, bounded-concurrency systemd micro-daemon bound to `127.0.0.1:9123` by default (header-only `X-API-Key` / `Bearer` auth; expose via HTTPS reverse proxy, Tailscale, SSH tunnel, or `COREDECK_AGENT_BIND`).

![CoreDeck Dedicated VPS Manager Window](website/vps-manager-v22.jpg)

### 7. AWDL Guard (Gaming Wi-Fi / GeForce NOW)
* One-click toggle to disable macOS AirDrop/AWDL interface (`awdl0`) during cloud gaming (GeForce NOW, Moonlight, Parsec) to eliminate periodic Wi-Fi latency spikes and jitter.

---

## 🆚 Why CoreDeck vs iStat Menus / Stats / Amphetamine?

| Feature | CoreDeck (`v2.3`) | iStat Menus | Stats (OSS) | Amphetamine |
| :--- | :---: | :---: | :---: | :---: |
| **Native Swift 6 / Apple Silicon Footprint** | **~840 KB** | ~120 MB+ | ~40 MB | ~25 MB |
| **1-Click Ollama / MLX VRAM Eject** | **Yes** | No | No | No |
| **SSH Linux VPS Monitor (Zero-Agent)** | **Yes** | No | No | No |
| **Coffee Mode + 30% Battery Sentinel** | **Yes** | No | No | Partial |
| **Pricing Model** | **Free Tier / Lifetime** | Paid Upgrade Cycles | Free | Free |

---

## 📥 Download & Installation

### Option 1: Homebrew Tap (Recommended)
```bash
brew install --cask Arielkap/tap/coredeck
```
Or 2-step tap:
```bash
brew tap Arielkap/tap
brew install --cask coredeck
```

### Option 2: Direct Signed DMG
Download from the official page: **[https://armako.co.uk/coredeck/](https://armako.co.uk/coredeck/)**
* **[CoreDeck-Installer.dmg](https://github.com/Arielkap/coredeck-mac/releases/download/v2.3.0/CoreDeck-Installer.dmg)** (2.9 MB, Apple Silicon Native)
* SHA256: `b12ac59e916c76e27019bb6fd8d5d30ace8343206365bd806b88565fa0ca140d`

---

## 📚 Guides & Documentation
* [CoreDeck vs iStat Menus — Lightweight Apple Silicon Alternative](https://armako.co.uk/coredeck/istat-menus-alternative/)
* [How to Unload Ollama & MLX VRAM on Apple Silicon Macs](https://armako.co.uk/coredeck/unload-ollama-vram-mac/)
* [Monitor Remote Linux VPS from macOS Menu Bar over SSH](https://armako.co.uk/coredeck/mac-vps-ssh-monitor/)
* [Amphetamine Alternative with 30% Battery Sentinel Guard](https://armako.co.uk/coredeck/amphetamine-alternative-battery-guard/)
* [Fix GeForce NOW Wi-Fi Stutter on macOS (AWDL Guard)](https://armako.co.uk/coredeck/geforce-now-awdl-fix-mac/)

---

## 🛠️ Build & Package

To re-compile and package into a standalone `.app` bundle:
```bash
./package.sh
```

This compiles a stripped release binary (`-Osize` + `-dead_strip` + `strip`) and produces `CoreDeck.app` and `CoreDeck-Installer.dmg`.

To run the Swift Testing unit suite (with Xcode or Apple CommandLineTools):
```bash
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```
