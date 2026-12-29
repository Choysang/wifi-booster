# Multi-vendor 4G/5G CPE Provider Abstraction Layer (v2.3 - Full 18-Factor Telemetry)
# - zlt   : Verified on real hardware (Tozed/ZLT X100M, /cgi-bin/http.cgi)
# - zte   : Extensible community template (unverified on live hardware)
# - huawei: Extensible community template (unverified on live hardware)

function Get-Sha256HexLocal([string]$text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text))
    return -join ($bytes | ForEach-Object { $_.ToString("x2") })
}

function Parse-CpeIntOrNull($v) {
    if ($null -eq $v) { return $null }
    $s = ($v.ToString()).Trim() -replace '[^0-9\-]', ''
    $n = 0
    if ([int]::TryParse($s, [ref]$n)) { return $n }
    return $null
}

function Parse-LastCsvDouble($v) {
    if ($null -eq $v) { return $null }
    $parts = @($v.ToString().Trim() -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
    if ($parts.Count -eq 0) { return $null }
    $d = 0.0
    if ([double]::TryParse($parts[$parts.Count - 1], [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
        return $d
    }
    return $null
}

function Invoke-ZltCgi([string]$routerIp, $payload) {
    $json = $payload | ConvertTo-Json -Compress
    return Invoke-RestMethod -Uri "http://$routerIp/cgi-bin/http.cgi" -Method Post -Body $json -ContentType "application/json" -TimeoutSec 5
}

function Connect-CpeProvider([string]$provider, [string]$routerIp, [string]$username, [string]$password) {
    if ($provider -eq "zlt") {
        $tResp = Invoke-ZltCgi $routerIp @{ cmd = 232; method = "GET"; sessionId = "" }
        if (-not $tResp.success) { throw "无法连接 ZLT/Tozed 路由器 ($routerIp)，请确认已接入路由器网络。" }
        $sid = Get-Sha256HexLocal ([Guid]::NewGuid().ToString())
        $pwHash = Get-Sha256HexLocal ($tResp.token + $password)
        $lResp = Invoke-ZltCgi $routerIp @{ cmd = 100; method = "POST"; sessionId = $sid; username = $username; passwd = $pwHash; isAutoUpgrade = "0"; language = "cn" }
        if (-not $lResp.success -or -not $lResp.sessionId) {
            $remain = if ($lResp.login_times) { " (剩余尝试计数: $($lResp.login_times))" } else { "" }
            throw "登录未通过$remain，请核对后台密码大小写后重试。"
        }
        return [PSCustomObject]@{ Provider = "zlt"; RouterIp = $routerIp; SessionId = $lResp.sessionId; Token = $lResp.token }
    }
    elseif ($provider -eq "zte") {
        return [PSCustomObject]@{ Provider = "zte"; RouterIp = $routerIp; SessionId = ""; Token = "" }
    }
    elseif ($provider -eq "huawei") {
        return [PSCustomObject]@{ Provider = "huawei"; RouterIp = $routerIp; SessionId = ""; Token = "" }
    }
    throw "不支持的 CPE 适配器类型: $provider (可选: zlt, zte, huawei)"
}

function Read-CpeMetrics($session) {
    if ($session.Provider -eq "zlt") {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $net = Invoke-ZltCgi $session.RouterIp @{ cmd = 205; method = "GET"; sessionId = $session.SessionId; language = "cn" }
        $sw.Stop()
        if (-not $net.success) { throw "SESSION_EXPIRED" }

        $nb = Invoke-ZltCgi $session.RouterIp @{ cmd = 282; method = "GET"; sessionId = $session.SessionId; language = "cn" }
        $r133 = Invoke-ZltCgi $session.RouterIp @{ cmd = 133; method = "GET"; sessionId = $session.SessionId; language = "cn" }
        $cpuR = Invoke-ZltCgi $session.RouterIp @{ cmd = 1015; method = "GET"; sessionId = $session.SessionId; language = "cn" }
        $tmpR = Invoke-ZltCgi $session.RouterIp @{ cmd = 1016; method = "GET"; sessionId = $session.SessionId; language = "cn" }

        $mode = $net.network_type_str
        $is5G = ($mode -match "5G") -or (-not [string]::IsNullOrWhiteSpace($net.RSRP_5G))
        $rawRsrp = if ($is5G) { $net.RSRP_5G } else { $net.RSRP }
        $rawRssi = if ($is5G) { $net.RSSI_5G } else { $net.RSSI }
        $rawRsrq = if ($is5G) { $net.RSRQ_5G } else { $net.RSRQ }
        $rawSinr = if ($is5G) { $net.SINR_5G } else { $net.SINR }
        $rawRank = if ($is5G) { $net.rank_5g } else { $net.rank_4g }
        $rawBler = if ($is5G) { $net.bler_5g } else { $net.bler_4g }
        $rawBw = if ($is5G) { $net.bandwidth_5g } else { $net.bandwidth }

        $freq = if ($is5G) { $net.FREQ_5G } else { $net.FREQ }
        $neighbors = @()
        $nbStr = if ($is5G) { $nb.nr_info } else { $nb.lte_info }
        if ($nb.success -and -not [string]::IsNullOrWhiteSpace($nbStr)) {
            foreach ($entry in ($nbStr -split ";")) {
                $parts = $entry -split ","
                if ($parts.Count -ge 3) {
                    $neighbors += [PSCustomObject]@{
                        Freq     = $parts[0].Trim()
                        PCI      = $parts[1].Trim()
                        RSRP     = Parse-CpeIntOrNull $parts[2]
                        RSRQ     = if ($parts.Count -ge 4) { Parse-CpeIntOrNull $parts[3] } else { $null }
                        SINR     = if ($parts.Count -ge 5) { $parts[4].Trim() } else { "-" }
                        SameFreq = ($parts[0].Trim() -eq $freq)
                    }
                }
            }
        }

        $bandVal = if ($is5G) { "n" + $net.currentband_5g } else { "B" + $net.currentband }
        $bwNum = Parse-CpeIntOrNull $rawBw
        $bwVal = if ($null -ne $bwNum) { "$bwNum MHz" } else { "-" }
        $pciVal = if ($is5G) { $net.PCI_5G } else { $net.PCI }
        $dlMcsVal = if ($is5G) { $net.dl_mcs_5g } else { $net.dl_mcs }
        $ulMcsVal = if ($is5G) { $net.ul_mcs_5g } else { $net.ul_mcs }
        $cqiVal = if ($is5G) { $net.CQI_5G } else { $net.CQI }

        $wanV6 = if ($r133.success) { [string]$r133.wan_ipv6_ip } else { "" }
        $v6Dns = if ($r133.success) { [string]$r133.wan_ipv6_dns } else { "" }
        $v6Blackhole = (-not [string]::IsNullOrWhiteSpace($v6Dns)) -and ([string]::IsNullOrWhiteSpace($wanV6) -or $wanV6.ToLower().StartsWith("fe80:"))
        $tempC = if ($tmpR.success) { Parse-LastCsvDouble $tmpR.graph_temperature } else { $null }
        $cpuPct = if ($cpuR.success) { Parse-LastCsvDouble $cpuR.graph_usage_rate } else { $null }
        $caBwNum = Parse-CpeIntOrNull $net.ca_bandwidth
        if ($null -eq $caBwNum) { $caBwNum = 0 }
        $caStateStr = [string]$net.ca_state
        $caCombStr = [string]$net.CA_COMBINATION
        $caActive = ($caBwNum -gt 0) -or ((-not [string]::IsNullOrWhiteSpace($caStateStr)) -and $caStateStr.Trim() -notin @("0", "-")) -or (-not [string]::IsNullOrWhiteSpace($caCombStr))
        $ancRsrp = if ($is5G) { Parse-CpeIntOrNull $net.RSRP } else { $null }
        $ancSinr = if ($is5G) { Parse-CpeIntOrNull $net.SINR } else { $null }
        $isNsa = ($mode -match "NSA") -or ($is5G -and ($null -ne $ancRsrp))
        $enbVal = if ($is5G) { [string]$net.ENODEBID_5G } else { [string]$net.ENODEBID }
        $dialSec = Parse-CpeIntOrNull $net.dial_time

        $rsrqParsed = Parse-CpeIntOrNull $rawRsrq
        if ($null -ne $rsrqParsed -and ($rsrqParsed -gt 0 -or $rsrqParsed -lt -43)) { $rsrqParsed = $null }

        return [PSCustomObject]@{
            Operator       = $net.network_operator
            Mode           = $mode
            IsNsa          = $isNsa
            Band           = $bandVal
            Bandwidth      = $bwVal
            BandwidthMhz   = $bwNum
            CaActive       = $caActive
            CaBandwidthMhz = $caBwNum
            EnodebId       = $enbVal
            PCI            = $pciVal
            Freq           = $freq
            RSRP           = Parse-CpeIntOrNull $rawRsrp
            RSSI           = Parse-CpeIntOrNull $rawRssi
            RSRQ           = $rsrqParsed
            SINR           = Parse-CpeIntOrNull $rawSinr
            AnchorRSRP     = $ancRsrp
            AnchorSINR     = $ancSinr
            DialTimeSec    = $dialSec
            Rank          = Parse-CpeIntOrNull $rawRank
            BLER          = Parse-CpeIntOrNull $rawBler
            DlMcs         = $dlMcsVal
            UlMcs         = $ulMcsVal
            CQI           = $cqiVal
            TemperatureC  = $tempC
            CpuPct        = $cpuPct
            WanV6         = $wanV6
            Ipv6Blackhole = $v6Blackhole
            CpeHopMs      = [Math]::Round($sw.Elapsed.TotalMilliseconds, 1)
            Neighbors     = $neighbors
        }
    }
    elseif ($session.Provider -eq "zte") {
        $url = "http://$($session.RouterIp)/goform/goform_get_cmd_process?isTest=false&cmd=network_type,nr5g_pci,nr5g_action_band,Z5g_rsrp,Z5g_rsrq,Z5g_SINR,lte_rsrp,lte_rsrq,lte_snr,lte_pci&multi_data=1"
        $r = Invoke-RestMethod -Uri $url -Headers @{ Referer = "http://$($session.RouterIp)/index.html" } -TimeoutSec 5
        $is5G = -not [string]::IsNullOrWhiteSpace($r.Z5g_rsrp)
        $rawRsrp = if ($is5G) { $r.Z5g_rsrp } else { $r.lte_rsrp }
        $rawRsrq = if ($is5G) { $r.Z5g_rsrq } else { $r.lte_rsrq }
        $rawSinr = if ($is5G) { $r.Z5g_SINR } else { $r.lte_snr }
        $pciVal = if ($is5G) { $r.nr5g_pci } else { $r.lte_pci }
        $zAncRsrp = if ($is5G) { Parse-CpeIntOrNull $r.lte_rsrp } else { $null }
        $zAncSinr = if ($is5G) { Parse-CpeIntOrNull $r.lte_snr } else { $null }
        $zIsNsa = $is5G -and ($null -ne $zAncRsrp)
        return [PSCustomObject]@{
            Operator = "ZTE"; Mode = $r.network_type; IsNsa = $zIsNsa; Band = $r.nr5g_action_band; Bandwidth = "-"; BandwidthMhz = $null; CaActive = $false; CaBandwidthMhz = 0; EnodebId = ""
            PCI = $pciVal; Freq = "-"; RSRP = Parse-CpeIntOrNull $rawRsrp; RSSI = $null; RSRQ = Parse-CpeIntOrNull $rawRsrq
            SINR = Parse-CpeIntOrNull $rawSinr; AnchorRSRP = $zAncRsrp; AnchorSINR = $zAncSinr; DialTimeSec = $null; Rank = $null; BLER = $null; DlMcs = "-"; UlMcs = "-"; CQI = "-"
            TemperatureC = $null; CpuPct = $null; WanV6 = ""; Ipv6Blackhole = $false; CpeHopMs = $null; Neighbors = @()
        }
    }
    throw "当前适配器 ($($session.Provider)) 需要根据具体固件补齐会话认证逻辑。"
}

function Disconnect-CpeProvider($session) {
    if ($session -and $session.Provider -eq "zlt" -and $session.SessionId) {
        try {
            $null = Invoke-ZltCgi $session.RouterIp @{ cmd = 101; method = "POST"; sessionId = $session.SessionId; token = $session.Token; language = "cn" }
        } catch {}
    }
}
