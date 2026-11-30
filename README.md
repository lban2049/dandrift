# Dandrift（蒲絮）

> 开源仓库代号：`quick-route` · 意象源自蒲公英随风播散蒲絮——一念吹起，多处落根，风过无痕。

一款面向 macOS 的原生开源快捷捕捉与多出口分发工具。工作或阅读时通过全局热键快速打开悬浮输入框（或截屏后带图唤起输入框），一次输入即可自由选择存入个人私有笔记或发布到已打通的社交媒体。

**无自有云存储 · 零账号锁定 · 原生极速 · 插件化出口**

> **当前状态**：M4 已完成（首批全部 5 个出口：本地 Markdown、flomo、X BYOK + Typefully + Buffer + Intent、即刻网页会话扫码直发 + 半自动兜底、自定义 HTTP/Webhook，以及完整 `P1`–`P6` 页面均已落地，现进入 M5 Dogfooding 自用验收与开源发布准备）。本项目严格遵循 **Doc-First & Test-First** 工程流程，详见 [AGENTS.md](AGENTS.md)。

## 核心特性

- **双入口极速唤起**：纯文本热键直接聚焦输入；截图热键调用系统原生框选截图后立刻带图弹出浮窗（支持 `Cmd+V` 贴图与拖拽加图）。
- **全屏兼容的轻量悬浮窗**：基于 AppKit `NSPanel` 与 SwiftUI，可在全屏应用之上随时唤起、支持快速键盘操作（`Cmd+Enter` 发送、`Esc` 关闭）与自由拖拽调整输入框高度。
- **不做存储，只做路由器**：不建立自己的笔记库或云端数据库，本地仅保留配置、Keychain 密钥与失败重发队列。
- **原生常驻与开机自启动**：`LSUIElement` 纯菜单栏常驻，支持通过 macOS 原生 `SMAppService` 一键开启/关闭开机自启动并自动与「系统设置 → 登录项」真实状态同步。
- **防误发与局部失败保护**：私域出口默认记忆勾选，公域社交出口默认不继承勾选；多出口并发投递互不阻塞，单目标失败只保留失败项待重试，不重复写入已成功的平台。

## 首批支持出口

| 出口 | 实现方式 | 图片支持 | 说明 |
| --- | --- | --- | --- |
| **本地 Markdown** | 原生文件写入（支持 Daily Note 追加与独立文件） | 复制到附件目录并插入 Markdown / Obsidian `![[]]` 链接 | 完全本地可控，可作为默认兜底出口 |
| **flomo** | 官方 Webhook（`POST JSON`） | 接入全局 R2 图床后自动传图并附加 Markdown 图片链接；未配置图床时带图降级仅发文字并提示 | Webhook URL 存于 macOS Keychain |
| **X** | BYOK（OAuth 2.0 PKCE + X API v2）/ Typefully API v2 / Buffer GraphQL API | OAuth 与 Typefully 支持多图直传；Buffer 接入 R2 图床后自动通过 `assets` 发图（未配图床降级仅发文字） | 三种 API 模式在正文超 `280` 权重时均自动按语义边界智能拆分为 Thread 发布；同时提供 `x.com/intent/post` 零 Key 跳转兜底；API Key 均存 macOS Keychain |
| **即刻** | 网页会话扫码直发（默认）+ 半自动剪贴板兜底 | 直发模式支持多图七牛直传并顺序提交；兜底模式复制首图/文案并打开网页 | 内置非持久 `WKWebView` 一次扫码登录（`x-jike-access-token` / `x-jike-refresh-token` 仅存 macOS Keychain），支持 `401` 自动续期与浮窗单点选圈子 |
| **自定义 HTTP 接口** | 通用模板请求器（支持多实例与可选两步媒体上传） | 支持独立两步传图，或自动复用全局 Cloudflare R2 图床填充图片 URL 变量 | 可直接对接个人博客 API、Memos、Blinko、Discord 等 |

## 设计与规格文档

- [01 - 用户故事与产品需求](docs/01-用户故事与产品需求.md)：用户角色、核心用户故事与验收标准、MVP 范围边界（P0/P1/Non-goals）。
- [02 - UI 风格与页面清单](docs/02-UI风格与页面清单.md)：macOS 原生设计系统、6 个核心页面清单与线框布局。
- [03 - 交互设计与快捷键规范](docs/03-交互设计与快捷键规范.md)：双入口时序流程、防打断与防误发机制、全键盘快捷键映射、失败重试交互。
- [04 - 技术设计与模块架构](docs/04-技术设计与模块架构.md)：工程目录结构、核心数据模型与 `DestinationAdapter` 协议、并发路由与 5 个出口规格。
- [05 - 测试规范与验收用例](docs/05-测试规范与验收用例.md)：测试隔离原则、模块/Adapter 测试矩阵、需求映射用例与手工 E2E 验收清单。

## 路线图与成功指标

### 核心验收指标

- 连续两周高频自用无内容丢失事故；
- 纯文本全局热键唤起到光标可输入耗时 `< 500ms`；
- 首批 5 个出口全部通过单元测试与真实投递端到端验收；
- 开源仓库包含完整文档、脱敏配置示例与演示材料。

### 阶段规划

| 阶段 | 里程碑 | 状态 |
| ---: | --- | --- |
| M1 | 开源仓库治理、全量设计文档迁移与测试规范建立 | `done` |
| M2 | Mac 原生工程骨架、双全局热键、`NSPanel` 悬浮窗与 `screencapture` 集成 | `done` |
| M3 | 核心路由协议、Keychain 凭据管理、重试队列与 Markdown / flomo / 自定义接口 | `done` |
| M4 | X（BYOK + Intent 兜底）与即刻半自动出口，补全设置页与首次引导页 | `done` |
| M5 | 两周 Dogfooding 自用验收与 GitHub 开源首版发布（`.dmg` / Homebrew Cask） | `planned` |

### 明确边界（Non-goals）

- 不做自有云存储与用户账号体系；
- 不做历史笔记全文检索或重型管理后台；
- 不做 RPA 强模拟自动发帖与反风控对抗；
- 扩展项（截图二次标注、图床插件生态、浏览器伴侣扩展、跨平台移植）留待首版稳定后评估。

## 开发工作流

所有代码与文档改动必须遵循 [AGENTS.md](AGENTS.md) 与 [CONTRIBUTING.md](CONTRIBUTING.md)：

1. 先更新 `docs/` 下对应需求、UI、交互或架构文档与 `README.md`；
2. 再更新 `docs/05-测试规范与验收用例.md` 与 `Tests/` 下的测试用例；
3. 依据文档与测试实现功能；
4. 运行完整测试套并执行验收清单，更新 `CHANGELOG.md` 后提交。

### 本地构建、测试与发布（开发 / 发布环境隔离）

```bash
# 1. 运行架构边界检查、零警告编译与全量单元测试
./scripts/run-tests.sh

# 2. 构建开发环境包（数据目录 QuickRoute-Dev，Keychain 独立，绝不污染正式版）
./scripts/build-app.sh
open build/Dandrift-Dev.app

# 3. 开发验证通过后，构建 Release 稳定版并安装到 /Applications/Dandrift.app
./scripts/install-app.sh --launch
```

## 开源社区与安全

- 参与贡献：[CONTRIBUTING.md](CONTRIBUTING.md)
- 安全策略与密钥说明：[SECURITY.md](SECURITY.md)
- 变更记录：[CHANGELOG.md](CHANGELOG.md)
- 开源协议：[MIT License](LICENSE)
