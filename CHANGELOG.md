# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- 将本地 Agent CLI 主命令名称由 `dandrift` 更名为更简短的 **`dft`**，并保留 `dandrift` 兼容软链别名（#149）：
  - **构建与打包（`Package.swift`、`scripts/build-app.sh`）**：`QuickRouteCLI` executable product 更名为 `dft`，打包时编译 `--product dft` 并内置到 `Contents/Helpers/dft`（在 `codesign --deep` 前就位）。
  - **核心 CLI 与 Skill 模板（`QuickRouteCore`）**：`AgentCLIParser.helpText`、子命令错误提示与 `--version` 主命令名默认切换为 `dft`（支持按 `argv[0]` basename 动态匹配 `dft`/`dandrift`），保持 `resolvingSymlinksInPath()` 环境自推导逻辑；同步更新 `AgentSkillTemplate` 与 `docs/agent-skill/SKILL.md`（保留 MCP server key 与 `serverName: "dandrift"` 品牌标识）；新增 `AgentCLISymlinkManager` 统一管理主软链与兼容别名软链及冲突保护。
  - **主应用与设置 UI（`QuickRouteApp`）**：`AppController.bundledCLIExecutablePath` 指向 `Contents/Helpers/dft`（保留旧路径兼容回退检查）；`installedCLISymlinkPath` 主软链切换为 `~/.local/bin/dft`，安装时同步维护 `~/.local/bin/dandrift -> Contents/Helpers/dft` 兼容软链（遇到普通文件冲突时保留原文件不覆盖并提示）；同步更新 `AgentAccessSettingsView` 文案与路径展示。
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`、`README.md`、`README.en.md`（新增 `TC-AGENT-11`），并在 `Tests/QuickRouteTests/AgentBridgeTests.swift` 更新并补充了 CLI 帮助/版本/软链环境推导、`build-app.sh` 打包校验与临时目录隔离的 `AgentCLISymlinkManager` 单元测试。

### Added
- X 渠道支持**可配置超 280 加权字符长文发布策略**（`XDestinationSettings.longPostStrategy`，适配 X Premium 长推文与普通账号自动降级拆条，#148）：
  - **配置模型与向后兼容（`QuickRouteCore`）**：`XDestinationSettings` 新增 `LongPostStrategy` 枚举（`.autoSplitThread` 默认自动拆 Thread、`.singlePostWithThreadFallback` 单条优先且遇明确超限错误自动降级拆 Thread、`.singlePostOnly` 仅发单条 X Premium 长文），旧版缺失该字段的 JSON 无损解码回退 `.autoSplitThread`；
  - **全 API 模式适配与受控降级（`QuickRouteAdapters`）**：`XAdapter` 在 OAuth 2.0 PKCE、Typefully API v2 与 Buffer GraphQL API 三种模式下全面支持单条长文直发与超限降级拆条（复用已上传媒体不重复传图，回执 `detail` 清晰标注单条发布或降级拆条结果），并严格限定仅对 `400`/`403`/`422` 及 Buffer GraphQL 明确长度超限错误触发降级，绝不对 `401` 鉴权失败、`429` 限流、`5xx` 或网络超时误降级；
  - **设置页与浮窗状态联动（`QuickRouteCore` / `QuickRouteApp`）**：`CapturePanelState.XThreadCounterState` 与 `CapturePanelView` 根据所选 X 出口的策略精准展示单条长文、单条优先降级或混合策略提示；`XDestinationEditor` 在非 `webIntent` 模式下新增「长文发布策略」选择卡片并更新模式说明文案；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`、`README.md`、`README.en.md`（更新 `US-07`、`TC-X-08`、`TC-UI-14`，新增 `TC-X-19`、`TC-X-20`），并在 `CapturePayloadTests`、`CapturePanelStateTests` 与 `XAdapterTests` 落地全量隔离测试。
- 新增本地 AI Agent 的 **CLI（`dandrift`）与原生 MCP Server（`dandrift mcp`）双模式入口**（`US-13`）：
  - **`QuickRouteCore` 协议模型、策略引擎、Unix Socket IPC 与双模式引擎**：
    - `QuickRouteEnvironment` 扩展 `agentSocketURL()`，严格隔离 Dev（`QuickRoute-Dev/agent.sock`）与 Release（`QuickRoute/agent.sock`）；新增可执行路径与 `--env`/`QUICKROUTE_ENV` 联合推导规则；
    - `AppSettings` 新增向后兼容字段 `agentAccess: AgentAccessSettings`（默认 `isEnabled = false`，`publishPolicy = .directPrivateStagePublic` 3 档策略：`.stageInPanelOnly` / `.directPrivateStagePublic` / `.allowDirectAll`）；
    - 新增纯 Swift 本地桥接协议（`AgentBridgeModels` / `AgentBridgeRouting`）、出口解析器（按 UUID / 名称 / 唯一 `DestinationKind` 解析并拦截重名、歧义与停用出口）、策略判定器与 `CapturePanelState.stageAgentDraft(...)` 浮窗草稿冲突保护（有未提交草稿时返回 `draft_conflict` 绝不静默覆盖）；
    - 新增原生 POSIX Unix Domain Socket + `DispatchSource` NDJSON 通信层（`AgentSocketServer` / `AgentSocketClient`，权限严格 `0600`、启用 `SO_NOSIGPIPE`、安全清理陈旧 `S_IFSOCK`、无任何 TCP 端口监听）；
    - 新增纯 Swift `AgentCLIRunner`（支持 `status`、`destinations`、`jike topics`、`x split`、`publish`、`draft`、`retries list/run`、`--stdin`、`--image`、`--jike-topic`、`--stage`、`--json`、`--env`、`--launch`）与标准 `stdio` MCP JSON-RPC 2.0 服务端 `AgentMCPServer`（暴露 7 个强 Schema 工具：`list_destinations`、`suggest_jike_topics`、`preview_x_thread`、`publish_note`、`stage_draft`、`list_pending_retries`、`retry_failed`，诊断日志仅写 `stderr` 绝不污染 `stdout`）；
  - **`QuickRouteCLI` 与打包/Skill 资产**：
    - 新增仅依赖 `QuickRouteCore` 的轻量双模式可执行目标 `QuickRouteCLI`（产品名 `dandrift`），更新 `scripts/build-app.sh` 同步编译内置至 `Contents/Helpers/dandrift` 并随 `--deep` 签名；新增标准 `docs/agent-skill/SKILL.md` 并内置于 `Contents/Resources/SKILL.md`；
  - **`QuickRouteApp` 宿主桥接与设置 UI**：
    - 新增 `AgentSocketController` 与 `AppController` 联动，以运行中的 `Dandrift.app` 作为唯一 Keychain 与分发宿主（复写/同步 `recentReceipts`、`pendingRetryItems`、图片拷贝入 `TempMediaStore` 及 `CapturePanel` 预填唤起），设置开关或退出时实时启停与清理 `agent.sock`；
    - 设置页新增「本地 Agent 接入（CLI & MCP）」分栏（`AgentAccessSettingsView`）：支持总开关、实时 Socket 状态与路径展示、3 档策略选择器、一键安装/更新 `~/.local/bin/dandrift` 软链、一键复制 MCP 客户端配置 JSON 与复制/打开 `SKILL.md`；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`、`README.md`、`README.en.md`（新增 `US-13`、`TC-AGENT-01`..`10`、`TC-E2E-10`），并在 `Tests/QuickRouteTests/AgentBridgeTests.swift` 落地全量隔离测试。

### Fixed
- 修复浮窗勾选即刻直发并已选择圈子后，继续输入正文仍持续触发推荐圈子请求的问题：
  - **`QuickRouteCore` 状态模型与推荐协调器**：
    - `CapturePanelState` 新增 `selectedDirectJikeDestination`、`shouldFetchJikeTopicSuggestions`（仅在面板未关闭、处于 `.editing`、勾选直发即刻且当前 `selectedJikeTopicID == nil` 时为 `true`）与 `selectedJikeTopicOption` 兜底保留逻辑，确保已选圈子即使在草稿恢复或推荐缓存清空后仍稳态展示于 `displayedJikeTopics` 中；同时在 `restoreDraft()` 切换草稿时正确重置或恢复圈子选择与推荐状态；
    - 新增纯 Swift `JikeTopicSuggestionCoordinator`，统一管理推荐圈子的快速/防抖调度、任务取消与并发代际隔离：用户一旦选中圈子（含点击推荐圈子、预设默认圈子或恢复草稿圈子），立即取消未完成推荐任务并屏蔽后续正文输入触发的请求；任何迟到的在途推荐响应或错误均静默丢弃，绝不覆盖用户已选圈子；用户主动切回「不选圈子」清除选中态后自动恢复推荐圈子拉取；
  - **`QuickRouteApp` 浮窗与主控制器联动**：
    - `AppController` 接入 `JikeTopicSuggestionCoordinator` 统一驱动面板呈现、出口勾选、正文防抖输入、圈子切换与会话重置/提交取消；`CapturePanelView` 同步监听 `displayedJikeTopics` 变化以保持浮窗尺寸精确适配；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`（更新 `US-08` 与 `TC-E2E-05`，新增 `TC-UI-16`），并在 `Tests/QuickRouteTests/CapturePanelStateTests.swift` 落地覆盖已选屏蔽、迟到在途响应/错误丢弃、取消恢复、默认圈子、草稿切换与关闭态保护的隔离单元测试。

## [0.1.1] - 2026-12-03

### Added
- 新增交互式定格截图**马赛克打码、步骤序号与高亮聚光灯**（Xnip 风格增强第 3 阶段）：
  - **`QuickRouteCapture` 分层标注与 `CoreImage` 像素级合成渲染**：
    - 扩展 `AnnotationTool`、`AnnotationStyle`（向后兼容 `Codable`）与 `AnnotationGeometry`，新增 `.mosaic`（`AnnotationMosaicKind`：像素化 `.pixelate` / 高斯模糊 `.gaussianBlur`；`AnnotationMosaicDrawMode`：矩形框选 `.rectangle` / 画笔涂抹 `.brush`；3 档强度）、`.stepNumber`（圆形步骤序号 `① ② ③…`）与 `.highlight`（高亮聚光灯，3 档遮罩暗度）；
    - 升级 `AnnotationCanvasState`：明确步骤序号按**当前画布已有步骤序号最大值 + 1**推导（画布无序号时从 `1` 开始，撤销/删除末尾自动回退连续、删除中间防重复），实现分视觉图层优先级命中测试（前景标注 > 马赛克 > 高亮聚光灯，层内逆 Z-order）、`Shift` 等比锁定、单步撤销/重做及移动/删除；
    - 升级 `AnnotationRenderer`：接入原生 `CoreImage`（`CIPixellate` / `CIGaussianBlur` + `clampedToExtent()` 防边缘黑边泄漏）对底图打码区域进行真实像素级不可逆重绘，并在 `CGContext.beginTransparencyLayer` 内通过 `.clear` 镂空实现多聚光灯区域精确并集透出（避免 `evenOdd` 重叠反相），严格按 **底图 → 马赛克/高斯模糊 → 高亮聚光灯暗色遮罩 → 前景标注（矩形/椭圆/箭头/画笔/文字/步骤序号）** 图层顺序渲染；
  - **`QuickRouteApp` 工具栏与交互适配**：
    - 升级 `ScreenshotAnnotationToolbarSlot` 与自适应 `ScreenshotAnnotationStyleBar` 接入 `ScreenshotToolbarView`，补齐马赛克、步骤序号、高亮聚光灯 3 个工具图标及对应二级样式控件（马赛克/高斯模糊、框选/涂抹、强弱档位、聚光灯遮罩暗度与序号颜色/大小），并优化连续打码/连续高亮框选及已有步骤序号点击拖拽体验；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/02`–`05`（更新 `P7` 规格、`US-02`/`US-12` 映射与 `TC-E2E-02`，新增 `TC-CAP-18`..`22`），并在 `Tests/QuickRouteTests/ScreenshotAnnotationTests.swift` 补充像素级不可逆重绘、步骤序号推导、多聚光灯并集镂空与图层叠加顺序自动化验证。
- 新增交互式定格截图**基础标注工具与撤销重做引擎**（Xnip 风格增强第 2 阶段）：
  - **`QuickRouteCapture` 标注引擎与离屏合成器**：
    - 新增纯 Swift、`Sendable` 的标注数据模型（`AnnotationModels.swift`：`AnnotationTool`、`AnnotationColorPreset`、`AnnotationSizeTier`、`AnnotationStyle`、`AnnotationGeometry`、`AnnotationItem`、`AnnotationGeometryHelper`），支持矩形框（含 `Shift` 锁定正方形）、椭圆框（含 `Shift` 锁定正圆）、矢量箭头、画笔自由绘制与多行自动换行文字标注，以及 7 色预设色板与小/中/大 3 档线宽/字号；
    - 新增纯 Swift 画布状态机 `AnnotationCanvasState`，支持会话内样式记忆、逆 Z-order 精准命中测试、选中移动（单次拖拽合并为单步撤销）、删除、选区切换重置保护与有上限的 Undo / Redo 历史栈；
    - 新增基于 CoreGraphics + CoreText 的矢量与离屏渲染器 `AnnotationRenderer`，使浮层实时预览与 Retina 导出共享同一套绘制管线；扩展 `ScreenshotExportService`（`cropImage` / `exportToCapturePanel` / `exportToClipboard` / `exportToFile`），导出时先在裁剪区按原图坐标系精确合成全部标注，再在开启阴影时应用 `ScreenshotShadowStyle`，确保三出口所见即所得；
  - **`QuickRouteApp` 标注画布交互与工具栏 UI**：
    - 新增 `ScreenshotAnnotationToolbarSlot` 与 `ScreenshotAnnotationStyleBar` 接入 `ScreenshotToolbarView` 左侧预留槽位，提供 5 种基础工具图标、撤销/重做按钮，以及在激活工具或选中标注时随工具栏位置自适应向上/下方展开的紧凑颜色与粗细/字号样式条；
    - 升级 `ScreenshotOverlayCanvasView` / `ScreenshotOverlayWindow` / `ScreenshotOverlayController`：支持选区内实时矢量预览与选中虚线外框、行内自适应 `NSTextView` 文字编辑、`Shift` 等比锁定、`⌘Z`/`⇧⌘Z` 撤销重做、`Delete`/`Backspace` 删除选中标注及拖拽 8 控制点微调选区时标注与原图像素严密对齐；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/02`–`05`（更新 `P7` 规格、`US-02`/`US-12` 映射与 `TC-E2E-02`，新增 `TC-CAP-12`..`17`），并在 `Tests/QuickRouteTests` 新增 `ScreenshotAnnotationTests` 与补充 `ScreenshotExportServiceTests`。
- 新增交互式定格截图**窗口自动吸附**与**可选窗口柔和阴影**（Xnip 风格增强第 4 阶段）：
  - **`QuickRouteCapture` 窗口采集与阴影合成能力**：
    - 新增 `WindowSnapResolver`、`CapturableWindowInfo`、`WindowSnapTarget`、`WindowListProviding` 协议及默认 `CGWindowListProvider` 实现，按屏幕 Z-order（从前到后）采集可见应用窗口，自动过滤自身定格浮层、隐藏/最小化窗口、零宽高或过小辅助窗口、非标准层级窗口与跨屏外部区域，并支持 AppKit/Quartz 多显示器坐标系转换与窗口跨屏边界裁剪；
    - 扩展 `ScreenshotSessionState` 支持悬停窗口高亮预览（`updateHover`）、单击锁定整窗（位移 `< dragThreshold`）、按下拖拽超阈值无缝脱离吸附转为自由框选、以及 8 控制点缩放/平移破坏窗口边界后自动追踪完整吸附状态（`isWindowSnapIntact`）；
    - 新增 `ScreenshotShadowStyle` 并扩展 `ScreenshotExportService`（`cropImage` / `exportToCapturePanel` / `exportToClipboard` / `exportToFile`），开启阴影时基于透明 `CGContext`、`beginTransparencyLayer` 与圆角裁切合成柔和 macOS 风格投影，关闭时输出紧凑无边距裁切图；
  - **`QuickRouteCore` 与 `QuickRouteApp` 浮层交互与偏好同步**：
    - `AppSettings` 新增向后兼容字段 `screenshotWindowShadowEnabled`（默认 `true`），并在设置页「通用与快捷键 → 防误发与媒体策略」提供默认开关；
    - `ScreenshotOverlayCanvasView` / `ScreenshotOverlayController` 在悬停阶段实时高亮最顶层命中窗口并展示 `W × H` 像素尺寸徽标，进入完整窗口吸附微调态时实时预览圆角与柔和外投影；
    - `ScreenshotToolbarView` 保留左侧标注扩展槽位清晰隔离，在完整窗口吸附时展示轻量「阴影」开关胶囊并同步记忆偏好，确保发送到分发页、仅复制到剪贴板、保存到本地三种出口一致生效；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`（更新 `US-12`、`P7` 规格与 `TC-E2E-02`，新增 `TC-CAP-08`..`11`），并在 `Tests/QuickRouteTests` 新增 `ScreenshotWindowSnapTests` 与更新 `ScreenshotSessionStateTests`、`ScreenshotExportServiceTests`、`CapturePayloadTests`。

### Changed
- 升级主悬浮窗图片预览体验为**独立可调大小大图预览窗口 + 完整缩放平移交互**（`P3` `ImagePreviewWindow`）：
  - **`QuickRouteCore` 纯 Swift 状态与窗口布局计算**：
    - 新增 `ImagePreviewZoomState`、`ImagePreviewWindowMetrics`、`PreviewSize`、`PreviewOffset` 等纯 Swift、`Sendable` 类型，支持基于屏幕可视区约 `82%` 的自适应窗口尺寸与最小尺寸（`680×520`）计算、适配模式（`.fit`）/ 1:1 实际像素（`.actualSize`）/ 自定义倍率缩放、步进放大/缩小、双击在「适配」与「放大（`100%` / `200%`）」间切换、超视口平移偏移严格边界钳制、以及多图切换与删除后的缩放平移自动重置；
  - **`QuickRouteApp` 独立预览窗口与交互（`P3`）**：
    - 移除原受限于 `560px` 浮窗的 `.sheet` 弹窗（`ImageLightboxSheet`），改为独立可拖拽调整大小的浮置 `NSPanel`（`ImagePreviewWindow`），支持在全屏应用上方无缝预览而不触发 Space 切换，关闭后自动将键盘焦点归还至 `CapturePanel` 正文输入区；
    - 新增高清可缩放画布与顶部/底部工具栏：展示文件名、像素分辨率（`W × H`）、文件大小、多图索引与实时缩放百分比，支持 `+`/`=`/`⌘+`/`⌘=` 放大、`-`/`⌘-` 缩小、`⌘0` 适配、`⌘1` 100% 实际像素、触控板捏合（`MagnifyGesture`）、鼠标滚轮缩放、双击切换、鼠标左键拖拽平移、多图 `←`/`→` 切换、复制（`⌘C`）、删除附件与 `Esc`/`⌘W` 关闭；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/02`–`05`（新增 `TC-PREVIEW-01`..`06` 与 `TC-E2E-09`），并在 `Tests/QuickRouteTests` 新增 `ImagePreviewZoomStateTests`。

### Added
- 升级交互式截图流程为「全屏定格选区微调 + 底部多出口动作栏」（Xnip 风格增强第 1 阶段）：
  - **`QuickRouteCapture` 状态机与几何/导出能力**：
    - 新增纯 Swift、`Sendable` 的 `ScreenshotSessionState`、`SelectionRect`、`ResizeHandle` 与 `ScreenshotToolbarLayout`，支持 `idle` → `selecting` → `adjusting` → `committed` / `cancelled` 阶段流转、8 控制点（四角 + 四边）锚定缩放、选区内部平移、屏幕边界钳制、Retina `backingScaleFactor` 像素尺寸计算及底部动作栏智能防遮挡翻转定位；
    - 新增 `ScreenFrameCapturing` 协议与基于 macOS 14+ `ScreenCaptureKit`（`SCShareableContent` + `SCScreenshotManager`）的 `ScreenCaptureKitFrameCapturer`，支持多显示器全屏定格帧抓取并排除自身进程窗口；
    - 新增 `ScreenshotExportService` 与 `InteractiveScreenshotOutcome`，支持按选区精确裁剪 Retina `CGImage` 并导出 PNG 至 `TempMediaStore`（发送到分发页）、写入剪贴板（扩展 `ClipboardServicing.writeImageData(_:)`）或保存到用户指定路径；
  - **`QuickRouteApp` 全屏定格蒙层与底部动作栏（`P7`）**：
    - 新增多显示器无边框置顶定格蒙层（`ScreenshotOverlayController` / `ScreenshotOverlayWindow` / `ScreenshotOverlayCanvasView`），支持未选区压暗、选区高清透出、实时 `W × H` 像素尺寸徽标及鼠标光标反馈；
    - 新增悬浮底部动作栏 `ScreenshotToolbarView`（近屏幕底边自动翻转至上方或内部底端，左侧预留标注工具槽位供后续阶段接入），提供 **发送到分发页**（`Enter` / 双击选区内部）、**仅复制到剪贴板**（`⌘C`，退出后通过轻量 `ScreenshotFeedbackHUD` 提示且不打开发布浮窗）、**保存到本地**（`⌘S`，置顶弹出 `NSSavePanel`）与 **取消**（`Esc`）；
    - `AppController` 触发截图前继续复用 `PermissionManager` 检测「屏幕录制」权限，未授权时引导前往系统设置而不阻断文字捕捉流程；
  - **文档与测试**：按 Doc-First & Test-First 规范同步更新 `docs/01`–`05`（新增 `US-12` 与 `TC-CAP-01`..`07`），并在 `Tests/QuickRouteTests` 新增 `ScreenshotSessionStateTests`、`ScreenshotExportServiceTests` 与 `ClipboardServiceTests` 隔离单元测试。

## [0.1.0] - 2026-12-01

### Added
- 新增开源工程化发布与社区协作基础设施：
  - 新增 `scripts/package-dmg.sh`（独立暂存目录构建 Release 版并生成 `Dandrift-v<version>-macOS-<arch>.dmg` 与 `.sha256` 校验文件，覆盖 `TC-ENV-03` 隔离测试）；
  - 新增 GitHub Actions CI（`.github/workflows/ci.yml`）与 Tag 自动发布工作流（`.github/workflows/release.yml`）、GitHub Issue 表单模板（`.github/ISSUE_TEMPLATE/`）；
  - 新增 `scripts/generate-social-preview.swift`（产出 `branding/social-preview.png`）、UI 预览图（`docs/assets/preview-capture-panel.png`、`docs/assets/preview-workspace.png`）与英文版 `README.en.md`。

### Changed
- **UI 简洁化与全量文档对齐（开源发布准备）**：
  - `CapturePanelView`：精简未配置图床降级提醒文案为单行紧凑提示（`未配置 R2 图床，发往 ... 将仅发文字`）；
  - `XDestinationEditor`（Typefully / Buffer）移除设置项副标题中的底层 API 参数名，改为自然直观的中文说明；
  - `JikeDestinationEditor` 将高级折叠区「手动填入 Token」输入行对齐为统一的横向表单控件，保持与其余出口一致的视觉秩序；
  - `OnboardingView` 更新第 3 步引导文案以完整覆盖 X 多模式、即刻扫码直发与 R2 图床，并将 `OnboardingWindow` / `QueueWindow` 窗口层级设为 `.normal`，避免遮挡系统设置或外部链接浏览器窗口；
  - `SettingsView` 在「权限与关于」卡片补充 `MIT 开源` 标识；
  - 同步更新 `README.md`（新增品牌图标展示、环境要求、最新功能与路线图状态）、`CONTRIBUTING.md`、`SECURITY.md`、`AGENTS.md` 及 `docs/02`–`04` 规格与工程目录清单。

### Added
- 升级即刻（Jike）出口为「网页会话扫码直发（默认）+ 半自动剪贴板（兜底）」双模式，支持无打断直发与选圈子：
  - **`QuickRouteCore` 模型与状态机**：
    - `JikeDestinationSettings` 新增 `mode`（`.webSessionDirect` | `.clipboardHandoff`，新建默认 `.webSessionDirect`；向后兼容 `init(from:)` 解码旧版无 `mode` 配置为 `.clipboardHandoff`）、`accessTokenKeychainKey` / `refreshTokenKeychainKey` 引用键以及可选默认圈子字段 `defaultTopicID` / `defaultTopicName`；
    - 新增 `JikeTopicOption` 模型并在 `CapturePayload`（及 `DraftRecoverySnapshot`）增加向后兼容可选字段 `jikeTopicID`，确保失败进入 `RetryQueueStore` 重试时保留原选圈子；
    - `CapturePanelState` 维护当前选中圈子、推荐圈子列表与加载态（提交/丢弃/新会话重置，局部失败保留），并在 `SecretFieldDirtyTracker` 新增 `OnDemandJikeCredentialState` 纯 Swift 按需加载与写回保护状态机；
    - 修正 `CapturePanelState.applyPublishResults` 对 `.handedOff` 回执的汇总展示，半自动兜底模式不再误报为“已发送”。
  - **`QuickRouteAdapters` 直发与刷新链路**：
    - `JikeAdapter` 完整实现 `.webSessionDirect` 直发（`POST /1.0/originalPosts/create`）、两步七牛图片上传（`GET upload.ruguoapp.com/token` → 无 `x-jike-access-token` 头直传 `POST upload.qiniup.com/` 并按顺序组装 `pictureKeys`）与 `fetchDraftSuggestions` 推荐圈子拉取（同时复用于设置页 `testConnection()`），并保留 `.clipboardHandoff` 兜底；
    - 新增 `JikeTokenRefreshCoordinator`（Actor 单飞并发防重入）与 `JikeWebSessionTokenParser`，遇到 `401` 时通过 `POST /app_auth_tokens.refresh` 刷新并兼容响应头与 JSON 响应体提取新 Token 回写 Keychain 后重试原请求一次，全链路对 Token 与七牛 `uptoken` 严格脱敏。
  - **`QuickRouteApp` 扫码登录与 UI 交互**：
    - 新增 `JikeWebSessionLoginController`（原生 `WKWebView` + `WKWebsiteDataStore.nonPersistent()` 隔离打开 `https://web.okjike.com`，配置标准 macOS Safari UA），扫码登录后经请求/响应头拦截、全量 `localStorage`/`sessionStorage` 扫描与 `WKHTTPCookieStore` 兜底自动提取双 Token 写入 Keychain 并销毁临时浏览数据；
    - 设置页 `JikeDestinationEditor` 支持模式切换、按需检查/扫码登录/清除登录态、折叠手动填入 Token、默认圈子配置与非官方会话风险提示，并将设置窗口层级由 `.floating` 调整为 `.normal` 避免遮挡扫码登录等其他窗口；
    - 主悬浮窗 `CapturePanelView` 在勾选直发即刻时展示可自动换行的紧凑即刻圈子选择区（`FlowLayout`，防抖拉取推荐圈子、单点切换、绝不弹窗打断输入）。
  - **文档与测试**：同步更新 `docs/01`–`05`、`README.md`，并在 `Tests/QuickRouteTests` 落地 `TC-CORE-07`、`TC-UI-15` 与 `TC-JIKE-05`..`11` 全量隔离单元测试。

### Fixed
- 修复 macOS 应用列表出现重复 `Dandrift` 图标与开发版 `Dandrift-Dev` 混入系统应用列表的问题：
  - **根因**：`scripts/install-app.sh` 此前在 `./build/Dandrift.app` 构建中转 Release 包并触发 `lsregister -f` 后再拷贝到 `/Applications/Dandrift.app`，未清理中转产物导致两份 `Dandrift.app` 同时被 Spotlight 与 LaunchServices 收录；同时默认 `./build/Dandrift-Dev.app` 处于普通目录且注册了 LaunchServices，使其也出现在系统应用列表中。
  - **修复**：`scripts/build-app.sh` 在默认 `dev` 模式下将真实 `.app` 放入 `./build/dev.noindex/Dandrift-Dev.app` 并保留 `./build/Dandrift-Dev.app` 软链且跳过 `lsregister`；`scripts/install-app.sh` 改用临时目录暂存构建并传入 `SKIP_LSREGISTER=1`、自动清理 `./build/` 下历史重复与旧版 `QuickRoute*.app` 残留，仅在 `/Applications/Dandrift.app`（或 `~/Applications/Dandrift.app`）注册单一正式版；同步更新 `docs/04`、`docs/05` 与 `RuntimeEnvironmentTests`。

### Added
- 新增原生开机自启动（Launch at Login）功能与设置页系统状态同步：
  - `QuickRouteCore` 新增 `LaunchAtLoginManaging` 协议、`LaunchAtLoginStatus` / `LaunchAtLoginError` 模型、`LaunchAtLoginBundleSupport` 环境校验及纯 Swift `@Observable` 状态机 `LaunchAtLoginState`（不依赖 AppKit / SwiftUI / ServiceManagement），完善覆盖正常开关、`requiresApproval` 引导、注册/取消失败状态回滚与非 `.app` Bundle 优雅降级；
  - `QuickRouteApp` 新增 `SystemLaunchAtLoginManager`（基于苹果原生 `ServiceManagement` `SMAppService.mainApp` 与 `SMAppService.openSystemSettingsLoginItems()`），支持开发版（`com.quickroute.app.dev`）与正式版（`com.quickroute.app`）按各自 Bundle ID 独立注册，并在非 `.app` 环境（如直接 `swift run`）下安全降级不崩溃；
  - `AppController` 与 `SettingsView`（「通用与快捷键 → 启动与常驻」）集成开机自启动开关、实时状态胶囊、`requiresApproval` 批准引导与「打开系统登录项设置」/「刷新状态」入口，并在启动、应用激活与打开设置页时以系统登录项真实状态为准同步 `AppSettings.launchAtLogin`，杜绝配置漂移；
  - 同步更新 `docs/01`、`docs/02`、`docs/04`、`docs/05`（新增 `US-11` 与 `TC-LAUNCH-01`..`06`、`TC-E2E-07`）、`README.md` 及基于 `MockLaunchAtLoginManager` 的全量隔离单元测试（`LaunchAtLoginStateTests`）。

### Added
- X 出口超长正文自动智能拆分为 Thread 发布（不再触发 280 字符上限报错）：
  - `QuickRouteCore` 新增 `XThreadSplitter` 纯 Swift 语义分片器，严格遵循 `XTextCounter` 权重规则（ASCII 1、CJK/Emoji 2、URL 固定 23、上限 280），通过动态规划最小化条数与均衡片段并避免孤儿尾部，按「段落空行 → 单换行 → 句末标点 → 句内停顿 → 空白符 → 安全字符边界」优先级拆分，同时保护 URL、英文单词、小数（如 `0.47%`）、ZWJ Emoji 与右引号/右括号不被拆断，且保留自然正文排版不强插冗余序号；
  - `XAdapter` 在 **Buffer GraphQL API**（通过 `metadata.twitter.thread` 提交有序 `ThreadedPostInput` 且顶层 `text` 同步首条、图片 `assets` 挂于 `thread[0].assets`）、**Typefully API v2**（多条 `platforms.x.posts`）与 **OAuth 2.0 PKCE**（顺序串联 `reply.in_reply_to_tweet_id`）三种 API 模式下超 280 权重时均自动拆分为 Thread，并在 `PublishReceipt.detail` / `RecentReceiptRecord.detail` 标注拆分条数；
  - `CapturePanelState` 新增 `XThreadCounterState` 与 `xThreadSegments`，`CapturePanelView` 在勾选支持自动拆分的 X 模式且超 280 权重时以柔和提示显示 `· 将自动拆分为 N 条 Thread`，同时保留网页 Intent 模式的红色超长提示；
  - 同步更新 `docs/01`–`05`、`README.md` 与全量隔离单元测试（`XThreadSplitterTests`、`TC-CORE-06`、`TC-UI-14`、`TC-X-17`、`TC-X-18`）。

### Changed
- 重新设计主悬浮窗（`CapturePanel`）输入框下方的截图与出口控制区布局，保持界面极简紧凑：
  - **无图态一体化紧凑控制栏**：移除原单独占行且右侧大面积留白的 `+ 截图 + 支持 Cmd+V 贴图或拖入图片` 行以及生硬的 `出口:` 文本前缀，将出口胶囊选择器（改用更轻盈柔和的 `Capsule` 无重边框样式 + `FlowLayout` 自动换行）与右侧 `+ 截图` 胶囊按钮通过极细垂直分隔线整合到同一控制栏中，将 `⌘V 贴图 / 拖入图片` 提示收纳至截图按钮 Tooltip 并补充面板级拖放悬停高亮提示，显著减少垂直杂乱感；
  - **有图态内嵌附件托盘**：附加 `1~N` 张图片时在输入框与一体化控制栏之间平滑展开柔和圆角卡片托盘（保留缩略图序号角标、悬停删除、点击预览、水平拖拽重排与多图 `共 N 张` 计数），并在托盘下方保持一致的出口与 `+ 截图` 控制栏位置；
  - 同步在 `CaptureEditorResizeMetrics` 补充紧凑控制栏非编辑区基准高度预算与 `estimatedNonEditorHeight` / `defaultPanelMinHeight`（`CapturePanelWindow` 同步下调最小高度下限以消除多余底部留白），更新 `docs/02`、`docs/03`、`docs/05` 及 `CaptureEditorResizeMetricsTests` / `FlowLayoutMetricsTests`（覆盖 `TC-UI-13`）。
- 精简主悬浮窗（`CapturePanel`）与设置页出口列表交互，保持主界面简洁：
  - 移除出口选择行胶囊右侧 `⌘1~9` 快捷键角标及设置页侧栏对应顺序角标/提示；
  - 移除底部操作栏左侧 `⌘1~9 出口`、`⌘⇧C 备份`、`⌘⌫ 删图` 三项快捷提示（保留左侧 `Esc 关闭` 与右侧 `发送 (⌘↩)`），并同步移除 `CapturePanelWindow` / `AppController` / `CapturePanelState` 中对应的快捷键拦截与处理逻辑。

### Added
- 主悬浮窗文本输入框支持用户拖拽调整尺寸：
  - `QuickRouteCore` 新增 `CaptureEditorResizeMetrics` 纯 Swift 高度计算与边界夹紧工具（自动高度夹紧、手动拖拽高度计算、屏幕安全最大高度计算、非有限值防御），并在 `AppSettings` 新增向后兼容字段 `preferredEditorHeight`、在 `CapturePanelState` 集成手调高度设置/重置/解析逻辑；
  - `CapturePanelView` 与 `CaptureTextView` 在输入框底部新增克制的原生胶囊拖拽手柄 `EditorResizeHandle`（支持 `.resizeUpDown` 光标、基于屏幕坐标无抖动上下拖拽、双击恢复随内容自动撑开高度，以及多行高度下全点击区域自动聚焦输入框），拖拽时与 `CapturePanelWindow` 保持顶边锚定同步缩放并在结束/重置时持久化偏好高度；
  - 同步更新 `docs/01`–`05`、`README.md`，新增 `CaptureEditorResizeMetricsTests` 并更新 `CapturePanelStateTests`（覆盖 `TC-UI-12` 与 `TC-UI-06`）。

### Fixed
- 彻底根治浮窗内拖动图片缩略图仍会误拖动整个窗口的问题：
  - **根因**：`CapturePanelWindow` 全局启用 `isMovableByWindowBackground = true` 并仅在 `sendEvent(.leftMouseDown)` 动态切换时，AppKit/WindowServer 的窗口背景拖拽判定与 `NSHostingView`/`ScrollView` 子视图默认 `mouseDownCanMoveWindow == true` 及异步 `PreferenceKey` 布局同步存在抢占与竞态，仍会劫持缩略图拖拽。
  - **修复**：`CapturePanelWindow` 全局永久关闭 `isMovableByWindowBackground = false` 并移除异步 `nonMovableRects` 拦截机制；在 `CapturePanelView` 顶部栏与底部栏的非按钮空白区域引入原生 AppKit `WindowDragHandle`（`NSView.mouseDown(with:)` 显式调用 `window?.performDrag(with:)` 且不重叠任何按钮、不注册拖拽类型以免干扰外部图片拖入），实现“顶部/底部空白区顺畅拖窗”与“缩略图条内拖拽排序/横向滚动/轻点预览 100% 物理隔离”。
  - 完善 `AttachmentStripDragMetrics` 纯 Swift 抓取偏移与跨槽视觉偏移计算（`grabOffsetInCard`、`visualOffsetX`），并同步更新 `docs/02`–`05` 与 `AttachmentStripDragMetricsTests`。

### Changed
- 优化 Keychain 单条聚合存储与设置页按需加载，彻底解决本地签名环境下频繁弹出系统钥匙串授权框与授权取消误清空凭据的问题：
  - `QuickRouteCore` 重构 `KeychainStore` 与 `KeychainStoring`：同一 `service`（按 `QuickRouteEnvironment` 隔离 Dev/Release）下将全部密钥序列化为单个 JSON 字典存入单条主 Vault 记录（`quickroute.vault.secrets.v1`），引入 `NSLock` 保护的进程内内存缓存与 `cacheLookup(forKey:)` 零系统调用查询；对尚未入库的旧版单键记录执行按需惰性单键迁移并清理旧条目；新增 `KeychainBackend` 协议解耦底层 `Security.framework` 实现以便单元测试完全隔离；通过 `KeychainReadResult` 与 `KeychainStoreError.isAuthorizationDenied` 严格区分“未配置（`.notFound`）”与“授权取消/失败（`.failed`）”，避免将 `errSecUserCanceled` / `errSecAuthFailed` 误判为空值。
  - `QuickRouteCore` 扩展 `SecretFieldDirtyTracker.swift`：新增 `SecretLoadState`、`OnDemandSecretFieldState`、`OnDemandXCredentialState` 与 `OnDemandMediaHostingCredentialState` 纯 Swift 状态机，在保持“进入或切回设置页绝不误报「有未保存凭据修改」”的前提下，支持未加载安全占位、按需读取与 `onDisappear` 写回保护。
  - `QuickRouteApp` 更新 `AppController`、`MediaHostingEditor`、`FlomoDestinationEditor`、`CustomWebhookDestinationEditor` 与 `XDestinationEditor`：进入设置页 `init`/`.onAppear` 仅查询内存缓存而不主动触发批量 Keychain 读取（X 页绝不读取未启用模式凭据），点击「读取」/「查看」/「检查状态」或触发测试/保存时按需读取，并严格保护 `onDisappear` 仅写回用户明确修改且未遭遇授权异常的凭据。
  - 同步更新 `docs/02`、`docs/04`、`docs/05`（新增 `TC-STORE-06`..`09`、`TC-UI-11`）及 `KeychainStoreTests`、`SecretFieldDirtyTrackerTests` 全量隔离单元测试。

### Fixed
- 修复设置页（X Buffer / Typefully、flomo 与图床与媒体）进入或切回时误报「有未保存凭据修改」的问题：
  - `QuickRouteCore` 新增纯 Swift 基线追踪类型 `SecretFieldDirtyTracker`、`XCredentialDirtyState` 与 `MediaHostingSecretDirtyState`，以已保存至 Keychain 的归一化基线实时比对当前输入值，替代 `.onChange` 单向置脏标志。
  - `XDestinationEditor`、`FlomoDestinationEditor` 与 `MediaHostingEditor` 改为在初始化及 `.onAppear` 同步 Keychain 时同步基线，并在保存/测试成功后推进基线；进入已保存页面或切出再切回不再误触 `.onChange` 标脏，修改后改回原值也会自动消去橙色提示。
  - 同步补充 `docs/04`、`docs/05`（`TC-UI-10`）与 `SecretFieldDirtyTrackerTests` 单元测试。

### Changed
- 取消 4 张图片硬限制并支持浮窗图片拖拽排序：
  - `CapturePanelState` 移除 `maxImages = 4` 与 `imageLimitNotice` 截断逻辑（保留按 `id` 与规范化路径去重），新增 `moveImage(id:toIndex:)` 与 `reorderImage(draggingID:targetID:)` 纯 Swift 排序方法（`.submitting` 阶段禁用重排），调整顺序触发 `300ms` 草稿防抖持久化并在 `restoreDraft()` 中完整按序恢复；新增 `AttachmentStripDragMetrics` 提供纯 Swift 槽位坐标、迟滞跨槽判定与受保护非窗口拖拽区域命中逻辑。
  - `XAdapter` 移除 OAuth 2.0 PKCE、Typefully API v2 与 Buffer GraphQL API 的 `maxImagesPerTweet = 4` 前置数量拦截，交由各平台真实 API 返回并透传错误；更新 `XDestinationEditor` Typefully 文案。
  - `CapturePanelWindow` 与 `CapturePanelView` 修复缩略图拖拽排序被 `isMovableByWindowBackground` 窗口拖拽劫持的问题：通过 `nonMovableRects` 在 `.leftMouseDown` 拦截缩略图条及交互控件的窗口拖动（顶部栏与空白非交互区仍可移动窗口），并将缩略图重排由 `.onDrag` + `DropDelegate` 升级为基于 `DragGesture` 与 `AttachmentStripDragMetrics` 的零冲突实时跟手换位（`phase == .submitting` 时禁用，点击仍打开大图预览，外部 `.onDrop(of: [.fileURL, .image])` 互不干扰）；`CapturePanelView` 将图片附件区升级为横向 `ScrollView`（固定右侧保留 `+ 截图` 按钮与多图张数显示），缩略图左下角增加 `1..N` 轻量序号角标；`AppController` 新增 `reorderImage(draggingID:targetID:)` 与 `updatePanelNonMovableRects(_:)`。
  - `MediaHostingEditor` 将 R2 存储桶 `Bucket` 示例占位符由 `my-quickroute-media` 修正为产品正式名称 `my-dandrift-media`。
  - 同步更新 `docs/01`–`05`、`README.md` 与 `TC-UI-03`、`TC-UI-09`、`TC-X-03`/`11`/`14` 自动化测试。

### Added
- 接入 **Cloudflare R2（S3 兼容）** 外部图床并完善带图降级提醒：
  - `MediaHostingSettings` 与 `AppSettings.mediaHosting`（向后兼容 `decodeIfPresent` 解码）：支持配置 R2 `isEnabled`、`endpointURL`、`bucketName`、`publicBaseURL`、`keyPrefix`、`region`（默认 `auto`）与 Keychain 引用键，Access Key ID 与 Secret Access Key 严格经 `KeychainStoring` 隔离存储。
  - 新增 `R2MediaHost: MediaHosting`（纯原生 `Foundation` + `CryptoKit` 手写 AWS Signature Version 4 `PUT` 上传，零新增第三方依赖），支持返回 `<publicBaseURL>/<objectKey>`、轻量 `testConnection()` 探针测试及严格秘钥/签名脱敏。
  - `AppController` 动态注入基于当前配置与 Keychain 的 `R2MediaHost` 到 `AdapterDependencies`，R2 配置或密钥保存后即时生效，无需重启应用。
  - 出口适配器统一联动：`FlomoAdapter` 在 `mediaHost.isConfigured == true` 时默认直接传图拼入 Markdown 图片链接；`XAdapter`（Buffer 模式）复用 `R2MediaHost` 填充 `assets`；`CustomWebhookAdapter` 在未开启独立 `mediaUploadStep` 且 `mediaHost.isConfigured == true` 时自动复用图床填充 `{{image_urls_json_array}}` 与 `{{first_image_url_json}}`。
  - 设置页「偏好设置」新增 **「图床与媒体」**（`MediaHostingEditor`），提供 Cloudflare R2 配置表单、「测试上传」按钮及免费额度与配置说明；`CapturePanelState` 移除单点 `shouldShowFlomoImageNotice`，新增统一的 `imageDegradedDestinationNames` 属性并在浮窗下方展示清晰降级提示与一键跳转设置页入口（无额外冗余降级开关）。
  - 同步更新 `docs/01`–`05`、`README.md` 与全量隔离单元测试（`TC-R2-01..06`、`TC-WH-08`、`TC-UI-08` 等）。

### Changed
- 优化 X 出口 Typefully 与 Buffer 设置交互体验：
  - `XAdapter` 新增 Typefully Social Sets 分页拉取（`fetchTypefullySocialSets`，支持 `next` 游标/同源校验）与 Buffer 组织及渠道列表拉取（`fetchBufferChannels`，自动去重并置顶 X/`twitter` 渠道），并复用至连接校验流程；补充单账号自动选中策略辅助方法及完整脱敏错误处理。
  - `XDestinationEditor` 在 Typefully / Buffer 模式下增加账号下拉选择（`Picker` 展示名称/`@username`/平台标识与 ID）、API Key 保存/打开设置页/点击刷新自动拉取、加载态、单账号自动回填、已选 ID 展示与折叠手动输入兜底、失败脱敏提示。
  - 补充 `TC-X-15`、`TC-X-16` 规格与全量隔离单元测试。
- 将快速捕捉主悬浮窗（`CapturePanelView`）中的“出口:”芯片栏由横向 `ScrollView` 改为基于 SwiftUI `Layout` 的自动换行流式平铺（`FlowLayout` + `QuickRouteCore` 纯几何计算 `FlowLayoutMetrics`），使启用 5 个及以上出口时完整平铺展示且可直接点击，并同步优化 `出口:` 标签首行垂直对齐、芯片单行防截断、监听 `state.enabledDestinations` 动态自适应浮窗高度及 `TC-UI-07` 单元测试覆盖。

### Added
- 扩展 X 出口支持 **Typefully API v2** 与 **Buffer GraphQL API** 两种免 X Developer API 的发布模式：
  - `XDestinationSettings` 新增 `.typefullyAPI`、`.bufferAPI` 模式及对应发布策略（立即发布/队列/草稿或下一条），自定义 `init(from:)` 保证旧版配置无损向后兼容，API Key 严格经 macOS Keychain 隔离存储。
  - `XAdapter` 完整接入 Typefully API v2（`GET /v2/social-sets` 连接校验、预签名 S3 无鉴权头 `PUT` 最多 4 张图片上传、`POST /drafts` 发布与链接回执）与 Buffer GraphQL API（组织与通道连通性校验、`createPost` mutation、`MediaHosting` 图床转链及无图床 `.warning` 降级），并在 `AdapterRegistry` 注入共享 `MediaHosting` 依赖。
  - 设置页 `XDestinationEditor` 新增 4 模式切换与 Typefully / Buffer 专属 Keychain 秘钥输入框、ID 配置、发布方式选择及连接测试。
  - 补充 `TC-X-08`..`TC-X-14` 文档规格与全量隔离单元测试。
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
- 完成 M3 阶段工程落地：
  - 实现 `PublishCoordinator` 并发路由调度器（`withTaskGroup` 并发隔离、上限 10 条内存态 `RecentReceiptRecord`、失败队列迁移保护与仅重试失败项）、`URLSessionHTTPTransport`（30s 超时）与 `AdapterRegistry`，落地 `TC-COORD-01..04` 自动化测试。
  - 实现首批 3 个真实出口适配器：`MarkdownAdapter`（Daily Note 追加 / 独立文件、附件复制去重、Markdown / Obsidian Wikilink、Frontmatter 与并发写协调，`TC-MD-01..07`）、`FlomoAdapter`（Keychain Webhook URL、P0 带图降级警告、可选 `MediaHosting` 转链与错误脱敏，`TC-FLOMO-01..05`）以及 `CustomWebhookAdapter`（安全 JSON 模板变量、Keychain 敏感 Header 脱敏、可选两步媒体上传与点分 JSON 提取、`<= 500` 字符响应诊断，`TC-WH-01..07`）。
  - 将真实路由与首批出口接入 `QuickRouteApp`，新增 `P4` 待重试与最近回执抽屉（`QueuePopoverView`）与菜单栏待重试角标，并将 `P5` 升级为 3 Tab 设置窗口（完整落地「出口配置」Tab 与测试连接）。
- 完成 M4 阶段工程落地：
  - 实现 `XAdapter`（OAuth 2.0 PKCE `S256`、`XTokenRefreshCoordinator` 并发 `401` 单飞防重入刷新、X API v2 `/2/media/upload` + `/2/tweets` 两步发布与 `x.com/intent/post` 零 Key 兜底，`TC-X-01..07`）与 `JikeAdapter`（零风控剪贴板 + `web.okjike.com` 半自动移交，`TC-JIKE-01..04`）。
  - 全 5 个内置出口接入 `AdapterRegistry`；新增 `XOAuthSessionController`（原生 `ASWebAuthenticationSession` OAuth 授权）、补全 `P5` 设置页 X 与即刻配置表单、浮窗外链语义提示，以及 `P6` 首次启动 3 步引导页（`OnboardingView`）。
- 完善开发环境与发布环境彻底隔离：
  - 新增 `QuickRouteEnvironment`（`.development` / `.release`）自动隔离应用配置目录（`QuickRoute-Dev` vs `QuickRoute`）、缓存目录与 Keychain Service，开发版在菜单栏、浮窗与设置页展示 `DEV` 徽标。
  - `scripts/build-app.sh` 默认产出开发环境 `./build/Dandrift-Dev.app`；`scripts/install-app.sh` 默认先运行 `./scripts/run-tests.sh` 门禁，再以 `APP_ENV=release` 发布稳定版至 `/Applications/Dandrift.app`。
- 落地 **Dandrift · 蒲絮** 品牌视觉资产与发布打包升级（保留内部 `QuickRoute` 模块名、`com.quickroute.app*` Bundle ID 与本地存储路径不变）：
  - 新增 `scripts/generate-icon.swift` 生成 **M1 · 曜石碳黑（Obsidian Dark）** 蒲公英图标（`branding/dandrift-icon-1024.png` 与 `branding/AppIcon.icns`）。
  - 新增 `DandriftBrandIcon`（18×18pt 菜单栏矢量模板图标与 SwiftUI `DandriftLogoBadgeView`），更新菜单栏、捕捉浮窗、设置关于页与首次引导页品牌展示。
  - 更新 `QuickRouteEnvironment.displayName`（`Dandrift Dev` / `Dandrift`）及对应单元测试，并在 `scripts/build-app.sh` 中自动集成 `AppIcon.icns` 与 `CFBundleIconFile`。
- 系统性精修全量原生 UI（参考 Magpie / macOS Sequoia 设计语言）：
  - 新增 `DandriftDesignSystem` 统一卡片、分组行、对齐输入框、等宽模板编辑器、键帽徽标与状态胶囊组件。
  - `P1` 菜单栏升级为 `.menuBarExtraStyle(.window)` 现代 `310px` Popover 卡片（品牌头 + 权限状态、双大按钮捕捉卡片、已启用出口速览与队列/回执入口）。
  - `P5` 设置窗口重构为 `780×560` 单层左侧导航栏 + 右侧分组卡片区，并同步统一 `P2` 浮窗、`P4` 队列抽屉与 `P6` 引导页视觉语言。
