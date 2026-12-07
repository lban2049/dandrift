import Foundation

/// 内置 `SKILL.md` 模板与本地 Agent 接入配置文本生成辅助。
public enum AgentSkillTemplate: Sendable {
    /// 与 `docs/agent-skill/SKILL.md` 严格同步的标准 Agent Skill 文档。
    public static let skillMarkdown = """
    ---
    name: dandrift
    description: Route polished notes, drafts, tweets, or local images from your local AI Agent through the running Dandrift macOS app via the `dft` CLI. Use when the user asks to save a note to Markdown/flomo, draft or publish to X/Jike/Webhook, split long X threads, or check Dandrift retry items.
    ---

    # Dandrift Local Agent CLI (`dft`)

    `dft` (compatibility alias: `dandrift`) talks to the running **Dandrift** macOS app over a user-only (`0600`) Unix Domain Socket.
    All credentials, tokens, and network adapters remain safely inside `Dandrift.app` — the CLI never reads Keychain directly.

    ## Prerequisites & Safety Etiquette

    1. Check connectivity and policy before publishing:
       ```bash
       dft status --json
       dft destinations --json
       ```
       - If the app is not running, pass `--launch` to start it in the background and retry, or ask the user to open `Dandrift.app` and enable **Settings → Local Agent (CLI & MCP)**.
    2. **Respect public-channel confirmation**:
       - Under the default `.directPrivateStagePublic` policy, private destinations (`is_public_channel: false`, e.g. Markdown, flomo) publish directly, while requests containing any public destination (`is_public_channel: true`, e.g. X, Jike) automatically stage into the `CapturePanel` UI (`outcome: "staged_in_panel"`) for the user to review and press `⌘↩`.
       - Use `--stage` or `dft draft` whenever the user asks to review/edit before sending, or when drafting public posts.
       - If the user already has an unsubmitted draft open in `CapturePanel`, staging returns a `draft_conflict` error — inform the user instead of retrying destructively.
    3. **Avoid shell-escaping bugs**:
       - Prefer `--stdin` (heredoc or pipe) for multiline Markdown, quotes, `#tags`, or URLs.

    ## Common Commands

    ```bash
    # 1. Inspect runtime environment, enablement, and publish policy
    dft status --json

    # 2. List enabled destinations (id, name, kind, is_public_channel, supports_images, mode_summary)
    dft destinations --json

    # 3. Preview X weighted character count & automatic Thread split (limit 280)
    cat <<'EOF' | dft x split --stdin --json
    Your long X post or thread text...
    EOF

    # 4. Suggest Jike topics for a post (when Jike webSessionDirect is configured)
    cat <<'EOF' | dft jike topics --stdin --limit 5 --json
    Draft post content for Jike...
    EOF

    # 5. Publish (follows user policy; private sends directly, public stages unless allowDirectAll)
    cat <<'EOF' | dft publish --to markdown,flomo --stdin --json
    - Polished note with #tags and links
    EOF

    # 6. Publish with local images or Jike topic, or force staging in CapturePanel
    dft publish --to jike --text "Hello" --image /abs/path/shot.png --jike-topic <topic_id> --stage --json

    # 7. Explicitly stage a draft in CapturePanel
    cat <<'EOF' | dft draft --to x --stdin --json
    Draft thread for review...
    EOF

    # 8. Inspect & retry failed items
    dft retries list --json
    dft retries run <item_id> --json
    ```

    ## Environment Selection

    - By default, `dft` inside `Dandrift.app` targets `release`, while `Dandrift-Dev.app` or standalone builds target `dev`.
    - Override explicitly with `--env dev` / `--env release` or `QUICKROUTE_ENV=dev|release`.

    ## Parsing JSON Output (`--json`)

    - `publish` returns `outcome` (`"published"` | `"partial_failure"` | `"failed"` | `"staged_in_panel"`), per-destination `results` (`status`, `remote_url`, `message`, `detail`), and optional `retry_item_id`.
    - On error, `dft` exits with a non-zero exit code and outputs `{"ok": false, "error": {"code": "...", "message": "..."}}` when `--json` is passed.
    """ + "\n"

    /// 生成适配 Claude Desktop / Cursor / Antigravity 等 MCP 客户端的配置 JSON。
    public static func mcpClientConfigJSON(cliExecutablePath: String) -> String {
        let escapedPath = cliExecutablePath
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {
          "mcpServers": {
            "dandrift": {
              "command": "\(escapedPath)",
              "args": ["mcp"]
            }
          }
        }
        """
    }
}
