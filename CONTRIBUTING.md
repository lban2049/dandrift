# Contributing to Dandrift (QuickRoute)

感谢你考虑为 Dandrift（仓库代号 `quick-route`）贡献代码、文档或新的目标出口适配器（`DestinationAdapter`）。

## 贡献基本规则（Doc-First & Test-First）

本项目采用文档与测试驱动的开发模式。提交任何功能类或修复类 PR 前，请确认满足以下顺序：

1. **先更新文档**：在 `docs/` 下补全或更新需求、UI、交互或架构说明；
2. **先补充测试用例**：在 `docs/05-测试规范与验收用例.md` 登记用例并在 `Tests/` 编写对应单元测试（使用 Mock 隔离网络与磁盘，不依赖真实外网或个人账号）；
3. **实现与自测**：按文档契约编写代码，确保全部自动化测试通过，无新增编译警告；
4. **更新变更日志**：在 `CHANGELOG.md` 的 `[Unreleased]` 区块补充一条清晰描述。

## 新增目标出口（Adapter）的要求

- 必须实现 `DestinationAdapter` 协议并明确声明 `isPublicChannel` 与 `supportsImages`。
- 若依赖平台私有/非官方接口且存在封号或频繁改版风险，不接收全自动硬编码实现；请优先通过 `CustomWebhookAdapter` 配置示例或安全的半自动跳转模式支持。
- 敏感凭据必须通过 `KeychainStore` 读写，禁止明文写入配置文件。

## 提交信息规范

遵循 Conventional Commits：

- `docs: ...`
- `test: ...`
- `feat(adapter-...): ...`
- `fix(...): ...`
- `refactor(...): ...`
