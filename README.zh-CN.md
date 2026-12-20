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
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/第三方依赖-0-2ea44f?style=flat-square" alt="零第三方依赖" />
  <img src="https://img.shields.io/badge/DMG%20安装包-~1.8%20MB-0ea5e9?style=flat-square" alt="DMG 安装包 ~1.8 MB" />
  <img src="https://img.shields.io/badge/License-MIT-6366f1?style=flat-square" alt="MIT License" />
</p>

---

## 实机效果预览

<p align="center">
  <img src="assets/preview_zh.png" width="380" alt="QuotaPulse 深色模式预览" />
  &nbsp;
  <img src="assets/preview_zh_light.png" width="380" alt="QuotaPulse 浅色模式预览" />
</p>

```text
仅图标（默认，约 26pt — 状态栏零干扰；悬停显示实时摘要，低额度/高负载自动亮微光提示点）
双行数值（可选，约 98pt）:   CPU 8% | AGY 96%  /  MEM 82% | CDX 56%
标准单行（可选，约 222pt）:  CPU 8%  MEM 82%  AGY 96%  CDX 56%
紧凑单行（可选，约 181pt）:  C 8% · M 82% · A 96% · X 56%
```

- **等宽数字渲染**（`monospacedDigit`）：数值跳动时菜单栏宽度纹丝不动，零抖动。
- **语义化告警着色**：日常保持系统原生配色，仅在 CPU/内存飙高、内存压力升高或剩余额度低于 25% / 10% 时自动高亮为橙色/红色。
- **最低余量优先提示**：顶部栏中 `AGY` 与 `CDX` 自动展示所有活跃周期中的最低剩余百分比，点击即可展开查看各模型分组进度条与精确重置倒计时。

---

## 为什么做 QuotaPulse？

现有的开发辅助工具往往要么套了一层沉重的 Electron / Chromium，要么只看硬件监控、要么只看 AI 额度，顶部菜单栏越塞越长。**QuotaPulse** 用纯 Swift 6 原生重写，把「系统脉搏」与「AI 编程额度」合二为一：

| 维度 | QuotaPulse | 常见 Electron 菜单栏工具 |
| :--- | :--- | :--- |
| **技术栈** | 纯 Swift 6（`AppKit` + 懒加载 `SwiftUI`） | Node.js + Chromium |
| **安装包体积** | **约 2.4 MB** | 150–300 MB |
| **物理内存占用** | **约 23.3 MB**（`sample` 实测） | 180–350 MB |
| **常驻空闲 CPU** | **0.00%**（100% 内核休眠） | 1–5% |
| **第三方依赖** | **0** | 数百个 npm 包 |
| **Dock 图标** | 无（纯菜单栏常驻 `LSUIElement`） | 可选 |

---

## 核心特性

- **原生中英双语（默认跟随系统）**：自动识别 macOS 系统首选语言，同时支持在右键菜单「语言 / Language」里一键热切换 `跟随系统` / `English` / `简体中文`，无需重启即时生效。
- **零干扰动态圆环小卡片**：无标题栏、无产品名、无按钮，左键点开即纯粹展示 `CPU` / `内存` | `AGY`（多模型池自动拆分为 `Gemini` 与 `第三方`）| `Codex` | `Claude` 圆环仪表（未安装或未配置的 CLI、无 5 小时限制的周期自动隐藏），轻点任意圆环平滑展开对应周期明细，全部设置与退出统一收进右键菜单。
- **Mach 内核直采系统指标（零子进程开销）**
  - **CPU**：直接调用 Darwin `host_processor_info` 计算内核 ticks 差值（总占用、用户态/系统态占比、核心数与 1m/5m 平均负载），绝不轮询 `top` / `ps`。
  - **内存**：采用与 macOS 活动监视器一致的算法（`App + 联动 + 压缩`），调用 `host_statistics64` 并直读内核内存压力等级（`kern.memorystatus_vm_pressure_level`）。
- **官方本地 CLI 协议读取 AI 额度**
  - **Antigravity (`agy`)**：调用官方 `agy usage --json`，完整解析各模型分组（Gemini、Claude / GPT）的 `5h` 与 `Weekly` 剩余额度及重置倒计时。
  - **Codex (`codex`)**：通过官方 `codex app-server --stdio` JSON-RPC 2.0 协议调用 `account/rateLimits/read`，展示订阅档位、各周期余量、Credits 与重置时间，查询完毕立即回收临时进程。
  - **Claude Code (`claude`)**：内置官方 `statusLine` 桥接模式（`--claude-statusline`），零钥匙串弹窗、零凭据接触地接收 `five_hour` 与 `seven_day` 官方额度，本机未安装或未配置 `statusLine` 时自动隐身零干扰。
- **专为 Apple Silicon 省电与低占用设计**
  - **双层分层轮询**：CPU/内存每 2 秒微秒级采样（500ms leeway 协同休眠）；AI 额度支持 `1m / 3m / 5m / 10m` 低频轮询 + 弹窗按需刷新 + 睡眠唤醒自动同步。
  - **AppKit 直绘 + 弹窗懒加载**：菜单栏直接绘制 `NSAttributedString`，SwiftUI 详情面板仅在首次点击时初始化。
  - **一键开机自启**：基于 macOS 原生 `SMAppService.mainApp`。

---

## 隐私与安全承诺

- **完全本地运行**：不包含任何遥测统计或第三方服务器中转。
- **零凭据接触**：所有鉴权均复用本机已登录的 `agy` 与 `codex` CLI，**绝不读取、存储、传输或打印**任何 OAuth Token、API Key、Cookie 或账号 ID。

---

## 环境要求

- **Apple Silicon Mac（`arm64`，M1 及以上）**，系统需 **macOS 14.0 (Sonoma)** 及以上（不兼容旧款 Intel 芯片）
- 本机可选 CLI（未安装的自动隐藏，不影响其他模块）：
  - `agy`（v1.5.22+，支持 `agy usage --json`；自动发现标准 `PATH`、桌面 App 内置 Helper 与 `~/.gemini/bin` 中的新版 `agy`。注意 CLI 与 Antigravity 桌面版登录态相互独立，如提示待配置请在终端执行一次 `agy login`）
  - `codex`（支持 `codex app-server --stdio`）
  - `claude`（Claude Code，配合官方 `statusLine` `rate_limits` 钩子）

---

## 下载与安装

### 方式一：直接下载预编译 `.dmg` 安装包（推荐）

1. 前往 [GitHub Releases](https://github.com/sumingcheng/QuotaPulse/releases/latest) 下载 **`QuotaPulse-v0.3.1-macos-arm64.dmg`**（约 `1.9 MB`，仅支持 Apple Silicon）。
2. 双击打开 `.dmg`，将 **QuotaPulse** 拖入 **Applications（应用程序）** 文件夹。
3. 预发布版本采用本地自签名，如首次打开遇到 macOS 安全拦截，在终端执行一次解除隔离属性即可：
   ```bash
   xattr -cr /Applications/QuotaPulse.app
   ```

### 可选：接入 Claude Code 额度（零钥匙串弹窗）

如果本机安装了 **Claude Code**，只需在 `~/.claude/settings.json` 里添加一行 `statusLine` 配置：

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --claude-statusline"
  }
}
```

Claude Code 对话时会自动将官方 `rate_limits`（5 小时与 7 天额度）同步给 QuotaPulse，仅本地保存脱敏后的百分比与重置时间（`0600` 权限），并在卡片里自动呈现 `Claude 5h` / `Claude 周` 圆环。

### 方式二：源码编译与打包（需 Xcode / Swift 6.0+）

```bash
git clone https://github.com/sumingcheng/QuotaPulse.git
cd QuotaPulse

# 运行单元测试
swift test

# 编译 Release 优化版、生成应用图标、本地自签名并安装到 /Applications/QuotaPulse.app
./scripts/build_and_install.sh

# 或打包生成可分发的 Apple Silicon .dmg 安装镜像（默认读取 ./VERSION，输出至 ./dist/）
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
AGY status: ok
  - [Gemini] 5h: 97% (reset: 52m)
  - [Gemini] Weekly: 96% (reset: 21h 36m)
  - [Claude / GPT] 5h: 100% (reset: -)
  - [Claude / GPT] Weekly: 100% (reset: -)
Codex status: ok plan: PRO
  - [Codex] Weekly: 56% (reset: 2d 11h)
```

---

## 日常使用

- **左键点击菜单栏图标**：展开零干扰 4 枚圆环玻璃卡片，每次点开自动静默刷新一次硬件与 `agy` / `codex` 额度（5 秒防抖）；轻点任意圆环平滑展开明细。
- **右键（或 Ctrl + 点击）菜单栏图标**：呼出原生 macOS 菜单，集中管理全部设置（状态栏样式、内存 `%`/`GB`、后台刷新周期、语言 `跟随系统`/`English`/`简体中文`、开机自启与退出）。

---

## 演进路线图（Roadmap）

- [x] 支持 Claude Code 额度（官方 `statusLine` 零凭据接入 `5h` 与 `周` 维度）
- [ ] 扩展更多 AI 编程额度源（Gemini CLI、Cursor 等）
- [ ] 支持自定义顶部菜单栏显示项与排序
- [ ] 低额度 macOS 原生系统通知提醒
- [ ] GitHub Actions 自动构建签名 `.dmg` 与 Homebrew Cask 分发

---

## 开源协议

本项目基于 [MIT License](LICENSE) 协议开源。
