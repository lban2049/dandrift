<p align="center">
  <img src="branding/dandrift-icon-1024.png" width="96" height="96" alt="Dandrift Logo" />
</p>

<h1 align="center">Dandrift · 蒲絮</h1>

<p align="center">
  <strong>Capture once, route anywhere — zero cloud storage.</strong><br />
  A native macOS open-source quick-capture & multi-destination router
</p>

<p align="center">
  <a href="https://github.com/lban2049/dandrift/actions/workflows/ci.yml"><img src="https://github.com/lban2049/dandrift/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="https://github.com/lban2049/dandrift/releases"><img src="https://img.shields.io/github/v/release/lban2049/dandrift?color=0A84FF" alt="Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.10+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong>
</p>

---

**Dandrift** (repository codename `quick-route`, inspired by dandelion seeds drifting on the wind) is a lightweight, privacy-first macOS menu bar utility built with native **SwiftUI** and **AppKit**. Summon the floating capture panel over any full-screen app with a global hotkey—or snap a screenshot right into the composer—and route your thought to local Markdown/Obsidian notes and social platforms in one keystroke.

**No proprietary cloud storage · No account lock-in · Native speed · Pluggable destinations**

## UI Previews

<p align="center">
  <img src="docs/assets/preview-capture-panel.png" width="840" alt="Dandrift Floating Capture Panel" />
</p>

<p align="center">
  <img src="docs/assets/preview-workspace.png" width="840" alt="Dandrift Menu Bar Popover and Settings" />
</p>

## Key Features

- **Dual Global Entry Points**: Text capture hotkey (`⌥ Space` by default) focuses the floating editor immediately; screenshot capture hotkey (`⌥⇧S` by default) invokes native region capture (`screencapture -i`) and opens the panel with the image attached. Supports `⌘V` image paste, drag-and-drop, unlimited attachments, and drag-to-reorder thumbnails.
- **Full-Screen Compatible Floating Panel**: Built with non-activating `NSPanel` + SwiftUI so it appears cleanly above full-screen IDEs and browsers without switching macOS Spaces. Supports `⌘↩` submit, `Esc` discard confirmation, and drag-to-resize editor height.
- **Router, Not a Vault**: No proprietary note database or developer cloud. Only configuration, `draft_recovery.json` crash recovery, failed-item retry queue, and macOS Keychain credentials live locally on your Mac.
- **Menu Bar & Launch at Login**: Pure `LSUIElement` menu bar app with native `SMAppService` Launch at Login integration synced automatically with macOS System Settings.
- **Local Agent Bridge (CLI & MCP)**: Built-in dual-mode `dft` CLI (with backward-compatible `dandrift` alias and `SKILL.md`) and `stdio` MCP Server (`dft mcp`) bridging to the running `Dandrift.app` over a `0600` user-only Unix Domain Socket (no TCP ports, no separate Keychain prompts), featuring private-direct / public-confirm staging policies and draft conflict protection.
- **Anti-Mispost & Partial-Failure Isolation**: Private destinations remember your last selection; public social destinations reset to unchecked on every open by default. Destinations dispatch concurrently via `TaskGroup`—if one target fails, successful targets lock to prevent duplicates while only failed targets queue for retry.
- **Privacy & Security**: Zero telemetry or analytics. All API keys, webhook URLs, and OAuth/session tokens are stored in an aggregated, environment-isolated macOS Keychain vault—never in plain-text JSON configs.

## Built-in Destinations

| Destination | Transport | Image Support | Notes |
| --- | --- | --- | --- |
| **Local Markdown** | Native file I/O (Daily Note append or per-capture `.md`) | Copies images to attachments folder with Markdown or Obsidian `![[]]` links | Optional YAML frontmatter and `#tag` summary |
| **flomo** | Official Webhook (`POST JSON`) | Auto-uploads via global Cloudflare R2 host and appends Markdown image links (graceful text fallback with warning if unconfigured) | Webhook URL stored in macOS Keychain |
| **X** | **Typefully API v2** / **Buffer GraphQL** / **OAuth 2.0 PKCE (BYOK)** / **Web Intent fallback** | Direct multi-image upload for OAuth & Typefully; R2 asset URLs for Buffer | All three API modes support configurable over-`280` long-post strategies (auto-split semantic Threads, single-post first with automatic Thread fallback, or X Premium single post) |
| **Jike (即刻)** | **QR Web Session Direct** (default) + **Clipboard Handoff fallback** | Direct multi-image upload via Qiniu token flow; clipboard handoff copies text/first image | Isolated non-persistent `WKWebView` QR login, `401` auto-refresh, and inline topic picker |
| **Custom HTTP / Webhook** | Configurable template requests (multi-instance) | Optional two-step multipart upload or automatic reuse of global Cloudflare R2 host | Connect personal blogs, Memos, Blinko, Discord, etc. |

> **Global Media Hosting (`R2MediaHost`)**: Pure native `Foundation` + `CryptoKit` AWS Signature v4 `PUT` implementation for Cloudflare R2 (zero extra third-party dependencies).

## Installation

### Option 1: Download GitHub Release `.dmg`

Download the latest `Dandrift-v*-macOS-arm64.dmg` from [Releases](https://github.com/lban2049/dandrift/releases) and drag `Dandrift.app` into `/Applications`.

> **First-Launch Gatekeeper Note**: Open-source release builds are currently ad-hoc/locally signed without Apple Developer ID notarization. If macOS blocks launching the downloaded app, clear the quarantine attribute or build from source:
> ```bash
> xattr -cr /Applications/Dandrift.app
> open /Applications/Dandrift.app
> ```

### Option 2: Build & Test from Source

Requires **macOS 14.0 (Sonoma)+** and **Xcode 15.4+ / Swift 5.10+**. Development and Release environments are strictly isolated (`QuickRoute-Dev` vs `QuickRoute` support folders & Keychain services):

```bash
# 1. Clone the repository
git clone https://github.com/lban2049/dandrift.git
cd dandrift

# 2. Run architectural boundary check, zero-warning build, and full test suite
./scripts/run-tests.sh

# 3. Build & run the isolated Dev bundle (./build/Dandrift-Dev.app)
./scripts/build-app.sh
open ./build/Dandrift-Dev.app

# 4. Install the Release app to /Applications/Dandrift.app (or package a DMG into dist/)
./scripts/install-app.sh --launch
./scripts/package-dmg.sh
```

## Architecture & Docs

This repository follows a **Doc-First & Test-First** workflow ([AGENTS.md](AGENTS.md)). Detailed specifications live in `docs/` (Chinese):

- [01 - User Stories & Product Requirements](docs/01-用户故事与产品需求.md)
- [02 - UI Style & Page Inventory](docs/02-UI风格与页面清单.md)
- [03 - Interaction Design & Shortcut Spec](docs/03-交互设计与快捷键规范.md)
- [04 - Technical Design & Module Architecture](docs/04-技术设计与模块架构.md)
- [05 - Test Specification & Acceptance Matrix](docs/05-测试规范与验收用例.md)

## Contributing & Security

- Contribution Guide: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security Policy: [SECURITY.md](SECURITY.md)
- Changelog: [CHANGELOG.md](CHANGELOG.md)
- License: [MIT License](LICENSE)
