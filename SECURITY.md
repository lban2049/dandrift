# Security Policy

## 核心安全与隐私承诺

- **无自有云存储与遥测**：Dandrift（`quick-route`）不会将用户的输入正文、截图或配置上传到开发者服务器，也不包含第三方统计/崩溃遥测 SDK。
- **凭据存储**：API Key、OAuth Token、Webhook URL（含秘钥）以及自定义请求头中的敏感字段均保存在 macOS Keychain 中。
- **最小权限**：仅在用户主动触发截图捕捉时申请 macOS 屏幕录制权限，不读取后台应用界面文本，不监听无关键盘输入。
- **日志脱敏**：调试日志与失败队列记录中不得持久化敏感 Header 或秘钥原文。

## 漏洞反馈

如果你发现了安全隐患（例如密钥泄露路径、命令注入、路径穿越或模板转义缺陷），请不要直接在公开 Issue 中贴出可被利用的真实凭证或攻击细节。

请通过 GitHub Security Advisory（Private Vulnerability Reporting）或仓库维护者公开联系方式私下报告，我们将尽快核实、修复并在发布说明中致谢。
