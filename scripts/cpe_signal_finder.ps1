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

function Compute-Score($rsrp, $sinr, $rank, $bler, $domGap) {
    $score = 0.0
    if ($null -ne $rsrp) { $score += [Math]::Max(0, [Math]::Min(30, (($rsrp + 110.0) / 35.0) * 30.0)) }
    if ($null -ne $sinr) { $score += [Math]::Max(0, [Math]::Min(40, ($sinr / 22.0) * 40.0)) }
    if ($null -ne $rank) {
        if ($rank -ge 4) { $score += 15 }
        elseif ($rank -ge 2) { $score += 11 }
        elseif ($rank -eq 1) { $score += 4 }
    } else { $score += 7 }
    if ($null -ne $bler) { $score += [Math]::Max(0, 10.0 - $bler) } else { $score += 5 }
    if ($null -ne $domGap) { $score += [Math]::Max(0, [Math]::Min(5.0, ($domGap / 12.0) * 5.0)) } else { $score += 5 }
    return [int][Math]::Round($score)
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
    Write-Host "  wifi-booster 5G/4G CPE 实时寻位仪  [适配器: $Provider | $RouterIp]" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "提示：请输入路由器后台密码（直接明文显示便于核对大小写，绝不写入磁盘）。" -ForegroundColor DarkGray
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
        $score = Compute-Score $m.RSRP $m.SINR $m.Rank $m.BLER $domGap
        $nowStr = (Get-Date).ToString("HH:mm:ss")

        if ($score -gt $bestScore) {
            $bestScore = $score
            $bestTime = $nowStr
            $bestSummary = "评分 $score | $($m.Mode) $($m.Band) PCI=$($m.PCI) | RSRP=$($m.RSRP)dBm | SINR=$($m.SINR)dB | Rank=$($m.Rank) | BLER=$($m.BLER)%"
        }

        if ($beepEnabled) {
            $freqHz = [int][Math]::Max(350, [Math]::Min(1800, 350 + ($score * 14)))
            try { [Console]::Beep($freqHz, 80) } catch {}
        }

        if (-not $Once) { Clear-Host }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host ("  wifi-booster 5G 实时寻位仪  [$nowStr]  运营商: $($m.Operator)  蜂鸣: " + $(if($beepEnabled){"开"}else{"关"})) -ForegroundColor Cyan
        Write-Host "==================================================================" -ForegroundColor Cyan

        $scoreColor = if ($score -ge 75) { "Green" } elseif ($score -ge 55) { "Yellow" } else { "Red" }
        $grade = if ($score -ge 80) { "极佳 (推荐定点!)" } elseif ($score -ge 65) { "良好" } elseif ($score -ge 50) { "一般 (继续找窗边/旋转机身)" } else { "较差 (同频干扰强或遮挡严重)" }
        Write-Host ("  当前综合评分 :  {0,3} / 100   [{1}]   {2}" -f $score, (Draw-Bar $score 0 100 20), $grade) -ForegroundColor $scoreColor
        Write-Host ("  本次历史最高 :  $bestSummary  (@ $bestTime)") -ForegroundColor Magenta
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host ("  网络制式/频段:  $($m.Mode)  |  Band $($m.Band) ($($m.Bandwidth))  |  主小区 PCI=$($m.PCI)  (频点 $($m.Freq))")
        if ($null -ne $m.RSRP) {
            Write-Host ("  信号强度 RSRP:  {0,4} dBm   [{1}]   (目标: > -80 dBm)" -f $m.RSRP, (Draw-Bar ([double]$m.RSRP) -110 -70 20))
        }
        if ($null -ne $m.SINR) {
            $sinrColor = if ($m.SINR -ge 15) { "Green" } elseif ($m.SINR -ge 10) { "Yellow" } else { "Red" }
            Write-Host ("  信噪比   SINR:  {0,4} dB    [{1}]   (最关键! 目标: >= 15 dB)" -f $m.SINR, (Draw-Bar ([double]$m.SINR) 0 25 20)) -ForegroundColor $sinrColor
        }
        if ($null -ne $m.Rank) {
            $rankColor = if ($m.Rank -ge 2) { "Green" } else { "Yellow" }
            Write-Host ("  MIMO 流数Rank:  Rank $($m.Rank)     (Rank 2/4 物理流翻倍; Rank 1 说明信噪比或角度偏弱)") -ForegroundColor $rankColor
        }
        Write-Host ("  误块率   BLER:  $($m.BLER)%   |  DL_MCS=$($m.DlMcs)  UL_MCS=$($m.UlMcs)  CQI=$($m.CQI)  RSSI=$($m.RSSI) dBm")
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        if ($m.Neighbors.Count -gt 0) {
            Write-Host "  同频邻区干扰 (与主小区 PCI=$($m.PCI) 竞争同一频点):" -ForegroundColor White
            foreach ($n in $m.Neighbors) {
                $gapStr = if ($null -ne $m.RSRP -and $null -ne $n.RSRP) { "差 " + ($m.RSRP - $n.RSRP) + " dB" } else { "" }
                $tag = if ($n.SameFreq) { "[同频竞争]" } else { "[异频]" }
                Write-Host ("    $tag PCI=$($n.PCI)  RSRP=$($n.RSRP) dBm  ($gapStr)  SINR=$($n.SINR)")
            }
            if ($null -ne $domGap) {
                $gapColor = if ($domGap -ge 12) { "Green" } elseif ($domGap -ge 8) { "Yellow" } else { "Red" }
                Write-Host ("  => 主邻区优势差: ${domGap} dB  (目标 >= 10 dB)") -ForegroundColor $gapColor
            }
        } else {
            Write-Host "  同频邻区干扰: 暂无强干扰邻区" -ForegroundColor Green
        }
        Write-Host "------------------------------------------------------------------" -ForegroundColor DarkGray
        if ($null -ne $m.SINR -and $m.SINR -lt 10 -and ($null -ne $domGap -and $domGap -lt 9)) {
            Write-Host "  [走位建议] 同频邻区打架严重! 移到靠窗高处并每次顺时针转 45 度，利用墙体挡住背后干扰基站。" -ForegroundColor Yellow
        } elseif ($null -ne $m.RSRP -and $m.RSRP -lt -88) {
            Write-Host "  [走位建议] 高频穿墙衰减大! 尽量移到朝外窗边并远离金属防盗网/承重墙。" -ForegroundColor Yellow
        } elseif ($null -ne $m.Rank -and $m.Rank -lt 2) {
            Write-Host "  [走位建议] 微调机身角度 (30~90 度) 或垫高 30cm，争取触发 MIMO Rank 2。" -ForegroundColor Yellow
        } else {
            Write-Host "  [走位建议] 当前位置 5G 质量优秀! 按 [P] 键立刻原地 5 秒快测延迟与下载速度确认。" -ForegroundColor Green
        }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host " 操作按键: [P] 5秒快测   [B] 开关音频蜂鸣   [R] 清零最高分   [Q] 安全退出" -ForegroundColor White

        if ($Once) { break }

        $deadline = (Get-Date).AddSeconds($IntervalSec)
        while ((Get-Date) -lt $deadline) {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq "Q") { throw "USER_QUIT" }
                elseif ($key.Key -eq "R") { $bestScore = -1; $bestSummary = ""; break }
                elseif ($key.Key -eq "B") { $beepEnabled = -not $beepEnabled; break }
                elseif ($key.Key -eq "P") { Run-QuickSpotCheck; break }
            }
            Start-Sleep -Milliseconds 120
        }
    }
} catch {
    if ($_.Exception.Message -ne "USER_QUIT") {
        Write-Host "`n[异常] $($_.Exception.Message)" -ForegroundColor Red
    }
} finally {
    Disconnect-CpeProvider $session
    Write-Host "`n已安全退出路由器登录会话。" -ForegroundColor DarkGray
}
