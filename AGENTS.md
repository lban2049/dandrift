# QuickRoute 开发与协作规范

本项目是一个注重隐私与工程质量的 macOS 原生开源快捷捕捉与多出口分发工具（无自有云存储）。所有代码、文档与测试均按开源项目高标准维护。

## 1. 核心工作流：文档优先、测试优先（Doc-First & Test-First）

本项目强制执行 **“文档 -> 测试 -> 实现 -> 验收”** 四步闭环。在任何新功能开发、需求变更或涉及行为改变的修复中，严禁直接先写实现代码：

1. **先更新文档**：
   - 涉及需求或用户路径变更，先更新 `docs/01-用户故事与产品需求.md`、`docs/02-UI风格与页面清单.md` 或 `docs/03-交互设计与快捷键规范.md`。
   - 涉及数据结构、协议接口、Adapter 行为或权限边界变更，先更新 `docs/04-技术设计与模块架构.md`。
   - 对外特性、路线图或配置方式变化时，同步更新 `README.md`。
2. **再更新测试**：
   - 在 `docs/05-测试规范与验收用例.md` 中新增或修订对应的测试用例规格（包含用例编号 `TC-*`、关联用户故事 `US-*`、前置条件、输入、预期结果与边界异常）。
   - 在 `Tests/` 中先编写或更新对应的单元测试与集成测试（明确验证预期失败路径与契约边界）。
3. **依据文档与测试实现**：
   - 严格按已更新的文档契约实现代码，不擅自加入未写入文档的隐藏行为、网络请求、遥测或配置项。
4. **测试验收与留痕**：
   - 实现完成后运行全量自动化测试套，并按 `docs/05-测试规范与验收用例.md` 执行受影响场景的端到端验收清单。
   - 核对文档、测试与代码三者一致，更新 `CHANGELOG.md` 的 `[Unreleased]` 区块后，方可提交或标记完成。

### 完成定义（Definition of Done）

任何任务或 PR 合并前必须同时满足：
- 对应 `US-*` / 架构规格在 `docs/01`–`docs/04` 中有明确记载，无文档漂移。
- 对应 `TC-*` 用例已在 `docs/05-测试规范与验收用例.md` 登记并在 `Tests/` 落地。
- 全量自动化测试通过且无新增编译警告。
- 无个人敏感信息、私有域名、真实密钥或临时产物进入工作区。

## 2. 文档维护规范

- **单一事实来源**：`README.md` 与 `docs/` 目录是项目行为与架构的权威说明；代码实现不得与文档长期偏离。
- **可追溯映射**：用户故事（`US-01`..`US-11`）与测试用例（`TC-*`）保持双向编号映射，方便回归评估。
- **变更留痕**：每个可感知的功能增改或破坏性配置变更，必须在 `CHANGELOG.md` 的 `[Unreleased]` 段补充记录。
- **开源脱敏规则**：严禁将个人真实域名、真实 API Token、私有本地路径或个人隐私截图提交到仓库（包含 `README.md`、`docs/`、`Tests/` Fixtures）。示例统一使用 `example.com`、占位符或合成测试数据。

## 3. 测试规范与质量红线

- **测试严格隔离**：
  - `Tests/` 下的自动化测试禁止发起真实公网请求、禁止读写用户真实 `~/Library/Application Support` 或系统 Keychain、禁止依赖外部真实社交账号。
  - 网络请求通过 `URLProtocol` Mock 或注入传输层协议测试；Keychain 使用内存 Mock Store 协议隔离；文件写入使用每次测试独立的临时目录并在 `tearDown` 清理。
- **Adapter 必测矩阵**：每个 `DestinationAdapter` 实现至少覆盖以下 5 类测试：
  1. **配置校验**：缺失必填项、非法 URL/路径、权限书签失效。
  2. **纯文本正常发送**：请求构造、头字段注入与 `PublishReceipt` 格式校验。
  3. **图片附件处理**：多图上限、重名去重、以及不支持直传图时的预期降级/警告回执（如 `.warning` / `.handedOff`）。
  4. **异常透传与容错**：HTTP `4xx`/`5xx`、网络超时、响应体解析失败、JSON 特殊字符转义。
  5. **并发隔离与失败队列**：多出口并发时部分成功项不重复执行，仅失败项保留在 `RetryQueueStore`，媒体文件生命周期正确流转。
- **状态机与交互可测性**：
  - 悬浮窗勾选记忆策略（私域记忆、公域重置）、字数权重计算、草稿防抖恢复与部分失败重试状态全部抽离到纯 Swift 状态层做单元测试，不绑定 AppKit 视图渲染。
- **禁止放宽标准**：不得通过注释测试、使用 `XCTSkip` 掩盖失败或降低断言精度来让测试通过。汇报结果时必须如实说明实际运行的命令、通过数与未覆盖边界。

## 4. 工程与代码规范

- **原生优先与依赖克制**：优先使用 Apple 系统原生框架（SwiftUI、AppKit、Foundation、`Security`、`ScreenCaptureKit`）。引入任何新第三方包前，必须在 `docs/04-技术设计与模块架构.md` 记录理由与许可证（仅接受 MIT / Apache-2.0 / BSD 等宽松兼容协议）。
- **安全与隐私边界**：
  - 零遥测、零自动上报、零自有云存储。
  - 所有 API Key、Webhook URL（若含秘钥）与 OAuth Token 必须通过 `KeychainStore` 存入 macOS Keychain，不得明文落盘在普通 JSON 配置中。
  - 调试日志与失败队列记录严禁打印敏感 Header、Token 原文或完整用户隐私正文。
- **并发与代码质量**：
  - 遵循 Swift 严格并发检查（`Sendable`、结构化并发 `async/await` / `TaskGroup`、`Actor` 保护共享文件与队列状态）。
  - 保持模块解耦：UI 层不直接拼装 HTTP 请求或文件写入逻辑；所有出口能力统一经 `DestinationAdapter` 与 `PublishCoordinator` 调度。
  - 所有 `public` 协议、核心模型与非显而易见的设计取舍需附带简洁清晰的 DocC 注释。
  - 保持函数短小单一职责，避免重复逻辑与静默吞掉错误。

## 5. Git 提交与审查规范

- 采用 **Conventional Commits** 格式：`<type>(<scope>): <subject>`
  - 常用 `type`：`docs`、`test`、`feat`、`fix`、`refactor`、`chore`、`ci`
  - 常用 `scope`：`repo`、`docs`、`test`、`core`、`capture`、`ui`、`adapter-md`、`adapter-flomo`、`adapter-x`、`adapter-jike`、`adapter-webhook`
- 保持原子化提交：规范建立、文档迁移、测试编写与功能实现按清晰边界拆分开提交。
- 每次提交前必须检查 `git status` 与 `git diff`，确认无 `.DS_Store`、临时文件、真实密钥或构建产物误入。
- 所有 PR 需按 `.github/PULL_REQUEST_TEMPLATE.md` 逐项核对文档、测试与安全检查项。

## 6. 开发环境与发布环境隔离规范

本项目严格区分**开发环境（Dev）**与**发布环境（Release）**，避免开发调试污染日常稳定版配置与凭据：

| 维度 | 开发环境（Dev） | 发布环境（Release / 日常稳定版） |
| --- | --- | --- |
| 构建/安装命令 | `./scripts/build-app.sh`（默认 `APP_ENV=dev`） | `./scripts/install-app.sh --launch`（`APP_ENV=release`） |
| 应用产物路径 | `./build/Dandrift-Dev.app` | `/Applications/Dandrift.app`（不可写时回退 `~/Applications/`） |
| Bundle Identifier | `com.quickroute.app.dev` | `com.quickroute.app` |
| 数据与缓存目录 | `~/Library/Application Support/QuickRoute-Dev`<br>`~/Library/Caches/QuickRoute-Dev` | `~/Library/Application Support/QuickRoute`<br>`~/Library/Caches/QuickRoute` |
| Keychain Service | `com.quickroute.app.dev` | `com.quickroute.app` |
| UI 标识 | 菜单栏与浮窗显示 `DEV` 徽标 | 正式 `Dandrift` 标识 |

- **硬性规则**：
  - 开发验证阶段仅在 `./build/Dandrift-Dev.app` 中测试，**绝不直接修改或覆盖 `/Applications/Dandrift.app`**。
  - 仅在开发验证与 `./scripts/run-tests.sh` 全部通过且获得用户确认后，方可执行 `./scripts/install-app.sh --launch` 将稳定版发布至 `/Applications/Dandrift.app`。

## 7. 任务看板与需求建卡规范（`vboard`）

本项目已绑定本地异步任务看板（项目标识：`quick-route`，对应看板空间「Dandrift」），并已接入 T3 多项目定时自动巡检派发。在需求讨论、体验复盘或缺陷梳理过程中，当用户要求把结论记录为任务卡时，**通过本机 `vboard` CLI 按以下规范直接建卡**（严禁将任何看板 Token 或私密地址写入代码仓库）：

### 建卡命令与默认落列
```bash
vboard add quick-route \
  --title "<动词开头的简明标题，30字内>" \
  --desc "<按下方模板整理的结构化描述>" \
  --column draft \
  [--size S|M|L]
```
- 多行长描述优先用 `--desc-file <path>` 传入，避免 Shell 转义问题；建卡后务必向用户汇报返回的 `taskId`、落列、档位与卡片链接。
- **默认落入 `draft`（草稿箱）**，不触发后台自动执行；**仅当用户明确要求“直接进 Ready / 立刻排队执行”时**才传 `--column ready`。
- 后台定时任务每 5 分钟巡检 `Ready` 列，按顺序在独立 Git Worktree 串行消费；整批清空后自动合并回 `main` 并执行 `bash scripts/install-app.sh --launch` 更新 `/Applications/Dandrift.app`。

### 复杂度档位（`--size`，可选）
未传 `--size` 时，批次主控会在领取后自动推测并在验收不通过时自动升档；复杂度明确时建议直接附带：
- **`S`（简单微调 → `DeepSeek V4.1 Flash`）**：文案/排版微调、单配置项、明显单点小修（预估 ≤ 2 文件，不涉核心状态机或文档架构变更）。
- **`M`（标准任务 → `Gemini 4 Hydrogen`）**：常规 Bug 修复、单模块新功能、菜单栏/悬浮窗/设置页交互调整、需补齐单元测试（约 3~6 文件）。
- **`L`（复杂核心 → `Gemini 4 Hydrogen`）**：跨模块/并发调度/Keychain 安全边界/新出口 Adapter/架构重构或需同步更新 `docs/01`–`05` 规格文档的复杂任务。

### 任务卡描述标准模板（确保异步 Agent 无需追问即可闭环）
```markdown
## 背景与目标
- 当前体验痛点 / 需求背景与期望结果

## 改动范围与设计要点
- 涉及模块（`QuickRouteCore` / `QuickRouteCapture` / `QuickRouteAdapters` / `QuickRouteApp`）与关键交互细节
- 需同步更新的文档（`docs/01`–`05` / `README.md` / `CHANGELOG.md`）

## 约束与边界
- 需遵守 Doc-First & Test-First、隐私脱敏与 Keychain 隔离边界及明确不做的范围

## 验收标准（AC）
- [ ] `./scripts/run-tests.sh` 零架构违规、零警告、全量单元测试通过
- [ ] 开发版 `./build/Dandrift-Dev.app` 可复现的桌面验证步骤
```
