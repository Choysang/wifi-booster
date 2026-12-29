param(
    [switch]$AutoAll,
    [switch]$SkipCpe,
    [switch]$FinderOnly,
    [switch]$Rollback,
    [switch]$Quick,
    [switch]$NoElevate,
    [switch]$ElevatedAttempted,
    [switch]$NoBrowser,
    [switch]$DryRun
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
            Write-Host "  [OK] 已自动放行局域网 TCP 8765 端口（手机同 Wi-Fi 可直接访问寻位仪）" -ForegroundColor Green
        } else {
            Write-Host "  [OK] 手机局域网访问端口 TCP 8765 已放行" -ForegroundColor DarkGray
        }
    } catch {
        Write-Host ("  [提示] 防火墙规则跳过: " + $_.Exception.Message) -ForegroundColor Yellow
    }
}

function Show-ChannelAdvice($beforePath) {
    if (-not (Test-Path $beforePath)) { return }
    try {
        $b = Get-Content -Path $beforePath -Raw -Encoding UTF8 | ConvertFrom-Json
        Write-Host "`n  --- 基于刚才实测的路由器快速建议 ---" -ForegroundColor Cyan
        if ($b.dual_stack -and $b.dual_stack.ipv6_blackhole) {
            Write-Host "  [🚨 P0 必改] 检测到 IPv6 黑洞！请登录路由器后台断开并重连一次移动网络/宽带拨号。" -ForegroundColor Red
        }
        if ($b.wifi -and $b.wifi.best_24g_channel) {
            Write-Host ("  [Wi-Fi 2.4G] 建议固定空闲信道 " + $b.wifi.best_24g_channel + "，频宽强制 20 MHz") -ForegroundColor Yellow
        }
        if ($b.wifi -and $b.wifi.best_5g_channel) {
            Write-Host ("  [Wi-Fi  5G ] 建议固定空闲非 DFS 信道 " + $b.wifi.best_5g_channel + "，频宽 80 MHz，并关闭【5G 优选/双频合一】") -ForegroundColor Yellow
        }
        if ($b.bottlenecks) {
            foreach ($item in $b.bottlenecks) {
                Write-Host ("  [瓶颈] " + $item) -ForegroundColor White
            }
        }
    } catch {}
}

# 0. Auto-elevate ONCE cleanly so user never needs to right-click separate admin .bat files
$isAdmin = Test-IsAdmin
if (-not $isAdmin -and -not $NoElevate -and -not $ElevatedAttempted -and -not $DryRun -and -not $FinderOnly) {
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  wifi-booster v2.2 · 一键全自动懒人版 (One-Click All-in-One)" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  正在申请一次管理员权限（用于网卡低延迟调优 + 放行手机访问端口）..." -ForegroundColor Yellow
    Write-Host "  请在 UAC 弹窗点【是】；若点【否】也将自动以普通权限继续运行。" -ForegroundColor DarkGray
    $fwdArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-ElevatedAttempted")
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
        Write-Host "  [提示] 未授予管理员权限，将继续以只读/普通权限模式运行（跳过网卡驱动修改）。`n" -ForegroundColor Yellow
    }
}

$isAdmin = Test-IsAdmin
$gwIp = Get-DefaultGatewayIp
$py = Find-PythonCmd
$modeLabel = if ($isAdmin) { "管理员完整模式 (含电脑自动调优)" } else { "标准模式 (免提权只读诊断 + 寻位)" }

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  wifi-booster v2.2 · One-Click All-in-One (一键全自动懒人版)" -ForegroundColor Cyan
Write-Host ("  当前权限: " + $modeLabel + " | 网关: " + $gwIp) -ForegroundColor DarkGray
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  一个入口直接全量串联以下 5 步：" -ForegroundColor White
Write-Host "    [1/5] 严格串行基线诊断 (Wi-Fi扫描 / 延迟抖动 / DNS / IPv6黑洞 / 测速)"
Write-Host "    [2/5] 电脑端安全调优 (低延迟网卡 + 禁P2P上传 + 60秒断网自动回滚 + 手机端口)"
Write-Host "    [3/5] 自动检测 5G/4G CPE -> 启动网页/手机分数寻位仪 + 给出信道建议"
Write-Host "    [4/5] 同口径严格串行复测 (验证真实提速与延迟改善)"
Write-Host "    [5/5] 自动生成【改前 vs 改后】Markdown + 网页可视化对比报告"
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

# 5-second hands-free auto-start countdown (unless CLI flags already chose a mode)
$chosenMode = "all"
if ($Rollback) { $chosenMode = "rollback" }
elseif ($FinderOnly) { $chosenMode = "finder" }
elseif (-not $AutoAll) {
    Write-Host "`n  >> 5 秒后自动开始【一键全量执行】！" -ForegroundColor Green
    Write-Host "     [Enter] 立即开始  |  [F] 仅打开 FWA 寻位仪  |  [R] 一键还原电脑设置" -ForegroundColor Yellow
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

# Shortcut mode: Rollback
if ($chosenMode -eq "rollback") {
    Write-Host "`n>>> 进入【一键还原电脑网络设置】..." -ForegroundColor Magenta
    & (Join-Path $scriptsDir "optimize_pc_network.ps1") -Rollback -NoPause
    Write-Host "`n按任意键关闭窗口..." -ForegroundColor DarkGray
    if (-not $AutoAll) { $null = [Console]::ReadKey($true) }
    exit 0
}

# Shortcut mode: Finder Only
if ($chosenMode -eq "finder") {
    if ($isAdmin) { Ensure-FirewallPort8765 }
    if ($py) {
        Write-Host "`n>>> 启动跨端可视化 FWA 分数寻位仪（电脑 + 手机同 Wi-Fi 通用）..." -ForegroundColor Cyan
        $finderArgs = @() + $py.Prefix + @((Join-Path $scriptsDir "fwa_web_finder.py"), "--router-ip", $gwIp)
        if ($NoBrowser) { $finderArgs += "--no-browser" }
        & $py.Exe @finderArgs
    } else {
        Write-Host "`n>>> 未检测到 Python，自动切换至零依赖 PowerShell 终端寻位仪..." -ForegroundColor Cyan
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

# PHASE 1: Baseline Audit (Before)
Write-Host "`n==================== [1/5] 严格串行基线诊断 (改前) ====================" -ForegroundColor Cyan
$auditBeforeArgs = @{ Mode = "before"; OutputDir = $outputDir }
if ($Quick) { $auditBeforeArgs["SkipRrul"] = $true }
& (Join-Path $scriptsDir "net_audit.ps1") @auditBeforeArgs

# PHASE 2: Safe PC Network Optimization + Mobile Firewall Rule
Write-Host "`n==================== [2/5] 电脑端安全调优 & 手机端口放行 ====================" -ForegroundColor Cyan
if ($isAdmin) {
    & (Join-Path $scriptsDir "optimize_pc_network.ps1") -NoPause
    Ensure-FirewallPort8765
} else {
    Write-Host "  [跳过] 当前非管理员权限，跳过无线网卡驱动参数与防火墙规则修改。" -ForegroundColor Yellow
}

# PHASE 3: Smart CPE Detection + Visual FWA Score Finder + Router Channel Advice
Write-Host "`n==================== [3/5] CPE 寻位与路由器设置引导 ====================" -ForegroundColor Cyan
Show-ChannelAdvice $beforeJson
$isCpe = Test-ZltCpe $gwIp
$finderProc = $null

if (-not $SkipCpe) {
    if ($isCpe) {
        Write-Host ("`n  [已自动识别 5G/4G CPE] 在网关 " + $gwIp + " 检测到 Tozed/ZLT 路由器！") -ForegroundColor Green
    } else {
        Write-Host ("`n  [提示] 网关 " + $gwIp + " 未探测到 ZLT 5G CPE（可能是光猫/普通路由器，或需要手动选适配型号）。") -ForegroundColor DarkGray
    }

    if ($isCpe -and $py) {
        Write-Host "  >>> 正在自动启动可视化 FWA 分数寻位仪（网页会自动打开，手机也可连同 Wi-Fi 打开）..." -ForegroundColor Cyan
        $argStr = (($py.Prefix + @("`"" + (Join-Path $scriptsDir "fwa_web_finder.py") + "`"", "--router-ip", $gwIp)) -join " ")
        if ($NoBrowser) { $argStr += " --no-browser" }
        $finderProc = Start-Process -FilePath $py.Exe -ArgumentList $argStr -PassThru -WindowStyle Normal
        Start-Sleep -Seconds 2
        Write-Host "  [网页地址] 电脑: http://127.0.0.1:8765  (手机局域网地址见新弹窗)" -ForegroundColor Green
    }

    if (-not $AutoAll) {
        Write-Host "`n  >> 若你正在挪动 CPE 找最高分位置或修改路由器信道，请完成后回到这里：" -ForegroundColor Yellow
        $ans = Read-Host "  按 [Enter] 立即开始【改后复测并出对比报告】（输入 S 跳过复测直接结束）"
        if ($finderProc -and -not $finderProc.HasExited) {
            try { Stop-Process -Id $finderProc.Id -Force -ErrorAction SilentlyContinue } catch {}
            Write-Host "  [已关闭寻位服务] 释放 8765 端口并静置 2 秒，确保复测零干扰..." -ForegroundColor DarkGray
            Start-Sleep -Seconds 2
        }
        if ($ans -match "^[Ss]$") {
            Write-Host "`n已跳过改后复测。随时双击 OneClick_WifiBooster.bat 可再次全量运行或按 R 还原。" -ForegroundColor Cyan
            exit 0
        }
    } elseif ($finderProc -and -not $finderProc.HasExited) {
        try { Stop-Process -Id $finderProc.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
} else {
    Write-Host "  [已通过 -SkipCpe 参数跳过交互寻位，直接进入改后复测]" -ForegroundColor DarkGray
    Start-Sleep -Seconds 2
}

# PHASE 4: Identical Sequential Verification (After)
Write-Host "`n==================== [4/5] 同口径严格串行复测 (改后) ====================" -ForegroundColor Cyan
$auditAfterArgs = @{ Mode = "after"; OutputDir = $outputDir }
if ($Quick) { $auditAfterArgs["SkipRrul"] = $true }
& (Join-Path $scriptsDir "net_audit.ps1") @auditAfterArgs

# PHASE 5: Generate Before vs After Markdown + Visual HTML Report
Write-Host "`n==================== [5/5] 生成【改前 vs 改后】全量对比报告 ====================" -ForegroundColor Cyan
if ($py -and (Test-Path $beforeJson) -and (Test-Path $afterJson)) {
    $cmpArgs = @() + $py.Prefix + @((Join-Path $scriptsDir "compare_baselines.py"), $beforeJson, $afterJson, "--out", $cmpMd, "--html", $cmpHtml)
    & $py.Exe @cmpArgs
    Write-Host ("`n  [已生成 Markdown 报告] " + $cmpMd) -ForegroundColor Green
    Write-Host ("  [已生成可视化网页报告] " + $cmpHtml) -ForegroundColor Green
    if (-not $NoBrowser -and (Test-Path $cmpHtml)) {
        try { Start-Process $cmpHtml } catch {}
    }
} elseif ((Test-Path $beforeJson) -and (Test-Path $afterJson)) {
    $bObj = Get-Content $beforeJson -Raw -Encoding UTF8 | ConvertFrom-Json
    $aObj = Get-Content $afterJson -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-Host ("  下行稳态: " + $bObj.throughput.dl_mbps_sustained + " Mbps -> " + $aObj.throughput.dl_mbps_sustained + " Mbps") -ForegroundColor Green
    Write-Host ("  上行稳态: " + $bObj.throughput.ul_mbps_sustained + " Mbps -> " + $aObj.throughput.ul_mbps_sustained + " Mbps") -ForegroundColor Green
    Write-Host ("  上行延迟: " + $bObj.throughput.ul_wan.avg_ms + " ms -> " + $aObj.throughput.ul_wan.avg_ms + " ms") -ForegroundColor Green
}

Write-Host "`n==================================================================" -ForegroundColor Cyan
Write-Host "  ✅ 全部 5 步已执行完成！随时可双击本入口按 [R] 还原或按 [F] 单独寻位。" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Cyan
if (-not $AutoAll) {
    Write-Host "按任意键关闭窗口..." -ForegroundColor DarkGray
    $null = [Console]::ReadKey($true)
}
