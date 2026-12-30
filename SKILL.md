---
name: wifi-booster
description: 家庭 Wi-Fi、路由器与 4G/5G 插卡 CPE（FWA）的端到端网络诊断、真瓶颈定位、可视化分数寻位、可逆调优与改前改后对比验证。当用户反馈家里 Wi-Fi 慢、延迟抖动大、视频卡顿、上传拖垮全网、双栈 IPv6 异常、需要用手机或电脑给 5G/4G CPE 找室内最佳信号位置和朝向，或希望用严格串行基线找出真正瓶颈并一步步修好时触发。不要用于企业机房/云主机 BGP 排障、纯业务代码调试、单次网页内容抓取，或仅做普通软件安装。
compatibility: 已在 Windows 11（PowerShell 5.1）与 Python 3.10+ 标准库环境完成真机验证（含 Tozed/ZLT 5G CPE 12 因素实机寻位、网页/终端双端及网卡调优）；手机零电脑同源书签版已按实测 ZLT 协议构建；macOS 与 Linux 的 Shell 审计脚本仅完成静态检查、尚未真机验证。核心流程只依赖系统自带命令与 Python 标准库，不依赖特定 Agent 宿主或第三方付费服务。
metadata:
  version: "2.4.0"
---

# wifi-booster

以证据为核心执行家庭网络与 4G/5G FWA CPE 诊断：先严格串行测出干净基线，用数据硬切分「Wi-Fi 段 / WAN 队列 / 代理与 TUN / DNS / 双栈 IPv6 / 5G 蜂窝空口与热节流」的真实瓶颈，再提供可回滚的本机调优、跨端可视化分数寻位与路由器步骤，最后同口径复测输出改前/改后对比表。

## 资源导航（按需读取）

- 四步串行口径、50ms 激活态抖动、RRUL 双向压测与 Bufferbloat/SQM 治理：[诊断与 Bufferbloat 口径](references/diagnosis-protocol.md)
- 4G/5G CPE 12 因素射频寻位、高温热节流、IPv6 黑洞核验与路由器/NAS 护栏：[CPE 射频与 IPv6 排障手册](references/cpe-rf-and-ipv6.md)
- 确定性脚本与工具：
  - Windows 一键全量懒人入口（自动串联诊断→调优→放行8765→CPE寻位→复测→HTML报告）：`OneClick_WifiBooster.bat` / `scripts/wifi_booster_all_in_one.ps1`
  - macOS / Linux 一键入口：`OneClick_WifiBooster.sh`
  - Windows 全自动串行审计：`scripts/net_audit.ps1`
  - Windows 网卡与传递优化（含 60 秒断网自动回滚看门狗）：`scripts/optimize_pc_network.ps1`
  - 跨端可视化 FWA 分数寻位仪（v2.3 18 因素香农+EN-DC锚点+短板封顶+10秒双向验速与满载掉流监测+Low-E玻璃/退后采样，默认英文/一键中文）：`scripts/fwa_web_finder.py`
  - 零电脑手机同源书签版向导：`mobile/mobile-setup-guide.html`
  - Windows 零 Python 终端寻位仪：`scripts/cpe_signal_finder.ps1`
  - 跨平台改前/改后对比表生成器：`scripts/compare_baselines.py`
  - macOS / Linux 串行审计脚本（未真机验证）：`scripts/net_audit.sh`

## 核心硬原则

1. **只读先行，先基线后变更**：未拿到完整基线前，不修改任何系统网络、驱动或路由器配置。
2. **严格串行，严禁并发测速**：Wi-Fi 扫描、网关/外网延迟、50ms 激活态抖动、DNS 压测、吞吐与 Bufferbloat 必须一项跑完再跑下一项，避免互扰失真。
3. **拒绝盲猜与模板化乱改**：
   - 满载压测时同步低频 Ping 网关与外网，用数据切分 Wi-Fi 段与 WAN 段；
   - 不盲换公共 DNS，以绕缓存实测热/冷延迟为准；
   - 不凭 `ping -6` 超时误关 IPv6，必须用 `curl -6` 与 `curl -4` 分测 HTTPS 建连，既防误杀正常双栈，也拦截真实 IPv6 黑洞。
4. **安全、授权与可回滚**：
   - 任何修改本机驱动/注册表、重启网卡、变更路由器设置或登录后台的操作，必须先获得用户明确授权；
   - 路由器密码、Wi-Fi 密钥、IMEI/MAC 等敏感凭据只通过运行时交互输入，严禁写入脚本、JSON 基线、日志或对话总结；
   - 涉及修改 IPv6 或静态 IP 前，必须提前提醒对局域网 NAS、SMB 共享或媒体服务远程访问的影响。

## 标准五步执行流程

### 步骤 1：检测运行环境并执行只读全量基线

- **Windows**：运行 `scripts/net_audit.ps1 -Mode before`（仅只读探测，输出保存至 `output/baseline_before.json`）。
- **macOS / Linux**：运行 `bash scripts/net_audit.sh before`（须告知用户该脚本仅做过静态检查，必要时按 [诊断与 Bufferbloat 口径](references/diagnosis-protocol.md) 逐条执行原生命令）。
- **若检测到活跃代理或 TUN**：按 [诊断与 Bufferbloat 口径](references/diagnosis-protocol.md) 顺序补测一次绑定物理网卡绕过 TUN 的延迟、跳数与吞吐，彻底区分代理瓶颈与宽带真实瓶颈。
- **单步失败恢复**：单步受防火墙或远端故障阻断时，保留已完成步骤的原始数据，标注缺口后继续后续步骤，不编造数值。

### 步骤 2：汇总基线数据并按影响从大到小排序瓶颈

向用户输出完整原始基线，按以下优先级列出真瓶颈（全部引用实测数据）：
1. **双栈 IPv6 黑洞 / 代理路由劫持**；
2. **WAN 侧 Bufferbloat 与带宽瓶颈**；
3. **4G/5G CPE 空口射频、同频邻区干扰、乒乓切换与高温热节流（≥75°C / ≥82°C）**；
4. **Wi-Fi 信道重叠 / 弱信号回程 / 驱动节能与扫描抖动**；
5. **DNS 慢速或劫持**。

### 步骤 3：补齐设备拓扑并实施可逆优化

一次向用户确认缺失项（已知不重复问）：路由器/CPE 型号、套餐速率、代理软件名称、是否方便动光猫/CPE 及有无 NAS/媒体服务。随后分别交付：
- **电脑端**：获得授权后运行 `scripts/optimize_pc_network.ps1`（自动核对驱动枚举、启动 60 秒断网自动回滚看门狗、关闭传递优化 P2P 上传，支持 `-Rollback` 还原）；
- **4G/5G CPE 寻位**：引导用户启动 `scripts/fwa_web_finder.py`（PC + 手机浏览器打开 0–100 分数寻位仪与 360° 朝向罗盘）或手机零电脑书签版 `mobile/mobile-setup-guide.html`，兼顾 12 项射频/温度/IPv6/Wi-Fi 回程因素选定冠军点位与朝向；
- **路由器端**：核实固件实际菜单后再给出精确配置路径（不猜测菜单），按 [CPE 射频与 IPv6 排障手册](references/cpe-rf-and-ipv6.md) 固定干净信道并核验双栈。

### 步骤 4：同口径顺序复测与改前/改后对比表

改完后按完全相同的顺序和口径重跑测试：
- Windows 运行 `scripts/net_audit.ps1 -Mode after`；
- 运行 `py -3 scripts/compare_baselines.py output/baseline_before.json output/baseline_after.json`（macOS/Linux 用 `python3`）输出改前/改后 Markdown 对比表。

### 步骤 5：收敛验收与剩余风险说明

交付完整对比表，并明确列出未验证项、硬件/固件限制（如原厂锁定 QoS 需进阶使用 OpenWrt + `cake-autorate`）以及后续日常避坑提醒（如窗台防暴晒散热、重启后核查 IPv6）。
