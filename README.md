# CoreDeck for macOS (Native Apple Silicon)

> **The Ultimate Power-User HUD for Apple Silicon & Cloud Fleet.**  
> Built with pure native Swift 6 and SwiftUI. Zero external dependencies. 768 KB footprint.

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
* Real-time extraction of top 5 memory-hungry processes.
* Smart recognition of AI models (Ollama, PyTorch), browsers (Arc, Chrome, Safari), and dev tools (Docker, Xcode, agy).
* Direct **TERM** (graceful) and **KILL** (forced `SIGKILL`) buttons per process.

### 4. Emergency Action Controls (AI VRAM & Cache Purge)
* **Flush Cache:** Runs filesystem and page cache sync (`Darwin.sync()`) and relieves inactive Metal/page pressure.
* **Eject AI VRAM / Runner Killer:** Connects to local Ollama API (`localhost:11434`, `keep_alive: 0`) and cleanly terminates runaway local AI runners (`ollama_llama_server`, `llama-server`, `mlx_lm`, `lms-server`, `whisper-metal`, `comfyui`, `vllm`).

### 5. Native Coffee Mode + 30% Battery Sentinel Guard
* Zero-CPU anti-sleep via native Darwin `IOPMAssertionCreateWithName` (`15m`, `30m`, `1h`, `2h`, `∞`).
* **Battery Sentinel (`IOKit.ps`):** Automatically releases the sleep assertion and sends a macOS notification if battery drops to `<= 30%` on battery power.

### 6. Fleet Telemetry & Multi-Server VPS Manager (v2.2, Dual Mode)
* **Dedicated VPS Manager Window:** Manage unlimited Linux VPS nodes with **Magic Paste**, macOS **Keychain** credential storage, live `stderr` diagnostics, and English/Polish (`EN`/`PL`) switching.
* **Mode 1: Direct SSH Connection (Zero-Setup):** Connects over native OpenSSH (Hetzner / AWS / DigitalOcean / Ubuntu / Debian) and reads `/proc` in ~15ms with zero remote software required.
* **Mode 2: HTTP Agent (1-Liner Script):** One-command installer (`tools/install_agent.sh`) deploying a lightweight systemd micro-daemon on port 9123 (`X-API-Key` / `Bearer`).

![CoreDeck Dedicated VPS Manager Window](website/vps-manager-v22.jpg)

### 7. AWDL Guard (Gaming Wi-Fi / GeForce NOW)
* One-click toggle to disable macOS AirDrop/AWDL interface (`awdl0`) during cloud gaming (GeForce NOW, Moonlight, Parsec) to eliminate periodic Wi-Fi latency spikes and jitter.

---

## 🆚 Why CoreDeck vs iStat Menus / Stats / Amphetamine?

| Feature | CoreDeck (`v2.2`) | iStat Menus | Stats (OSS) | Amphetamine |
| :--- | :---: | :---: | :---: | :---: |
| **Native Swift 6 / Apple Silicon Footprint** | **768 KB** | ~120 MB+ | ~40 MB | ~25 MB |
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
* **[CoreDeck-Installer.dmg](https://armako.co.uk/coredeck/CoreDeck-Installer.dmg)** (3.2 MB, Apple Silicon Native)
* SHA256: `525e399770f144d3f93a18b123db2452d522e095ea3287ef8e2bce78bc014749`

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

This compiles a release binary with full optimizations and produces `CoreDeck.app` and `CoreDeck-Installer.dmg`.
