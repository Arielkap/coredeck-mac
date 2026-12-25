#!/bin/bash
set -euo pipefail

# ==========================================================
# CoreDeck Remote Telemetry Agent Installer
# Lightweight, Zero-Dependency Linux Daemon (Hardened)
# ==========================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${CYAN}======================================================"
echo -e " 🚀 CoreDeck Telemetry Agent Installer"
echo -e "======================================================${NC}"

if [ "$(id -u)" -ne 0 ]; then
    echo -e "${RED}❌ Run this script as root (or use sudo).${NC}"
    exit 1
fi

# Detect Python 3
if ! command -v python3 &> /dev/null; then
    echo -e "${YELLOW}📦 Installing python3...${NC}"
    if command -v apt-get &> /dev/null; then
        apt-get update -y && apt-get install -y python3
    elif command -v yum &> /dev/null; then
        yum install -y python3
    elif command -v dnf &> /dev/null; then
        dnf install -y python3
    else
        echo -e "${RED}❌ No supported package manager found. Please install python3 manually.${NC}"
        exit 1
    fi
fi

INSTALL_DIR="/etc/coredeck-agent"
mkdir -p "$INSTALL_DIR"
chmod 700 "$INSTALL_DIR"

# Generate or keep cryptographically secure token
TOKEN_FILE="$INSTALL_DIR/token"
if [ ! -f "$TOKEN_FILE" ]; then
    RAND_HEX=$(python3 -c 'import secrets; print(secrets.token_hex(16))')
    (umask 077 && printf 'CORE-AG-%s\n' "$RAND_HEX" > "$TOKEN_FILE")
    chmod 600 "$TOKEN_FILE"
fi
AGENT_TOKEN=$(cat "$TOKEN_FILE")

# Bind to loopback by default (use behind HTTPS reverse proxy, Tailscale, or SSH tunnel).
# Override explicitly with COREDECK_AGENT_BIND=<tailnet-ip> if desired.
BIND_ADDR="${COREDECK_AGENT_BIND:-127.0.0.1}"

# Write hardened bounded-concurrency Python daemon
AGENT_SCRIPT="/usr/local/bin/coredeck-agent.py"
cat << 'EOF' > "$AGENT_SCRIPT"
#!/usr/bin/env python3
import hmac
import http.server
import json
import os
import socket
import threading
import time
from urllib.parse import urlparse

PORT = int(os.environ.get("COREDECK_AGENT_PORT", "9123"))
BIND_HOST = os.environ.get("COREDECK_AGENT_BIND", "127.0.0.1")
TOKEN_PATH = "/etc/coredeck-agent/token"
SOCKET_TIMEOUT = 5.0
MAX_CONCURRENT_REQUESTS = 8


def get_auth_token() -> str:
    try:
        with open(TOKEN_PATH, "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def collect_telemetry() -> dict:
    # Load
    try:
        with open("/proc/loadavg", "r", encoding="utf-8") as f:
            parts = f.read().split()
            load = [float(parts[0]), float(parts[1]), float(parts[2])]
    except Exception:
        load = [0.0, 0.0, 0.0]

    # Memory
    total_mb, used_mb, ram_pct = 0.0, 0.0, 0.0
    try:
        mem = {}
        with open("/proc/meminfo", "r", encoding="utf-8") as f:
            for line in f:
                p = line.split(":", 1)
                if len(p) == 2:
                    mem[p[0].strip()] = float(p[1].strip().split()[0])
        total_mb = round(mem.get("MemTotal", 0.0) / 1024.0, 1)
        avail_mb = round(mem.get("MemAvailable", mem.get("MemFree", 0.0)) / 1024.0, 1)
        used_mb = round(max(0.0, total_mb - avail_mb), 1)
        ram_pct = round((used_mb / total_mb) * 100.0, 1) if total_mb > 0 else 0.0
    except Exception:
        pass

    # Disk /
    total_gb, used_gb, free_gb, disk_pct = 0.0, 0.0, 0.0, 0.0
    try:
        st = os.statvfs("/")
        total_gb = round((st.f_blocks * st.f_frsize) / (1024 ** 3), 1)
        free_gb = round((st.f_bavail * st.f_frsize) / (1024 ** 3), 1)
        used_gb = round(max(0.0, total_gb - free_gb), 1)
        disk_pct = round((used_gb / total_gb) * 100.0, 1) if total_gb > 0 else 0.0
    except Exception:
        pass

    # Uptime
    uptime = "0h"
    try:
        with open("/proc/uptime", "r", encoding="utf-8") as f:
            up_secs = float(f.read().split()[0])
        d = int(up_secs // 86400)
        h = int((up_secs % 86400) // 3600)
        uptime = f"{d}d {h}h" if d > 0 else f"{h}h"
    except Exception:
        pass

    return {
        "status": "online",
        "hostname": socket.gethostname(),
        "ram": {"total_mb": total_mb, "used_mb": used_mb, "percent": ram_pct},
        "load": load,
        "uptime": uptime,
        "disk": {"total_gb": total_gb, "used_gb": used_gb, "free_gb": free_gb, "percent": disk_pct},
        "timestamp": str(time.time()),
    }


class BoundedThreadingHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 16

    def __init__(self, server_address, RequestHandlerClass):
        self._concurrency_gate = threading.BoundedSemaphore(MAX_CONCURRENT_REQUESTS)
        super().__init__(server_address, RequestHandlerClass)

    def process_request(self, request, client_address):
        # Prevent unbounded thread/OOM DoS under MemoryMax=64M
        if not self._concurrency_gate.acquire(blocking=False):
            try:
                request.settimeout(1.0)
                request.sendall(
                    b"HTTP/1.1 503 Service Unavailable\r\n"
                    b"Content-Type: application/json\r\n"
                    b"Content-Length: 29\r\n"
                    b"Connection: close\r\n\r\n"
                    b'{"error": "Too many requests"}'
                )
            except OSError:
                pass
            finally:
                self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except Exception:
            self._concurrency_gate.release()
            self.shutdown_request(request)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._concurrency_gate.release()


class TelemetryHandler(http.server.BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(SOCKET_TIMEOUT)

    def log_message(self, format, *args):
        pass  # Quiet mode

    def _is_authorized(self) -> bool:
        expected = get_auth_token()
        if not expected:
            return False

        candidates = []
        header_key = self.headers.get("X-API-Key", "").strip()
        if header_key:
            candidates.append(header_key)

        auth_header = self.headers.get("Authorization", "").strip()
        if auth_header.startswith("Bearer "):
            candidates.append(auth_header[7:].strip())

        return any(hmac.compare_digest(c, expected) for c in candidates)

    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path not in ("/", "/stats", "/api/vps_stats"):
            self.send_response(404)
            self.end_headers()
            return

        if not self._is_authorized():
            body = b'{"error": "Unauthorized"}\n'
            self.send_response(401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        telemetry = collect_telemetry()
        data = json.dumps(telemetry).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    with BoundedThreadingHTTPServer((BIND_HOST, PORT), TelemetryHandler) as httpd:
        httpd.serve_forever()
EOF

chmod 755 "$AGENT_SCRIPT"

# Setup Hardened Systemd Service
SERVICE_FILE="/etc/systemd/system/coredeck-agent.service"
cat << EOF > "$SERVICE_FILE"
[Unit]
Description=CoreDeck Remote Telemetry Agent
After=network.target

[Service]
Type=simple
User=root
Environment=COREDECK_AGENT_BIND=${BIND_ADDR}
Environment=COREDECK_AGENT_PORT=9123
ExecStart=/usr/bin/python3 $AGENT_SCRIPT
Restart=always
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadOnlyPaths=/etc/coredeck-agent
CapabilityBoundingSet=
MemoryMax=64M

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable coredeck-agent.service
systemctl restart coredeck-agent.service

echo ""
echo -e "${GREEN}======================================================"
echo -e " ✅ CoreDeck Agent installed successfully!"
echo -e "======================================================${NC}"
echo -e "Listening on: ${CYAN}${BIND_ADDR}:9123${NC} (header auth only, bounded concurrency)"
echo ""
echo -e "  📡 ${CYAN}Local Endpoint:${NC}     http://${BIND_ADDR}:9123/stats"
echo -e "  🔑 ${CYAN}API Key / Token:${NC}    ${AGENT_TOKEN}"
echo ""
echo -e "${YELLOW}Security Note:${NC} Expose via HTTPS reverse proxy (Nginx/Caddy) or Tailscale/SSH tunnel."
echo -e "Local test: ${YELLOW}curl -H 'X-API-Key: ${AGENT_TOKEN}' http://${BIND_ADDR}:9123/stats${NC}"
echo -e "${GREEN}======================================================${NC}"
