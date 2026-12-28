---
name: wifi-booster
description: 家庭 Wi-Fi、路由器与 4G/5G 插卡 CPE 的端到端网络诊断、真瓶颈定位、可逆调优与改前改后对比验证。当用户反馈家里 Wi-Fi 慢、延迟抖动大、视频卡顿、上传拖垮全网、双栈 IPv6 异常、需要给 5G/4G CPE 找室内最佳信号位置，或希望用严格串行基线找出真正瓶颈并一步步修好时触发。不要用于企业机房/云主机 BGP 排障、纯业务代码调试、单次网页内容抓取，或仅做普通软件安装。
compatibility: 已在 Windows 11（PowerShell 5.1）与 Python 3.10+ 标准库环境完成真机验证（含 Tozed/ZLT 5G CPE 实机寻位与网卡调优）；macOS 与 Linux 提供了串行诊断 Shell 脚本，但仅完成静态检查、尚未真机验证。核心流程只依赖系统自带命令与标准库，不依赖特定 Agent 宿主或第三方付费服务。
metadata:
  version: "1.0.0"
---

# wifi-booster

以证据为核心执行家庭网络与 4G/5G CPE 诊断：先严格串行测出干净基线，用数据硬切分「Wi-Fi 段 / WAN 队列 / 代理与 TUN / DNS / 双栈 IPv6 / 5G 蜂窝空口」的真实瓶颈，再提供可回滚的本机与路由器优化步骤，最后同口径复测输出改前/改后对比表。

## 资源导航（按需读取）

- 四步串行口径、50ms 激活态抖动、RRUL 双向压测与 Bufferbloat/SQM 治理：[诊断与 Bufferbloat 口径](references/diagnosis-protocol.md)
- 4G/5G CPE 射频寻位指标、IPv6 黑洞分层核验与路由器/NAS 护栏：[CPE 射频与 IPv6 排障手册](references/cpe-rf-and-ipv6.md)
- 确定性脚本：
  - Windows 全自动串行审计：`scripts/net_audit.ps1`
  - Windows 网卡与传递优化（含 60 秒断网自动回滚看门狗）：`scripts/optimize_pc_network.ps1`
  - 5G/4G CPE 实时寻位仪（含音频蜂鸣与原地快测）：`scripts/cpe_signal_finder.ps1`
  - 跨平台改前/改后对比表生成器：`scripts/compare_baselines.py`
  - macOS / Linux 串行审计脚本（未真机验证）：`scripts/net_audit.sh`

## 核心硬原则

1. **只读先行，先基线后变更**：未拿到完整基线前，不修改任何系统网络、驱动或路由器配置。
2. **严格串行，严禁并发测速**：Wi-Fi 扫描、网关/外网延迟、DNS 压测、吞吐与 Bufferbloat 必须一项跑完再跑下一项，避免测试流量互扰导致失真。
3. **拒绝盲猜与模板化乱改**：
   - 不凭感觉怪 Wi-Fi：满载压测时同步低频 Ping 网关与外网，用数据切分 Wi-Fi 段与 WAN 段；
   - 不盲换公共 DNS：以实测热域与随机冷查延迟为准；
   - 不凭 `ping -6` 超时误关 IPv6：必须用 `curl -6` 与 `curl -4` 分测 HTTPS 建连，既防误杀正常 IPv6，也拦截真正的 IPv6 黑洞。
4. **安全、授权与可回滚**：
   - 任何修改本机驱动/注册表、重启网卡、变更路由器设置或登录后台的操作，必须先获得用户明确授权；
   - 路由器密码、Wi-Fi 密钥、IMEI/MAC 等敏感凭据只通过运行时交互输入或系统安全存储获取，严禁写入脚本、JSON 基线、日志或对话总结；
   - 涉及修改 IPv6 或静态 IP 前，必须提前提醒对局域网 NAS、SMB 共享或媒体服务远程访问的影响。

## 标准五步执行流程

### 步骤 1：检测运行环境并执行只读全量基线

- **Windows**：在项目根目录运行 `scripts/net_audit.ps1 -Mode before`（仅只读探测，输出保存至 `output/baseline_before.json`）。
- **macOS / Linux**：运行 `bash scripts/net_audit.sh before`（首次使用须告知用户该脚本仅做过静态检查，必要时按 [诊断与 Bufferbloat 口径](references/diagnosis-protocol.md) 逐条运行原生命令）。
- **若检测到本机开启了系统代理或 TUN 虚拟网卡**：按 [诊断与 Bufferbloat 口径](references/diagnosis-protocol.md) 补测一次绑定物理网卡绕过 TUN 的延迟、路由跳数与吞吐，彻底区分代理节点瓶颈与家庭宽带/路由器真实瓶颈。
- **单步失败恢复**：若某步因防火墙或站点不可达失败，保留已完成步骤的原始数据，明确标注缺口与原因后继续后续步骤，不编造数值。

### 步骤 2：汇总基线数据并按影响从大到小排序瓶颈

向用户输出完整原始基线表，并按以下优先级给出根因排序（引用实测数字，不盲目归咎 Wi-Fi）：
1. **双栈 IPv6 黑洞 / 代理路由劫持**（会直接造成每次新建连接或解析卡顿 1–4 秒）；
2. **WAN 侧 Bufferbloat 与带宽瓶颈**（满载时网关 1–2ms 但外网飙升 +150ms 以上，或上行窄被后台占满）；
3. **4G/5G CPE 空口射频与同频干扰**（低 SINR、退化 Rank 1、高 BLER 或同频邻区信号差过小）；
4. **Wi-Fi 信道重叠 / 弱信号回程 / 驱动节能与扫描抖动**；
5. **DNS 慢速或劫持**。

### 步骤 3：补齐设备拓扑信息后再给精确操作指引

在动手修改路由或系统前，一次向用户确认缺失项（已知则不重复问）：
1. 路由器 / 光猫 / CPE 具体型号（以及是否为插卡 4G/5G CPE 或多级路由）；
2. 宽带 / 流量套餐签约速率；
3. 平时是否使用代理/组网软件及其名称；
4. 是否方便动光猫/CPE（有无后台密码、能否挪位），以及家中是否有 NAS 或媒体服务。

确认后，分别给出：
- **电脑端调整方案**：Windows 用户在获得授权后运行 `scripts/optimize_pc_network.ps1`（自动校验驱动 `ValidRegistryValues` 枚举、拉起 60 秒断网自动回滚看门狗、关闭传递优化 P2P 后台上传，支持 `-Rollback` 一键还原）；
- **路由器 / CPE 端精确菜单步骤**：不猜测未知固件菜单；若为 4G/5G CPE 且可挪位，先引导用户使用 `scripts/cpe_signal_finder.ps1`（实时展示 RSRP/SINR/Rank/BLER/同频邻区差并支持音频蜂鸣寻位）找到最佳窗位，再按 [CPE 射频与 IPv6 排障手册](references/cpe-rf-and-ipv6.md) 锁定干净信道并核验双栈。

### 步骤 4：同口径顺序复测与改前/改后对比表

待用户完成调整后，按**完全相同的顺序和口径**重新执行审计：
- Windows 运行 `scripts/net_audit.ps1 -Mode after`；
- 使用 `py -3 scripts/compare_baselines.py output/baseline_before.json output/baseline_after.json`（macOS/Linux 用 `python3`）生成确定性改前/改后 Markdown 对比表。

### 步骤 5：收敛验收与剩余风险说明

交付对比表时明确列出：
- 各项关键指标（信号/射频、延迟、50ms 激活态抖动、DNS、单向与 RRUL 双向吞吐、Bufferbloat RPM）的改前/改后变化；
- 本次未验证或受硬件/固件限制无法调整的项（如运营商锁定 QoS 菜单、需要额外 OpenWrt 设备运行动态 SQM），并给出可行的进阶路径。
