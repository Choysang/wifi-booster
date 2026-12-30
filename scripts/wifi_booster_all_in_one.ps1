param(
    [switch]$AutoAll,
    [switch]$SkipCpe,
    [switch]$FinderOnly,
    [switch]$Rollback,
    [switch]$Quick,
    [switch]$NoElevate,
    [switch]$ElevatedAttempted,
    [switch]$NoBrowser,
    [switch]$DryRun,
    [ValidateSet("en", "zh")]
    [string]$Lang = "en"
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptsDir = $PSScriptRoot
$outputDir = Join-Path $repoRoot "output"
if (-not (Test-Path $outputDir)) { New-Item -Path $outputDir -ItemType Directory -Force | Out-Null }

function Test-IsAdmin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Find-PythonCmd {
    if (Get-Command py -ErrorAction SilentlyContinue) { return @{ Exe = "py"; Prefix = @("-3") } }
    if (Get-Command python3 -ErrorAction SilentlyContinue) { return @{ Exe = "python3"; Prefix = @() } }
    if (Get-Command python -ErrorAction SilentlyContinue) { return @{ Exe = "python"; Prefix = @() } }
    return $null
}

function Get-DefaultGatewayIp {
    $r = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
    if ($r -and $r.NextHop) { return $r.NextHop }
    return "192.168.8.1"
}

function Test-ZltCpe([string]$ip) {
    try {
        $resp = Invoke-RestMethod -Uri ("http://" + $ip + "/cgi-bin/http.cgi") -Method Post -Body '{"cmd":232,"method":"GET","sessionId":""}' -ContentType "application/json" -TimeoutSec 2 -ErrorAction Stop
        return [bool]$resp.success
    } catch {
        return $false
    }
}

function Ensure-FirewallPort8765 {
    try {
        $existing = Get-NetFirewallRule -DisplayName "wifi-booster FWA Web Finder (TCP 8765)" -ErrorAction SilentlyContinue
        if (-not $existing) {
            New-NetFirewallRule -DisplayName "wifi-booster FWA Web Finder (TCP 8765)" -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8765 -Profile Private,Public -ErrorAction Stop | Out-Null
            Write-Host "  [OK] Opened LAN TCP 8765 in Windows Firewall (iPhone/Android on same Wi-Fi can connect)" -ForegroundColor Green
        } else {
            Write-Host "  [OK] LAN mobile port TCP 8765 is already allowed in Windows Firewall" -ForegroundColor DarkGray
        }
    } catch {
        Write-Host ("  [Notice] Firewall rule skipped: " + $_.Exception.Message) -ForegroundColor Yellow
    }
}

function Show-ChannelAdvice($beforePath) {
    if (-not (Test-Path $beforePath)) { return }
    try {
        $b = Get-Content -Path $beforePath -Raw -Encoding UTF8 | ConvertFrom-Json
        Write-Host "`n  --- Router Channel & Bottleneck Advice (From Live Scan) ---" -ForegroundColor Cyan
        if ($b.dual_stack -and $b.dual_stack.ipv6_blackhole) {
            Write-Host "  [P0 CRITICAL] IPv6 Blackhole detected! Reconnect mobile data / WAN in router admin." -ForegroundColor Red
        }
        if ($b.wifi -and $b.wifi.best_24g_channel) {
            Write-Host ("  [Wi-Fi 2.4G] Fix channel to " + $b.wifi.best_24g_channel + " with 20 MHz width") -ForegroundColor Yellow
        }
        if ($b.wifi -and $b.wifi.best_5g_channel) {
            Write-Host ("  [Wi-Fi  5G ] Fix non-DFS channel to " + $b.wifi.best_5g_channel + " with 80 MHz width (disable Band Steering)") -ForegroundColor Yellow
        }
        if ($b.bottlenecks) {
            foreach ($item in $b.bottlenecks) {
                Write-Host ("  [Bottleneck] " + $item) -ForegroundColor White
            }
        }
    } catch {}
}

# 0. Auto-elevate ONCE cleanly so user never needs to right-click separate admin scripts
$isAdmin = Test-IsAdmin
if (-not $isAdmin -and -not $NoElevate -and -not $ElevatedAttempted -and -not $DryRun -and -not $FinderOnly) {
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  wifi-booster v2.4 · One-Click All-in-One Optimizer" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  Requesting Administrator permission once (for PC Wi-Fi tuning + mobile port 8765)..." -ForegroundColor Yellow
    Write-Host "  Click [Yes] in UAC; clicking [No] will still run safely in Standard User mode." -ForegroundColor DarkGray
    $fwdArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-ElevatedAttempted", "-Lang", $Lang)
    if ($AutoAll) { $fwdArgs += "-AutoAll" }
    if ($SkipCpe) { $fwdArgs += "-SkipCpe" }
    if ($Rollback) { $fwdArgs += "-Rollback" }
    if ($Quick) { $fwdArgs += "-Quick" }
    if ($NoBrowser) { $fwdArgs += "-NoBrowser" }
    try {
        $p = Start-Process powershell.exe -Verb RunAs -ArgumentList $fwdArgs -PassThru -ErrorAction Stop
        if ($p) { $p.WaitForExit(); exit $p.ExitCode }
        exit 0
    } catch {
        Write-Host "  [Notice] Continuing in Standard User mode (skipping admin-only driver/firewall tweaks).`n" -ForegroundColor Yellow
    }
}

$isAdmin = Test-IsAdmin
$gwIp = Get-DefaultGatewayIp
$py = Find-PythonCmd
$modeLabel = if ($isAdmin) { "Administrator Full Mode (with PC tuning)" } else { "Standard Mode (read-only audit + FWA finder)" }

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  wifi-booster v2.4 · One-Click All-in-One Optimizer" -ForegroundColor Cyan
Write-Host ("  Privilege: " + $modeLabel + " | Gateway: " + $gwIp) -ForegroundColor DarkGray
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  Running all 5 steps automatically from one single entry:" -ForegroundColor White
Write-Host "    [1/5] Strict Sequential Before-Baseline Audit (Wi-Fi / Jitter / DNS / IPv6 / Speed)"
Write-Host "    [2/5] Safe PC Network Tuning (60s Auto-Rollback Watchdog + Open Mobile Port 8765)"
Write-Host "    [3/5] Auto-Detect 5G/4G CPE -> Visual FWA Score Finder (PC + iPhone/Android QR) + Channel Advice"
Write-Host "    [4/5] Identical Sequential After-Verification Re-Test"
Write-Host "    [5/5] Auto-Generate Before vs After Markdown + Visual HTML Report"
Write-Host "==================================================================" -ForegroundColor Cyan

if ($DryRun) {
    Write-Host "[DRY-RUN] Pipeline validation:" -ForegroundColor Green
    Write-Host ("  - net_audit.ps1         : " + (Test-Path (Join-Path $scriptsDir "net_audit.ps1")))
    Write-Host ("  - optimize_pc_network   : " + (Test-Path (Join-Path $scriptsDir "optimize_pc_network.ps1")))
    Write-Host ("  - fwa_web_finder.py     : " + (Test-Path (Join-Path $scriptsDir "fwa_web_finder.py")))
    Write-Host ("  - cpe_signal_finder.ps1 : " + (Test-Path (Join-Path $scriptsDir "cpe_signal_finder.ps1")))
    Write-Host ("  - compare_baselines.py  : " + (Test-Path (Join-Path $scriptsDir "compare_baselines.py")))
    Write-Host ("  - Python available      : " + ($null -ne $py))
    Write-Host ("  - Gateway detected      : " + $gwIp)
    Write-Host ("  - ZLT CPE probe         : " + (Test-ZltCpe $gwIp))
    exit 0
}

# 5-second hands-free auto-start countdown
$chosenMode = "all"
if ($Rollback) { $chosenMode = "rollback" }
elseif ($FinderOnly) { $chosenMode = "finder" }
elseif (-not $AutoAll) {
    Write-Host "`n  >> Starting FULL ALL-IN-ONE run automatically in 5 seconds!" -ForegroundColor Green
    Write-Host "     [Enter] Start Now  |  [F] FWA Finder Only  |  [R] Rollback PC Settings" -ForegroundColor Yellow
    $deadline = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $deadline) {
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq "F") { $chosenMode = "finder"; break }
            elseif ($k.Key -eq "R") { $chosenMode = "rollback"; break }
            else { $chosenMode = "all"; break }
        }
        Start-Sleep -Milliseconds 100
    }
}

if ($chosenMode -eq "rollback") {
    Write-Host "`n>>> Running 1-Click PC Network Rollback..." -ForegroundColor Magenta
    & (Join-Path $scriptsDir "optimize_pc_network.ps1") -Rollback -NoPause
    Write-Host "`nPress any key to close..." -ForegroundColor DarkGray
    if (-not $AutoAll) { $null = [Console]::ReadKey($true) }
    exit 0
}

if ($chosenMode -eq "finder") {
    if ($isAdmin) { Ensure-FirewallPort8765 }
    if ($py) {
        Write-Host "`n>>> Launching Cross-Platform Visual FWA Score Finder (PC + iPhone/Android QR)..." -ForegroundColor Cyan
        $finderArgs = @() + $py.Prefix + @((Join-Path $scriptsDir "fwa_web_finder.py"), "--router-ip", $gwIp)
        if ($NoBrowser) { $finderArgs += "--no-browser" }
        & $py.Exe @finderArgs
    } else {
        Write-Host "`n>>> Python not found — launching Zero-Python PowerShell Terminal Finder..." -ForegroundColor Cyan
        & (Join-Path $scriptsDir "cpe_signal_finder.ps1") -RouterIp $gwIp
    }
    exit 0
}

# ============================================================================
# FULL ALL-IN-ONE PIPELINE (5 PHASES)
# ============================================================================
$beforeJson = Join-Path $outputDir "baseline_before.json"
$afterJson  = Join-Path $outputDir "baseline_after.json"
$cmpMd      = Join-Path $outputDir "comparison_report.md"
$cmpHtml    = Join-Path $outputDir "comparison_report.html"

Write-Host "`n==================== [1/5] Strict Sequential Before Audit ====================" -ForegroundColor Cyan
$auditBeforeArgs = @{ Mode = "before"; OutputDir = $outputDir }
if ($Quick) { $auditBeforeArgs["SkipRrul"] = $true }
& (Join-Path $scriptsDir "net_audit.ps1") @auditBeforeArgs

Write-Host "`n==================== [2/5] Safe PC Tuning & Mobile Port 8765 ====================" -ForegroundColor Cyan
if ($isAdmin) {
    & (Join-Path $scriptsDir "optimize_pc_network.ps1") -NoPause
    Ensure-FirewallPort8765
} else {
    Write-Host "  [Skipped] Standard user mode — driver/firewall changes require Administrator." -ForegroundColor Yellow
}

Write-Host "`n==================== [3/5] CPE Signal Finder & Router Advice ====================" -ForegroundColor Cyan
Show-ChannelAdvice $beforeJson
$isCpe = Test-ZltCpe $gwIp
$finderProc = $null

if (-not $SkipCpe) {
    if ($isCpe) {
        Write-Host ("`n  [5G/4G CPE Detected] Tozed/ZLT router found at gateway " + $gwIp + "!") -ForegroundColor Green
    } else {
        Write-Host ("`n  [Info] No ZLT CPE detected at " + $gwIp + " (fiber/cable router or other vendor).") -ForegroundColor DarkGray
    }

    if ($isCpe -and $py) {
        Write-Host "  >>> Launching Visual FWA Signal Score Finder (scan the QR code on screen with iPhone/Android)..." -ForegroundColor Cyan
        $argStr = (($py.Prefix + @("`"" + (Join-Path $scriptsDir "fwa_web_finder.py") + "`"", "--router-ip", $gwIp)) -join " ")
        if ($NoBrowser) { $argStr += " --no-browser" }
        $finderProc = Start-Process -FilePath $py.Exe -ArgumentList $argStr -PassThru -WindowStyle Normal
        Start-Sleep -Seconds 2
        Write-Host "  [Web UI] PC: http://127.0.0.1:8765  (Mobile URL & QR code shown in browser)" -ForegroundColor Green
    }

    if (-not $AutoAll) {
        Write-Host "`n  >> Finish placing/rotating your CPE or adjusting router channels, then return here:" -ForegroundColor Yellow
        $ans = Read-Host "  Press [Enter] to run After-Verification & Report (or type S to skip)"
        if ($finderProc -and -not $finderProc.HasExited) {
            try { Stop-Process -Id $finderProc.Id -Force -ErrorAction SilentlyContinue } catch {}
            Write-Host "  [Finder Stopped] Waiting 2s for a clean quiet line before re-testing..." -ForegroundColor DarkGray
            Start-Sleep -Seconds 2
        }
        if ($ans -match "^[Ss]$") {
            Write-Host "`nSkipped after re-test. Double-click OneClick_WifiBooster.bat anytime to re-run or press [R] to rollback." -ForegroundColor Cyan
            exit 0
        }
    } elseif ($finderProc -and -not $finderProc.HasExited) {
        try { Stop-Process -Id $finderProc.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
} else {
    Write-Host "  [Skipped CPE interactive step via -SkipCpe]" -ForegroundColor DarkGray
    Start-Sleep -Seconds 2
}

Write-Host "`n==================== [4/5] Identical Sequential After Re-Test ====================" -ForegroundColor Cyan
$auditAfterArgs = @{ Mode = "after"; OutputDir = $outputDir }
if ($Quick) { $auditAfterArgs["SkipRrul"] = $true }
& (Join-Path $scriptsDir "net_audit.ps1") @auditAfterArgs

Write-Host "`n==================== [5/5] Before vs After Visual Report ====================" -ForegroundColor Cyan
if ($py -and (Test-Path $beforeJson) -and (Test-Path $afterJson)) {
    $cmpArgs = @() + $py.Prefix + @((Join-Path $scriptsDir "compare_baselines.py"), $beforeJson, $afterJson, "--out", $cmpMd, "--html", $cmpHtml, "--lang", $Lang)
    & $py.Exe @cmpArgs
    Write-Host ("`n  [Markdown Report] " + $cmpMd) -ForegroundColor Green
    Write-Host ("  [HTML Report]     " + $cmpHtml) -ForegroundColor Green
    if (-not $NoBrowser -and (Test-Path $cmpHtml)) {
        try { Start-Process $cmpHtml } catch {}
    }
} elseif ((Test-Path $beforeJson) -and (Test-Path $afterJson)) {
    $bObj = Get-Content $beforeJson -Raw -Encoding UTF8 | ConvertFrom-Json
    $aObj = Get-Content $afterJson -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-Host ("  Sustained DL: " + $bObj.throughput.dl_mbps_sustained + " Mbps -> " + $aObj.throughput.dl_mbps_sustained + " Mbps") -ForegroundColor Green
    Write-Host ("  Sustained UL: " + $bObj.throughput.ul_mbps_sustained + " Mbps -> " + $aObj.throughput.ul_mbps_sustained + " Mbps") -ForegroundColor Green
    Write-Host ("  UL WAN Bloat: " + $bObj.throughput.ul_wan.avg_ms + " ms -> " + $aObj.throughput.ul_wan.avg_ms + " ms") -ForegroundColor Green
}

Write-Host "`n==================================================================" -ForegroundColor Cyan
Write-Host "  All 5 steps complete! Double-click again anytime ([R] Rollback | [F] Finder)." -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Cyan
if (-not $AutoAll) {
    Write-Host "Press any key to close..." -ForegroundColor DarkGray
    $null = [Console]::ReadKey($true)
}
