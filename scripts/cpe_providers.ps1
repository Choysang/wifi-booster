# Multi-vendor 4G/5G CPE Provider Abstraction Layer
# - zlt   : Verified on real hardware (Tozed/ZLT X100M, /cgi-bin/http.cgi)
# - huawei: Extensible community template (unverified on live hardware; HiLink /api/device/signal)
# - zte   : Extensible community template (unverified on live hardware; /goform/goform_get_cmd_process)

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
        # Template for ZTE CPE (unverified on live hardware; login flow varies by firmware)
        return [PSCustomObject]@{ Provider = "zte"; RouterIp = $routerIp; SessionId = ""; Token = "" }
    }
    elseif ($provider -eq "huawei") {
        # Template for Huawei HiLink CPE (unverified on live hardware; requires SesInfo/TokInfo cookie)
        return [PSCustomObject]@{ Provider = "huawei"; RouterIp = $routerIp; SessionId = ""; Token = "" }
    }
    throw "不支持的 CPE 适配器类型: $provider (可选: zlt, zte, huawei)"
}

function Read-CpeMetrics($session) {
    if ($session.Provider -eq "zlt") {
        $net = Invoke-ZltCgi $session.RouterIp @{ cmd = 205; method = "GET"; sessionId = $session.SessionId; language = "cn" }
        if (-not $net.success) { throw "SESSION_EXPIRED" }
        $nb = Invoke-ZltCgi $session.RouterIp @{ cmd = 282; method = "GET"; sessionId = $session.SessionId; language = "cn" }

        $mode = $net.network_type_str
        $is5G = ($mode -match "5G") -or (-not [string]::IsNullOrWhiteSpace($net.RSRP_5G))
        $rawRsrp = if ($is5G) { $net.RSRP_5G } else { $net.RSRP }
        $rawRssi = if ($is5G) { $net.RSSI_5G } else { $net.RSSI }
        $rawSinr = if ($is5G) { $net.SINR_5G } else { $net.SINR }
        $rawRank = if ($is5G) { $net.rank_5g } else { $net.rank_4g }
        $rawBler = if ($is5G) { $net.bler_5g } else { $net.bler_4g }

        $freq = if ($is5G) { $net.FREQ_5G } else { $net.FREQ }
        $neighbors = @()
        if ($nb.success -and -not [string]::IsNullOrWhiteSpace($nb.nr_info)) {
            foreach ($entry in ($nb.nr_info -split ";")) {
                $parts = $entry -split ","
                if ($parts.Count -ge 3) {
                    $neighbors += [PSCustomObject]@{
                        Freq     = $parts[0].Trim()
                        PCI      = $parts[1].Trim()
                        RSRP     = Parse-CpeIntOrNull $parts[2]
                        SINR     = if ($parts.Count -ge 5) { $parts[4].Trim() } else { "-" }
                        SameFreq = ($parts[0].Trim() -eq $freq)
                    }
                }
            }
        }

        $bandVal = if ($is5G) { "n" + $net.currentband_5g } else { "B" + $net.currentband }
        $bwVal = if ($is5G) { $net.bandwidth_5g + " MHz" } else { $net.bandwidth + " MHz" }
        $pciVal = if ($is5G) { $net.PCI_5G } else { $net.PCI }
        $dlMcsVal = if ($is5G) { $net.dl_mcs_5g } else { $net.dl_mcs }
        $ulMcsVal = if ($is5G) { $net.ul_mcs_5g } else { $net.ul_mcs }
        $cqiVal = if ($is5G) { $net.CQI_5G } else { $net.CQI }

        return [PSCustomObject]@{
            Operator  = $net.network_operator
            Mode      = $mode
            Band      = $bandVal
            Bandwidth = $bwVal
            PCI       = $pciVal
            Freq      = $freq
            RSRP      = Parse-CpeIntOrNull $rawRsrp
            RSSI      = Parse-CpeIntOrNull $rawRssi
            SINR      = Parse-CpeIntOrNull $rawSinr
            Rank      = Parse-CpeIntOrNull $rawRank
            BLER      = Parse-CpeIntOrNull $rawBler
            DlMcs     = $dlMcsVal
            UlMcs     = $ulMcsVal
            CQI       = $cqiVal
            Neighbors = $neighbors
        }
    }
    elseif ($session.Provider -eq "zte") {
        $url = "http://$($session.RouterIp)/goform/goform_get_cmd_process?isTest=false&cmd=network_type,nr5g_pci,nr5g_action_band,Z5g_rsrp,Z5g_SINR,lte_rsrp,lte_snr,lte_pci&multi_data=1"
        $r = Invoke-RestMethod -Uri $url -Headers @{ Referer = "http://$($session.RouterIp)/index.html" } -TimeoutSec 5
        $is5G = -not [string]::IsNullOrWhiteSpace($r.Z5g_rsrp)
        $rawRsrp = if ($is5G) { $r.Z5g_rsrp } else { $r.lte_rsrp }
        $rawSinr = if ($is5G) { $r.Z5g_SINR } else { $r.lte_snr }
        return [PSCustomObject]@{
            Operator = "ZTE"; Mode = $r.network_type; Band = $r.nr5g_action_band; Bandwidth = "-"
            PCI = if ($is5G) { $r.nr5g_pci } else { $r.lte_pci }; Freq = "-"
            RSRP = Parse-CpeIntOrNull $rawRsrp; RSSI = $null; SINR = Parse-CpeIntOrNull $rawSinr
            Rank = $null; BLER = $null; DlMcs = "-"; UlMcs = "-"; CQI = "-"; Neighbors = @()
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
