param(
    [ValidateSet("before", "after", "quick")]
    [string]$Mode = "before",
    [string]$OutputDir = "",
    [string]$CompareWith = "",
    [switch]$SkipSpeedtest,
    [switch]$SkipRrul
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $repoRoot "output"
}
if (-not (Test-Path $OutputDir)) {
    New-Item -Path $OutputDir -ItemType Directory -Force | Out-Null
}
$outJson = Join-Path $OutputDir ("baseline_" + $Mode + ".json")

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host ("  wifi-booster 全自动严格串行网络诊断  [模式: " + $Mode.ToUpper() + "]") -ForegroundColor Cyan
Write-Host "  原则: 所有测试严格逐项顺序执行，禁止并发，确保延迟与测速不失真" -ForegroundColor DarkGray
Write-Host "==================================================================" -ForegroundColor Cyan

$report = [ordered]@{
    schema_version = "1.0"
    mode           = $Mode
    captured_at    = (Get-Date).ToString("o")
    os             = [System.Environment]::OSVersion.VersionString
    wifi           = [ordered]@{}
    proxy_tun      = [ordered]@{}
    latency        = [ordered]@{}
    dual_stack     = [ordered]@{}
    dns            = [ordered]@{}
    throughput     = [ordered]@{}
    bottlenecks    = @()
}

# ============================================================================
# STEP 1: Wi-Fi, Surrounding Channels (Active WlanScan), IPv6, Proxy / TUN
# ============================================================================
Write-Host "`n[1/4] 检查 Wi-Fi 连接、周边信道扫描、IPv6、代理与 TUN 状态..." -ForegroundColor Green

$wifiAdapter = Get-NetAdapter | Where-Object { $_.Status -eq "Up" -and ($_.InterfaceDescription -match "Wi-Fi|Wireless|WLAN|802\.11" -or $_.Name -match "WLAN|Wi-Fi") } | Select-Object -First 1
if (-not $wifiAdapter) {
    $wifiAdapter = Get-NetAdapter | Where-Object { $_.Status -eq "Up" -and $_.InterfaceDescription -notmatch "Hyper-V|WSL|Loopback|Virtual" } | Select-Object -First 1
}
$ifIdx = if ($wifiAdapter) { $wifiAdapter.ifIndex } else { 0 }
$ifName = if ($wifiAdapter) { $wifiAdapter.Name } else { "Unknown" }

$gwRouteV4 = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
$gwV4 = if ($gwRouteV4) { $gwRouteV4.NextHop } else { "192.168.1.1" }
$gwRouteV6 = Get-NetRoute -DestinationPrefix "::/0" -ErrorAction SilentlyContinue | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
$gwV6 = if ($gwRouteV6) { $gwRouteV6.NextHop } else { "" }

$netshText = (netsh wlan show interfaces 2>$null) -join "`n"
function Parse-NetshField([string]$text, [string]$pattern) {
    $m = [regex]::Match($text, "(?m)^\s*(?:" + $pattern + ")\s*:\s*(.+?)\s*$")
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return ""
}

$ssid = Parse-NetshField $netshText "SSID"
$band = Parse-NetshField $netshText "Band|频带"
$channel = Parse-NetshField $netshText "Channel|信道"
$radio = Parse-NetshField $netshText "Radio type|无线电类型"
$rxRate = Parse-NetshField $netshText "Receive rate \(Mbps\)|接收速率\(Mbps\)"
$txRate = Parse-NetshField $netshText "Transmit rate \(Mbps\)|传输速率\(Mbps\)"
$sigPct = Parse-NetshField $netshText "Signal|信号"
$rssiVal = Parse-NetshField $netshText "Rssi"

$stats = if ($wifiAdapter) { Get-NetAdapterStatistics -Name $ifName -ErrorAction SilentlyContinue } else { $null }
$rxErr = if ($stats) { [int64]$stats.ReceivedPacketErrors + [int64]$stats.ReceivedDiscardedPackets } else { 0 }
$txErr = if ($stats) { [int64]$stats.OutboundPacketErrors + [int64]$stats.OutboundDiscardedPackets } else { 0 }

$v6Addrs = @(Get-NetIPAddress -InterfaceIndex $ifIdx -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike "fe80:*" } | Select-Object -ExpandProperty IPAddress)
$dnsV4 = @((Get-DnsClientServerAddress -InterfaceIndex $ifIdx -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses | Select-Object -Unique)
$dnsV6 = @((Get-DnsClientServerAddress -InterfaceIndex $ifIdx -AddressFamily IPv6 -ErrorAction SilentlyContinue).ServerAddresses | Select-Object -Unique)

# Active WLAN scan + VHT/HE width decode via wlanapi.dll
$scanCode = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

public class AuditWlanScan {
    [DllImport("wlanapi.dll")] static extern uint WlanOpenHandle(uint v, IntPtr r, out uint nv, out IntPtr h);
    [DllImport("wlanapi.dll")] static extern uint WlanCloseHandle(IntPtr h, IntPtr r);
    [DllImport("wlanapi.dll")] static extern uint WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr pList);
    [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);
    [DllImport("wlanapi.dll")] static extern uint WlanScan(IntPtr h, ref Guid g, IntPtr s, IntPtr ie, IntPtr r);
    [DllImport("wlanapi.dll")] static extern uint WlanGetNetworkBssList(IntPtr h, ref Guid g, IntPtr s, int t, bool sec, IntPtr r, out IntPtr pBss);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct IF_INFO { public Guid Guid; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Desc; public int State; }
    [StructLayout(LayoutKind.Sequential)]
    struct SSID_T { public uint Len; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] Bytes; }
    [StructLayout(LayoutKind.Sequential)]
    struct RATES_T { public uint Len; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 126)] public ushort[] Rates; }
    [StructLayout(LayoutKind.Sequential)]
    struct BSS_T {
        public SSID_T Ssid; public uint PhyId; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)] public byte[] Bssid;
        public int BssType; public int PhyType; public int Rssi; public uint Quality;
        [MarshalAs(UnmanagedType.I1)] public bool InReg; public ushort Beacon; public ulong Ts; public ulong HostTs;
        public ushort Cap; public uint FreqKhz; public RATES_T Rates; public uint IeOff; public uint IeSize;
    }

    static int FreqToCh(uint fKhz) {
        int m = (int)(fKhz / 1000);
        if (m == 2484) return 14;
        if (m >= 2412 && m <= 2472) return (m - 2407) / 5;
        if (m >= 5180 && m <= 5885) return (m - 5000) / 5;
        if (m >= 5955 && m <= 7115) return (m - 5950) / 5;
        return 0;
    }

    static int ParseWidthMhz(byte[] ies) {
        int ht = 20, vht = 0, i = 0;
        while (i + 2 <= ies.Length) {
            byte id = ies[i], len = ies[i + 1];
            if (i + 2 + len > ies.Length) break;
            if (id == 61 && len >= 2) {
                int sec = ies[i + 3] & 0x03; int sw = (ies[i + 3] >> 2) & 0x01;
                if (sec != 0 && sw == 1) ht = 40;
            } else if (id == 192 && len >= 3) {
                byte cw = ies[i + 2], c0 = ies[i + 3], c1 = ies[i + 4];
                if (cw == 1) vht = (c1 != 0 && Math.Abs(c1 - c0) == 8) ? 160 : 80;
                else if (cw == 2) vht = 160;
            }
            i += 2 + len;
        }
        return vht > 0 ? vht : ht;
    }

    public static List<string> Scan() {
        var rows = new List<string>();
        uint nv; IntPtr h;
        if (WlanOpenHandle(2, IntPtr.Zero, out nv, out h) != 0) return rows;
        IntPtr pList;
        if (WlanEnumInterfaces(h, IntPtr.Zero, out pList) == 0) {
            int cnt = Marshal.ReadInt32(pList);
            IntPtr cur = IntPtr.Add(pList, 8);
            if (cnt > 0) {
                var info = (IF_INFO)Marshal.PtrToStructure(cur, typeof(IF_INFO));
                WlanScan(h, ref info.Guid, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
                Thread.Sleep(3500);
                IntPtr pBss;
                if (WlanGetNetworkBssList(h, ref info.Guid, IntPtr.Zero, 3, false, IntPtr.Zero, out pBss) == 0 && pBss != IntPtr.Zero) {
                    uint n = (uint)Marshal.ReadInt32(pBss, 4);
                    IntPtr ep = IntPtr.Add(pBss, 8);
                    int sz = Marshal.SizeOf(typeof(BSS_T));
                    for (int j = 0; j < n; j++) {
                        var e = (BSS_T)Marshal.PtrToStructure(ep, typeof(BSS_T));
                        string ssid = e.Ssid.Len > 0 ? System.Text.Encoding.UTF8.GetString(e.Ssid.Bytes, 0, (int)e.Ssid.Len) : "<hidden>";
                        int mhz = (int)(e.FreqKhz / 1000);
                        string band = mhz < 3000 ? "2.4GHz" : (mhz < 5900 ? "5GHz" : "6GHz");
                        int ch = FreqToCh(e.FreqKhz);
                        byte[] ies = new byte[e.IeSize];
                        if (e.IeSize > 0) Marshal.Copy(IntPtr.Add(ep, (int)e.IeOff), ies, 0, (int)e.IeSize);
                        int w = ParseWidthMhz(ies);
                        rows.Add(string.Format("{0}|{1}|{2}|{3}|{4}", band, ch, w, e.Rssi, ssid));
                        ep = IntPtr.Add(ep, sz);
                    }
                    WlanFreeMemory(pBss);
                }
            }
            WlanFreeMemory(pList);
        }
        WlanCloseHandle(h, IntPtr.Zero);
        return rows;
    }
}
"@
Add-Type -TypeDefinition $scanCode -Language CSharp -ErrorAction SilentlyContinue
$scanRows = @()
try { $scanRows = [AuditWlanScan]::Scan() } catch {}
$ap24 = @($scanRows | Where-Object { $_ -like "2.4GHz|*" })
$ap5 = @($scanRows | Where-Object { $_ -like "5GHz|*" })
$curWidth = 0
foreach ($r in $scanRows) {
    $parts = $r -split '\|'
    if ($parts.Count -ge 5 -and $parts[4] -eq $ssid -and $parts[1] -eq $channel) {
        $curWidth = [int]$parts[2]
        if ([string]::IsNullOrWhiteSpace($rssiVal)) { $rssiVal = $parts[3] }
        break
    }
}

# Proxy / TUN / VPN check
$inet = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
$proxyEnabled = ($inet -and $inet.ProxyEnable -eq 1)
$tunRoutes = @(Get-NetRoute -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -in @("0.0.0.0/1", "128.0.0.0/1", "198.18.0.0/15", "100.64.0.0/10") })
$proxyProcs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'clash|mihomo|sing-box|xray|v2ray|nekoray|flclash|verge|tailscale|wireguard|zerotier|openvpn' } | Select-Object -ExpandProperty ProcessName -Unique)
$nrptCount = @(Get-DnsClientNrptRule -ErrorAction SilentlyContinue).Count

$report.wifi = [ordered]@{
    interface       = $ifName
    adapter_desc    = if ($wifiAdapter) { $wifiAdapter.InterfaceDescription } else { "" }
    ssid_present    = (-not [string]::IsNullOrWhiteSpace($ssid))
    band            = $band
    channel         = $channel
    width_mhz       = $curWidth
    radio_type      = $radio
    signal_pct      = $sigPct
    rssi_dbm        = $rssiVal
    rx_mbps         = $rxRate
    tx_mbps         = $txRate
    rx_errors       = $rxErr
    tx_errors       = $txErr
    gateway_v4      = $gwV4
    ipv6_gua_count  = $v6Addrs.Count
    ipv6_has_gw     = (-not [string]::IsNullOrWhiteSpace($gwV6))
    nearby_24g_aps  = $ap24.Count
    nearby_5g_aps   = $ap5.Count
}
$report.proxy_tun = [ordered]@{
    system_proxy_enabled = $proxyEnabled
    split_tun_routes     = $tunRoutes.Count
    active_proxy_procs   = $proxyProcs
    nrpt_rules           = $nrptCount
    default_route_if     = if ($gwRouteV4) { $gwRouteV4.InterfaceAlias } else { "" }
}

Write-Host ("    接口: $ifName | 频段: $band | 信道: $channel (${curWidth}MHz) | 信号: $sigPct (${rssiVal} dBm) | 速率: ${rxRate}/${txRate} Mbps | 错包: $rxErr/$txErr")
Write-Host ("    周边扫描: 2.4GHz 共 $($ap24.Count) 个 AP，5GHz 共 $($ap5.Count) 个 AP | IPv6 全局地址数: $($v6Addrs.Count)")
Write-Host ("    代理/TUN: 系统代理=$(if($proxyEnabled){'开启'}else{'关闭'}), 分流路由=$($tunRoutes.Count), 代理进程=$(if($proxyProcs.Count -gt 0){$proxyProcs -join ','}else{'无'})")

# ============================================================================
# STEP 2: Sequential Latency (30 pkts GW -> 30 pkts 1.1.1.1 -> 50ms Active Jitter -> Dual-Stack & MTU)
# ============================================================================
Start-Sleep -Seconds 1
Write-Host "`n[2/4] 顺序测试链路延迟（网关/外网各 30 包 + 50ms 高频激活态抖动 + 双栈 IPv6 黑洞 + MTU）..." -ForegroundColor Green

$pingCode = @"
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.NetworkInformation;
using System.Threading;

public class AuditPing {
    static double Pct(List<double> s, double p) {
        if (s.Count == 0) return -1;
        double idx = (p / 100.0) * (s.Count - 1);
        int lo = (int)Math.Floor(idx), hi = (int)Math.Ceiling(idx);
        return lo == hi ? s[lo] : s[lo] + (s[hi] - s[lo]) * (idx - lo);
    }

    public static double[] RunSeries(string host, int count, int intervalMs, int warmup) {
        var vals = new List<double>();
        int fails = 0;
        using (var p = new Ping()) {
            for (int w = 0; w < warmup; w++) { try { p.Send(host, 1500); } catch {} Thread.Sleep(intervalMs); }
            for (int i = 0; i < count; i++) {
                try {
                    var rep = p.Send(host, 1800);
                    if (rep.Status == IPStatus.Success) vals.Add(rep.RoundtripTime);
                    else fails++;
                } catch { fails++; }
                if (i + 1 < count) Thread.Sleep(intervalMs);
            }
        }
        if (vals.Count == 0) return new double[]{ 0, fails, -1, -1, -1, -1, -1, -1 };
        var s = vals.OrderBy(x => x).ToList();
        double jSum = 0;
        for (int i = 1; i < vals.Count; i++) jSum += Math.Abs(vals[i] - vals[i - 1]);
        double jitter = vals.Count > 1 ? jSum / (vals.Count - 1) : 0;
        return new double[]{ vals.Count, fails, s[0], Pct(s, 50), s.Average(), Pct(s, 95), s[s.Count - 1], jitter };
    }
}
"@
Add-Type -TypeDefinition $pingCode -Language CSharp -ErrorAction SilentlyContinue

$pktCount = if ($Mode -eq "quick") { 10 } else { 30 }
$gwRes = [AuditPing]::RunSeries($gwV4, $pktCount, 300, 0)
Write-Host ("    网关 ($gwV4, ${pktCount}包): 成功=$($gwRes[0]) 丢包=$($gwRes[1]) min=$([Math]::Round($gwRes[2],1))ms avg=$([Math]::Round($gwRes[4],1))ms max=$([Math]::Round($gwRes[6],1))ms")
Start-Sleep -Milliseconds 600

$wanRes = [AuditPing]::RunSeries("1.1.1.1", $pktCount, 300, 0)
Write-Host ("    外网 (1.1.1.1, ${pktCount}包): 成功=$($wanRes[0]) 丢包=$($wanRes[1]) min=$([Math]::Round($wanRes[2],1))ms p50=$([Math]::Round($wanRes[3],1))ms avg=$([Math]::Round($wanRes[4],1))ms max=$([Math]::Round($wanRes[6],1))ms")
Start-Sleep -Milliseconds 600

$actCount = if ($Mode -eq "quick") { 30 } else { 60 }
$actGw = [AuditPing]::RunSeries($gwV4, $actCount, 50, 3)
Start-Sleep -Milliseconds 500
$actWan = [AuditPing]::RunSeries("1.1.1.1", $actCount, 50, 3)
Write-Host ("    50ms 激活态 (${actCount}包): 网关 avg=$([Math]::Round($actGw[4],1))ms 抖动=$([Math]::Round($actGw[7],1))ms | 外网 p50=$([Math]::Round($actWan[3],1))ms avg=$([Math]::Round($actWan[4],1))ms 丢包=$($actWan[1])")

# Dual-stack IPv6 vs IPv4 Blackhole Check
Start-Sleep -Milliseconds 500
$v6Out = (curl.exe -6 -s -o NUL --connect-timeout 4 --max-time 6 -w "%{http_code}|%{time_namelookup}|%{time_total}" "https://speed.cloudflare.com/__down?bytes=1024" 2>$null)
Start-Sleep -Milliseconds 300
$v4Out = (curl.exe -4 -s -o NUL --connect-timeout 4 --max-time 6 -w "%{http_code}|%{time_namelookup}|%{time_total}" "https://speed.cloudflare.com/__down?bytes=1024" 2>$null)
$v6Parts = ($v6Out -split '\|')
$v4Parts = ($v4Out -split '\|')
$v6Ok = ($v6Parts.Count -ge 1 -and $v6Parts[0] -eq "200")
$v4Ok = ($v4Parts.Count -ge 1 -and $v4Parts[0] -eq "200")
$v6Blackhole = (($v6Addrs.Count -gt 0 -or -not [string]::IsNullOrWhiteSpace($gwV6)) -and (-not $v6Ok) -and $v4Ok)

# IPv4 Path MTU probe
$pathMtu = 0
foreach ($sz in @(1472, 1452, 1420, 1372, 1252)) {
    $pOut = ping -4 -f -l $sz -n 1 -w 1200 1.1.1.1 2>$null
    if ($LASTEXITCODE -eq 0) { $pathMtu = $sz + 28; break }
}
Write-Host ("    双栈核验: IPv4=$($v4Parts[0]) ($($v4Parts[2])s) | IPv6=$($v6Parts[0]) ($($v6Parts[2])s) | IPv6 黑洞=$(if($v6Blackhole){'【是!】'}else{'否'}) | Path MTU=$pathMtu")

$report.latency = [ordered]@{
    gw_ping     = [ordered]@{ ok = [int]$gwRes[0]; loss = [int]$gwRes[1]; min_ms = [Math]::Round($gwRes[2],1); p50_ms = [Math]::Round($gwRes[3],1); avg_ms = [Math]::Round($gwRes[4],1); p95_ms = [Math]::Round($gwRes[5],1); max_ms = [Math]::Round($gwRes[6],1) }
    wan_ping    = [ordered]@{ ok = [int]$wanRes[0]; loss = [int]$wanRes[1]; min_ms = [Math]::Round($wanRes[2],1); p50_ms = [Math]::Round($wanRes[3],1); avg_ms = [Math]::Round($wanRes[4],1); p95_ms = [Math]::Round($wanRes[5],1); max_ms = [Math]::Round($wanRes[6],1) }
    active_gw   = [ordered]@{ ok = [int]$actGw[0]; loss = [int]$actGw[1]; p50_ms = [Math]::Round($actGw[3],1); avg_ms = [Math]::Round($actGw[4],1); max_ms = [Math]::Round($actGw[6],1); jitter_ms = [Math]::Round($actGw[7],1) }
    active_wan  = [ordered]@{ ok = [int]$actWan[0]; loss = [int]$actWan[1]; min_ms = [Math]::Round($actWan[2],1); p50_ms = [Math]::Round($actWan[3],1); avg_ms = [Math]::Round($actWan[4],1); p95_ms = [Math]::Round($actWan[5],1); max_ms = [Math]::Round($actWan[6],1); jitter_ms = [Math]::Round($actWan[7],1) }
}
$report.dual_stack = [ordered]@{
    ipv4_http_code = if ($v4Parts.Count -ge 1) { $v4Parts[0] } else { "000" }
    ipv6_http_code = if ($v6Parts.Count -ge 1) { $v6Parts[0] } else { "000" }
    ipv6_blackhole = $v6Blackhole
    path_mtu_v4    = $pathMtu
}

# ============================================================================
# STEP 3: Raw UDP/53 Cache-Bypassing Sequential DNS Benchmark & Hijack Probe
# ============================================================================
Start-Sleep -Seconds 1
Write-Host "`n[3/4] 顺序对比各 DNS 解析速度（直发 UDP/53 绕过本机缓存 + 劫持检测）..." -ForegroundColor Green

$dnsCode = @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public class AuditDns {
    static Random rng = new Random();
    static byte[] Build(string domain, ushort qtype, ushort qclass) {
        ushort id = (ushort)rng.Next(1, 65535);
        var buf = new List<byte>{ (byte)(id >> 8), (byte)(id & 0xFF), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0 };
        foreach (var l in domain.TrimEnd('.').Split('.')) {
            byte[] b = Encoding.ASCII.GetBytes(l);
            buf.Add((byte)b.Length); buf.AddRange(b);
        }
        buf.Add(0);
        buf.Add((byte)(qtype >> 8)); buf.Add((byte)(qtype & 0xFF));
        buf.Add((byte)(qclass >> 8)); buf.Add((byte)(qclass & 0xFF));
        return buf.ToArray();
    }

    public static double QueryMs(string server, string domain, int timeoutMs, out int rcode) {
        rcode = -1;
        IPAddress ip;
        if (!IPAddress.TryParse(server, out ip)) return -1;
        byte[] pkt = Build(domain, 1, 1);
        using (var u = new UdpClient(ip.AddressFamily)) {
            u.Client.ReceiveTimeout = timeoutMs;
            u.Client.SendTimeout = timeoutMs;
            var sw = Stopwatch.StartNew();
            try {
                u.Send(pkt, pkt.Length, new IPEndPoint(ip, 53));
                IPEndPoint rem = new IPEndPoint(ip.AddressFamily == AddressFamily.InterNetwork ? IPAddress.Any : IPAddress.IPv6Any, 0);
                byte[] resp = u.Receive(ref rem);
                sw.Stop();
                if (resp.Length >= 4) rcode = resp[3] & 0x0F;
                return sw.Elapsed.TotalMilliseconds;
            } catch {
                return -1;
            }
        }
    }
}
"@
Add-Type -TypeDefinition $dnsCode -Language CSharp -ErrorAction SilentlyContinue

# Hijack checks
$rcDummy = -1
$hijackMs = [AuditDns]::QueryMs("192.0.2.1", "www.google.com", 1200, [ref]$rcDummy)
$transparentHijack = ($hijackMs -ge 0)
$nxDomain = "nxprobe" + (Get-Random -Minimum 100000 -Maximum 999999) + ".invalid"
$rcNx = -1
$null = [AuditDns]::QueryMs($gwV4, $nxDomain, 2000, [ref]$rcNx)
$nxHijack = ($rcNx -eq 0)

$dnsList = New-Object System.Collections.Generic.List[string]
foreach ($s in (@($gwV4) + $dnsV4 + $dnsV6 + @("1.1.1.1", "8.8.8.8"))) {
    if (-not [string]::IsNullOrWhiteSpace($s) -and -not $dnsList.Contains($s)) { $dnsList.Add($s) }
}
# Cap to max 6 unique resolvers to keep runtime brisk
$targetDns = @($dnsList | Select-Object -First 6)
$hotDomains = if ($Mode -eq "quick") { @("www.baidu.com", "www.cloudflare.com") } else { @("www.baidu.com", "www.taobao.com", "www.google.com", "www.cloudflare.com") }
$coldBases = if ($Mode -eq "quick") { @("baidu.com", "cloudflare.com") } else { @("baidu.com", "qq.com", "cloudflare.com", "google.com") }

$dnsResults = [ordered]@{}
foreach ($srv in $targetDns) {
    $hotSum = 0.0; $hotN = 0; $coldSum = 0.0; $coldN = 0; $fails = 0
    foreach ($d in $hotDomains) {
        $rc = -1
        $ms = [AuditDns]::QueryMs($srv, $d, 2000, [ref]$rc)
        if ($ms -ge 0) { $hotSum += $ms; $hotN++ } else { $fails++ }
        Start-Sleep -Milliseconds 100
    }
    foreach ($b in $coldBases) {
        $cd = "wb-" + (Get-Random -Minimum 100000 -Maximum 999999) + "." + $b
        $rc = -1
        $ms = [AuditDns]::QueryMs($srv, $cd, 2500, [ref]$rc)
        if ($ms -ge 0) { $coldSum += $ms; $coldN++ } else { $fails++ }
        Start-Sleep -Milliseconds 120
    }
    $totN = $hotN + $coldN
    $hotAvg = if ($hotN -gt 0) { [Math]::Round($hotSum / $hotN, 1) } else { -1 }
    $coldAvg = if ($coldN -gt 0) { [Math]::Round($coldSum / $coldN, 1) } else { -1 }
    $allAvg = if ($totN -gt 0) { [Math]::Round(($hotSum + $coldSum) / $totN, 1) } else { -1 }
    $dnsResults[$srv] = [ordered]@{ hot_avg_ms = $hotAvg; cold_avg_ms = $coldAvg; overall_avg_ms = $allAvg; fails = $fails }
    Write-Host ("    DNS {0,-24}: 热域={1,6}ms  冷查={2,6}ms  综合={3,6}ms  超时={4}" -f $srv, $hotAvg, $coldAvg, $allAvg, $fails)
}

$report.dns = [ordered]@{
    transparent_port53_hijack = $transparentHijack
    nxdomain_hijack           = $nxHijack
    resolvers                 = $dnsResults
}

# ============================================================================
# STEP 4: Sequential Throughput & Bufferbloat (Idle -> DL -> UL -> RRUL)
# ============================================================================
if (-not $SkipSpeedtest) {
    Start-Sleep -Seconds 1
    Write-Host "`n[4/4] 顺序测试吞吐量与响应度（空载 → 下行满载 → 上行满载 → RRUL 双向满载）..." -ForegroundColor Green

    $tpCode = @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Threading;
using System.Threading.Tasks;

public class AuditThroughput {
    static double Pct(List<double> s, double p) {
        if (s.Count == 0) return -1;
        double idx = (p / 100.0) * (s.Count - 1);
        int lo = (int)Math.Floor(idx), hi = (int)Math.Ceiling(idx);
        return lo == hi ? s[lo] : s[lo] + (s[hi] - s[lo]) * (idx - lo);
    }

    static double[] Stats(List<double> vals, int fails) {
        if (vals.Count == 0) return new double[]{ 0, fails, -1, -1, -1, -1, 0 };
        var s = vals.OrderBy(x => x).ToList();
        double avg = s.Average();
        return new double[]{ s.Count, fails, Pct(s, 50), avg, Pct(s, 95), s[s.Count - 1], avg > 0 ? 60000.0 / avg : 0 };
    }

    static async Task<Tuple<List<double>, int>> ProbeHttp(HttpClient c, CancellationToken ct) {
        var v = new List<double>(); int f = 0;
        while (!ct.IsCancellationRequested) {
            var sw = Stopwatch.StartNew();
            try {
                using (var r = await c.GetAsync("https://speed.cloudflare.com/__down?bytes=0", ct)) {
                    await r.Content.ReadAsByteArrayAsync();
                    sw.Stop(); v.Add(sw.Elapsed.TotalMilliseconds);
                }
            } catch (OperationCanceledException) { break; }
            catch { f++; }
            try { await Task.Delay(250, ct); } catch { break; }
        }
        return Tuple.Create(v, f);
    }

    static async Task<Tuple<List<double>, int>> ProbePing(string host, CancellationToken ct) {
        var v = new List<double>(); int f = 0;
        using (var p = new Ping()) {
            while (!ct.IsCancellationRequested) {
                try {
                    var rep = await p.SendPingAsync(host, 2000);
                    if (rep.Status == IPStatus.Success) v.Add(rep.RoundtripTime); else f++;
                } catch { f++; }
                try { await Task.Delay(250, ct); } catch { break; }
            }
        }
        return Tuple.Create(v, f);
    }

    public static Dictionary<string, object> RunAll(string gw, int durSec, bool runRrul) {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288;
        ServicePointManager.DefaultConnectionLimit = 32;
        var res = new Dictionary<string, object>();
        byte[] ulPayload = new byte[262144];
        new Random(42).NextBytes(ulPayload);

        using (var probe = new HttpClient())
        using (var dlClient = new HttpClient())
        using (var ulClient = new HttpClient()) {
            probe.Timeout = TimeSpan.FromSeconds(5);
            dlClient.Timeout = TimeSpan.FromSeconds(25);
            ulClient.Timeout = TimeSpan.FromSeconds(15);
            try { probe.GetStringAsync("https://speed.cloudflare.com/__down?bytes=0").GetAwaiter().GetResult(); } catch {}

            // 4A. Idle
            using (var cts = new CancellationTokenSource(5000)) {
                var th = ProbeHttp(probe, cts.Token);
                var tg = ProbePing(gw, cts.Token);
                var tw = ProbePing("1.1.1.1", cts.Token);
                Task.WaitAll(th, tg, tw);
                res["idle_http"] = Stats(th.Result.Item1, th.Result.Item2);
                res["idle_gw"]   = Stats(tg.Result.Item1, tg.Result.Item2);
                res["idle_wan"]  = Stats(tw.Result.Item1, tw.Result.Item2);
            }
            Thread.Sleep(1500);

            // 4B. Download
            long dlTotal = 0, dlSteady = 0;
            var dlPerSec = new List<double>();
            var sw = Stopwatch.StartNew();
            using (var cts = new CancellationTokenSource(durSec * 1000)) {
                var workers = new List<Task>();
                for (int w = 0; w < 6; w++) {
                    workers.Add(Task.Run(async () => {
                        byte[] buf = new byte[65536];
                        while (!cts.IsCancellationRequested) {
                            bool err = false;
                            try {
                                using (var r = await dlClient.GetAsync("https://speed.cloudflare.com/__down?bytes=80000000", HttpCompletionOption.ResponseHeadersRead, cts.Token))
                                using (var st = await r.Content.ReadAsStreamAsync()) {
                                    int n;
                                    while ((n = await st.ReadAsync(buf, 0, buf.Length, cts.Token)) > 0) {
                                        Interlocked.Add(ref dlTotal, n);
                                        if (sw.ElapsedMilliseconds >= 2000) Interlocked.Add(ref dlSteady, n);
                                    }
                                }
                            } catch (OperationCanceledException) { break; }
                            catch { err = true; }
                            if (err) { try { await Task.Delay(200, cts.Token); } catch { break; } }
                        }
                    }));
                }
                Thread.Sleep(1500);
                var samp = Task.Run(async () => {
                    long prev = Interlocked.Read(ref dlTotal);
                    while (!cts.IsCancellationRequested) {
                        try { await Task.Delay(1000, cts.Token); } catch { break; }
                        long cur = Interlocked.Read(ref dlTotal);
                        dlPerSec.Add((cur - prev) * 8.0 / 1000000.0);
                        prev = cur;
                    }
                });
                using (var ctsP = new CancellationTokenSource((durSec - 2) * 1000)) {
                    var th = ProbeHttp(probe, ctsP.Token);
                    var tg = ProbePing(gw, ctsP.Token);
                    var tw = ProbePing("1.1.1.1", ctsP.Token);
                    Task.WaitAll(th, tg, tw);
                    res["dl_http"] = Stats(th.Result.Item1, th.Result.Item2);
                    res["dl_gw"]   = Stats(tg.Result.Item1, tg.Result.Item2);
                    res["dl_wan"]  = Stats(tw.Result.Item1, tw.Result.Item2);
                }
                try { Task.WaitAll(workers.ToArray()); } catch {}
                try { samp.Wait(); } catch {}
                sw.Stop();
            }
            double dlSec = Math.Max(1.0, (sw.ElapsedMilliseconds - 2000) / 1000.0);
            res["dl_mbps_sustained"] = Math.Round((dlSteady * 8.0) / (dlSec * 1000000.0), 2);
            res["dl_mbps_peak"]      = Math.Round(dlPerSec.Count > 0 ? dlPerSec.Max() : 0, 2);

            Thread.Sleep(2000);

            // 4C. Upload
            long ulTotal = 0, ulSteady = 0;
            var ulPerSec = new List<double>();
            sw = Stopwatch.StartNew();
            using (var cts = new CancellationTokenSource(durSec * 1000)) {
                var workers = new List<Task>();
                for (int w = 0; w < 4; w++) {
                    workers.Add(Task.Run(async () => {
                        while (!cts.IsCancellationRequested) {
                            bool err = false;
                            try {
                                using (var c = new ByteArrayContent(ulPayload))
                                using (var r = await ulClient.PostAsync("https://speed.cloudflare.com/__up", c, cts.Token)) {
                                    await r.Content.ReadAsByteArrayAsync();
                                    if (r.IsSuccessStatusCode) {
                                        Interlocked.Add(ref ulTotal, ulPayload.Length);
                                        if (sw.ElapsedMilliseconds >= 2000) Interlocked.Add(ref ulSteady, ulPayload.Length);
                                    }
                                }
                            } catch (OperationCanceledException) { break; }
                            catch { err = true; }
                            if (err) { try { await Task.Delay(200, cts.Token); } catch { break; } }
                        }
                    }));
                }
                Thread.Sleep(1500);
                var samp = Task.Run(async () => {
                    long prev = Interlocked.Read(ref ulTotal);
                    while (!cts.IsCancellationRequested) {
                        try { await Task.Delay(1000, cts.Token); } catch { break; }
                        long cur = Interlocked.Read(ref ulTotal);
                        ulPerSec.Add((cur - prev) * 8.0 / 1000000.0);
                        prev = cur;
                    }
                });
                using (var ctsP = new CancellationTokenSource((durSec - 2) * 1000)) {
                    var th = ProbeHttp(probe, ctsP.Token);
                    var tg = ProbePing(gw, ctsP.Token);
                    var tw = ProbePing("1.1.1.1", ctsP.Token);
                    Task.WaitAll(th, tg, tw);
                    res["ul_http"] = Stats(th.Result.Item1, th.Result.Item2);
                    res["ul_gw"]   = Stats(tg.Result.Item1, tg.Result.Item2);
                    res["ul_wan"]  = Stats(tw.Result.Item1, tw.Result.Item2);
                }
                try { Task.WaitAll(workers.ToArray()); } catch {}
                try { samp.Wait(); } catch {}
                sw.Stop();
            }
            double ulSec = Math.Max(1.0, (sw.ElapsedMilliseconds - 2000) / 1000.0);
            res["ul_mbps_sustained"] = Math.Round((ulSteady * 8.0) / (ulSec * 1000000.0), 2);
            res["ul_mbps_peak"]      = Math.Round(ulPerSec.Count > 0 ? ulPerSec.Max() : 0, 2);

            // 4D. RRUL Bidirectional
            if (runRrul) {
                Thread.Sleep(2000);
                long rDl = 0, rUl = 0;
                sw = Stopwatch.StartNew();
                using (var cts = new CancellationTokenSource(12000)) {
                    var workers = new List<Task>();
                    for (int w = 0; w < 4; w++) {
                        workers.Add(Task.Run(async () => {
                            byte[] buf = new byte[65536];
                            while (!cts.IsCancellationRequested) {
                                bool err = false;
                                try {
                                    using (var r = await dlClient.GetAsync("https://speed.cloudflare.com/__down?bytes=80000000", HttpCompletionOption.ResponseHeadersRead, cts.Token))
                                    using (var st = await r.Content.ReadAsStreamAsync()) {
                                        int n;
                                        while ((n = await st.ReadAsync(buf, 0, buf.Length, cts.Token)) > 0)
                                            if (sw.ElapsedMilliseconds >= 2000) Interlocked.Add(ref rDl, n);
                                    }
                                } catch (OperationCanceledException) { break; }
                                catch { err = true; }
                                if (err) { try { await Task.Delay(200, cts.Token); } catch { break; } }
                            }
                        }));
                        workers.Add(Task.Run(async () => {
                            while (!cts.IsCancellationRequested) {
                                bool err = false;
                                try {
                                    using (var c = new ByteArrayContent(ulPayload))
                                    using (var r = await ulClient.PostAsync("https://speed.cloudflare.com/__up", c, cts.Token)) {
                                        await r.Content.ReadAsByteArrayAsync();
                                        if (r.IsSuccessStatusCode && sw.ElapsedMilliseconds >= 2000) Interlocked.Add(ref rUl, ulPayload.Length);
                                    }
                                } catch (OperationCanceledException) { break; }
                                catch { err = true; }
                                if (err) { try { await Task.Delay(200, cts.Token); } catch { break; } }
                            }
                        }));
                    }
                    Thread.Sleep(1500);
                    using (var ctsP = new CancellationTokenSource(9500)) {
                        var th = ProbeHttp(probe, ctsP.Token);
                        var tg = ProbePing(gw, ctsP.Token);
                        var tw = ProbePing("1.1.1.1", ctsP.Token);
                        Task.WaitAll(th, tg, tw);
                        res["rrul_http"] = Stats(th.Result.Item1, th.Result.Item2);
                        res["rrul_gw"]   = Stats(tg.Result.Item1, tg.Result.Item2);
                        res["rrul_wan"]  = Stats(tw.Result.Item1, tw.Result.Item2);
                    }
                    try { Task.WaitAll(workers.ToArray()); } catch {}
                    sw.Stop();
                }
                double rSec = Math.Max(1.0, (sw.ElapsedMilliseconds - 2000) / 1000.0);
                res["rrul_dl_mbps"] = Math.Round((rDl * 8.0) / (rSec * 1000000.0), 2);
                res["rrul_ul_mbps"] = Math.Round((rUl * 8.0) / (rSec * 1000000.0), 2);
            }
        }
        return res;
    }
}
"@
    Add-Type -TypeDefinition $tpCode -Language CSharp -ReferencedAssemblies System.Net.Http -ErrorAction SilentlyContinue
    $dur = if ($Mode -eq "quick") { 8 } else { 14 }
    $doRrul = (-not $SkipRrul) -and ($Mode -ne "quick")
    if ($v6Blackhole) {
        Write-Host "    [告警] 检测到当前存在 IPv6 黑洞，.NET 双栈测速可能超时，建议先在路由器重连拨号修复 IPv6 后重测！" -ForegroundColor Red
    }
    $tp = [AuditThroughput]::RunAll($gwV4, $dur, $doRrul)

    function Pack-Stat($arr) {
        if (-not $arr) { return $null }
        return [ordered]@{ n = [int]$arr[0]; fails = [int]$arr[1]; p50_ms = [Math]::Round($arr[2],1); avg_ms = [Math]::Round($arr[3],1); p95_ms = [Math]::Round($arr[4],1); max_ms = [Math]::Round($arr[5],1); rpm = [int][Math]::Round($arr[6]) }
    }

    $report.throughput = [ordered]@{
        idle_http          = Pack-Stat $tp["idle_http"]
        idle_gw            = Pack-Stat $tp["idle_gw"]
        idle_wan           = Pack-Stat $tp["idle_wan"]
        dl_mbps_sustained  = $tp["dl_mbps_sustained"]
        dl_mbps_peak       = $tp["dl_mbps_peak"]
        dl_http            = Pack-Stat $tp["dl_http"]
        dl_gw              = Pack-Stat $tp["dl_gw"]
        dl_wan             = Pack-Stat $tp["dl_wan"]
        ul_mbps_sustained  = $tp["ul_mbps_sustained"]
        ul_mbps_peak       = $tp["ul_mbps_peak"]
        ul_http            = Pack-Stat $tp["ul_http"]
        ul_gw              = Pack-Stat $tp["ul_gw"]
        ul_wan             = Pack-Stat $tp["ul_wan"]
    }
    if ($doRrul) {
        $report.throughput["rrul_dl_mbps"] = $tp["rrul_dl_mbps"]
        $report.throughput["rrul_ul_mbps"] = $tp["rrul_ul_mbps"]
        $report.throughput["rrul_http"]    = Pack-Stat $tp["rrul_http"]
        $report.throughput["rrul_gw"]      = Pack-Stat $tp["rrul_gw"]
        $report.throughput["rrul_wan"]     = Pack-Stat $tp["rrul_wan"]
    }

    Write-Host ("    空载 HTTP: avg=$($report.throughput.idle_http.avg_ms)ms (RPM=$($report.throughput.idle_http.rpm)) | WAN=$($report.throughput.idle_wan.avg_ms)ms")
    Write-Host ("    下行满载: 稳态=$($report.throughput.dl_mbps_sustained) Mbps (峰值=$($report.throughput.dl_mbps_peak)) | GW=$($report.throughput.dl_gw.avg_ms)ms | WAN=$($report.throughput.dl_wan.avg_ms)ms | HTTP RPM=$($report.throughput.dl_http.rpm)")
    Write-Host ("    上行满载: 稳态=$($report.throughput.ul_mbps_sustained) Mbps (峰值=$($report.throughput.ul_mbps_peak)) | GW=$($report.throughput.ul_gw.avg_ms)ms | WAN=$($report.throughput.ul_wan.avg_ms)ms | HTTP RPM=$($report.throughput.ul_http.rpm)")
    if ($doRrul) {
        Write-Host ("    RRUL双向: DL=$($report.throughput.rrul_dl_mbps) + UL=$($report.throughput.rrul_ul_mbps) Mbps | GW=$($report.throughput.rrul_gw.avg_ms)ms | WAN=$($report.throughput.rrul_wan.avg_ms)ms | HTTP RPM=$($report.throughput.rrul_http.rpm)")
    }
}

# Automated Bottleneck Ranking
$bn = New-Object System.Collections.Generic.List[string]
if ($v6Blackhole) { $bn.Add("P0: 检测到双栈 IPv6 黑洞（LAN 广播 IPv6 但外网 IPv6 不通），请重连路由器拨号或调整 IPv6 配置") }
if (-not $SkipSpeedtest -and $report.throughput.ul_wan -and $report.throughput.idle_wan) {
    $ulDelta = $report.throughput.ul_wan.avg_ms - $report.throughput.idle_wan.avg_ms
    if ($ulDelta -gt 120 -and $report.throughput.ul_gw.avg_ms -lt 15) {
        $bn.Add("P0: 严重上行 WAN Bufferbloat（上行满载外网暴涨 +$([Math]::Round($ulDelta,0))ms 而网关仅 $($report.throughput.ul_gw.avg_ms)ms，非 Wi-Fi 锅）")
    }
    $dlDelta = $report.throughput.dl_wan.avg_ms - $report.throughput.idle_wan.avg_ms
    if ($report.throughput.dl_gw.avg_ms -gt 30) {
        $bn.Add("P1: 高下行时 Wi-Fi 侧出现排队（满载网关 $($report.throughput.dl_gw.avg_ms)ms），可拉近距离、减少遮挡或改有线")
    } elseif ($dlDelta -gt 100) {
        $bn.Add("P1: 下行 WAN 侧存在明显缓冲膨胀（+$(([Math]::Round($dlDelta,0)))ms）")
    }
}
if ($transparentHijack -or $nxHijack) { $bn.Add("P1: 检测到本地或运营商 DNS 劫持行为") }
if ($proxyEnabled -or $tunRoutes.Count -gt 0) { $bn.Add("P2: 本机检测到活跃代理或 TUN，建议绕过物理网卡复测以区分代理节点与宽带真实瓶颈") }
if ($bn.Count -eq 0) { $bn.Add("整体链路健康，未发现严重单点瓶颈") }
$report.bottlenecks = @($bn)

$report | ConvertTo-Json -Depth 6 | Set-Content -Path $outJson -Encoding UTF8
Write-Host "`n==================================================================" -ForegroundColor Cyan
Write-Host "  诊断完成！原始基线已保存至: $outJson" -ForegroundColor Green
Write-Host "  自动瓶颈排序:" -ForegroundColor Yellow
foreach ($b in $report.bottlenecks) { Write-Host "    - $b" -ForegroundColor Yellow }
Write-Host "==================================================================" -ForegroundColor Cyan

# Auto-compare if requested or after mode with existing before baseline
if ([string]::IsNullOrWhiteSpace($CompareWith) -and $Mode -eq "after") {
    $autoBefore = Join-Path $OutputDir "baseline_before.json"
    if (Test-Path $autoBefore) { $CompareWith = $autoBefore }
}
if (-not [string]::IsNullOrWhiteSpace($CompareWith) -and (Test-Path $CompareWith)) {
    $cmpScript = Join-Path $PSScriptRoot "compare_baselines.py"
    $cmpOut = Join-Path $OutputDir "comparison_report.md"
    $pyCmd = if (Get-Command py -ErrorAction SilentlyContinue) { "py" } elseif (Get-Command python -ErrorAction SilentlyContinue) { "python" } else { "" }
    if ($pyCmd -and (Test-Path $cmpScript)) {
        Write-Host "`n正在生成改前 vs 改后对比报告..." -ForegroundColor Cyan
        if ($pyCmd -eq "py") { & py -3 $cmpScript $CompareWith $outJson --out $cmpOut }
        else { & python $cmpScript $CompareWith $outJson --out $cmpOut }
        Write-Host "对比报告已保存至: $cmpOut" -ForegroundColor Green
    }
}
