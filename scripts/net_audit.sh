#!/usr/bin/env bash
# wifi-booster macOS / Linux strictly sequential network audit script
# Note: Static syntax checked; not yet verified on live macOS/Linux hardware.
set -u

MODE="${1:-before}"
OS_NAME="$(uname -s)"
echo "=================================================================="
echo " wifi-booster Sequential Network Audit ($OS_NAME) [mode=$MODE]"
echo "=================================================================="

echo ""
echo "[1/4] Wi-Fi, IPv6, Default Route & Proxy/TUN Check"
if [ "$OS_NAME" = "Darwin" ]; then
    PHYS_IF="$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"
    GW_IP="$(route -n get default 2>/dev/null | awk '/gateway:/{print $2}')"
    echo "Default interface: ${PHYS_IF:-unknown} | Gateway: ${GW_IP:-unknown}"
    if command -v wdutil >/dev/null 2>&1; then
        echo "(Tip: run 'sudo wdutil info' for full RSSI/Noise/SNR/Channel Width)"
    fi
    scutil --proxy 2>/dev/null | head -n 20
    scutil --dns 2>/dev/null | grep -E "nameserver|resolver" | head -n 20
    netstat -rn | grep -E "^default|^0/1|^128\.0/1|^198\.18" | head -n 15
else
    PHYS_IF="$(ip route show default 2>/dev/null | awk 'NR==1{print $5}')"
    GW_IP="$(ip route show default 2>/dev/null | awk 'NR==1{print $3}')"
    echo "Default interface: ${PHYS_IF:-unknown} | Gateway: ${GW_IP:-unknown}"
    if command -v iw >/dev/null 2>&1 && [ -n "${PHYS_IF:-}" ]; then
        iw dev "$PHYS_IF" link 2>/dev/null || true
    fi
    ip -s link show "${PHYS_IF:-eth0}" 2>/dev/null || true
    ip route show | grep -E "^default|^0\.0\.0\.0/1|^128\.0\.0\.0/1|^198\.18" || true
    env | grep -i proxy || true
fi

sleep 1
echo ""
echo "[2/4] Sequential Latency (30 pkts GW -> 30 pkts 1.1.1.1 -> 5-hop traceroute -> Dual-Stack)"
if [ -n "${GW_IP:-}" ]; then
    ping -c 30 "$GW_IP" || true
fi
sleep 1
ping -c 30 1.1.1.1 || true
sleep 1
if command -v traceroute >/dev/null 2>&1; then
    traceroute -n -m 5 1.1.1.1 || true
fi
echo "--- Dual-stack IPv6 vs IPv4 check ---"
curl -6 -s -o /dev/null --connect-timeout 4 --max-time 6 -w "IPv6 CF: code=%{http_code} dns=%{time_namelookup}s total=%{time_total}s\n" "https://speed.cloudflare.com/__down?bytes=1024" || true
curl -4 -s -o /dev/null --connect-timeout 4 --max-time 6 -w "IPv4 CF: code=%{http_code} dns=%{time_namelookup}s total=%{time_total}s\n" "https://speed.cloudflare.com/__down?bytes=1024" || true

sleep 1
echo ""
echo "[3/4] Sequential Uncached DNS Comparison"
if command -v dig >/dev/null 2>&1; then
    RAND_ID="$(date +%s)"
    for srv in "${GW_IP:-192.168.1.1}" 1.1.1.1 8.8.8.8; do
        for dom in www.cloudflare.com www.google.com "wb-${RAND_ID}.cloudflare.com"; do
            qtime="$(dig +time=2 +tries=1 @"$srv" "$dom" A 2>/dev/null | awk '/Query time:/{print $4 "ms"}')"
            printf "  %-16s %-28s -> %s\n" "$srv" "$dom" "${qtime:-TIMEOUT}"
        done
    done
else
    echo "dig not found; install dnsutils/bind-tools for cache-free DNS timing."
fi

sleep 1
echo ""
echo "[4/4] Throughput & Responsiveness (Bufferbloat)"
if [ "$OS_NAME" = "Darwin" ] && command -v networkQuality >/dev/null 2>&1; then
    networkQuality -v
    echo "(If a TUN/VPN is active, also run sequentially: networkQuality -v -I en0)"
else
    echo "Running 10s Cloudflare edge download probe..."
    curl -4 -s -o /dev/null --max-time 10 -w "DL speed: %{speed_download} B/s (bytes=%{size_download}, time=%{time_total}s)\n" "https://speed.cloudflare.com/__down?bytes=50000000" || true
fi

echo ""
echo "Audit finished."
