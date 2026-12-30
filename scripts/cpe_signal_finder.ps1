param(
    [ValidateSet("zlt", "zte", "huawei")]
    [string]$Provider = "zlt",
    [string]$RouterIp = "192.168.8.1",
    [string]$Username = "admin",
    [string]$Password = "",
    [int]$IntervalSec = 2,
    [switch]$Beep,
    [switch]$Once
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "cpe_providers.ps1")

function Draw-Bar([double]$val, [double]$minVal, [double]$maxVal, [int]$width = 20) {
    $ratio = ($val - $minVal) / ($maxVal - $minVal)
    if ($ratio -lt 0) { $ratio = 0 }
    if ($ratio -gt 1) { $ratio = 1 }
    $filled = [int][Math]::Round($ratio * $width)
    return ("#" * $filled) + ("-" * ($width - $filled))
}

function Get-ShannonSinrEff($sinrDb) {
    if ($null -eq $sinrDb) { return 0.55 }
    $c = [Math]::Max(-8.0, [Math]::Min(26.0, [double]$sinrDb))
    $snrLin = [Math]::Pow(10.0, $c / 10.0)
    $se = [Math]::Min(7.406, [Math]::Log(1.0 + $snrLin) / [Math]::Log(2.0))
    $eff = [Math]::Pow($se / 7.406, 0.65)
    return [Math]::Max(0.05, [Math]::Min(1.0, $eff))
}

function Get-RsrpMarginNorm($rsrpDbm) {
    if ($null -eq $rsrpDbm) { return 0.5 }
    $x = [double]$rsrpDbm
    if ($x -le -115.0) { return 0.0 }
    if ($x -ge -70.0) { return 1.0 }
    if ($x -lt -95.0) { return 0.25 * (($x + 115.0) / 20.0) }
    if ($x -lt -78.0) { return 0.25 + 0.62 * (($x + 95.0) / 17.0) }
    return 0.87 + 0.13 * (($x + 78.0) / 8.0)
}

function Compute-ScoreV21($m, $domGap, [int]$pciFlips, [double]$sinrStd) {
    $is5G = ($m.Mode -match "5G")
    $isNsa = [bool]$m.IsNsa -or ($m.Mode -match "NSA")
    $bw = if ($null -ne $m.BandwidthMhz) { [double]$m.BandwidthMhz } elseif ($is5G) { 40.0 } else { 15.0 }
    $caBw = if ($null -ne $m.CaBandwidthMhz) { [double]$m.CaBandwidthMhz } else { 0.0 }
    $effBw = $bw + $(if ($caBw -gt 0) { $caBw } elseif ($m.CaActive) { 20.0 } else { 0.0 })
    if ($is5G) {
        $bwFactor = [Math]::Min(1.0, 0.48 + 0.52 * [Math]::Sqrt([Math]::Max(5.0, [Math]::Min(100.0, $effBw)) / 100.0))
        if (($m.Mode -match "SA") -and (-not $isNsa)) { $bwFactor = [Math]::Min(1.0, $bwFactor + 0.03) }
    } else {
        $bwFactor = [Math]::Min(0.66, 0.28 + 0.30 * [Math]::Sqrt([Math]::Max(5.0, [Math]::Min(60.0, $effBw)) / 20.0))
    }
    if ($m.CaActive -or $caBw -gt 0) { $bwFactor = [Math]::Min(1.0, $bwFactor + $(if ($is5G) { 0.08 } else { 0.06 })) }

    $sinrEff = Get-ShannonSinrEff $m.SINR
    $rankFactor = 0.85
    if ($null -ne $m.Rank) {
        if ($m.Rank -ge 4) { $rankFactor = 1.00 }
        elseif ($m.Rank -eq 2) { $rankFactor = 0.93 }
        elseif ($m.Rank -eq 1) { $rankFactor = 0.66 }
        else { $rankFactor = 0.35 }
    }
    $blerEff = if ($null -eq $m.BLER) { 0.96 } else { [Math]::Max(0.30, 1.0 - ([Math]::Max(0.0, [double]$m.BLER) / 100.0) * 2.2) }

    $capPts = 54.0 * $bwFactor * (0.18 + 0.82 * $sinrEff) * $rankFactor * $blerEff
    $rsrpPts = 22.0 * (Get-RsrpMarginNorm $m.RSRP)
    $rsrqPts = if ($null -eq $m.RSRQ) { 3.8 } else { [Math]::Max(0.0, [Math]::Min(6.0, (([double]$m.RSRQ + 18.0) / 11.0) * 6.0)) }
    $domPts = if ($null -eq $domGap) { 6.5 } else { [Math]::Max(0.0, [Math]::Min(8.0, (([double]$domGap + 2.0) / 14.0) * 8.0)) }
    $stabPts = [Math]::Max(0.0, 10.0 - [Math]::Min(6.0, $pciFlips * 2.5) - [Math]::Min(4.0, [Math]::Max(0.0, $sinrStd - 1.2) * 0.9))

    $rawScore = $capPts + $rsrpPts + $rsrqPts + $domPts + $stabPts
    $thermalPen = 0.0
    if ($null -ne $m.TemperatureC) {
        if ($m.TemperatureC -ge 85) { $thermalPen = 10.0 }
        elseif ($m.TemperatureC -ge 82) { $thermalPen = 6.0 }
        elseif ($m.TemperatureC -ge 78) { $thermalPen = 2.0 }
    }
    $afterThermal = $rawScore - $thermalPen

    $capLimit = 100.0
    $capReasons = @()
    if ($m.Ipv6Blackhole) { $capLimit = [Math]::Min($capLimit, 54.0); $capReasons += "IPv6黑洞(<=54)" }
    if ($null -ne $m.BLER -and $m.BLER -ge 10) { $capLimit = [Math]::Min($capLimit, 48.0); $capReasons += "高误块BLER=$($m.BLER)%(<=48)" }
    if ($null -ne $m.SINR -and $m.SINR -le 0) { $capLimit = [Math]::Min($capLimit, 42.0); $capReasons += "低信噪比SINR=$($m.SINR)dB(<=42)" }
    if ($null -ne $m.RSRP -and $m.RSRP -le -108) { $capLimit = [Math]::Min($capLimit, 40.0); $capReasons += "极弱信号RSRP=$($m.RSRP)dBm(<=40)" }
    if ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 85) { $capLimit = [Math]::Min($capLimit, 65.0); $capReasons += "严重过热$($m.TemperatureC)C(<=65)" }
    if ($isNsa -and (($null -ne $m.AnchorRSRP -and $m.AnchorRSRP -le -105) -or ($null -ne $m.AnchorSINR -and $m.AnchorSINR -le 0))) {
        $capLimit = [Math]::Min($capLimit, 58.0); $capReasons += "NSA 4G锚点过弱(<=58)"
    }
    $stopLoss = ($null -ne $m.RSRP -and $m.RSRP -le -100) -or ($null -ne $m.SINR -and $m.SINR -le 3 -and $null -ne $m.RSRP -and $m.RSRP -le -95)

    $finalScore = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round([Math]::Min($afterThermal, $capLimit))))
    return [PSCustomObject]@{
        Score      = $finalScore
        CapPts     = [Math]::Round($capPts, 1)
        RsrpPts    = [Math]::Round($rsrpPts, 1)
        Capped     = ($capLimit -lt 100.0)
        CapReasons = $capReasons
        StopLoss   = $stopLoss
    }
}

function Run-QuickSpotCheck {
    Write-Host "`n>>> 正在当前位置执行 5 秒快速微测 (8包 Ping 1.1.1.1 + Cloudflare 4秒瞬时下载)..." -ForegroundColor Yellow
    $p = New-Object System.Net.NetworkInformation.Ping
    $rtts = @(); $loss = 0
    for ($i = 0; $i -lt 8; $i++) {
        try {
            $rep = $p.Send("1.1.1.1", 1500)
            if ($rep.Status -eq "Success") { $rtts += [int]$rep.RoundtripTime } else { $loss++ }
        } catch { $loss++ }
        Start-Sleep -Milliseconds 150
    }
    $p.Dispose()
    $avgR = $null
    $jitter = 0.0
    if ($rtts.Count -gt 0) {
        $minR = ($rtts | Measure-Object -Minimum).Minimum
        $maxR = ($rtts | Measure-Object -Maximum).Maximum
        $avgR = [Math]::Round(($rtts | Measure-Object -Average).Average, 1)
        if ($rtts.Count -gt 1) {
            $diffs = 0.0
            for ($k = 1; $k -lt $rtts.Count; $k++) { $diffs += [Math]::Abs($rtts[$k] - $rtts[$k - 1]) }
            $jitter = [Math]::Round($diffs / ($rtts.Count - 1), 1)
        }
        Write-Host ("    延迟 1.1.1.1 (8包): min=${minR}ms  avg=${avgR}ms  max=${maxR}ms  抖动=${jitter}ms  丢包=$loss") -ForegroundColor Cyan
    } else {
        Write-Host "    延迟 1.1.1.1: 全部超时" -ForegroundColor Red
    }
    $dlOut = curl.exe -4 -s -o NUL --max-time 4 -w "%{speed_download}" "https://speed.cloudflare.com/__down?bytes=25000000"
    $bps = 0.0
    $mbps = $null
    if ([double]::TryParse($dlOut, [ref]$bps)) {
        $mbps = [Math]::Round(($bps * 8.0) / 1000000.0, 2)
        Write-Host ("    单线程瞬时下载 (CF 边缘, 4s): ${mbps} Mbps") -ForegroundColor Green
    }
    $spPts = if ($null -ne $mbps -and $mbps -gt 0) { [Math]::Min(55.0, 55.0 * ([Math]::Log10(1.0 + $mbps) / [Math]::Log10(161.0))) } else { 0.0 }
    $latPts = if ($null -ne $avgR) { [Math]::Max(0.0, [Math]::Min(30.0, 30.0 * (1.0 - [Math]::Max(0.0, $avgR - 22.0) / 160.0))) } else { 15.0 }
    $stabPts = [Math]::Max(0.0, 15.0 - [Math]::Min(8.0, [Math]::Max(0.0, $jitter - 8.0) * 0.25) - [Math]::Min(15.0, $loss * 5.0))
    $qoeScore = [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($spPts + $latPts + $stabPts)))
    Write-Host ("    => 5秒实测体感分 (Real QoE): $qoeScore / 100") -ForegroundColor Magenta
    Write-Host ">>> 按任意键返回实时寻位仪表盘..." -ForegroundColor DarkGray
    $null = [Console]::ReadKey($true)
}

function Prompt-Password {
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  wifi-booster v2.4 5G/4G CPE Live Signal Finder [Provider: $Provider | $RouterIp]" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "Tip: Enter your router admin password (shown for case check, kept strictly in RAM)." -ForegroundColor DarkGray
    return (Read-Host -Prompt "Enter $RouterIp admin password").Trim()
}

$session = $null
while ($null -eq $session) {
    if ([string]::IsNullOrWhiteSpace($Password) -and $Provider -eq "zlt") {
        $Password = Prompt-Password
    }
    try {
        $session = Connect-CpeProvider -provider $Provider -routerIp $RouterIp -username $Username -password $Password
    } catch {
        Write-Host "`n[登录未通过] $($_.Exception.Message)" -ForegroundColor Red
        if ($Once) { exit 1 }
        $Password = ""
        Write-Host "请重新输入（或按 Ctrl+C 退出）：`n" -ForegroundColor Yellow
    }
}

$beepEnabled = [bool]$Beep
$bestScore = -1
$bestSummary = ""
$bestTime = ""
$scoreWin = New-Object System.Collections.Generic.List[int]
$pciWin = New-Object System.Collections.Generic.List[object]
$sinrWin = New-Object System.Collections.Generic.List[double]

try {
    while ($true) {
        try {
            $m = Read-CpeMetrics $session
        } catch {
            if ($_.Exception.Message -eq "SESSION_EXPIRED") {
                $session = Connect-CpeProvider -provider $Provider -routerIp $RouterIp -username $Username -password $Password
                $m = Read-CpeMetrics $session
            } else { throw }
        }

        $strongestCoRsrp = $null
        foreach ($n in $m.Neighbors) {
            if ($n.SameFreq -and ($null -ne $n.RSRP)) {
                if ($null -eq $strongestCoRsrp -or $n.RSRP -gt $strongestCoRsrp) { $strongestCoRsrp = $n.RSRP }
            }
        }
        $domGap = if (($null -ne $m.RSRP) -and ($null -ne $strongestCoRsrp)) { $m.RSRP - $strongestCoRsrp } else { $null }

        $nowDt = Get-Date
        if (-not [string]::IsNullOrWhiteSpace($m.PCI)) { $pciWin.Add([PSCustomObject]@{ T = $nowDt; P = $m.PCI }) }
        while ($pciWin.Count -gt 0 -and ($nowDt - $pciWin[0].T).TotalSeconds -gt 30) { $pciWin.RemoveAt(0) }
        $pciFlips = 0
        for ($i = 1; $i -lt $pciWin.Count; $i++) { if ($pciWin[$i].P -ne $pciWin[$i - 1].P) { $pciFlips++ } }

        if ($null -ne $m.SINR) {
            $sinrWin.Add([double]$m.SINR)
            while ($sinrWin.Count -gt 15) { $sinrWin.RemoveAt(0) }
        }
        $sinrStd = 0.0
        if ($sinrWin.Count -ge 3) {
            $sAvg = ($sinrWin | Measure-Object -Average).Average
            $sumSq = 0.0
            foreach ($sv in $sinrWin) { $sumSq += [Math]::Pow($sv - $sAvg, 2) }
            $sinrStd = [Math]::Round([Math]::Sqrt($sumSq / $sinrWin.Count), 2)
        }

        $eval = Compute-ScoreV21 $m $domGap $pciFlips $sinrStd
        $score = $eval.Score
        $scoreWin.Add($score)
        while ($scoreWin.Count -gt 5) { $scoreWin.RemoveAt(0) }
        $smoothScore = [int][Math]::Round(($scoreWin | Measure-Object -Average).Average)

        $nowStr = $nowDt.ToString("HH:mm:ss")
        if ($smoothScore -gt $bestScore) {
            $bestScore = $smoothScore
            $bestTime = $nowStr
            $bestSummary = "均分 $smoothScore | $($m.Mode) $($m.Band) ($($m.Bandwidth)) PCI=$($m.PCI) | RSRP=$($m.RSRP) | SINR=$($m.SINR) | Rank=$($m.Rank) | 温度=$($m.TemperatureC)C"
        }

        if ($beepEnabled) {
            $freqHz = [int][Math]::Max(350, [Math]::Min(1800, 350 + ($score * 14)))
            try { [Console]::Beep($freqHz, 80) } catch {}
        }

        if (-not $Once) { Clear-Host }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host ("  wifi-booster v2.4 5G Finder [$nowStr] Carrier: $($m.Operator)  Beep: " + $(if($beepEnabled){"ON"}else{"OFF"})) -ForegroundColor Cyan
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host "  [Guide] 1) Upright near window (>=15cm from metal) & step back 1.5m -> 2) Spin 45deg + shift 5cm -> 3) Press [P] Speed Check" -ForegroundColor DarkGray

        if ($scoreWin.Count -lt 3 -and -not $Once) {
            Write-Host ("  [Verdict] Stabilizing ($($scoreWin.Count)/3)... hold router still for 4s") -ForegroundColor Yellow
        } elseif ($eval.Capped) {
            Write-Host ("  [Verdict] HARD CAP ACTIVE: " + ($eval.CapReasons -join ", ") + " (Score $smoothScore)") -ForegroundColor Red
        } elseif ($smoothScore -ge ($bestScore - 2) -and $smoothScore -ge 74) {
            Write-Host ("  [Verdict] >>> BEST SPOT SO FAR! (5-sample avg $smoothScore / 100) <<<") -ForegroundColor Green
        } elseif (($bestScore - $smoothScore) -ge 8) {
            Write-Host ("  [Verdict] WORSE (-$($bestScore - $smoothScore) pts) — move back to your best spot!") -ForegroundColor Yellow
        } else {
            Write-Host ("  [Verdict] Current avg $smoothScore / 100 (Best: $bestScore) — try window or rotate 45deg") -ForegroundColor Cyan
        }

        $scoreColor = if ($score -ge 80) { "Green" } elseif ($score -ge 68) { "Cyan" } elseif ($score -ge 52) { "Yellow" } else { "Red" }
        $grade = if ($score -ge 80) { "Excellent (Silky 4K/Calls/Gaming)" } elseif ($score -ge 68) { "Good (Smooth daily use)" } elseif ($score -ge 52) { "Fair (Uploads/calls may stutter)" } else { "Weak (Move near window or fix alerts)" }
        Write-Host ("  Live FWA Score :  {0,3} / 100   [{1}]   {2}" -f $score, (Draw-Bar $score 0 100 20), $grade) -ForegroundColor $scoreColor
        Write-Host ("  Session Best   :  $bestSummary  (@ $bestTime)") -ForegroundColor Magenta
        Write-Host ("  v2.4 Breakdown :  EffCapacity=$($eval.CapPts)/54  UplinkRSRP=$($eval.RsrpPts)/22  SINR_Std=+-${sinrStd}dB") -ForegroundColor DarkGray
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host ("  Carrier/Tower  :  $($m.Mode)  |  Band $($m.Band) ($($m.Bandwidth))  |  gNB=$($m.EnodebId) PCI=$($m.PCI) (30s flips: $pciFlips)")
        if ($m.IsNsa) { Write-Host ("  NSA 4G Anchor  :  RSRP=$($m.AnchorRSRP) dBm  |  SINR=$($m.AnchorSINR) dB") -ForegroundColor Yellow }
        if ($null -ne $m.RSRP) { Write-Host ("  Signal RSRP    :  {0,4} dBm   [{1}]   (Aim: > -80 dBm)" -f $m.RSRP, (Draw-Bar ([double]$m.RSRP) -112 -72 20)) }
        if ($null -ne $m.SINR) {
            $sinrColor = if ($m.SINR -ge 15) { "Green" } elseif ($m.SINR -ge 10) { "Yellow" } else { "Red" }
            Write-Host ("  Quality SINR   :  {0,4} dB    [{1}]   (#1 Driver! Aim: >= 15 dB)" -f $m.SINR, (Draw-Bar ([double]$m.SINR) 0 25 20)) -ForegroundColor $sinrColor
        }
        $rankColor = if ($m.Rank -ge 2) { "Green" } else { "Yellow" }
        Write-Host ("  MIMO / BLER    :  Rank $($m.Rank)  |  BLER=$($m.BLER)%  |  DL_MCS=$($m.DlMcs) UL_MCS=$($m.UlMcs) CQI=$($m.CQI)") -ForegroundColor $rankColor
        $tColor = if ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 82) { "Red" } elseif ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 75) { "Yellow" } else { "Green" }
        $v6Text = if ($m.Ipv6Blackhole) { "IPv6 BLACKHOLE!" } elseif (-not [string]::IsNullOrWhiteSpace($m.WanV6)) { "IPv6 OK" } else { "No IPv6" }
        Write-Host ("  Temp/CPU/Stack :  Temp=$($m.TemperatureC)C  |  CPU=$($m.CpuPct)%  |  $v6Text  |  Hop=$($m.CpeHopMs)ms") -ForegroundColor $tColor
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        if ($m.Ipv6Blackhole) { Write-Host "  [ALERT] IPv6 Blackhole (WAN fe80:: only) — reconnect mobile data in router admin!" -ForegroundColor Red }
        if ($eval.StopLoss) { Write-Host "  [STOP-LOSS] Near indoor physical limit — if all open windows stay weak, use external 4x4 antenna / outdoor CPE!" -ForegroundColor Red }
        if ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 75) { Write-Host "  [HEAT] Modem running warm ($($m.TemperatureC)C) — shade from direct sun & raise base for airflow!" -ForegroundColor Yellow }
        if ($m.Neighbors.Count -gt 0) {
            Write-Host "  Co-channel Neighbor Towers:" -ForegroundColor White
            foreach ($n in $m.Neighbors) {
                $gapStr = if ($null -ne $m.RSRP -and $null -ne $n.RSRP) { "gap " + ($m.RSRP - $n.RSRP) + " dB" } else { "" }
                $tag = if ($n.SameFreq) { "[Co-Ch]" } else { "[Inter]" }
                Write-Host ("    $tag PCI=$($n.PCI)  RSRP=$($n.RSRP) dBm ($gapStr)  RSRQ=$($n.RSRQ)  SINR=$($n.SINR)")
            }
            if ($null -ne $domGap) {
                $gapColor = if ($domGap -ge 10) { "Green" } elseif ($domGap -ge 7) { "Yellow" } else { "Red" }
                Write-Host ("  => Serving-vs-Rival Gap: ${domGap} dB  (Aim >= 10 dB)") -ForegroundColor $gapColor
            }
        }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host " Keys: [P] Quick DL+Ping Check  [B] Toggle Beep  [R] Reset Best  [Q] Quit" -ForegroundColor White

        if ($Once) { break }

        $deadline = (Get-Date).AddSeconds($IntervalSec)
        while ((Get-Date) -lt $deadline) {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq "Q") { throw "USER_QUIT" }
                elseif ($key.Key -eq "R") { $bestScore = -1; $bestSummary = ""; $scoreWin.Clear(); break }
                elseif ($key.Key -eq "B") { $beepEnabled = -not $beepEnabled; break }
                elseif ($key.Key -eq "P") { Run-QuickSpotCheck; break }
            }
            Start-Sleep -Milliseconds 120
        }
    }
} catch {
    if ($_.Exception.Message -ne "USER_QUIT") { Write-Host "`n[异常] $($_.Exception.Message)" -ForegroundColor Red }
} finally {
    Disconnect-CpeProvider $session
    Write-Host "`n已安全退出路由器登录会话。" -ForegroundColor DarkGray
}
