# wifi-booster

> **Stop blaming Wi-Fi blindly.**  
> 一套**证据优先**的家庭 Wi-Fi、路由器与 4G/5G 插卡 CPE 端到端网络诊断工具集 + 标准 AI Agent Skill：严格串行测基线、硬切分 Wi-Fi 与 WAN 瓶颈、实时 5G 射频寻位（带听声辨位蜂鸣）、自动捕获 IPv6 黑洞、60 秒断网自动回滚调优，并一键生成改前/改后量化对比表。

---

## 真实实机优化效果（改前 vs 改后实测成绩单）

以下为本项目在真实家庭环境（Windows 11 + Intel Wi-Fi 6 AX201 + 5G SA n78 插卡 CPE）按**完全一致的严格串行口径**实测出的优化前后对比（全程脱敏）：

| 实测维度 | 优化前基线（原室内摆放） | 优化后实测（寻位窗边 + 本机调优 + 信道与 IPv6 修复） | 实际提升 |
|---|---:|---:|---|
| **5G 信号强度 RSRP** | `-90 ~ -92 dBm` | **`-72 dBm`** | **+18 ~ +20 dB（接收功率约 100×）** |
| **5G 信噪比 SINR** | `4 ~ 7 dB`（同频邻区仅差 5 dB） | **`13 ~ 14 dB`** | **2× ~ 3.5×** |
| **5G MIMO 流数 / 误块率 BLER / CQI** | `Rank 1` / `8%` / `CQI 1` | **`Rank 2` / `0%` / `CQI 8`** | **双流激活、误块清零** |
| **下行稳态吞吐（Cloudflare 6 线程 14s）** | `24.19 Mbps` | **`84.37 ~ 130.96 Mbps`** | **3.5× ~ 5.4×** |
| **下行 1 秒峰值吞吐** | `28.18 Mbps` | **`112.56 ~ 178.39 Mbps`** | **4.0× ~ 6.3×** |
| **下行满载 WAN 丢包 / HTTP p95** | `7.7% 丢包` / `412.1 ms` | **`0% 丢包` / `286.4 ms`** | **丢包清零、尾延迟 -30.5%** |
| **上行稳态吞吐（Cloudflare 4 线程 14s）** | `7.67 Mbps` | **`16.77 ~ 18.01 Mbps`**（峰值 `29.36 Mbps`） | **2.2× ~ 2.35×** |
| **上行满载 WAN 延迟（P0 Bufferbloat）** | avg `380.2 ms` / p95 `623.7 ms`（RPM `158`） | avg **`61.7 ~ 182.7 ms`**（RPM **`328 ~ 972`**） | **满载响应度提升 2.1× ~ 6.15×** |
| **50ms 激活态抖动（破除 5G C-DRX 假象）** | 常规 1pps Ping 中位 ~60ms | 激活态 WAN 中位 **`26.0 ms`**（最短 `17 ms`），网关均值 `1.4 ms` / 抖动 **`0.6 ms`** | 60/60 包 **0% 丢包** |
| **RRUL 上下行双向同时满载（4 下 + 4 上）** | — | 稳态并发 **`114.12 Mbps DL + 15.09 Mbps UL = 129.21 Mbps`** | 网关/外网/HTTP **全链路 0 丢包** |
| **隐蔽故障捕获：重启后 IPv6 黑洞** | 冷重启后 IPv6 DNS 12/12 超时、`curl -6` 0 字节 | 自动识别 WAN 退化为 `fe80::` 黑洞，重连拨号后恢复 **48.5 ms** | 消除每次新建连接 1–4 秒隐性卡顿 |

> 完整探索过程、原始测试数据、同类开源项目（`flent`、`cake-autorate`、`5gtop`、`quectel-5g-tools`、`wifi-optimizer`）对标与避坑复盘见 [docs/EXPLORATION_REPORT.md](docs/EXPLORATION_REPORT.md)。

---

## 这个仓库解决了什么问题？你会得到什么？

大多数人家里网慢时第一反应是“换路由器”或“改 `1.1.1.1` DNS”，结果改完毫无效果甚至更慢。`wifi-booster` 提供**双形态交付**：

1. **给 AI Agent 用的标准 Skill（`SKILL.md` + `references/` + `scripts/`）**：让你的 AI 编程助手按严格串行流程自动跑完诊断、定位真实瓶颈、按你的路由器型号给出精确菜单步骤，并在你改完后输出改前/改后对比表。
2. **给普通用户下载即用的 Windows 一键小工具（`launchers/` + `scripts/`）**：不懂命令行也能直接双击跑全量诊断、用实时 5G 寻位仪（带蜂鸣声）找窗边最佳位置、一键可回滚优化网卡，以及自动生成改前/改后对比报告。

---

## 快速开始

### 方式 A：作为 AI Agent Skill 安装使用

1. **让你的 Agent 直接安装（最简单）**：把下面这句话发给支持 Skill 的 Agent 即可：
   > 请帮我安装这个 Skill：`https://github.com/Choysang/wifi-booster`
2. **使用命令行安装**（需已安装 Node.js 以运行 `npx`；Skill 本身运行不依赖 Node.js）：
   ```bash
   npx skills add Choysang/wifi-booster
   ```
3. **手动安装**：克隆仓库并将根目录（包含 `SKILL.md`、`references/`、`scripts/`）放到你的 Agent Skill 目录中。

**自然语言触发示例**：
- “帮我全面诊断家里的 Wi-Fi 和网络，找出真正的瓶颈，不要盲目怪 Wi-Fi，一步步带我修好并做改前改后对比”
- “我用的是 5G 插卡 CPE，不知道放家里哪个位置信号最好，帮我测一下并调优电脑网络”
- “家里上传文件时全网延迟飙升，帮我测下 Bufferbloat 和双栈 IPv6 有没有黑洞”

### 方式 B：Windows 用户下载即用（无需 AI / 无需安装依赖）

1. 在 GitHub 右上角点击 **Code → Download ZIP** 并解压到本地文件夹（或 `git clone https://github.com/Choysang/wifi-booster.git`）。
2. 打开 `launchers/` 目录，按编号顺序双击运行：
   - **`1_全自动网络诊断与生成基线_双击运行.bat`**：严格串行跑完 Wi-Fi 扫描、代理/TUN 检测、30 包延迟、50ms 高频抖动、双栈 IPv6 黑洞检测、绕缓存 DNS、下行/上行/RRUL 吞吐与 Bufferbloat，自动保存 `output/baseline_before.json`。
   - **`5_实时5G寻位测信号_双击运行.bat`**（5G/4G CPE 用户专用）：每 2 秒刷新 RSRP、SINR、MIMO Rank、BLER 与同频邻区优势差，按 **`[B]` 开启音频蜂鸣听声辨位**，按 **`[P]` 原地 5 秒快测**，帮你找到家里真正信号最强的窗位与朝向。
   - **`3_优化电脑网络_右键管理员运行.bat`**：自动校验网卡驱动真实 `ValidRegistryValues` 枚举、启动 **60 秒断网自动回滚看门狗**（断网自动恢复默认）、关闭 Windows 传递优化 P2P 后台上传并限制后台更新占满带宽；随时可用 **`4_还原电脑网络默认设置_右键管理员运行.bat`** 一键还原。
   - **`2_改后复测并生成对比表_双击运行.bat`**：全部改完后按同口径顺序重跑，自动与改前基线对比并生成 `output/comparison_report.md`。

---

## 配置、凭据与数据边界

- **无需额外配置或 API Key**：所有基础网络诊断、电脑调优与对比脚本开箱即用。
- **CPE 寻位密码安全**：`cpe_signal_finder.ps1` 仅在运行时交互输入路由器后台密码，**绝不写入磁盘、JSON 或日志**；退出时自动登出路由器会话。
- **数据去向透明**：
  - 诊断脚本仅向本地路由器网关（默认 `192.168.8.1`）、公共 DNS（`1.1.1.1`、`8.8.8.8` 及你网卡当前下发的 DNS）与 Cloudflare 测速边缘节点（`speed.cloudflare.com`）发起测速/探针请求；
  - 全部测试结果仅保存在本地 `output/` 目录（已在 `.gitignore` 中排除），**零遥测、零云端上传**。

---

## 兼容性与验证矩阵

| 维度 | 状态 | 说明 |
|---|---|---|
| **Windows 11 + PowerShell 5.1** | ✅ 已真机实测验证 | 完整验证 4 步串行审计、50ms 抖动、RRUL、IPv6 黑洞检测、Intel AX201 驱动调优与 60 秒看门狗 |
| **Python 3.10+ 标准库（`compare_baselines.py`）** | ✅ 已实机 + 单元测试验证 | 跨平台生成改前/改后 Markdown 对比表，零第三方依赖 |
| **5G/4G CPE 寻位（Tozed / ZLT X100M）** | ✅ 已真机实测验证 | 通过 `/cgi-bin/http.cgi` 只读读取 RSRP/SINR/Rank/BLER/同频邻区 |
| **5G/4G CPE 寻位（Huawei / ZTE 扩展适配）** | ⚠️ 扩展骨架（未真机验证） | 已在 `scripts/cpe_providers.ps1` 预留统一 Provider 接口，欢迎 PR 实机补充 |
| **macOS / Linux（`scripts/net_audit.sh`）** | ⚠️ 已静态语法检查（未真机验证） | 调用 `networkQuality -v`、`dig`、`ping`、`traceroute` 等标准命令 |
| **离线环境** | ⚠️ 部分支持 | 仅可执行第 1 步本机 Wi-Fi / 代理 / 路由检查与局域网网关延迟探测 |

---

## 适用边界

- **适用**：家庭光纤/宽带 Wi-Fi 慢、延迟抖动、上传拖垮全网（Bufferbloat）、双栈 IPv6 黑洞、4G/5G 插卡 CPE 室内选位、代理/TUN 分流与家庭宽带瓶颈剥离。
- **不适用**：企业机房 BGP/专线排障、云服务器应用层报错排查、无后台访问权限的公共校园网/酒店 Wi-Fi 路由器改造。

---

## 仓库目录与回归测试

```text
wifi-booster/
├── README.md                  # 项目说明、真实实测成绩单与安装指南
├── SKILL.md                   # 标准宿主中立 Agent Skill 主流程
├── references/
│   ├── diagnosis-protocol.md  # 四步串行口径、50ms 抖动、RRUL 与 SQM/cake-autorate 指南
│   └── cpe-rf-and-ipv6.md     # 4G/5G 射频寻位、IPv6 黑洞与 NAS 安全护栏
├── scripts/
│   ├── net_audit.ps1          # Windows 全自动严格串行诊断引擎（含 JSON 基线与对比）
│   ├── optimize_pc_network.ps1# Windows 网卡驱动调优 + 60s 断网回滚看门狗 + 一键还原
│   ├── cpe_signal_finder.ps1  # 5G/4G CPE 实时寻位仪（含音频蜂鸣 [B] 与 5 秒快测 [P]）
│   ├── cpe_providers.ps1      # 多厂商 CPE 适配器层（ZLT/Tozed 实机验证 + 扩展模板）
│   ├── compare_baselines.py   # Python 3 改前/改后对比表生成器
│   └── net_audit.sh           # macOS / Linux 串行诊断脚本
├── launchers/                 # Windows 双击即用中文一键启动器 (.bat)
├── tests/
│   └── test_compare_baselines.py
└── docs/
    └── EXPLORATION_REPORT.md  # 完整脱敏探索报告与竞品对标
```

运行回归测试：
```bash
# Windows
py -3 -m unittest discover -s tests -v

# macOS / Linux
python3 -m unittest discover -s tests -v
```
