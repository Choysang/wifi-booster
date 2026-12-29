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

function Compute-ScoreV2($m, $domGap, [int]$pciFlips) {
    $is5G = ($m.Mode -match "5G")
    $bw = if ($null -ne $m.BandwidthMhz) { $m.BandwidthMhz } elseif ($is5G) { 40 } else { 20 }
    $score = 0.0
    # 1. Capacity (max 18)
    if ($is5G) {
        $cap = if ($bw -ge 80) { 16.0 } elseif ($bw -ge 40) { 13.0 } else { 10.0 }
        if ($m.Mode -match "SA") { $cap += 1.0 }
        $score += [Math]::Min(18.0, $cap)
    } else {
        $score += [Math]::Min(9.0, 4.0 + ($bw / 20.0) * 4.0)
    }
    # 2. RSRP (max 22)
    if ($null -ne $m.RSRP) { $score += [Math]::Max(0, [Math]::Min(22, (($m.RSRP + 112.0) / 40.0) * 22.0)) }
    # 3. SINR (max 28)
    if ($null -ne $m.SINR) { $score += [Math]::Max(0, [Math]::Min(28, ($m.SINR / 22.0) * 28.0)) }
    # 4. RSRQ (max 5)
    if ($null -ne $m.RSRQ) { $score += [Math]::Max(0, [Math]::Min(5, (($m.RSRQ + 18.0) / 12.0) * 5.0)) } else { $score += 3.0 }
    # 5. MIMO Rank (max 10)
    if ($null -ne $m.Rank) {
        if ($m.Rank -ge 4) { $score += 10 } elseif ($m.Rank -ge 2) { $score += 8 } elseif ($m.Rank -eq 1) { $score += 2.5 }
    } else { $score += 5 }
    # 6. BLER (max 7)
    if ($null -ne $m.BLER) { $score += [Math]::Max(0, [Math]::Min(7, (1.0 - $m.BLER / 10.0) * 7.0)) } else { $score += 4 }
    # 7. Dominance Gap (max 5)
    if ($null -ne $domGap) { $score += [Math]::Max(0, [Math]::Min(5.0, ($domGap / 12.0) * 5.0)) } else { $score += 5 }
    # 8. Stability (max 5)
    $score += [Math]::Max(0.0, 5.0 - ($pciFlips * 1.5))
    # Thermal penalty (>=82C)
    if ($null -ne $m.TemperatureC) {
        if ($m.TemperatureC -ge 85) { $score -= 6 } elseif ($m.TemperatureC -ge 82) { $score -= 3 }
    }
    return [int][Math]::Max(0, [Math]::Min(100, [Math]::Round($score)))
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
    if ($rtts.Count -gt 0) {
        $minR = ($rtts | Measure-Object -Minimum).Minimum
        $maxR = ($rtts | Measure-Object -Maximum).Maximum
        $avgR = [Math]::Round(($rtts | Measure-Object -Average).Average, 1)
        Write-Host ("    延迟 1.1.1.1 (8包): min=${minR}ms  avg=${avgR}ms  max=${maxR}ms  丢包=$loss") -ForegroundColor Cyan
    } else {
        Write-Host "    延迟 1.1.1.1: 全部超时" -ForegroundColor Red
    }
    $dlOut = curl.exe -4 -s -o NUL --max-time 4 -w "%{speed_download}" "https://speed.cloudflare.com/__down?bytes=25000000"
    $bps = 0.0
    if ([double]::TryParse($dlOut, [ref]$bps)) {
        $mbps = [Math]::Round(($bps * 8.0) / 1000000.0, 2)
        Write-Host ("    单线程瞬时下载 (CF 边缘, 4s): ${mbps} Mbps") -ForegroundColor Green
    }
    Write-Host ">>> 按任意键返回实时寻位仪表盘..." -ForegroundColor DarkGray
    $null = [Console]::ReadKey($true)
}

function Prompt-Password {
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  wifi-booster v2.0 5G/4G CPE 实时寻位仪 [适配器: $Provider | $RouterIp]" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "提示：请输入路由器后台密码（明文回显便于核对大小写，绝不写入磁盘）。" -ForegroundColor DarkGray
    return (Read-Host -Prompt "请输入 $RouterIp 管理员密码").Trim()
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

        $score = Compute-ScoreV2 $m $domGap $pciFlips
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
        Write-Host ("  wifi-booster v2.0 5G 寻位仪 [$nowStr] 运营商: $($m.Operator)  蜂鸣: " + $(if($beepEnabled){"开"}else{"关"})) -ForegroundColor Cyan
        Write-Host "==================================================================" -ForegroundColor Cyan

        if ($scoreWin.Count -lt 3 -and -not $Once) {
            Write-Host ("  [直出判定] 稳定采集中 ($($scoreWin.Count)/3)... 请保持机身不动 4 秒") -ForegroundColor Yellow
        } elseif ($smoothScore -ge ($bestScore - 2) -and $smoothScore -ge 74) {
            Write-Host ("  [直出判定] >>> 当前就是目前最佳点位! (5次均分 $smoothScore 分) <<<") -ForegroundColor Green
        } elseif (($bestScore - $smoothScore) -ge 8) {
            Write-Host ("  [直出判定] 比历史最高低 -$($bestScore - $smoothScore) 分，建议退回历史最佳位置!") -ForegroundColor Yellow
        } else {
            Write-Host ("  [直出判定] 当前均分 $smoothScore 分 (历史最高 $bestScore 分)，可继续靠窗/旋转 45 度对比") -ForegroundColor Cyan
        }

        $scoreColor = if ($score -ge 78) { "Green" } elseif ($score -ge 55) { "Yellow" } else { "Red" }
        $grade = if ($score -ge 82) { "极佳 (推荐定点!)" } elseif ($score -ge 68) { "良好" } elseif ($score -ge 50) { "一般" } else { "较差" }
        Write-Host ("  当前综合评分 :  {0,3} / 100   [{1}]   {2}" -f $score, (Draw-Bar $score 0 100 20), $grade) -ForegroundColor $scoreColor
        Write-Host ("  本次历史最高 :  $bestSummary  (@ $bestTime)") -ForegroundColor Magenta
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host ("  制式/频段带宽:  $($m.Mode)  |  Band $($m.Band) ($($m.Bandwidth))  |  主小区 PCI=$($m.PCI)  (30s跳变: ${pciFlips}次)")
        if ($null -ne $m.RSRP) { Write-Host ("  信号强度 RSRP:  {0,4} dBm   [{1}]   (目标: > -80 dBm)" -f $m.RSRP, (Draw-Bar ([double]$m.RSRP) -112 -72 20)) }
        if ($null -ne $m.SINR) {
            $sinrColor = if ($m.SINR -ge 15) { "Green" } elseif ($m.SINR -ge 10) { "Yellow" } else { "Red" }
            Write-Host ("  信噪比   SINR:  {0,4} dB    [{1}]   (最关键! 目标: >= 15 dB)" -f $m.SINR, (Draw-Bar ([double]$m.SINR) 0 25 20)) -ForegroundColor $sinrColor
        }
        $rankColor = if ($m.Rank -ge 2) { "Green" } else { "Yellow" }
        Write-Host ("  MIMO / 误块率:  Rank $($m.Rank)  |  BLER=$($m.BLER)%  |  DL_MCS=$($m.DlMcs) UL_MCS=$($m.UlMcs) CQI=$($m.CQI)") -ForegroundColor $rankColor
        $tColor = if ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 82) { "Red" } elseif ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 75) { "Yellow" } else { "Green" }
        $v6Text = if ($m.Ipv6Blackhole) { "IPv6黑洞!需重连" } elseif (-not [string]::IsNullOrWhiteSpace($m.WanV6)) { "IPv6正常" } else { "无IPv6" }
        Write-Host ("  温度/CPU/双栈:  温度=$($m.TemperatureC)°C  |  CPU=$($m.CpuPct)%  |  $v6Text  |  本机跳=$($m.CpeHopMs)ms") -ForegroundColor $tColor
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        if ($m.Ipv6Blackhole) { Write-Host "  [🚨 硬告警] 检测到 IPv6 黑洞 (WAN 仅 fe80::)，请进路由器断开重连一次移动网络！" -ForegroundColor Red }
        if ($null -ne $m.TemperatureC -and $m.TemperatureC -ge 75) { Write-Host "  [🔥 散热提醒] 当前机身温度 $($m.TemperatureC)°C 偏高，请避开窗台阳光直晒并垫高底部进风！" -ForegroundColor Yellow }
        if ($m.Neighbors.Count -gt 0) {
            Write-Host "  同频邻区干扰:" -ForegroundColor White
            foreach ($n in $m.Neighbors) {
                $gapStr = if ($null -ne $m.RSRP -and $null -ne $n.RSRP) { "差 " + ($m.RSRP - $n.RSRP) + " dB" } else { "" }
                $tag = if ($n.SameFreq) { "[同频竞争]" } else { "[异频]" }
                Write-Host ("    $tag PCI=$($n.PCI)  RSRP=$($n.RSRP) dBm ($gapStr)  RSRQ=$($n.RSRQ)  SINR=$($n.SINR)")
            }
            if ($null -ne $domGap) {
                $gapColor = if ($domGap -ge 10) { "Green" } elseif ($domGap -ge 7) { "Yellow" } else { "Red" }
                Write-Host ("  => 主邻区优势差: ${domGap} dB  (目标 >= 10 dB)") -ForegroundColor $gapColor
            }
        }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host " 按键: [P] 5秒快测  [B] 开关音频蜂鸣  [R] 清零最高分  [Q] 安全退出" -ForegroundColor White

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
