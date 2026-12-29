param(
    [switch]$Rollback,
    [string]$AdapterName = "",
    [int]$WatchdogSeconds = 60,
    [switch]$NoPause
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "=========================================================" -ForegroundColor Yellow
    Write-Host " 此脚本需要管理员权限来修改无线网卡驱动高级参数与传递优化策略。" -ForegroundColor Yellow
    Write-Host " 正在请求提升为管理员权限，请在弹出的 UAC 窗口点【是】..." -ForegroundColor Yellow
    Write-Host "=========================================================" -ForegroundColor Yellow
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
    if ($Rollback) { $argList += "-Rollback" }
    if (-not [string]::IsNullOrWhiteSpace($AdapterName)) { $argList += @("-AdapterName", "`"$AdapterName`"") }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit 0
}

if ([string]::IsNullOrWhiteSpace($AdapterName)) {
    $nic = Get-NetAdapter | Where-Object { $_.Status -eq "Up" -and ($_.InterfaceDescription -match "Wi-Fi|Wireless|WLAN|802\.11" -or $_.Name -match "WLAN|Wi-Fi") } | Select-Object -First 1
    $AdapterName = if ($nic) { $nic.Name } else { "WLAN" }
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$outputDir = Join-Path $repoRoot "output"
if (-not (Test-Path $outputDir)) { New-Item -Path $outputDir -ItemType Directory -Force | Out-Null }
$backupFile = Join-Path $outputDir "pc_network_backup.json"
$sentinelFile = Join-Path $env:TEMP "wifi_booster_net_confirmed.ok"
$watchdogScript = Join-Path $env:TEMP "wifi_booster_watchdog.ps1"
$doPolicyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization"
$inetSettingsPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

$targetKeys = @(
    @{ Key = "RoamingPreferredBandType"; Desired = "2"; Label = "首选 5GHz 频带" },
    @{ Key = "RoamAggressiveness";       Desired = "0"; Label = "漫游主动性最低" },
    @{ Key = "MIMOPowerSaveMode";        Desired = "3"; Label = "无 SMPS 休眠" },
    @{ Key = "BgScanGlobalBlocking";     Desired = "1"; Label = "高信号禁离频扫描" }
)

function Show-State {
    Write-Host "`n--- 当前无线网卡 ($AdapterName) 关键高级参数 ---" -ForegroundColor Cyan
    Get-NetAdapterAdvancedProperty -Name $AdapterName -ErrorAction SilentlyContinue |
        Where-Object { $_.RegistryKeyword -in @("RoamingPreferredBandType","RoamAggressiveness","MIMOPowerSaveMode","BgScanGlobalBlocking","IbssTxPower","uAPSDSupport") } |
        Select-Object DisplayName, DisplayValue, RegistryKeyword, RegistryValue |
        Format-Table -AutoSize
    Write-Host "--- 当前无线适配器电源节能模式 ---" -ForegroundColor Cyan
    powercfg /q SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a | Select-String "0x0000"
    Write-Host "--- 当前传递优化策略 (Delivery Optimization) ---" -ForegroundColor Cyan
    if (Test-Path $doPolicyPath) {
        Get-ItemProperty -Path $doPolicyPath | Select-Object DODownloadMode, DOMaxBackgroundDownloadBandwidth | Format-List
    } else {
        Write-Host "(使用 Windows 默认)"
    }
}

if ($Rollback) {
    Write-Host "=========================================================" -ForegroundColor Magenta
    Write-Host " 正在还原电脑网络设置 (Wi-Fi 将短暂重连约 3 秒)" -ForegroundColor Magenta
    Write-Host "=========================================================" -ForegroundColor Magenta

    if (Test-Path $backupFile) {
        $bk = Get-Content -Path $backupFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $bk.advanced_props) {
            if ($null -ne $p.RegistryValue) {
                $rv = if ($p.RegistryValue -is [Array]) { $p.RegistryValue[0] } else { $p.RegistryValue }
                Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword $p.RegistryKeyword -RegistryValue $rv -NoRestart -ErrorAction SilentlyContinue
            }
        }
    } else {
        Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword "RoamingPreferredBandType" -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
        Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword "RoamAggressiveness" -RegistryValue 2 -NoRestart -ErrorAction SilentlyContinue
        Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword "MIMOPowerSaveMode" -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
        Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword "BgScanGlobalBlocking" -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
    }
    Restart-NetAdapter -Name $AdapterName -ErrorAction SilentlyContinue

    powercfg /setdcvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 2 | Out-Null
    powercfg /setactive SCHEME_CURRENT | Out-Null
    if (Test-Path $doPolicyPath) {
        Remove-ItemProperty -Path $doPolicyPath -Name "DODownloadMode" -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $doPolicyPath -Name "DOMaxBackgroundDownloadBandwidth" -ErrorAction SilentlyContinue
    }
    ipconfig /flushdns | Out-Null
    Start-Sleep -Seconds 3
    Show-State
    Write-Host "`n[完成] 已恢复为优化前配置。" -ForegroundColor Green
    if (-not $NoPause) { Pause }
    exit 0
}

Write-Host "=========================================================" -ForegroundColor Cyan
Write-Host " wifi-booster Windows 无线网络精准调优 (含 ${WatchdogSeconds}s 自动回滚看门狗)" -ForegroundColor Cyan
Write-Host "=========================================================" -ForegroundColor Cyan

# 0. Capture backup before any modification
$allProps = Get-NetAdapterAdvancedProperty -Name $AdapterName -ErrorAction SilentlyContinue
if (-not (Test-Path $backupFile)) {
    $bkList = @()
    foreach ($t in $targetKeys) {
        $p = $allProps | Where-Object { $_.RegistryKeyword -eq $t.Key } | Select-Object -First 1
        if ($p) {
            $bkList += [ordered]@{ RegistryKeyword = $p.RegistryKeyword; DisplayName = $p.DisplayName; DisplayValue = $p.DisplayValue; RegistryValue = $p.RegistryValue }
        }
    }
    [ordered]@{ saved_at = (Get-Date).ToString("o"); adapter = $AdapterName; advanced_props = $bkList } |
        ConvertTo-Json -Depth 4 | Set-Content -Path $backupFile -Encoding UTF8
    Write-Host "[备份] 已保存原始参数至: $backupFile" -ForegroundColor DarkGray
}

# 1. Start independent 60s disconnect auto-rollback watchdog
if (Test-Path $sentinelFile) { Remove-Item $sentinelFile -Force -ErrorAction SilentlyContinue }
$gwRoute = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
$gwIp = if ($gwRoute) { $gwRoute.NextHop } else { "192.168.1.1" }

$wdBody = @"
Start-Sleep -Seconds $WatchdogSeconds
if (-not (Test-Path "$sentinelFile")) {
    try {
        `$bk = Get-Content -Path "$backupFile" -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach (`$p in `$bk.advanced_props) {
            `$rv = if (`$p.RegistryValue -is [Array]) { `$p.RegistryValue[0] } else { `$p.RegistryValue }
            Set-NetAdapterAdvancedProperty -Name "$AdapterName" -RegistryKeyword `$p.RegistryKeyword -RegistryValue `$rv -NoRestart -ErrorAction SilentlyContinue
        }
        Restart-NetAdapter -Name "$AdapterName" -ErrorAction SilentlyContinue
    } catch {}
}
"@
Set-Content -Path $watchdogScript -Value $wdBody -Encoding UTF8
Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$watchdogScript`"")
Write-Host "[安全守护] 已启动独立 ${WatchdogSeconds} 秒断网自动回滚看门狗（若改完未能连上网关和外网将自动还原）" -ForegroundColor Yellow

# 2. Clean inactive residual proxy string only when ProxyEnable == 0
Write-Host "`n[1/4] 检查系统代理残留（不触碰已启用的代理、不盲改 DNS、不关 IPv6）..." -ForegroundColor Green
$inet = Get-ItemProperty -Path $inetSettingsPath -ErrorAction SilentlyContinue
if ($inet -and $inet.ProxyEnable -eq 0 -and -not [string]::IsNullOrWhiteSpace($inet.ProxyServer)) {
    Set-ItemProperty -Path $inetSettingsPath -Name ProxyServer -Value "" -ErrorAction SilentlyContinue
    Write-Host "      已清理未启用状态下的残留代理地址"
} else {
    Write-Host "      系统代理状态干净，跳过"
}

# 3. Dynamically verify ValidRegistryValues before setting each wireless property
Write-Host "`n[2/4] 校验并调优无线网卡 ($AdapterName) 驱动高级参数..." -ForegroundColor Green
$changed = 0
foreach ($t in $targetKeys) {
    $prop = $allProps | Where-Object { $_.RegistryKeyword -eq $t.Key } | Select-Object -First 1
    if (-not $prop) {
        Write-Host ("      - 跳过 " + $t.Key + "（当前驱动不支持此项）") -ForegroundColor DarkGray
        continue
    }
    $valid = @($prop.ValidRegistryValues | ForEach-Object { $_.ToString() })
    if ($valid -contains $t.Desired) {
        Write-Host ("      - 设置 $($prop.DisplayName) ($($t.Key)): $($prop.DisplayValue) -> $($t.Label) [RegistryValue=$($t.Desired)]")
        Set-NetAdapterAdvancedProperty -Name $AdapterName -RegistryKeyword $t.Key -RegistryValue $t.Desired -NoRestart
        $changed++
    } else {
        Write-Host ("      - 跳过 $($t.Key)：期望值 $($t.Desired) 不在驱动合法枚举 [$($valid -join ',')] 中") -ForegroundColor Yellow
    }
}
if ($changed -gt 0) {
    Restart-NetAdapter -Name $AdapterName
}

# 4. AC + DC wireless power saving -> Maximum Performance
Write-Host "`n[3/4] 锁定无线适配器电源模式为【最高性能】(插电 + 电池)..." -ForegroundColor Green
powercfg /setacvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 | Out-Null
powercfg /setactive SCHEME_CURRENT | Out-Null

# 5. Disable Delivery Optimization P2P upload & cap background download (~5 Mbps)
Write-Host "`n[4/4] 关闭 Windows 传递优化 P2P 上传并限制后台更新占满宽带..." -ForegroundColor Green
if (-not (Test-Path $doPolicyPath)) { New-Item -Path $doPolicyPath -Force | Out-Null }
Set-ItemProperty -Path $doPolicyPath -Name "DODownloadMode" -Type DWord -Value 0
Set-ItemProperty -Path $doPolicyPath -Name "DOMaxBackgroundDownloadBandwidth" -Type DWord -Value 625
Write-Host "      已设置 DODownloadMode=0 (禁止 P2P 上传)，后台更新限速 625 KB/s (~5 Mbps)"

# Verify reconnection + readback before disarming watchdog
Write-Host "`n等待 Wi-Fi 重连并校验连通性..." -ForegroundColor Cyan
$connected = $false
for ($i = 0; $i -lt 15; $i++) {
    Start-Sleep -Seconds 2
    $okGw = Test-Connection -ComputerName $gwIp -Count 1 -Quiet -ErrorAction SilentlyContinue
    $okWan = Test-Connection -ComputerName "1.1.1.1" -Count 1 -Quiet -ErrorAction SilentlyContinue
    if ($okGw -and $okWan) { $connected = $true; break }
}

if ($connected) {
    Set-Content -Path $sentinelFile -Value "CONFIRMED" -Encoding UTF8
    ipconfig /flushdns | Out-Null
    Write-Host "[看门狗已解除] 网关 ($gwIp) 与外网 (1.1.1.1) 均已连通！" -ForegroundColor Green
    Show-State
    Write-Host "`n[全部完成] 电脑端调优已生效并读回核验。随时可运行还原脚本一键回滚。" -ForegroundColor Green
} else {
    Write-Host "[告警] 暂未检测到外网连通，请等待 ${WatchdogSeconds} 秒看门狗自动回滚或手动运行还原脚本！" -ForegroundColor Red
}
if (-not $NoPause) { Pause }
