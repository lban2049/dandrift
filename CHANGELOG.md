# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- 初始化开源仓库结构与 MIT 协议、贡献指南、安全策略。
- 新增 `AGENTS.md`，确立文档优先、测试优先、原生工程标准与脱敏提交规范。
- 迁移并完善 `docs/01` 至 `docs/04` 需求、UI、交互与技术架构设计文档。
- 新增 `docs/05-测试规范与验收用例.md`，建立核心模块与首批 5 个 Adapter 的测试矩阵与验收清单。
- 补全开发前技术设计契约：确定原生 SPM 核心模块 + 原生 Xcode App 壳架构、`LSUIElement` 纯菜单栏形态与内存回执边界、完整 Swift 模型与依赖注入协议、P0/P1 `MediaHosting` 分期对齐、X OAuth 2.0 PKCE + v2 传图规格及补充测试用例（`TC-CORE-05`、`TC-UI-06`、`TC-MD-07`、`TC-X-07`、`TC-WH-07`）。
- 完成 M2 阶段工程落地：
  - 搭建纯 SwiftPM 多模块包（`QuickRouteCore`、`QuickRouteCapture`、`QuickRouteAdapters`、`QuickRouteApp`、`QuickRouteTests`）及打包/测试脚本（`scripts/build-app.sh`、`scripts/install-app.sh`、`scripts/run-tests.sh`）。
  - 实现 `QuickRouteCore` 核心数据模型、`AdapterError`、全部依赖注入协议、`KeychainStore`/`ConfigStore`/`TempMediaStore`/`RetryQueueStore` 存储层与纯 Swift `CapturePanelState` 状态机，落地 `TC-CORE-01..05`、`TC-STORE-01..05`、`TC-UI-01..06` 自动化测试。
  - 实现 `QuickRouteCapture` 交互式截图服务（`ScreenshotService`）与剪贴板服务（`ClipboardService`）及严格隔离的单元测试。
  - 实现 `QuickRouteApp` 纯菜单栏常驻（`MenuBarExtra`）、双全局热键（默认 `Option+Space` / `Option+Shift+S`）、全屏兼容毛玻璃 `NSPanel` 悬浮窗（`P2`）、图片放大预览（`P3`）、全键盘交互、`PermissionManager` 屏幕录制权限检测与轻量设置窗口。
