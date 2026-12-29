[English](README.md) | [简体中文](README.zh-CN.md)

<img src="docs/images/app-icon.png" width="92" alt="SereinBar">

# SereinBar

A native Swift/SwiftUI macOS 14+ menu bar app that visualizes local AI coding agents in real time:
a DuoBar-style **menu bar ring** plus a floating **Liquid Glass capsule console**.
SereinBar recognizes **30 AI Agent categories** with dedicated brand icons — including Claude Code,
Codex, Antigravity, OpenCode, Gemini CLI, Cursor, Windsurf, GitHub Copilot CLI, Cline, Qwen Code,
Droid, Zed, DeepSeek Harness, Kimi Code, MiniMax Code, Devin, Goose, Pi, Crush, OpenClaw, Grok,
Mistral Vibe, JetBrains Air, Qoder, CodeBuddy, Hermes Agent, VS Code, Rex and Magpie — and bundles a
**built-in one-click Hook / Plugin auto-importer** for 11 hook/plugin-capable targets, a
**built-in local Agent dispatch hub** (MCP server + CLI, no extra API keys), human-readable
**task titles** and a click-to-expand **parent → child subagent tree**.

SereinBar is **100% event-driven**: agents report their own lifecycle events
(`running`, `tool_calling`, `delegating`, `waitingApproval`, `idle`, `error`) to a
loopback HTTP listener and dispatched tasks report their state changes, and the app renders only
agents that are currently active. Idle and offline agents are omitted; when nothing is running
the console shows a sparkles empty state and the ring shows the same symbol. There is no Notch HUD
and no third-party dependencies — only Foundation, AppKit, SwiftUI, Network and UserNotifications.

## Preview

![SereinBar Menu Bar Ring States](docs/images/menubar-states.png)

![SereinBar Floating Liquid Glass Console](docs/images/console-preview.png)

## Built-in one-click Hook / Plugin import (recommended)

`SereinBar.app` bundles the `serein-bar` plugin and `report_status.py` inside the app bundle
(`Contents/Resources/serein-bar/`), so **no manual copying, cloning or script installation is
required**.

1. Open **SereinBar → Settings** (the gear button in the console's bottom action bar).
2. Expand the **Hook / 插件导入 (Hook / Plugin Import)** card. SereinBar automatically detects
   which supported agents are installed on your Mac (config folder, CLI on `PATH`, or macOS app in
   `/Applications`) and lists **only the locally detected options**.
3. Click **导入 (Import)** / **更新 (Update)** for a single agent, or **全部导入 (Import All)** to
   configure every detected agent at once.

Settings cards are **collapsible** and summarize their state with `n/m` badges: the
**Hook / 插件导入** card shows `installed/detected` (plus a warning dot when a hook still needs
trust), and the **Agent 转发调度 (Agent Dispatch)** card shows `enabled/installed` local CLIs plus
an `MCP installed/detected` badge (see
[built-in local Agent dispatch](#built-in-local-agent-dispatch-mcp--cli-no-extra-api-keys)).

Every import is safe and reversible:

- **Merges instead of overwriting** — existing user settings and other tools' hooks (such as Rex)
  are preserved; SereinBar only manages entries that point at
  `~/.config/serein-bar/report_status.py` (or its own generated plugin files).
- **Idempotent, zero duplicates** — re-running **更新 (Update)** replaces only SereinBar's own
  hook entry in place, so the same event is never registered twice.
- **One-click removal** — installed targets show a `×` button that removes just the
  SereinBar-managed hooks, plugin files and scripts.
- **Manual snippets still available** — expand *手动复制 / 测试命令* for copy-ready Claude Code /
  Codex snippets and test `curl` commands.

### 11 auto-importable Hook / Plugin targets

| # | Agent | Target path | Notes |
|---|---|---|---|
| 1 | **Antigravity** | `~/.gemini/config/plugins/serein-bar/` | Installs the full plugin (`plugin.json`, `hooks.json`, `assets/logo.svg`, `scripts/report_status.py`) |
| 2 | **Claude Code** | `~/.claude/settings.json` | Merges the full Claude Code lifecycle hook set |
| 3 | **Codex** | `~/.codex/hooks.json` | Newly added hooks need a one-time trust prompt on Codex 0.177+ (see below) |
| 4 | **OpenCode** | `~/.config/opencode/plugins/serein-bar.js` | Zero-dependency native ESM plugin — no reporter script needed |
| 5 | **Gemini CLI** | `~/.gemini/settings.json` | `SessionStart`, `BeforeAgent`, `BeforeTool`, `AfterTool`, `Notification`, `AfterAgent`, `SessionEnd` |
| 6 | **Cursor** | `~/.cursor/hooks.json` | `sessionStart`, `beforeSubmitPrompt`, `beforeShellExecution` / `afterShellExecution`, `beforeMCPExecution` / `afterMCPExecution`, `beforeReadFile`, `afterFileEdit`, `stop`, `sessionEnd` |
| 7 | **Windsurf** | `~/.codeium/windsurf/hooks.json` | `pre_user_prompt`, `pre_run_command` / `post_run_command`, `pre_write_code` / `post_write_code`, `post_cascade_response` |
| 8 | **GitHub Copilot CLI** | `~/.copilot/hooks/serein-bar.json` | Supports `userPromptSubmitted`, `preToolUse`, `postToolUse`, `agentStop`, `subagentStop`, `errorOccurred`, `sessionEnd` |
| 9 | **Cline** | `~/Documents/Cline/Hooks/` | Writes executable `TaskStart`, `TaskResume`, `PreToolUse`, `PostToolUse`, `TaskComplete`, `TaskCancel` hook scripts; never overwrites user-authored scripts |
| 10 | **Qwen Code** | `~/.qwen/settings.json` | `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Stop`, `SessionEnd` |
| 11 | **Droid** | `~/.factory/settings.json` | `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Stop`, `SessionEnd` |

For hook-based targets SereinBar also installs the shared reporter to
`~/.config/serein-bar/report_status.py` (mode `755`); OpenCode uses its self-contained ESM plugin
instead. Codex CLI `0.177+` keeps hooks in `~/.codex/hooks.json` and requires a one-time trust
approval — run interactive `codex` once and accept the prompt.

Beyond these 11 import targets, SereinBar recognizes **30 AI Agent categories** with dedicated
brand icons for the ring, console and hook server — including Zed, DeepSeek Harness, Kimi Code,
MiniMax Code, Devin, Goose, Pi, Crush, OpenClaw, Grok, Mistral Vibe, JetBrains Air, Qoder,
CodeBuddy, Hermes Agent, VS Code, Rex, Magpie and more.

## Built-in local Agent dispatch (MCP + CLI, no extra API keys)

`SereinBar.app` v0.2.0+ also doubles as a **local Agent dispatch hub**
(`Sources/SereinBar/Dispatch/AgentDispatcher.swift`) on the same loopback port
`127.0.0.1:47321`. It invokes coding-agent CLIs that are **already installed and logged in** on
your Mac — every CLI keeps using its own local login and config, so **no extra API keys are
required**.

- **Agents** — `codex`, `claude`, `opencode`, `deepseek` (DeepSeek Harness, binary `dsh`),
  `gemini`, `copilot`, `cursor` (`cursor-agent`), `qwen`, `droid`, `goose`, `grok` and `kimi`.
  Only executables that exist in the app's search paths (`PATH`, `/opt/homebrew/bin`,
  `/usr/local/bin`, `~/.local/bin`, …) are listed.
- **Guard rails** — a per-agent enable/whitelist toggle in Settings (persisted in `UserDefaults`),
  a recursion depth guard (`0…2`, exported to children as `SEREIN_DISPATCH_DEPTH`), a timeout
  (10–3600 s, default 600 s), live stop/cancel, and a 100-task bounded history whose finished
  tasks linger on the console for 12 seconds.
- **Parent → child environment injection** — dispatched children inherit `SEREIN_HOOK_PORT`,
  `SEREIN_TASK_TITLE`, `SEREIN_DISPATCH_TASK_ID`, `SEREIN_DISPATCH_DEPTH`, `SEREIN_PARENT_AGENT`
  and `SEREIN_PARENT_SESSION`, so their own hook events nest directly under the calling agent.
- **Dual entrypoints** bundled inside `SereinBar.app/Contents/Resources/serein-bar/`:
  - **Zero-dependency stdio MCP server** — `scripts/serein_mcp.py` exposing the tools
    `serein_list_agents`, `serein_dispatch_agent`, `serein_list_tasks`, `serein_task_status` and
    `serein_cancel_task`. Antigravity is wired automatically through
    `mcp_config.json` (`serein-bar-dispatch`) plus `skills/serein-dispatch/SKILL.md`.
  - **Standalone CLI wrapper** — `scripts/serein_dispatch.py`, installed to
    `~/.local/bin/serein-dispatch` by the Settings **安装 CLI / 更新 CLI** button (shared copies of
    both scripts live in `~/.config/serein-bar/`), with the subcommands `agents`, `run`, `list`,
    `status`, `wait` and `cancel`:

```sh
serein-dispatch agents
serein-dispatch run --agent codex --title "Review diff" --cwd "$(pwd)" --mode readonly --prompt "..."
serein-dispatch run --async --agent claude --title "Write tests" --mode edit --prompt "..." --json
serein-dispatch wait <task-id>
serein-dispatch cancel <task-id>
```

### Dispatch HTTP API

| Route | Method | Purpose |
|---|---|---|
| `/dispatch/agents` | `GET` | List dispatchable agents with their executable path and enabled state |
| `/dispatch/run` | `POST` | Start a task (`agent`, `prompt`, optional `title`, `cwd`, `mode`, `model`, `timeoutSeconds`, `wait`, `parentAgent`, `parentSessionId`, `parentSessionTitle`, `depth`) |
| `/dispatch/tasks` | `GET` | List active and recent tasks (`?activeOnly=1` for running/queued only) |
| `/dispatch/tasks/<id>` | `GET` | Inspect one task (`?wait=1&timeout=…` long-polls until it finishes) |
| `/dispatch/tasks/<id>/cancel` | `POST` | Stop a running task (SIGTERM, then SIGKILL after 1.5 s) |

Dispatch routes accept local clients only — any `Origin` header or a non-loopback `Host` is
rejected with 403 — and return 404 for unknown/uninstalled agents, 403 for a disabled agent, 400
for an empty prompt, a missing working directory or a depth outside `0…2`.

### One-click MCP & Skill dispatch auto-importer (10 targets)

The **Agent 转发调度 (Agent Dispatch)** card in Settings presents **Agent**, **MCP**, and **Skill**
as three compact, mouse-wheel-scrollable single-line chip rows so you can selectively toggle or
bulk-import `serein-bar-dispatch` MCP configs and `serein-dispatch/SKILL.md` for up to **10 locally
detected targets**, showing an `installed/detected` `MCP n/m` badge next to the card title:

| # | Agent | MCP config | Skill path |
|---|---|---|---|
| 1 | **Antigravity** | `~/.gemini/config/plugins/serein-bar/mcp_config.json` | Bundled inside plugin (`skills/serein-dispatch/SKILL.md`) |
| 2 | **Claude Code** | `~/.claude.json` | `~/.claude/skills/serein-dispatch/SKILL.md` |
| 3 | **Codex** | `~/.codex/config.toml` (managed `[mcp_servers.serein-bar-dispatch]` block) | `~/.codex/skills/serein-dispatch/SKILL.md` |
| 4 | **OpenCode** | `~/.config/opencode/opencode.json` (`mcp` key, local command array) | `~/.config/opencode/skills/serein-dispatch/SKILL.md` |
| 5 | **Gemini CLI** | `~/.gemini/settings.json` | `~/.gemini/skills/serein-dispatch/SKILL.md` |
| 6 | **Cursor** | `~/.cursor/mcp.json` | `~/.cursor/skills/serein-dispatch/SKILL.md` |
| 7 | **Windsurf** | `~/.codeium/windsurf/mcp_config.json` | `~/.codeium/windsurf/skills/serein-dispatch/SKILL.md` |
| 8 | **GitHub Copilot CLI** | `~/.copilot/mcp-config.json` | `~/.copilot/skills/serein-dispatch/SKILL.md` |
| 9 | **Qwen Code** | `~/.qwen/settings.json` | `~/.qwen/skills/serein-dispatch/SKILL.md` |
| 10 | **Droid** | `~/.factory/mcp.json` | `~/.factory/skills/serein-dispatch/SKILL.md` |

Every write is merged and idempotent: sibling MCP servers, sibling skills and unrelated user settings
are preserved. Importing MCP automatically syncs the matching `serein-dispatch` Skill; you can also
toggle any client's Agent whitelist, MCP, or Skill individually (right-click an installed MCP chip
to update it in place), or use **全部导入 / 全部更新 / 移除全部**. The same card also offers
**安装 CLI / 更新 CLI** and **复制 MCP 配置** (a copy-ready server block for any other MCP client).

### First-launch onboarding guide

On first launch, SereinBar opens a 4-step Liquid Glass onboarding guide that demonstrates live ring
states and the expandable parent → child task tree, and lets you configure Hook/Plugin import,
Agent Dispatch (MCP + Skill + CLI), desktop notifications, launch at login, and auto-updates in one
place. Once shown it will not pop up again automatically; reopen it anytime from the status bar
right-click menu (**使用引导…**) or **Settings → 使用引导**.

## Human-readable task titles

Console capsules, menu bar tooltips and desktop notifications display the real task/conversation
title instead of an 8-character session ID. The reporter resolves it from each agent's own local
metadata before falling back:

| Agent | Title source |
|---|---|
| **Antigravity** | `~/.gemini/antigravity/annotations/<conversation-id>.pbtxt`, then `conversation_summaries.db` (`title`) |
| **Codex** | `~/.codex/state_*.sqlite` (`threads.name`, then `threads.title`), then `session_index.jsonl` (`thread_name`) |
| **GitHub Copilot CLI** | `~/.copilot/session-store.db` (`sessions.summary`), then `session-state/<id>/workspace.yaml` |
| **Claude Code** | JSONL transcript (`custom-title`, `summary`, then the first user message) |
| **OpenCode** | the native ESM plugin fetches the session title and forwards it with every event |
| **Any agent** | explicit `sessionTitle` / `session_title` / `taskTitle` / `conversationTitle` / `threadName` / `title` in the hook payload, `--title` on the reporter, or `SEREIN_TASK_TITLE` |

Dispatched tasks use their `title` (or the first line of the prompt) as the child title, and title
updates replace heuristic fallbacks. When an agent has no title yet, SereinBar falls back to the
**workspace folder name**, showing the short 8-character session ID in a monospaced pill only when
the task is untitled and the folder is ambiguous. Duplicate titles under the same agent are
disambiguated with the last 4 characters of the session ID. Titles are cached per session (so they
survive hook expiry and completion flashes) and normalized to one 80-character line.

## Click-to-expand parent → child subagent tree

Parent cards with active or recently finished subagents show a `↳ N ▾` pill; clicking it expands
the subordinate tree beneath the parent:

- curved branch connectors color-coded by child state (purple while running, red for approval or
  error, green when finished);
- child capsules with their own brand icon, title badge, live status copy, elapsed timer while
  running, and a **stop** button for tasks dispatched through SereinBar;
- a static green completion ring for finished children — it never spins.

Parent → child links are recognized automatically:

- tasks dispatched through the dispatch hub (`SEREIN_PARENT_AGENT` / `SEREIN_PARENT_SESSION` /
  `SEREIN_DISPATCH_TASK_ID`);
- cross-agent or distinct-session children inferred from host environment variables
  (`ANTIGRAVITY_CONVERSATION_ID`, `CODEX_THREAD_ID`, `CLAUDE_SESSION_ID`,
  `OPENCODE_SESSION_ID`);
- native subagent databases — Antigravity `conversation_summaries.db`
  (`parent_conversation_id`, `conversation_parents`) and step-0 protobuf metadata, and Codex
  `state_*.sqlite` (`thread_spawn_edges`, `attached_thread_parent_id`);
- explicit `parentAgent` / `parentSessionId` tags in hook payloads.

## Don't know how to set it up? Let your AI do it (optional)

Most people do not need this: once SereinBar is running, just open **Settings → Hook / 插件导入**
and click **全部导入 (Import All)**. For a headless Mac, a custom setup, or an agent the importer
does not cover, copy this prompt into an agent that can run commands on your Mac, such as
Antigravity, Codex, Claude Code or DeepSeek.

```text
Install and launch SereinBar on my Mac and configure my installed AI agents.

1. Download SereinBar-macos-arm64.zip and SHA256SUMS.txt from GitHub Releases,
   verify the checksum, unzip and launch SereinBar.app. To build from source
   instead, run git clone --recursive https://github.com/RainYangty/SereinBar.git
   and ./Scripts/build_app.sh --open from the repo root. The app bundle already
   ships the serein-bar plugin and report_status.py, so no plugin clone is needed.
2. Prefer the built-in importer: open SereinBar → Settings → Hook / 插件导入
   (Hook / Plugin Import). It lists only the supported agents detected locally;
   click 全部导入 (Import All), or 导入 / 更新 (Import / Update) per agent.
3. Only if an agent is not detected or you need a headless/custom setup:
   read Plugins/serein-bar/README.md, install
   Plugins/serein-bar/scripts/report_status.py as
   ~/.config/serein-bar/report_status.py with mode 755, then merge that agent's
   hooks config (e.g. ~/.claude/settings.json, ~/.codex/hooks.json,
   ~/.gemini/config/plugins/serein-bar/). Back up files before editing,
   preserve existing settings and other tools' hooks, avoid duplicates
   and ask me about conflicts.
4. Remind me to run codex interactively once to review and trust the new hooks.
5. Check http://127.0.0.1:47321/health for ok=true and service=SereinBar.
   Report the result, files changed and any steps I still need to take.
```

## Clone (only for source builds)

Release downloads of `SereinBar.app` already include the bundled plugin — you do not need to clone
anything to use the one-click importer. For source builds, the agent reporter lives in the
`Plugins/serein-bar` submodule:

```bash
git clone --recursive https://github.com/RainYangty/SereinBar.git
# or, in an existing checkout:
git submodule update --init --recursive
```

## Build & run

GitHub Actions (`.github/workflows/ci-release.yml`) is **tag-driven** and no longer builds on every push to `main`: it runs only when a version tag such as `v0.2.0` is pushed, or when the workflow is manually dispatched (`workflow_dispatch`) with a version tag. Each run tests the project, builds `SereinBar-macos-arm64.zip` and `SHA256SUMS.txt`, and publishes a GitHub Release for that tag. On Apple silicon, download a version from [Releases](https://github.com/RainYangty/SereinBar/releases) — or let the [built-in updater](#built-in-auto-update) do it for you.

Requirements: macOS 14+, Xcode command line tools (Swift 5.10+).

```bash
./Scripts/build_app.sh --open                  # release build + ad-hoc signed build/SereinBar.app
./Scripts/build_app.sh --version 0.2.0 --open  # stamp a specific version (or SEREIN_VERSION=0.2.0)
swift test                                     # unit tests
```

`build_app.sh` runs `swift build -c release`, assembles `build/SereinBar.app`
(`LSUIElement = true`, bundle id `com.serein.bar`), bundles the runtime
`serein-bar` plugin into `Contents/Resources/serein-bar/`, ad-hoc signs it and
optionally opens it. `CFBundleShortVersionString` comes from `--version` (or the
`SEREIN_VERSION` environment variable), falling back to the latest git tag, or
`0.1.0` when there is none. The app lives only in the menu bar; quit it from the
right-click status item menu.

For development:

```bash
swift build
swift run SereinBar        # no .app bundle, notifications disabled
swift test
```

## Built-in auto-update

SereinBar updates itself from [GitHub Releases](https://github.com/RainYangty/SereinBar/releases)
of `RainYangty/SereinBar`:

- **Background checks** — when the *自动检查更新* toggle in Settings (软件更新) is on
  (the default), SereinBar quietly checks for a newer stable release about every 6 hours.
  Drafts, prereleases and `-rc` / `-beta` tags are ignored, and a failed background check
  never surfaces an error.
- **Manual check** — the **检查更新** (Check for Updates) button in Settings checks right away
  and reports either the latest version or the error; the arrow button opens the Releases page.
  When a newer release is found, the console shows a banner with a one-click install button.
- **Verified download** — the updater downloads `SereinBar-macos-arm64.zip`, verifies its SHA-256
  against `SHA256SUMS.txt` from the same release, unpacks it, and checks the code signature
  (`codesign --verify --deep --strict`) before installing anything.
- **One-click install & relaunch** — when SereinBar runs from a writable `.app` location it swaps
  the bundle in place and relaunches itself; otherwise it reveals the verified app in Finder so
  you can drag it into *Applications*.

## How it works

```
Sources/SereinBar/
├── App/
│   ├── AppState.swift          @MainActor ObservableObject: event wiring, merge, dispatch state, notifications
│   └── SereinBarApp.swift @main NSApplication (.accessory) + AppDelegate
├── Models/
│   ├── AgentModels.swift       AgentKind (30 agent categories + aliases), AgentRunState, AgentStatusItem, HookEventPayload, DashboardSnapshot
│   ├── ActiveSlotAllocator.swift, CompletionFlashTracker.swift, LivelyStatusCopy.swift
├── Protocols/
│   └── CollectorProtocols.swift  collector / server / merger protocols + snapshot DTOs
├── Collectors/
│   ├── HookServer.swift        loopback HTTP server (default 127.0.0.1:47321) for agent hooks, task titles + /dispatch routes
│   ├── StatusMerger.swift      merges hook events and dispatched tasks into a DashboardSnapshot (parent → child tree)
│   ├── HookInstaller.swift     built-in local agent detection + one-click Hook / plugin (11 targets) and MCP dispatch
│   │                           (10 targets) auto-importer + CLI installer + copy-ready snippets
│   └── ProcessProbe.swift      legacy process detection, unused in live mode (tests only)
├── Dispatch/
│   └── AgentDispatcher.swift   local Agent dispatch hub: CLI catalog, per-agent enable list, depth guard,
│                               timeout, cancel, live output tail, parent → child environment injection
├── UI/
│   ├── MenuBarController.swift   NSStatusItem live ring, popover console, right-click menu, onboarding wiring
│   ├── DashboardView.swift       agent console, subagent tree + collapsible settings/import/update cards
│   ├── OnboardingView.swift      4-step Liquid Glass first-launch interactive demo & setup wizard
│   └── VisualEffects.swift       glass effects, brand icons, formatters
└── Updates/
    └── ReleaseUpdater.swift      GitHub Releases updater: semantic versions, SHA-256 + code signature checks
Tests/SereinBarTests/       unit tests for hooks, titles, merger, dispatch, installer, MCP import, updater, UI helpers
Scripts/build_app.sh             release build + ad-hoc signed .app bundle (bundles serein-bar into Resources)
Plugins/serein-bar/        hook reporter + dispatch MCP server / CLI submodule, packaged into SereinBar.app
```

1. `HookServer` retains active hooks for 600 s, errors for 60 s and idle/completed events for 15 s. `Stop` replaces the active record immediately, and task titles are cached per session so they survive expiry and completion flashes.
2. `StatusMerger` folds children (hook subagents, dispatched tasks and native subagent sessions) under their parent and shows it as delegating until all children finish. Approval takes priority. A parent session ID keeps the same slot across hook expiry or concurrent sessions.
3. SereinBar is fully event-driven: local hooks and dispatch state changes refresh the dashboard immediately. A single timer is scheduled only for the next hook expiry, completion flash, or 12-second dispatch result expiry; when idle, no timer or polling loop runs at all.
4. `AppState` publishes the `DashboardSnapshot`; the ring and console update reactively, and transitions into `waitingApproval` / `error` post a UserNotification (including the task title) when running from a `.app` bundle.
5. `HookInstaller` detects locally installed agents (config folder, CLI on `PATH`, `/Applications`) and merges, updates or removes SereinBar-managed hooks for the 11 supported targets plus `serein-bar-dispatch` MCP entries for the 10 supported MCP targets, reading the bundled plugin from `Contents/Resources/serein-bar/`.
6. `AgentDispatcher` runs locally installed agent CLIs through the `/dispatch/*` routes, enforces enable state, recursion depth and timeouts, cancels live processes, and exports parent context so children nest under the caller.

`AppState` takes its collaborators through its initializer so tests can inject mocks.
`notificationsEnabled` and ring sector colors persist in `UserDefaults.standard`.

## Manual installation (optional / headless)

Normal installs should use the built-in importer above — it covers all 11 targets and keeps
SereinBar's entries in sync. The steps below remain for standalone, headless or custom setups, or
for agents the importer does not detect. The reporter is the `Plugins/serein-bar` submodule — see
[`Plugins/serein-bar/README.md`](Plugins/serein-bar/README.md) for per-agent details. In short:

```sh
mkdir -p ~/.config/serein-bar
install -m 755 Plugins/serein-bar/scripts/report_status.py ~/.config/serein-bar/report_status.py
```

- **Antigravity**: copy the submodule to `~/.gemini/config/plugins/serein-bar`; its `hooks.json` runs the bundled script automatically.
- **Codex**: merge the Codex snippet into `~/.codex/hooks.json`, then approve the hooks once (see below).
- **Claude Code**: merge the Claude Code snippet into `~/.claude/settings.json`.
- **Gemini CLI / Cursor / Windsurf / GitHub Copilot CLI / Cline / Qwen Code / Droid**: merge the equivalent hooks into the target path listed above (or let the built-in importer do it); **OpenCode** only needs `~/.config/opencode/plugins/serein-bar.js`.
- **DeepSeek (`dsh`)**: register the same command with `--agent deepseekHarness` in your `dsh` hook config.
- **Dispatch hub (headless)**: copy `Plugins/serein-bar/scripts/serein_dispatch.py` and `serein_mcp.py` to `~/.config/serein-bar/` (mode `755`), then point your MCP client at `~/.config/serein-bar/serein_mcp.py`; the Settings card also installs the `~/.local/bin/serein-dispatch` wrapper for you.

### Codex hook trust

Codex CLI `0.177+` ships `hooks` as `stable` and has removed `plugin_hooks`, so
SereinBar hooks are registered in `~/.codex/hooks.json` (not packaged as a
Codex plugin). Newly added hooks require a **one-time trust approval**: run
interactive `codex` once and accept the hook trust prompt, after which Codex
writes `trusted_hash` into `~/.codex/config.toml` under `[hooks.state]`. From
then on both interactive `codex` and non-interactive `codex exec` run the hooks
automatically with no extra flags. For automated `codex exec` runs before
interactive trust, pass `--dangerously-bypass-hook-trust` explicitly.

### Antigravity waiting-approval watcher

Antigravity's native hooks include no separate `PermissionRequest` event, so
`Plugins/serein-bar/scripts/report_status.py` spawns a lightweight,
detached, read-only watcher during `PreToolUse`. It polls the active
conversation's SQLite database (`steps.status == 9`) every `0.25 s` and is
cancelled immediately on `PostToolUse` / `Stop`, reporting `waitingApproval`
over HTTP. The macOS `SereinBar` app therefore remains a pure event-driven receiver
with no background polling of its own.

The app's **Settings → Hook / 插件导入** card can import all 11 targets in one click, and also
exposes copy-ready Claude Code / Codex snippets plus test `curl` commands under
*手动复制 / 测试命令*. For any other agent, invoke the script with
`--agent NAME --event EVENT [--session-id ID]`.

### Hook server API

The server listens on `127.0.0.1:47321` only. It serves `/health`, `/event` and the
`/dispatch/*` routes listed in [Dispatch HTTP API](#dispatch-http-api).

```bash
curl -s http://127.0.0.1:47321/health
# {"ok":true,"service":"SereinBar"}

curl -s -X POST http://127.0.0.1:47321/event \
  -H 'Content-Type: application/json' \
  -d '{"agent":"claudeCode","state":"waitingApproval","toolName":"Bash","detail":"Test event"}'
```

Payload: `agent` (aliases: `claude`/`cc`, `codex`, `antigravity`/`agy`, `opencode`/`oc`,
`vscode`/`code`, `deepseek`/`dsh`, `gemini`/`geminicli`, `cursor`/`cursor-agent`,
`windsurf`, `copilot`/`githubcopilot`, `cline`, `qwen`/`qwencode`, `droid`/`factory`,
`zed`, `kimi`/`kimicode`, `minimax`/`minimaxcode`, `devin`, `goose`, `pi`, `crush`,
`openclaw`, `grok`, `mistral`/`vibe`, `jetbrains`/`air`, `qoder`, `codebuddy`,
`hermes`, `rex`, `magpie`), `state` (`waitingApproval`, `delegating`, `toolCalling`,
`running`, `error`, `idle`; hook variants such as `permission_prompt`, `preToolUse`,
`agentStop`, `errorOccurred`, `sessionEnd`, `start`, `stop` are mapped automatically),
optional `projectPath`, `toolName`, `detail`, `sessionId`, `timestamp`, task-title fields
(`sessionTitle` / `session_title` / `taskTitle` / `conversationTitle` / `threadName` /
`title`, plus `sessionTitleFallback`), and delegation tags `parentAgent` /
`parentSessionId` / `parentSessionTitle`. Unknown routes return 404; malformed payloads
return 400.

### Parent-tag delegation

Set `SEREIN_PARENT_AGENT` (and optionally `SEREIN_PARENT_SESSION`) on a child
process for its entire lifetime, including `Stop`:

```sh
SEREIN_PARENT_AGENT=antigravity SEREIN_PARENT_SESSION="$conversation_id" codex exec "Review the changes"
```

The child is reported as a subagent of the parent instead of taking its own slot.
Children started from a host agent shell are also linked automatically through the host
environment (`ANTIGRAVITY_CONVERSATION_ID`, `CODEX_THREAD_ID`, `CLAUDE_SESSION_ID`,
`OPENCODE_SESSION_ID`) and through each agent's native subagent database (Antigravity
`conversation_summaries.db` / step-0 protobuf metadata, Codex `state_*.sqlite`), so the
`↳ N ▾` tree fills in without manual tagging.

## Built with Multi-Agent Collaboration

This project was designed and built through a multi-agent workflow:

- **Gemini Neon** — architecture design, task decomposition, debugging, and final review
- **ChatGPT 6.3 (`gpt-6.3-astra`)** — Swift / SwiftUI & Python implementation and test engineering
- **DeepSeek V4.1 Flash** — repository cleanup, bilingual documentation, and README authoring

## License & Third-Party Trademarks

- **Source Code**: Licensed under the **GNU Affero General Public License v3.0 or later (`AGPL-3.0-or-later`)** — see [LICENSE](LICENSE).
- **Third-Party Brand Icons & Trademarks**: **Explicitly excluded from AGPL-3.0-or-later.** All third-party brand logos, icons, and trademarks rendered or referenced by this project (including Google / Gemini / Antigravity, OpenAI / Codex, Anthropic / Claude, DeepSeek, OpenCode, VS Code, Magpie, Rex, and Apple SF Symbols) already have their own copyright and trademark ownership, remain the sole property of their respective owners, and are used strictly for identification and compatibility purposes. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is not affiliated with or endorsed by any of those entities.
