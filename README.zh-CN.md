<p align="center">
  <img src="assets/icon.png" width="112" height="112" alt="QuotaPulse Icon" />
</p>

<h1 align="center">QuotaPulse</h1>

<p align="center">
  <strong>极致轻量的 macOS 原生菜单栏监控工具 —— 一屏掌控 CPU、内存、Antigravity (<code>agy</code>)、Codex 与 Claude Code 实时额度。</strong>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/sumingcheng/QuotaPulse/actions/workflows/ci.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/sumingcheng/QuotaPulse/ci.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=CI" alt="CI 状态" />
  </a>
  <a href="https://github.com/sumingcheng/QuotaPulse/releases/latest">
    <img src="https://img.shields.io/github/v/release/sumingcheng/QuotaPulse?style=flat-square&color=0ea5e9" alt="最新版本" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/第三方依赖-0-2ea44f?style=flat-square" alt="零第三方依赖" />
  <img src="https://img.shields.io/badge/DMG%20安装包-~2%20MB-0ea5e9?style=flat-square" alt="DMG 安装包 ~2 MB" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-6366f1?style=flat-square" alt="MIT License" />
  </a>
</p>

---

## 实机效果预览

### 菜单栏弹窗（深色 & 浅色主题）

<p align="center">
  <img src="assets/preview_zh.png" width="380" alt="QuotaPulse 深色模式预览" />
  &nbsp;
  <img src="assets/preview_zh_light.png" width="380" alt="QuotaPulse 浅色模式预览" />
</p>

### 原生 macOS 设置窗口（深色 & 浅色主题）

<p align="center">
  <img src="assets/settings_dark_zh.png" width="380" alt="QuotaPulse 设置窗口深色模式" />
  &nbsp;
  <img src="assets/settings_light_zh.png" width="380" alt="QuotaPulse 设置窗口浅色模式" />
</p>

```text
仅图标（默认，约 26pt — 纯净单色开环 + 45° 脉搏点；悬停显示实时摘要，低额度/高负载自动亮橙/红提示点）
双行数值（可选，约 98pt）:   CPU 8% | AGY 96%  /  MEM 64% | CDX 56%
标准单行（可选，约 222pt）:  CPU 8%  MEM 64%  AGY 96%  CDX 56%
紧凑单行（可选，约 181pt）:  C 8% · M 64% · A 96% · X 56%
```

- **等宽数字渲染**（`monospacedDigit`）：数值跳动时菜单栏宽度纹丝不动，零抖动。
- **语义化告警着色**：日常保持系统原生单色风格，仅在 CPU/内存飙高、内存压力升高或剩余额度低于 25% / 10%（仅图标模式脉搏点为 20% / 10%）时自动高亮为橙色/红色。
- **AGY 独立模型池清晰可见**：在仅图标悬停摘要与圆环卡片中，Antigravity 会将独立的 `Gemini` 与 `Claude/GPT` 配额池自动拆开展示，Claude/GPT 池耗尽时绝不遮挡健康的 Gemini 余量。

---

## 为什么做 QuotaPulse？

现有的开发辅助工具往往要么套了一层沉重的 Electron / Chromium，要么只看硬件监控、要么只看 AI 额度，顶部菜单栏越塞越长。**QuotaPulse** 用纯 Swift 6 原生编写，把「系统脉搏」与「AI 编程额度」合二为一：

| 维度 | QuotaPulse | 常见 Electron 菜单栏工具 |
| :--- | :--- | :--- |
| **技术栈** | 纯 Swift 6（`AppKit` + 懒加载 `SwiftUI`） | Node.js + Chromium |
| **二进制 / 应用 / DMG 体积** | **约 1.0 MB** 去符号二进制 · **约 2.4 MB** `.app` · **约 2 MB** `.dmg` | 150–300 MB |
| **物理内存占用** | **约 23.3 MB**（`sample` 实测） | 180–350 MB |
| **常驻空闲 CPU** | **0.00%**（采样空闲 CPU） | 1–5% |
| **第三方依赖** | **0** | 数百个 npm 包 |
| **Dock 图标** | 无（纯菜单栏常驻 `LSUIElement`） | 可选 |

---

## 核心特性

- **极简动态 Apple 圆环小卡片**：无标题栏、无多余装饰，左键点开即纯粹呈现 `CPU` / `内存` 与当前活跃 AI 额度圆环（`AGY`、`Codex`、`Claude`），仅在右上角提供克制的设置齿轮入口。轻点任意圆环平滑展开毛玻璃明细抽屉（CPU 用户/系统态与负载、内存分布与压力指示灯、或各模型池剩余百分比、重置倒计时与 Credits），点击右上角齿轮或按 `⌘,` 即可打开原生设置窗口。
- **原生 macOS 设置窗口与深浅外观主题**：采用苹果「系统设置」风格分组卡片布局，涵盖 **常规**（开机自启、语言、外观主题）、**菜单栏**（菜单栏样式、内存显示单位）、**额度查询与刷新**（刷新频率、`agy` / `codex` / `claude` 实时连接状态与配置提示、立即刷新）与 **关于** 底部栏。支持 `跟随系统` / `浅色` / `深色` 外观实时热切换（弹窗与设置窗口同步生效），关闭设置窗口即释放 SwiftUI 视图树以保持极低常驻内存。
- **AGY 独立 `Gemini` 与 `Claude/GPT` 模型池拆分**：解析 `agy usage --json`，自动过滤已禁用和已过期配额桶，并将 Antigravity 的 `Gemini` 与 `Claude/GPT` 独立配额池拆分为独立圆环展示。自动从标准 `PATH`、Homebrew、`nvm`、桌面版内置 Helper（`/Applications/Antigravity.app`、`/Applications/Gemini.app`）与 `~/.gemini/bin` 发现新版 `agy`（v1.5.22+），自动跳过旧版副本。
- **未安装 / 未配置数据源自动隐身**：本机未安装或尚未完成登录配置的 CLI 自动判定为 `.notInstalled` / `.unavailable`，在菜单栏和弹窗中完全隐藏、零视觉噪音；无 5 小时限制的订阅周期（如 Codex 周限额计划）也会自动省去 `5h` 圆环。
- **原生中英双语（默认跟随系统）**：自动识别 macOS 系统首选语言（`CFBundleLocalizations = ["en", "zh_CN"]`），并支持在设置窗口或右键菜单「语言」中一键热切换 `跟随系统` / `English` / `简体中文`，无需重启即时生效。
- **Mach 内核直采系统指标（零子进程与零 VM 分配）**
  - **CPU**：直接调用 Darwin `host_statistics`（`HOST_CPU_LOAD_INFO`）与 `getloadavg` 计算内核 ticks 差值，单次采样零 VM 页分配（总占用、用户态/系统态占比、核心数与 1m/5m 平均负载），绝不轮询 `top` / `ps`。
  - **内存**：采用与 macOS 活动监视器一致的口径（`App + 联动 + 压缩`），调用 `host_statistics64` 并通过预解析 sysctl MIB 直读内核内存压力等级（`kern.memorystatus_vm_pressure_level`）。
- **官方本地协议读取 AI 额度**
  - **Antigravity (`agy`)**：调用官方 `agy usage --json`，解析各模型分组的 `5h` 与 `周` 剩余额度及精确重置倒计时。
  - **Codex (`codex`)**：通过官方 `codex app-server --stdio` JSON-RPC 2.0 协议（`initialize` → `initialized` → `account/rateLimits/read`）获取订阅档位、各周期余量、Credits 与重置时间，查询完毕立即回收临时进程。
  - **Claude Code (`claude`)**：内置官方 `statusLine` 桥接模式（`--claude-statusline`），1 MiB 标准输入上限、零钥匙串弹窗、零凭据接触地接收 `five_hour` 与 `seven_day` 额度，写入 `0700` 专属缓存目录下的 `0600` 原子脱敏文件。
- **专为 Apple Silicon 省电与低占用设计**
  - **自适应双层轮询**：弹窗展开或菜单栏显示文字时 CPU/内存每 **2 秒** 采样（500ms leeway），默认仅图标模式且弹窗关闭时自动降频至 **15 秒**（3s leeway）；AI 额度支持 `1m / 3m（默认）/ 5m / 10m` 后台轮询（15s leeway）+ 点击弹窗静默刷新（5 秒单调时钟防抖）+ 睡眠唤醒自动同步。
  - **AppKit 缓存绘制 + 弹窗关闭即释放**：菜单栏矢量图标与渲染签名全程缓存（状态未变时零重绘），SwiftUI 详情面板首次点击懒加载并在关闭后立即释放，最小化常驻内存。
  - **热路径零分配优化**：自研 UTF-8 零分配 ISO 8601 解析器、`stat(2)` 校验的 CLI 路径缓存与 `strip -S -x` 精简发布二进制。
  - **一键开机自启**：基于 macOS 原生 `SMAppService.mainApp`，并完整处理「需系统设置批准」状态。

---

## 系统架构

```mermaid
flowchart LR
    subgraph HighFreq["系统指标直采（Mach C APIs · 活跃 2s / 静默 15s）"]
        M1["host_statistics (HOST_CPU_LOAD_INFO) + getloadavg"] --> SM["SystemMonitor"]
        M2["host_statistics64 + sysctl MIB"] --> SM
    end

    subgraph LowFreq["AI 额度采集（1m–10m · 官方 CLI 与 Hook）"]
        A1["agy usage --json"] --> AP["AntigravityQuotaProvider"]
        C1["codex app-server --stdio\n(account/rateLimits/read)"] --> CP["CodexQuotaProvider"]
        L1["Claude Code statusLine\n(--claude-statusline)"] --> LP["ClaudeCodeQuotaProvider"]
    end

    SM --> Store["MonitorStore (@MainActor)"]
    AP --> Store
    CP --> Store
    LP --> Store

    Store --> Bar["StatusBarRenderer\n(NSStatusItem · AppKit)"]
    Store -. "首次点击懒加载" .-> Pop["PopoverView\n(NSPopover · SwiftUI)"]
    Store -. "按 ⌘, / 齿轮懒加载" .-> Set["SettingsView\n(NSWindow · SwiftUI)"]
```

### 隐私与安全承诺

- **完全本地运行、零遥测**：零第三方依赖，不包含任何统计埋点、崩溃上报或中转服务器调用。
- **零凭据接触**：**绝不读取、存储、传输或打印** `~/.codex/auth.json`、`~/.claude/.credentials.json`、钥匙串条目、Cookie、API Key、OAuth Token 或账号 ID。
- **零原始 stderr 泄露、受限缓存与去符号发布**：所有子进程 `stderr` 在内核层直接丢弃至 `/dev/null`，错误状态全部通过白名单 `QuotaStatusReason` 映射；`--claude-statusline` 强制 1 MiB 输入上限并在 `0700` 目录中以 `0600` 权限原子替换写入；发布包在签名前执行 `strip -S -x`，避免残留任何本机编译路径。详见 [SECURITY.md](SECURITY.md)。

---

## 环境要求

- **Apple Silicon Mac（`arm64`，M1 及以上）**，系统需 **macOS 14.0 (Sonoma)** 及以上（不兼容旧款 Intel 芯片）
- 本机可选 CLI（未安装或未配置的自动隐藏，不影响其他模块）：
  - [Antigravity CLI](https://antigravity.google)（`agy` v1.5.22+，支持 `agy usage --json`）
  - [Codex CLI](https://github.com/openai/codex)（`codex`，支持 `codex app-server --stdio`）
  - [Claude Code](https://code.claude.com)（`claude`，配合官方 `statusLine` `rate_limits` 钩子）

---

## 下载与安装

### 方式一：直接下载预编译 `.dmg` 安装包（推荐）

1. 前往 [GitHub Releases](https://github.com/sumingcheng/QuotaPulse/releases/latest) 下载最新的 **`QuotaPulse-v*-macos-arm64.dmg`** 与 **`SHA256SUMS.txt`**（约 `2 MB`，仅支持 Apple Silicon）。
2. 打开前先**校验 SHA-256 哈希**：
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. 双击打开 `.dmg`，将 **QuotaPulse** 拖入 **Applications（应用程序）** 文件夹。
4. 当前发布包采用本地自签名（尚未接入付费 Apple Developer ID 公证），macOS Gatekeeper（含 macOS Sequoia）会在首次启动时拦截带隔离属性的自签名应用。确认校验和无误后，仅移除隔离属性即可：
   ```bash
   xattr -d com.apple.quarantine /Applications/QuotaPulse.app
   ```
   之后从应用程序文件夹或聚焦搜索启动 **QuotaPulse**。

### 可选：接入 Claude Code 额度（零钥匙串弹窗）

如果本机安装了 **Claude Code**，只需在 `~/.claude/settings.json` 中添加以下 `statusLine` 配置：

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --claude-statusline"
  }
}
```

Claude Code 对话时会自动将官方 `rate_limits`（5 小时与 7 天额度）同步给 QuotaPulse，仅在 `~/Library/Caches/io.github.sumingcheng.QuotaPulse/claude-usage.json`（`0600` 权限）保存脱敏后的百分比与重置时间，并在卡片中自动呈现 `Claude 5h` / `Claude 周` 圆环。

### 方式二：源码编译与打包（需 Xcode / Swift 6.0+）

```bash
git clone https://github.com/sumingcheng/QuotaPulse.git
cd QuotaPulse

# 运行单元测试（需完整 Xcode / XCTest）
swift test

# 编译 Release 优化版、生成应用图标、去符号自签名并带回滚保护安装至 /Applications/QuotaPulse.app
./scripts/build_and_install.sh

# 或打包生成可分发的 Apple Silicon .dmg 与 SHA256SUMS（输出至 ./dist/）
./scripts/package_dmg.sh

# 启动应用
open -a QuotaPulse
```

### 命令行单次探活（`--probe`）

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --probe
```

输出示例：

```text
MenuBar: CPU 18%  MEM 64%  AGY 96%  CDX 56%
CPU: 18.2% (user 11.4%, sys 6.8%, cores 10, load 1.87/1.86)
Memory: 64.1% (10.3 GB / 16.0 GB, pressure: Normal)
Antigravity status: ok
  - [Gemini] 5h: 97% (reset: 52m)
  - [Gemini] Weekly: 96% (reset: 21h 36m)
  - [Claude / GPT] 5h: 100% (reset: -)
  - [Claude / GPT] Weekly: 100% (reset: -)
Codex status: ok plan: PRO
  - [Codex] Weekly: 56% (reset: 2d 11h)
Claude Code status: notInstalled
```

---

## 日常使用与快捷键

- **左键点击菜单栏图标**：展开极简动态圆环玻璃卡片，并静默刷新硬件与 AI 额度（5 秒单调防抖，如有周期跨过重置时间则立即刷新）；轻点任意圆环平滑展开明细，或点击右上角齿轮图标打开 **设置**。
- **原生设置窗口（弹窗内按 `⌘,` 或右键菜单「设置…」，`⌘W` 关闭）**：一站式管理开机自动启动、语言（`跟随系统` / `English` / `简体中文`）、外观主题（`跟随系统` / `浅色` / `深色`）、菜单栏样式（`仅图标` / `双行数值` / `标准单行` / `紧凑单行`）、内存单位（`%` / `GB`）、后台刷新频率（`1m` / `3m` / `5m` / `10m`）、各 AI 数据源实时状态（`agy`、`codex`、`claude`）与「立即刷新」。
- **右键（或 Ctrl + 点击）菜单栏图标**：呼出原生 macOS 快捷菜单，快速进入 **设置… (`⌘,`)** 或直接切换菜单栏样式、内存单位、刷新频率、语言、外观主题、开机自启与退出（`⌘Q`）。

---

## 常见问题与排查

<details>
<summary><strong>macOS 阻止首次打开（未公证 / 本地自签名版本）怎么办？</strong></summary>

当前发布版本采用本地自签名（尚未接入付费 Apple Developer ID 公证），macOS Gatekeeper（含 macOS 15 Sequoia，可能会对带隔离属性的自签名应用提示无法验证或“已损坏”）会在首次启动时拦截。请先使用 `shasum -a 256 -c SHA256SUMS.txt` 校验安装包，再将 **QuotaPulse.app** 拖入 `/Applications` 后，仅移除隔离属性：

```bash
xattr -d com.apple.quarantine /Applications/QuotaPulse.app
```

也可以直接通过 `./scripts/build_and_install.sh` 从源码在本地编译并签名安装。
</details>

<details>
<summary><strong>我已登录 Antigravity 桌面版，为什么菜单栏/卡片里看不到 <code>agy</code>？</strong></summary>

`agy` 命令行工具与 Antigravity 桌面应用的登录态相互独立，且额度查询需要 `agy` **v1.5.22+**。由于 QuotaPulse 会自动隐藏未登录/未配置（`.unavailable`）的数据源，请在终端检查并登录一次：

```bash
agy --version
agy login --status
agy login
```

如果 `PATH` 中存在旧版本，请先运行 `agy update` 升级，再通过 `--probe` 确认 QuotaPulse 已正常检测到可用 CLI。
</details>

<details>
<summary><strong>如何快速排查某个额度源为何隐藏或验证采集状态？</strong></summary>

在终端运行内置探活命令：

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --probe
```

它会以严格白名单状态码输出所有模块状态（`ok`、`notInstalled`、`unavailable(...)`、`error(...)`），绝不打印凭据、Token 或原始 `stderr`。
</details>

<details>
<summary><strong>开机自启是如何实现的？提示需要系统设置批准怎么办？</strong></summary>

QuotaPulse 使用 macOS 原生 `SMAppService.mainApp`。请确保应用位于 `/Applications/QuotaPulse.app`，在 **设置**（`⌘,`）或右键菜单中开启「开机自动启动」即可。如果系统要求用户确认，界面会清晰标示需批准状态并提供一键跳转到「系统设置 → 通用 → 登录项」的入口。
</details>

<details>
<summary><strong>配置完 Claude Code 的 <code>statusLine</code> 后为何还没出现？</strong></summary>

请确认本机已安装 `claude` 命令，并在修改 `~/.claude/settings.json` 后在 Claude Code 中发送至少一轮对话，触发它向 `--claude-statusline` 推送 `rate_limits`。在首次收到有效额度前（或卸载 `claude` 后），QuotaPulse 会自动保持 Claude 区域隐藏。
</details>

---

## 演进路线图（Roadmap）

- [x] 支持 Claude Code 额度（官方 `statusLine` 零凭据接入 `5h` 与 `周` 维度）
- [x] GitHub Actions 持续集成与自动打包发布 Apple Silicon `.dmg`
- [ ] 扩展更多 AI 编程额度源（Gemini CLI、Cursor 等）
- [ ] 支持自定义顶部菜单栏显示项与排序
- [ ] 低额度 macOS 原生系统通知提醒
- [ ] Apple Developer ID 公证签名 `.dmg` 与 Homebrew Cask 分发

---

## 项目结构

```text
QuotaPulse/
├── Package.swift
├── VERSION
├── .github/
│   └── workflows/                   # macOS Apple Silicon CI 与标签自动发版流程
├── Sources/
│   ├── QuotaPulseCore/              # 纯 Swift 6 核心逻辑与采集器（含完整单元测试）
│   │   ├── Models.swift
│   │   ├── SystemMonitor.swift      # 零 VM 分配 Mach host_statistics 与 host_statistics64
│   │   ├── CLIResolver.swift        # LaunchServices 安全的 PATH 查找与超时子进程执行器
│   │   ├── AntigravityQuotaProvider.swift
│   │   ├── CodexQuotaProvider.swift
│   │   ├── ClaudeCodeQuotaProvider.swift
│   │   ├── Formatting.swift
│   │   └── Localization.swift       # 零依赖中英双语字符串表
│   └── QuotaPulseApp/               # macOS 原生菜单栏应用
│       ├── main.swift               # GUI 入口 + --probe + --claude-statusline + 预览渲染参数
│       ├── AppDelegate.swift        # NSStatusItem、懒加载/关闭即释放 NSPopover、外观同步、右键菜单与唤醒监听
│       ├── MonitorStore.swift       # 自适应协同定时器、偏好持久化与 SMAppService 集成
│       ├── StatusBarRenderer.swift  # 缓存式 AppKit 矢量图标与差量 NSAttributedString 绘制
│       ├── PopoverView.swift        # 极简动态圆环弹窗、明细抽屉与右上角设置齿轮
│       ├── SettingsView.swift       # 原生 macOS 分组卡片设置界面（深色 / 浅色双主题）
│       ├── SettingsWindowController.swift  # 懒加载/关闭即释放 NSWindow 与 ⌘W/⌘, 快捷键处理
│       └── PreviewRenderer.swift    # Retina 深浅色中英弹窗与设置窗口预览图生成器
├── Tests/QuotaPulseCoreTests/       # 解析器、隐私 Schema、Mach 端口与伪 CLI 子进程测试
├── scripts/
│   ├── generate_icon.swift          # CoreGraphics 程序化 .iconset 图标生成器
│   ├── build_and_install.sh         # Release 编译 + strip -S -x + 自签名 + 回滚保护安装
│   └── package_dmg.sh               # Apple Silicon arm64 去符号 .dmg 与 SHA256SUMS 打包脚本
└── assets/
```

---

## 参与贡献与安全反馈

- 欢迎提交 Issue 与 PR，请先查阅 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [社区行为准则](CODE_OF_CONDUCT.md)。
- 如发现安全或隐私相关问题，请通过 [SECURITY.md](SECURITY.md) 中的私密渠道反馈。

## 开源协议

本项目基于 [MIT License](LICENSE) 协议开源。
