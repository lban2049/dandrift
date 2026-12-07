<p align="center">
  <img src="branding/dandrift-icon-1024.png" width="96" height="96" alt="Dandrift Logo" />
</p>

<h1 align="center">Dandrift · 蒲絮</h1>

<p align="center">
  <strong>一念吹起，多处落根，风过无痕</strong><br />
  面向 macOS 的原生开源快捷捕捉与多出口分发路由器
</p>

<p align="center">
  <a href="https://github.com/lban2049/dandrift/actions/workflows/ci.yml"><img src="https://github.com/lban2049/dandrift/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="https://github.com/lban2049/dandrift/releases"><img src="https://img.shields.io/github/v/release/lban2049/dandrift?color=0A84FF" alt="Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.10+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License" /></a>
</p>

<p align="center">
  <strong>简体中文</strong> | <a href="README.en.md">English</a>
</p>

---

工作或阅读时按下全局热键，在任意全屏或桌面应用上方秒级唤起轻量悬浮窗（或框选截图后立刻带图弹出），一次输入即可自由路由到个人私有笔记与已打通的社交平台。

**不做云存储，只做路由器 · 零账号锁定 · 原生极速 · 插件化出口**

## 界面预览

<p align="center">
  <img src="docs/assets/preview-capture-panel.png" width="840" alt="Dandrift 悬浮捕捉面板" />
</p>

<p align="center">
  <img src="docs/assets/preview-workspace.png" width="840" alt="Dandrift 菜单栏卡片与设置窗口" />
</p>

## 核心特性

- **双入口极速唤起**：纯文本热键（默认 `⌥ Space`）直接聚焦输入；截图热键（默认 `⌥⇧S`）调用系统原生框选后立刻带图弹出浮窗（支持 `⌘V` 贴图、拖入图片、无客户端硬张数上限与缩略图拖拽排序）。
- **全屏兼容的克制浮窗**：基于 AppKit `NSPanel` 与 SwiftUI，在全屏 IDE / 浏览器上方随时唤起而不切换桌面空间；支持 `⌘↩` 发送、`Esc` 防误丢确认与输入框底部自由拖拽调高。
- **不做存储，只做路由器**：不建立自有笔记库或云端数据库，本地仅保留配置、`draft_recovery.json` 崩溃草稿恢复、待重试队列与 macOS Keychain 凭据。
- **原生常驻与开机自启动**：`LSUIElement` 纯菜单栏常驻，支持通过 macOS 原生 `SMAppService` 一键开启/关闭开机自启动并自动与「系统设置 → 登录项」真实状态同步。
- **本地 Agent 接入（CLI & MCP 双模式）**：内置单二进制 `dft` CLI（保留 `dandrift` 兼容别名，配合 `SKILL.md`）与标准 `stdio` MCP Server（`dft mcp`），通过同用户 `0600` 权限 Unix Domain Socket 桥接运行中的 `Dandrift.app`（零 TCP 端口、零独立进程 Keychain 弹窗），支持「私域直发·公域进浮窗确认」策略与草稿冲突保护。
- **防误发与局部失败保护**：私域出口默认记忆勾选，公域社交出口默认每次重置；多出口并发投递互不阻塞，局部失败仅保留失败项待重试，绝不重复写入已成功的平台。
- **安全与隐私边界**：零遥测、零自动上报；全部 API Key、Webhook URL 与会话 Token 聚合存储于 macOS Keychain 单条隔离 Vault 中，绝不明文落盘。

## 首批支持出口

| 出口 | 实现方式 | 图片支持 | 说明 |
| --- | --- | --- | --- |
| **本地 Markdown** | 原生文件写入（按日追加 Daily Note / 独立文件） | 复制到附件目录并插入标准 Markdown 或 Obsidian `![[]]` 链接 | 支持 YAML Frontmatter 与 `#标签` 汇总，完全本地可控 |
| **flomo** | 官方 Webhook（`POST JSON`） | 接入全局 R2 图床后自动传图并附带 Markdown 图片链接；未配图床带图发送降级仅发文字并提示 | Webhook URL 存于 macOS Keychain |
| **X** | **Typefully API v2** / **Buffer GraphQL API** / **OAuth 2.0 PKCE (BYOK)** / **网页 Intent 兜底** | OAuth 与 Typefully 支持多图直传；Buffer 接入 R2 图床后自动通过 `assets` 发图（未配图床降级仅发文字） | 三种 API 模式支持可配置超 `280` 权重长文策略（自动拆 Thread / 单条长文优先并在普通账号超限时自动降级拆 Thread / 仅发单条 X Premium 长文）；API Key 均存 macOS Keychain |
| **即刻** | **网页会话扫码直发**（默认）+ **半自动剪贴板兜底** | 直发模式支持多图七牛直传并顺序提交；兜底模式复制文字/首图并打开网页 | 内置非持久 `WKWebView` 一次扫码登录（Token 仅存 macOS Keychain），支持 `401` 自动续期与浮窗单点选圈子 |
| **自定义 HTTP 接口** | 通用模板请求器（支持多实例与可选两步媒体上传） | 支持独立两步传图，或自动复用全局 Cloudflare R2 图床填充图片 URL 变量 | 可直接对接个人博客 API、Memos、Blinko、Discord 等 |

> **全局图床扩展**：内置原生 `R2MediaHost`（纯 `Foundation` + `CryptoKit` 手写 AWS SigV4 `PUT`，零额外第三方依赖），支持 Cloudflare R2 为 flomo、X (Buffer) 与自定义接口提供统一传图。

## 安装与使用

### 方式一：下载 GitHub Release `.dmg`（推荐）

前往 [Releases](https://github.com/lban2049/dandrift/releases) 下载最新 `Dandrift-v*-macOS-arm64.dmg`（或对应架构包），将 `Dandrift.app` 拖入「应用程序」文件夹。

> **首次打开说明**：开源构建包当前采用本地/临时签名，尚未经过 Apple Developer ID 公证（Notarization）。若 macOS 提示“无法打开”或“已损坏”，可在拖入 `/Applications` 后执行以下命令移除隔离属性后打开，或直接从源码本地构建：
> ```bash
> xattr -cr /Applications/Dandrift.app
> open /Applications/Dandrift.app
> ```

### 方式二：从源码构建、测试与打包

要求 **macOS 14.0 (Sonoma)+** 与 **Xcode 15.4+ / Swift 5.10+**。本项目严格隔离**开发环境（Dev）**与**发布环境（Release）**，开发测试不会污染日常稳定版数据与 Keychain 凭据：

```bash
# 1. 克隆仓库
git clone https://github.com/lban2049/dandrift.git
cd dandrift

# 2. 运行架构边界检查、零警告编译与全量单元测试
./scripts/run-tests.sh

# 3. 构建开发环境包（产物位于 ./build/Dandrift-Dev.app，数据目录 QuickRoute-Dev）
./scripts/build-app.sh
open ./build/Dandrift-Dev.app

# 4. 安装 Release 稳定版到 /Applications/Dandrift.app（或打包分发 DMG 到 dist/）
./scripts/install-app.sh --launch
./scripts/package-dmg.sh
```

## 设计与规格文档

本项目严格遵循 **Doc-First & Test-First** 工程流程，所有核心设计均沉淀于 `docs/` 目录并与代码双向同步：

- [01 - 用户故事与产品需求](docs/01-用户故事与产品需求.md)：用户角色、核心用户故事（`US-01`–`US-11`）与验收标准、MVP 范围边界。
- [02 - UI 风格与页面清单](docs/02-UI风格与页面清单.md)：macOS 原生设计系统、6 个核心页面（`P1`–`P6`）清单与布局结构。
- [03 - 交互设计与快捷键规范](docs/03-交互设计与快捷键规范.md)：双入口时序流程、防打断与防误发机制、全键盘快捷键映射与失败重试交互。
- [04 - 技术设计与模块架构](docs/04-技术设计与模块架构.md)：SwiftPM 多模块目录、核心数据模型、`DestinationAdapter` 协议、并发路由与 5 个出口规格。
- [05 - 测试规范与验收用例](docs/05-测试规范与验收用例.md)：测试隔离原则、模块/Adapter 测试矩阵（`TC-*`）与手工 E2E 验收清单。

## 路线图与边界

| 阶段 | 里程碑 | 状态 |
| ---: | --- | --- |
| M1 | 开源仓库治理、全量设计文档迁移与测试规范建立 | `done` |
| M2 | Mac 原生工程骨架、双全局热键、`NSPanel` 悬浮窗与 `screencapture` 集成 | `done` |
| M3 | 核心路由协议、Keychain 单 Vault 凭据管理、重试队列与 Markdown / flomo / 自定义接口 | `done` |
| M4 | X（Typefully / Buffer / OAuth 2.0 / Intent + 自动拆 Thread）、即刻（扫码直发 + 选圈子 + 兜底）、Cloudflare R2 图床、开机自启动与全量 `P1`–`P6` 原生 UI | `done` |
| M5 | GitHub 开源首版发布（CI + `.dmg` 自动构建）；Apple Developer ID 公证与 Homebrew Cask 持续推进 | `in progress` |

### 明确边界（Non-goals）

- 不做自有云存储与用户账号体系；
- 不做历史笔记全文检索或重型管理后台；
- 不做 RPA 强模拟自动发帖与反风控对抗；
- 扩展项（截图二次标注、图床插件生态、浏览器伴侣扩展、跨平台移植）留待首版稳定后评估。

## 开源协作与安全

- 开发规范：[AGENTS.md](AGENTS.md)
- 参与贡献：[CONTRIBUTING.md](CONTRIBUTING.md)
- 安全策略与密钥说明：[SECURITY.md](SECURITY.md)
- 变更记录：[CHANGELOG.md](CHANGELOG.md)
- 开源协议：[MIT License](LICENSE)
