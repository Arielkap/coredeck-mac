#!/usr/bin/env python3
"""Generate high-intent SEO/GEO landing pages under website/<slug>/index.html from structured page specs."""

from __future__ import annotations

import html
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Tuple


ROOT_DIR = Path(__file__).resolve().parent.parent
WEBSITE_DIR = ROOT_DIR / "website"
BASE_URL = "https://armako.co.uk/coredeck"
DMG_DOWNLOAD_URL = "https://github.com/Arielkap/coredeck-mac/releases/download/v2.3.0/CoreDeck-Installer.dmg"
PROMO_STRIPE_URL = "https://buy.stripe.com/fZu8wQ3zLaEk1gqgRh3AY03"
REGULAR_STRIPE_URL = "https://buy.stripe.com/bJecN68U58wc8IS1Wn3AY01"


@dataclass(frozen=True)
class SeoPageSpec:
    slug: str
    title: str
    description: str
    badge: str
    h1: str
    subtitle: str
    key_points: List[Tuple[str, str]]
    comparison_rows: List[Tuple[str, str, str]]
    code_title: str
    code_snippet: str
    faqs: List[Tuple[str, str]]
    published_date: str = "2026-12-04"


PAGES: List[SeoPageSpec] = [
    SeoPageSpec(
        slug="istat-menus-alternative",
        title="CoreDeck vs iStat Menus — Native Swift 6 Apple Silicon HUD",
        description=(
            "Fast iStat Menus alternative for Apple Silicon Macs. "
            "CoreDeck is an ~840 KB Swift 6 menu bar HUD with 1-click Ollama VRAM purge and SSH VPS monitor."
        ),
        badge="⚡ iStat Menus & Stats Alternative • Native Swift 6",
        h1="The Lightweight Apple Silicon Alternative to iStat Menus.",
        subtitle=(
            "Built purely in Swift 6 and SwiftUI for M1, M2, M3, and M4 Macs. "
            "Zero Electron, zero background bloat, plus native AI VRAM ejection and SSH VPS monitoring that traditional system monitors lack."
        ),
        key_points=[
            ("~840 KB Binary Footprint", "Reads Darwin Mach kernel counters (`host_statistics64`, `sysctl vm.swapusage`) directly without heavy helper daemons."),
            ("AI & LLM Native Controls", "Includes 1-click Ollama/MLX VRAM unload (`keep_alive: 0`) and runner killer for `llama-server`, `mlx_lm`, and `comfyui`."),
            ("One-Time Lifetime License", "No recurring upgrade subscriptions — free evaluation tier forever or $7.99 Christmas Sale / $14.99 lifetime Pro key."),
            ("Built-In SSH VPS Monitor", "Monitor remote Ubuntu, Debian, Hetzner, or AWS nodes from the same menu bar HUD in 15ms over native OpenSSH."),
        ],
        comparison_rows=[
            ("Apple Silicon Native Binary Size", "~840 KB (Swift 6 + SwiftUI)", "~120 MB+ (Multi-daemon suite)"),
            ("1-Click Ollama / MLX VRAM Purge", "Included (API + Runner Killer)", "Not supported"),
            ("Remote Linux VPS Monitor via SSH", "Included (Zero remote agent)", "Not supported"),
            ("Coffee Mode + 30% Battery Guard", "Included (IOKit.ps Sentinel)", "Not supported"),
            ("Pricing Structure", "Free Tier / $14.99 Lifetime", "Paid per major release cycle"),
        ],
        code_title="Install via Homebrew Tap in 5 seconds",
        code_snippet="brew install --cask Arielkap/tap/coredeck",
        faqs=[
            (
                "Why switch from iStat Menus or Stats to CoreDeck on Apple Silicon?",
                "CoreDeck focuses on modern Apple Silicon workflows: Unified Memory pressure, SSD swap thrashing, instant Ollama/MLX VRAM recovery, Coffee Mode with a 30% battery guard, and remote Linux VPS SSH telemetry inside an ~840 KB native SwiftUI menu bar app.",
            ),
            (
                "Does CoreDeck work without paying upfront?",
                "Yes. CoreDeck includes a Free Forever evaluation tier covering Unified Memory, SWAP, APFS disk space, Top 3 memory hogs, and 1 remote VPS node.",
            ),
        ],
    ),
    SeoPageSpec(
        slug="unload-ollama-vram-mac",
        title="Unload Ollama & MLX VRAM on Apple Silicon Mac (1-Click)",
        description=(
            "Free Unified Memory and purge stuck Ollama, llama.cpp, MLX, and ComfyUI runners on M1-M4 Macs in 1 click using CoreDeck."
        ),
        badge="🧠 Apple Silicon Unified Memory & AI VRAM Recovery",
        h1="Unload Ollama & MLX VRAM on Apple Silicon in 1 Click.",
        subtitle=(
            "Local LLMs keep gigabytes of Unified Memory pinned after prompts finish. "
            "CoreDeck gracefully unloads Ollama models via API and terminates stale Metal runners before macOS hits swap thrashing."
        ),
        key_points=[
            ("Graceful Ollama Unload (`keep_alive: 0`)", "Calls `http://localhost:11434/api/generate` cleanly so loaded weights release immediately without corrupting state."),
            ("Universal AI Runner Killer", "Detects and stops orphaned `ollama_llama_server`, `llama-server`, `mlx_lm`, `lms-server`, `whisper-metal`, `comfyui`, and `vllm` processes."),
            ("Darwin VM Pressure & Sync", "Flushes inactive file buffers via `Darwin.sync()` and triggers native memory pressure release so Metal caches clear safely."),
            ("Live Swap & Memory Pig Alerts", "Turns your menu bar status from 🟢 to ⚡ or 🔥 before heavy local models freeze your MacBook."),
        ],
        comparison_rows=[
            ("Ollama Model Unload", "1-Click Menu Bar (`keep_alive: 0`)", "Manual curl / terminal restart"),
            ("Orphaned `mlx_lm` / `llama-server`", "Auto-detected & killable in HUD", "Manual `ps aux | grep` + `kill -9`"),
            ("Unified Memory & Swap Telemetry", "Live Mach kernel bar & top 5 hogs", "Separate Activity Monitor window"),
            ("Inactive Cache Flush", "1-Click `Darwin.sync()` + VM purge", "Manual CLI command"),
        ],
        code_title="What CoreDeck automates for local AI workflows",
        code_snippet=(
            "# Equivalent manual Ollama unload + runner check automated by CoreDeck:\n"
            "curl -s http://localhost:11434/api/generate -d '{\"model\":\"<active>\",\"keep_alive\":0}'\n"
            "# Plus instant detection of mlx_lm, llama-server, lms-server, comfyui, vllm"
        ),
        faqs=[
            (
                "Why does Ollama still hold RAM after closing a chat window on Mac?",
                "Ollama caches loaded model weights in Apple Silicon Unified Memory for a default keep-alive window, and crashed Metal runners can linger. CoreDeck sends `keep_alive: 0` and lets you inspect or kill active AI processes directly from the menu bar.",
            ),
            (
                "Which local AI engines does CoreDeck recognize?",
                "CoreDeck tracks Ollama (`ollama_llama_server`), `llama-server`, Apple `mlx_lm`, LM Studio (`lms-server`), `whisper-metal`, `comfyui`, and `vllm`.",
            ),
        ],
    ),
    SeoPageSpec(
        slug="mac-vps-ssh-monitor",
        title="Monitor Remote Linux VPS from macOS Menu Bar over SSH (Zero Agent)",
        description=(
            "Track Ubuntu, Debian, Hetzner, AWS, and DigitalOcean server CPU, RAM, and disk from your Mac menu bar in 15ms over native OpenSSH."
        ),
        badge="🛰️ Native SSH Fleet Telemetry • No Open Ports Required",
        h1="Monitor Linux VPS Nodes from Your Mac Menu Bar over SSH.",
        subtitle=(
            "Skip bloated web dashboards and extra firewall ports. "
            "CoreDeck v2.3 queries `/proc` over your Mac's native OpenSSH client in ~15ms, or connects via an optional 1-line systemd HTTP micro-agent."
        ),
        key_points=[
            ("Mode 1: Zero-Setup Direct SSH", "Point CoreDeck at any Linux VPS using SSH keys or password — nothing needs to be installed on the remote server."),
            ("Mode 2: Optional 1-Liner HTTP Agent", "Deploy `tools/install_agent.sh` on port 9123 with token authentication (`X-API-Key` / `Bearer`) for ultra-fast polling."),
            ("Dedicated VPS Manager + Magic Paste", "Paste connection strings rapidly, store secrets securely in macOS Keychain, and inspect live SSH `stderr` diagnostics."),
            ("Live Menu Bar Heartbeat (`🟢 VPS` / `🔴 VPS`)", "See server health right next to your MacBook Unified Memory indicator without switching terminals."),
        ],
        comparison_rows=[
            ("Remote Setup Required (Mode 1)", "Zero (uses native OpenSSH + `/proc`)", "Docker / Prometheus / Grafana stack"),
            ("Credential Storage", "macOS Keychain (encrypted)", "Plaintext configs or SaaS cloud"),
            ("Multi-Node Switching", "Instant HUD fleet switcher", "Multiple SSH tabs or web consoles"),
            ("Diagnostics", "Inline SSH `stderr` error inspector", "Manual `ssh -vvv` debugging"),
        ],
        code_title="Optional Mode 2 systemd HTTP agent (when you prefer HTTP polling)",
        code_snippet="curl -fsSL https://raw.githubusercontent.com/Arielkap/coredeck-mac/main/tools/install_agent.sh | bash",
        faqs=[
            (
                "Do I need to install anything on my VPS to monitor it with CoreDeck?",
                "No. In Mode 1 (Direct SSH), CoreDeck connects via standard OpenSSH on your Mac and executes a read-only `/proc` probe in roughly 15 milliseconds.",
            ),
            (
                "Where are my VPS SSH passwords or keys stored?",
                "All credentials configured in CoreDeck VPS Manager are saved in the native macOS Keychain rather than plaintext files.",
            ),
        ],
    ),
    SeoPageSpec(
        slug="amphetamine-alternative-battery-guard",
        title="Amphetamine Alternative for MacBook with 30% Battery Sentinel Guard",
        description=(
            "Keep your Mac awake during builds, AI runs, and downloads without draining the battery to 0%. CoreDeck Coffee Mode uses 0.0% CPU and auto-sleeps at 30%."
        ),
        badge="☕️ Native Coffee Mode • IOKit Battery Sentinel (30%)",
        h1="Keep Your Mac Awake Safely — With a 30% Battery Sentinel.",
        subtitle=(
            "Most keep-awake apps let your MacBook burn down to 0% when unplugged. "
            "CoreDeck's native Coffee Mode uses zero-CPU Darwin power assertions and automatically lets your Mac sleep at 30% battery."
        ),
        key_points=[
            ("0.0% CPU Kernel Power Assertions", "Built directly on Darwin IOKit (`IOPMAssertionCreateWithName`) with presets for 15m, 30m, 1h, 2h, or ∞."),
            ("30% Battery Sentinel Guard", "Monitors `IOKit.ps` battery state continuously; on battery <= 30%, it drops the assertion, sends a macOS alert, and prevents dead-battery shutoffs."),
            ("All-in-One Utility Bar", "Combines keep-awake control, Unified Memory & Swap telemetry, AI VRAM purge, and VPS status in one ~840 KB menu bar app."),
            ("Zero Background Pollers", "No heavy runtime or Electron wrapper draining the exact battery you are trying to protect."),
        ],
        comparison_rows=[
            ("CPU Overhead While Awake", "0.0% (Native Darwin IOPMAssertion)", "Low / Separate standalone app"),
            ("Hard 30% Battery Auto-Cutoff", "Built-in `IOKit.ps` Sentinel Guard", "Manual trigger rules required"),
            ("RAM / AI VRAM / VPS Telemetry", "Integrated in the same HUD", "Requires separate apps"),
            ("Install Command", "`brew install --cask Arielkap/tap/coredeck`", "Mac App Store only"),
        ],
        code_title="Install CoreDeck with Coffee Mode + Battery Sentinel",
        code_snippet="brew install --cask Arielkap/tap/coredeck",
        faqs=[
            (
                "How does CoreDeck prevent my unplugged MacBook from dying at 0%?",
                "CoreDeck checks `IOKit.ps` power source telemetry. Whenever battery drops to 30% or lower while unplugged, Battery Sentinel releases the sleep assertion, fires a notification, and blocks re-enabling Coffee Mode until power is restored.",
            ),
            (
                "Does Coffee Mode drain CPU while active?",
                "No. It registers a single kernel-level `IOPMAssertionCreateWithName` display-sleep assertion with 0.0% continuous CPU overhead.",
            ),
        ],
    ),
    SeoPageSpec(
        slug="geforce-now-awdl-fix-mac",
        title="Fix GeForce NOW Wi-Fi Lag on Mac (Disable AWDL / awdl0 in 1 Click)",
        description=(
            "Eliminate macOS Wi-Fi stutters, ping spikes, and packet loss in GeForce NOW by disabling awdl0 (AirDrop) "
            "with CoreDeck AWDL Guard or awdl-guard Homebrew launchd service."
        ),
        badge="📡 GeForce NOW & Cloud Gaming • macOS awdl0 Fix",
        h1="Fix GeForce NOW Wi-Fi Stutters & Packet Loss on Mac (AWDL Guard).",
        subtitle=(
            "macOS Apple Wireless Direct Link (awdl0) periodically hops Wi-Fi channels for AirDrop and Handoff, "
            "causing 50–150ms ping spikes in cloud gaming. CoreDeck toggles awdl0 in 1 click directly from the menu bar."
        ),
        key_points=[
            ("Detects GeForceNOW Automatically", "CoreDeck monitors running apps and alerts you with a GFN badge whenever GeForceNOW is running while awdl0 is still active."),
            ("1-Click awdl0 Down / Up", "Disable awdl0 for low-latency Wi-Fi gaming or restore AirDrop immediately from the menu bar without remembering terminal flags."),
            ("Optional Zero-Touch CLI Daemon", "Pair with `awdl-guard` (`sudo brew services start arielkap/tap/awdl-guard`) to drop awdl0 automatically whenever GeForceNOW launches."),
            ("Zero Background Overhead", "Pure SwiftUI + Darwin `ifconfig` check; no heavy network extensions or kernel kexts."),
        ],
        comparison_rows=[
            ("Interface Control", "1-Click Menu Bar + `awdl-guard` CLI", "Manual `sudo ifconfig awdl0 down` loop"),
            ("GeForceNOW Detection", "Automatic GFN badge & auto-daemon", "None"),
            ("AirDrop Restoration", "1-Click restore or auto on game exit", "Manual `ifconfig awdl0 up`"),
            ("RAM / Telemetry HUD", "Includes Unified Memory, SWAP, VPS SSH", "Single-purpose script"),
        ],
        code_title="Install CoreDeck + AWDL Guard",
        code_snippet="brew install --cask Arielkap/tap/coredeck",
        faqs=[
            (
                "Why does disabling AWDL fix GeForce NOW packet loss on Mac?",
                "Apple Wireless Direct Link (awdl0) forces your Mac's Wi-Fi radio to switch off your router's 5 GHz / 6 GHz channel every few hundred milliseconds to scan for AirDrop and Continuity peers, causing micro-stutters and dropped frames.",
            ),
            (
                "Does disabling awdl0 break normal Wi-Fi internet?",
                "No. Your main Wi-Fi interface (en0) stays connected to your router normally; only peer-to-peer AirDrop/Handoff scanning on awdl0 is paused.",
            ),
        ],
        published_date="2026-12-13",
    ),
]


def _render_json_ld(spec: SeoPageSpec, all_specs: List[SeoPageSpec]) -> str:
    page_url = f"{BASE_URL}/{spec.slug}/"
    graph = {
        "@context": "https://schema.org",
        "@graph": [
            {
                "@type": "SoftwareApplication",
                "name": "CoreDeck",
                "applicationCategory": "DeveloperApplication",
                "operatingSystem": "macOS 13.0+ (Apple Silicon)",
                "softwareVersion": "2.3.0",
                "url": f"{BASE_URL}/",
                "downloadUrl": DMG_DOWNLOAD_URL,
                "offers": {
                    "@type": "Offer",
                    "price": "14.99",
                    "priceCurrency": "USD",
                    "availability": "https://schema.org/InStock",
                },
            },
            {
                "@type": "TechArticle",
                "headline": spec.h1,
                "description": spec.description,
                "url": page_url,
                "datePublished": spec.published_date,
                "dateModified": spec.published_date,
                "author": {
                    "@type": "Organization",
                    "name": "ARMAKO Ltd",
                    "url": "https://armako.co.uk/",
                },
                "about": {"@type": "SoftwareApplication", "name": "CoreDeck"},
            },
            {
                "@type": "BreadcrumbList",
                "itemListElement": [
                    {"@type": "ListItem", "position": 1, "name": "ARMAKO", "item": "https://armako.co.uk/"},
                    {"@type": "ListItem", "position": 2, "name": "CoreDeck", "item": f"{BASE_URL}/"},
                    {"@type": "ListItem", "position": 3, "name": spec.h1, "item": page_url},
                ],
            },
            {
                "@type": "FAQPage",
                "mainEntity": [
                    {
                        "@type": "Question",
                        "name": q,
                        "acceptedAnswer": {"@type": "Answer", "text": a},
                    }
                    for q, a in spec.faqs
                ],
            },
        ],
    }
    raw = json.dumps(graph, ensure_ascii=False, indent=2)
    json.loads(raw)  # Validate before writing
    return raw


def _render_page(spec: SeoPageSpec, all_specs: List[SeoPageSpec]) -> str:
    page_url = f"{BASE_URL}/{spec.slug}/"
    json_ld = _render_json_ld(spec, all_specs)

    points_html = "\n".join(
        f"""        <div class="p-5 rounded-2xl bg-slate-900/60 border border-slate-800 hover:border-cyan-500/40 transition-colors">
          <h2 class="text-base font-bold text-white">{html.escape(title)}</h2>
          <p class="mt-2 text-xs sm:text-sm text-slate-400 leading-relaxed">{html.escape(body)}</p>
        </div>"""
        for title, body in spec.key_points
    )

    rows_html = "\n".join(
        f"""          <tr class="border-t border-slate-800/80">
            <td class="py-3 px-4 font-semibold text-slate-200">{html.escape(cap)}</td>
            <td class="py-3 px-4 text-cyan-300 font-semibold">{html.escape(cd)}</td>
            <td class="py-3 px-4 text-slate-400">{html.escape(other)}</td>
          </tr>"""
        for cap, cd, other in spec.comparison_rows
    )

    faqs_html = "\n".join(
        f"""        <div class="p-4 rounded-xl bg-slate-900/60 border border-slate-800">
          <h3 class="font-bold text-white text-sm">{html.escape(q)}</h3>
          <p class="text-slate-400 mt-2 leading-relaxed">{html.escape(a)}</p>
        </div>"""
        for q, a in spec.faqs
    )

    related_html = "\n".join(
        f"""          <a href="../{s.slug}/" class="p-3 rounded-xl bg-slate-900/70 border border-slate-800 hover:border-cyan-500/40 text-xs font-mono text-slate-300 hover:text-cyan-300 transition-colors">
            → {html.escape(s.title.split(' — ')[0])}
          </a>"""
        for s in all_specs
        if s.slug != spec.slug
    )

    return f"""<!DOCTYPE html>
<html lang="en" class="scroll-smooth overflow-x-hidden">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0">
  <title>{html.escape(spec.title)}</title>
  <meta name="description" content="{html.escape(spec.description)}">
  <link rel="canonical" href="{page_url}">
  <link rel="alternate" hreflang="en" href="{page_url}">
  <link rel="alternate" hreflang="en-GB" href="{page_url}">
  <link rel="alternate" hreflang="pl" href="{page_url}">
  <link rel="alternate" hreflang="x-default" href="{page_url}">
  <meta property="og:type" content="article">
  <meta property="og:url" content="{page_url}">
  <meta property="og:title" content="{html.escape(spec.title)}">
  <meta property="og:description" content="{html.escape(spec.description)}">
  <meta property="og:image" content="{BASE_URL}/vps-manager-v22.jpg">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="{html.escape(spec.title)}">
  <meta name="twitter:description" content="{html.escape(spec.description)}">
  <meta name="twitter:image" content="{BASE_URL}/vps-manager-v22.jpg">
  <script type="application/ld+json">
{json_ld}
  </script>
  <link rel="icon" type="image/png" href="../app-icon.png">
  <script src="https://cdn.tailwindcss.com"></script>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;600;700;800&family=Plus+Jakarta+Sans:wght@400;500;600;700;800&display=swap" rel="stylesheet">
  <script>
    tailwind.config = {{
      theme: {{
        extend: {{
          fontFamily: {{
            sans: ['"Plus Jakarta Sans"', 'sans-serif'],
            mono: ['"JetBrains Mono"', 'monospace'],
          }},
          colors: {{
            deckDark: '#07090e',
            deckCard: '#0d111a',
            deckBorder: '#1e2638',
          }}
        }}
      }}
    }}
  </script>
</head>
<body class="bg-deckDark text-slate-100 font-sans selection:bg-cyan-500 selection:text-black min-h-screen overflow-x-hidden w-full relative">
  <header class="relative z-20 border-b border-slate-800/80 backdrop-blur-md bg-deckDark/85 sticky top-0">
    <div class="max-w-5xl mx-auto px-4 sm:px-6 h-16 flex items-center justify-between gap-2">
      <a href="../" class="flex items-center gap-2.5 shrink-0">
        <img src="../app-icon.png" alt="CoreDeck App Icon" class="w-8 h-8 rounded-xl object-contain">
        <span class="font-mono font-black tracking-wider text-sm sm:text-base">COREDECK</span>
        <span class="text-[10px] font-mono font-bold bg-cyan-500/10 text-cyan-400 border border-cyan-500/20 px-1.5 py-0.5 rounded-full">v2.3</span>
      </a>
      <div class="flex items-center gap-2 sm:gap-3 shrink-0">
        <a href="{DMG_DOWNLOAD_URL}" class="text-xs font-mono font-semibold px-3 py-2 rounded-lg bg-slate-800 hover:bg-slate-700 border border-slate-700 text-slate-200">
          Download DMG
        </a>
        <a id="headerProBtn" href="{PROMO_STRIPE_URL}" class="text-xs font-mono font-bold px-3 py-2 rounded-lg bg-gradient-to-r from-yellow-400 to-amber-500 text-black">
          ★ Get Pro
        </a>
      </div>
    </div>
  </header>

  <main class="relative z-10 max-w-5xl mx-auto px-4 sm:px-6 py-12 space-y-12">
    <nav class="text-xs font-mono text-slate-400 flex items-center gap-2">
      <a href="https://armako.co.uk/" class="hover:text-cyan-400">ARMAKO</a>
      <span>/</span>
      <a href="../" class="hover:text-cyan-400">CoreDeck</a>
      <span>/</span>
      <span class="text-cyan-400">{html.escape(spec.slug)}</span>
    </nav>

    <section class="text-center">
      <div class="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-cyan-950/60 border border-cyan-500/30 text-cyan-300 text-xs font-mono mb-5">
        <span>{html.escape(spec.badge)}</span>
      </div>
      <h1 class="text-3xl sm:text-5xl font-black tracking-tight text-white max-w-4xl mx-auto leading-tight">
        {html.escape(spec.h1)}
      </h1>
      <p class="mt-4 text-sm sm:text-lg text-slate-400 max-w-2xl mx-auto leading-relaxed">
        {html.escape(spec.subtitle)}
      </p>
      <div class="mt-8 flex flex-col sm:flex-row items-center justify-center gap-3">
        <a href="{DMG_DOWNLOAD_URL}" class="w-full sm:w-auto px-6 py-3.5 rounded-xl bg-gradient-to-r from-cyan-500 to-blue-600 text-black font-bold text-sm">
          Download Free DMG (2.9 MB)
        </a>
        <a id="heroProBtn" href="{PROMO_STRIPE_URL}" class="w-full sm:w-auto px-6 py-3.5 rounded-xl bg-yellow-400 text-black font-extrabold text-sm">
          🎄 Christmas Sale ($7.99)
        </a>
      </div>
    </section>

    <section class="grid grid-cols-1 md:grid-cols-2 gap-5">
{points_html}
    </section>

    <section class="rounded-2xl border border-slate-800 bg-deckCard/90 overflow-hidden">
      <div class="px-5 py-4 border-b border-slate-800">
        <h2 class="text-lg font-bold text-white">Side-by-Side Comparison</h2>
      </div>
      <div class="overflow-x-auto">
        <table class="w-full text-left text-xs sm:text-sm font-mono">
          <thead class="bg-slate-900/90 text-slate-300">
            <tr>
              <th class="py-3 px-4">Capability</th>
              <th class="py-3 px-4 text-cyan-400">CoreDeck v2.3</th>
              <th class="py-3 px-4">Traditional Tools / Manual</th>
            </tr>
          </thead>
          <tbody>
{rows_html}
          </tbody>
        </table>
      </div>
    </section>

    <section class="p-5 rounded-2xl bg-slate-900/80 border border-slate-800">
      <h2 class="text-sm font-mono font-bold text-cyan-400 mb-3">{html.escape(spec.code_title)}</h2>
      <pre class="p-4 rounded-xl bg-black/60 border border-slate-800 text-xs font-mono text-slate-200 overflow-x-auto"><code>{html.escape(spec.code_snippet)}</code></pre>
    </section>

    <section class="space-y-4">
      <h2 class="text-2xl font-black text-white">Frequently Asked Questions</h2>
{faqs_html}
    </section>

    <section class="space-y-3 pt-4 border-t border-slate-800/80">
      <h2 class="text-sm font-mono font-bold text-slate-300 uppercase tracking-wider">More CoreDeck Guides</h2>
      <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
{related_html}
      </div>
    </section>
  </main>

  <footer class="relative z-10 border-t border-slate-800/80 py-8 text-center text-xs font-mono text-slate-500">
    <div class="max-w-5xl mx-auto px-4 sm:px-6 flex flex-col sm:flex-row items-center justify-between gap-4">
      <div class="flex items-center gap-2">
        <img src="../app-icon.png" class="w-5 h-5 rounded-md object-contain" alt="CoreDeck">
        <span class="font-bold text-slate-400">CoreDeck</span>
        <span>• Developed by Armako Limited</span>
      </div>
      <div class="flex flex-wrap items-center justify-center gap-4">
        <a href="../" class="hover:text-cyan-400">CoreDeck Home</a>
        <a href="{DMG_DOWNLOAD_URL}" class="hover:text-cyan-400">Download DMG</a>
        <a href="../privacy.html" class="hover:text-cyan-400">Privacy Policy</a>
        <a href="../terms.html" class="hover:text-cyan-400">Terms of Service</a>
        <a href="https://armako.co.uk" class="hover:text-cyan-400">Armako.co.uk</a>
      </div>
    </div>
  </footer>
  <script>
    (function() {{
      const now = new Date();
      const promoActive = now <= new Date('2026-12-31T23:59:59Z');
      const url = promoActive ? '{PROMO_STRIPE_URL}' : '{REGULAR_STRIPE_URL}';
      const heroBtn = document.getElementById('heroProBtn');
      const headerBtn = document.getElementById('headerProBtn');
      if (!promoActive && heroBtn) heroBtn.textContent = 'Get Pro Lifetime ($14.99)';
      [heroBtn, headerBtn].forEach(el => {{ if (el) el.href = url; }});
    }})();
  </script>
</body>
</html>
"""


def build_all() -> List[Path]:
    written: List[Path] = []
    for spec in PAGES:
        out_dir = WEBSITE_DIR / spec.slug
        out_dir.mkdir(parents=True, exist_ok=True)
        out_file = out_dir / "index.html"
        out_file.write_text(_render_page(spec, PAGES), encoding="utf-8")
        written.append(out_file)
    return written


if __name__ == "__main__":
    files = build_all()
    print(f"Generated {len(files)} SEO/GEO subpages:")
    for path in files:
        print(f"  - {path.relative_to(ROOT_DIR)}")
