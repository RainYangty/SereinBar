[English](README.md) | [简体中文](README.zh-CN.md)

<img src="docs/images/app-icon.png" width="92" alt="SereinBar">

# SereinBar

一款原生 Swift/SwiftUI 编写的 macOS 14+ 菜单栏应用，实时呈现本地 AI 编程代理的运行状态：
一个 DuoBar 风格的**菜单栏环形指示器**，外加一个悬浮的**液态玻璃胶囊控制台**。
SereinBar 可识别 **30 个 AI 代理类别**，并为其配备专属品牌图标 —— 包括 Claude Code、Codex、
Antigravity、OpenCode、Gemini CLI、Cursor、Windsurf、GitHub Copilot CLI、Cline、Qwen Code、
Droid、Zed、DeepSeek Harness、Kimi Code、MiniMax Code、Devin、Goose、Pi、Crush、OpenClaw、
Grok、Mistral Vibe、JetBrains Air、Qoder、CodeBuddy、Hermes Agent、VS Code、Rex 与 Magpie ——
并内置**一键 Hook / 插件自动导入器**（11 个目标）、**本地 Agent 转发调度中心**（MCP 服务端 + CLI，
无需额外 API Key）、可读的**任务标题**以及可点击展开的**父子代理树**。

SereinBar 采用**100% 事件驱动**架构：各个代理主动将它们自己的生命周期事件
（`running`、`tool_calling`、`delegating`、`waitingApproval`、`idle`、`error`）上报到
本机回环的 HTTP 监听端口，转发任务也会推送状态变化，应用只渲染当前活跃的代理。
空闲和离线的代理会被自动省略；当没有任何代理在运行时，控制台显示 sparkles 空状态，
环形指示器也显示同一符号。项目不包含 Notch HUD，也没有任何第三方依赖 —— 仅使用
Foundation、AppKit、SwiftUI、Network 和 UserNotifications。

## 效果预览

![SereinBar 菜单栏圆环状态](docs/images/menubar-states.png)

![SereinBar 悬浮液态玻璃控制台](docs/images/console-preview.png)

## 内置一键 Hook / 插件导入（推荐）

`SereinBar.app` 已将 `serein-bar` 插件与 `report_status.py` 一并打包进应用包
（`Contents/Resources/serein-bar/`），因此**无需手动复制、克隆或安装脚本**。

1. 打开 **SereinBar → 设置**（控制台底部操作栏中的齿轮按钮）。
2. 展开 **Hook / 插件导入** 卡片。SereinBar 会自动检测这台 Mac 上安装了哪些受支持的 Agent
   （配置目录、`PATH` 中的命令行工具，或 `/Applications` 中的应用），并**只列出本地检测到的选项**。
3. 点击单个 Agent 的 **导入** / **更新**，或点击 **全部导入**，一次性配置所有已检测到的 Agent。

设置页的卡片都是**可折叠**的，并用 `n/m` 徽标汇总状态：**Hook / 插件导入** 卡片显示
`已导入/已检测`（Hook 仍待信任时还会显示橙色告警点）；**Agent 转发调度** 卡片显示本地 CLI 的
`已启用/已安装`，并附带 `MCP 已接入/已检测` 徽标（详见
[内置本地 Agent 转发调度](#内置本地-agent-转发调度mcp--cli无需额外-api-key)）。

每次导入都是安全且可撤销的：

- **合并而非覆盖**：保留现有用户设置以及其他工具的 Hook（例如 Rex），SereinBar 只管理指向
  `~/.config/serein-bar/report_status.py`（或其自身生成的插件文件）的条目。
- **幂等、零重复**：再次点击 **更新** 只会就地替换 SereinBar 自己的 Hook 条目，
  同一事件绝不会被注册两次。
- **一键移除**：已接入的目标会显示 `×` 按钮，仅移除 SereinBar 管理的 Hook、插件文件与脚本。
- **仍可手动复制**：展开 *手动复制 / 测试命令*，即可获取可直接复制的 Claude Code / Codex 片段
  以及测试用 `curl` 命令。

### 11 个可自动导入的 Hook / 插件目标

| # | Agent | 目标路径 | 说明 |
|---|---|---|---|
| 1 | **Antigravity** | `~/.gemini/config/plugins/serein-bar/` | 安装完整插件（`plugin.json`、`hooks.json`、`assets/logo.svg`、`scripts/report_status.py`） |
| 2 | **Claude Code** | `~/.claude/settings.json` | 合并完整的 Claude Code 生命周期 Hook 集合 |
| 3 | **Codex** | `~/.codex/hooks.json` | Codex 0.177+ 新增 Hook 需要一次性信任确认（见下文） |
| 4 | **OpenCode** | `~/.config/opencode/plugins/serein-bar.js` | 零依赖原生 ESM 插件 —— 无需上报脚本 |
| 5 | **Gemini CLI** | `~/.gemini/settings.json` | `SessionStart`、`BeforeAgent`、`BeforeTool`、`AfterTool`、`Notification`、`AfterAgent`、`SessionEnd` |
| 6 | **Cursor** | `~/.cursor/hooks.json` | `sessionStart`、`beforeSubmitPrompt`、`beforeShellExecution` / `afterShellExecution`、`beforeMCPExecution` / `afterMCPExecution`、`beforeReadFile`、`afterFileEdit`、`stop`、`sessionEnd` |
| 7 | **Windsurf** | `~/.codeium/windsurf/hooks.json` | `pre_user_prompt`、`pre_run_command` / `post_run_command`、`pre_write_code` / `post_write_code`、`post_cascade_response` |
| 8 | **GitHub Copilot CLI** | `~/.copilot/hooks/serein-bar.json` | 支持 `userPromptSubmitted`、`preToolUse`、`postToolUse`、`agentStop`、`subagentStop`、`errorOccurred`、`sessionEnd` |
| 9 | **Cline** | `~/Documents/Cline/Hooks/` | 生成可执行的 `TaskStart`、`TaskResume`、`PreToolUse`、`PostToolUse`、`TaskComplete`、`TaskCancel` Hook 脚本；绝不覆盖用户自行编写的脚本 |
| 10 | **Qwen Code** | `~/.qwen/settings.json` | `SessionStart`、`UserPromptSubmit`、`PreToolUse`、`PostToolUse`、`Stop`、`SessionEnd` |
| 11 | **Droid** | `~/.factory/settings.json` | `SessionStart`、`UserPromptSubmit`、`PreToolUse`、`PostToolUse`、`Stop`、`SessionEnd` |

对于基于 Hook 的目标，SereinBar 还会把共享上报器安装到
`~/.config/serein-bar/report_status.py`（权限 `755`）；OpenCode 则使用其自包含的 ESM 插件。
Codex CLI `0.177+` 将 Hook 保存在 `~/.codex/hooks.json` 中，并需要一次性信任批准 ——
交互式运行一次 `codex` 并接受提示即可。

除了上述 11 个导入目标，SereinBar 还可识别 **30 个 AI 代理类别**，为环形指示器、控制台和
Hook 服务端提供专属品牌图标 —— 包括 Zed、DeepSeek Harness、Kimi Code、MiniMax Code、Devin、
Goose、Pi、Crush、OpenClaw、Grok、Mistral Vibe、JetBrains Air、Qoder、CodeBuddy、
Hermes Agent、VS Code、Rex、Magpie 等。

## 内置本地 Agent 转发调度（MCP + CLI，无需额外 API Key）

`SereinBar.app` v0.2.0+ 同时还是一个**本地 Agent 转发调度中心**
（`Sources/SereinBar/Dispatch/AgentDispatcher.swift`），复用同一个回环端口
`127.0.0.1:47321`。它直接唤起这台 Mac 上**已经安装并登录**的编程 Agent CLI —— 每个 CLI 都沿用
自己本地的登录与配置，因此**不需要任何额外的 API Key**。

- **可调度的 Agent**：`codex`、`claude`、`opencode`、`deepseek`（DeepSeek Harness，可执行文件
  `dsh`）、`gemini`、`copilot`、`cursor`（`cursor-agent`）、`qwen`、`droid`、`goose`、`grok`、
  `kimi`。只有应用搜索路径（`PATH`、`/opt/homebrew/bin`、`/usr/local/bin`、`~/.local/bin` 等）
  中确实存在的可执行文件才会被列出。
- **保护机制**：设置中的逐 Agent 启用（白名单）开关（持久化到 `UserDefaults`）、递归深度保护
  （`0…2`，通过 `SEREIN_DISPATCH_DEPTH` 传给子进程）、超时（10–3600 秒，默认 600 秒）、
  实时停止 / 取消，以及最多保留 100 条记录的有限历史，已结束的任务还会在控制台多停留 12 秒。
- **父子环境注入**：被派发的子进程会继承 `SEREIN_HOOK_PORT`、`SEREIN_TASK_TITLE`、
  `SEREIN_DISPATCH_TASK_ID`、`SEREIN_DISPATCH_DEPTH`、`SEREIN_PARENT_AGENT` 与
  `SEREIN_PARENT_SESSION`，因此它自己的 Hook 事件会直接挂到调用方之下。
- **双入口**，均随应用打包在 `SereinBar.app/Contents/Resources/serein-bar/` 中：
  - **零依赖 stdio MCP 服务端**：`scripts/serein_mcp.py`，提供 `serein_list_agents`、
    `serein_dispatch_agent`、`serein_list_tasks`、`serein_task_status`、`serein_cancel_task`
    五个工具。Antigravity 会通过 `mcp_config.json`（`serein-bar-dispatch`）与
    `skills/serein-dispatch/SKILL.md` 自动完成接线。
  - **独立 CLI 封装**：`scripts/serein_dispatch.py`，由设置中的 **安装 CLI / 更新 CLI** 按钮
    安装为 `~/.local/bin/serein-dispatch`（两个脚本的共享副本位于 `~/.config/serein-bar/`），
    提供 `agents`、`run`、`list`、`status`、`wait`、`cancel` 子命令：

```sh
serein-dispatch agents
serein-dispatch run --agent codex --title "Review diff" --cwd "$(pwd)" --mode readonly --prompt "..."
serein-dispatch run --async --agent claude --title "Write tests" --mode edit --prompt "..." --json
serein-dispatch wait <task-id>
serein-dispatch cancel <task-id>
```

### 转发调度 HTTP API

| 路由 | 方法 | 用途 |
|---|---|---|
| `/dispatch/agents` | `GET` | 列出可调度的 Agent 及其可执行文件路径与启用状态 |
| `/dispatch/run` | `POST` | 启动任务（`agent`、`prompt`，可选 `title`、`cwd`、`mode`、`model`、`timeoutSeconds`、`wait`、`parentAgent`、`parentSessionId`、`parentSessionTitle`、`depth`） |
| `/dispatch/tasks` | `GET` | 列出进行中与最近的任务（`?activeOnly=1` 只返回运行中 / 排队中） |
| `/dispatch/tasks/<id>` | `GET` | 查询单个任务（`?wait=1&timeout=…` 会长轮询直到任务结束） |
| `/dispatch/tasks/<id>/cancel` | `POST` | 停止运行中的任务（先 SIGTERM，1.5 秒后 SIGKILL） |

调度路由只接受本机客户端 —— 任何 `Origin` 请求头或非回环的 `Host` 都会返回 403；未知或未安装的
Agent 返回 404，被禁用的 Agent 返回 403，空提示词、不存在的目录或超出 `0…2` 的深度返回 400。

### 一键 MCP 与 Skill 调度自动导入（10 个目标）

设置中的 **Agent 转发调度** 卡片将 **Agent**、**MCP**、**Skill** 收敛为三条支持鼠标滚轮直接横向滑动的单行胶囊条，
可为最多 **10 个本地检测到的目标**按需逐个切换或批量导入 `serein-bar-dispatch` MCP 服务与
`serein-dispatch/SKILL.md`，并在标题旁显示 `MCP 已接入/已检测` 形式的 `n/m` 徽标：

| # | Agent | MCP 配置 | Skill 路径 |
|---|---|---|---|
| 1 | **Antigravity** | `~/.gemini/config/plugins/serein-bar/mcp_config.json` | 随插件内置（`skills/serein-dispatch/SKILL.md`） |
| 2 | **Claude Code** | `~/.claude.json` | `~/.claude/skills/serein-dispatch/SKILL.md` |
| 3 | **Codex** | `~/.codex/config.toml`（受管理的 `[mcp_servers.serein-bar-dispatch]` 代码块） | `~/.codex/skills/serein-dispatch/SKILL.md` |
| 4 | **OpenCode** | `~/.config/opencode/opencode.json`（`mcp` 键，本地命令数组） | `~/.config/opencode/skills/serein-dispatch/SKILL.md` |
| 5 | **Gemini CLI** | `~/.gemini/settings.json` | `~/.gemini/skills/serein-dispatch/SKILL.md` |
| 6 | **Cursor** | `~/.cursor/mcp.json` | `~/.cursor/skills/serein-dispatch/SKILL.md` |
| 7 | **Windsurf** | `~/.codeium/windsurf/mcp_config.json` | `~/.codeium/windsurf/skills/serein-dispatch/SKILL.md` |
| 8 | **GitHub Copilot CLI** | `~/.copilot/mcp-config.json` | `~/.copilot/skills/serein-dispatch/SKILL.md` |
| 9 | **Qwen Code** | `~/.qwen/settings.json` | `~/.qwen/skills/serein-dispatch/SKILL.md` |
| 10 | **Droid** | `~/.factory/mcp.json` | `~/.factory/skills/serein-dispatch/SKILL.md` |

所有写入都会合并、保持幂等：同级的其他 MCP 服务、其他已有 Skill 与无关的用户设置都会被完整保留。
导入 MCP 时会自动同步对应客户端的 `serein-dispatch` Skill；你也可以在三条滚动胶囊里按需逐个启停 Agent 白名单、
导入或移除 MCP 与 Skill（已接入的 MCP 胶囊支持右键单独更新/移除），或使用 **全部导入 / 全部更新 / 移除全部**。
同一张卡片还提供 **安装 CLI / 更新 CLI** 以及 **复制 MCP 配置**。

### 初次打开交互式引导

首次启动 SereinBar 时会自动弹出 4 步液态玻璃引导窗，内含可点击交互的状态环与父子任务树演示，
并可直接完成 Hook / 插件接入、Agent 转发调度（MCP + Skill + CLI）、桌面通知、开机自启动与自动更新配置。
引导仅首次自动弹出一次，后续可随时从菜单栏右键 **「使用引导…」** 或 **设置 →「使用引导」** 重新打开。

## 可读的任务标题

控制台胶囊、菜单栏提示文字和桌面通知都会显示真实的任务 / 对话标题，而不再是一串 8 位会话 ID。
上报器会按优先级从各 Agent 自己的本地元数据中解析标题：

| Agent | 标题来源 |
|---|---|
| **Antigravity** | `~/.gemini/antigravity/annotations/<conversation-id>.pbtxt`，其次 `conversation_summaries.db`（`title`） |
| **Codex** | `~/.codex/state_*.sqlite`（`threads.name`，其次 `threads.title`），其次 `session_index.jsonl`（`thread_name`） |
| **GitHub Copilot CLI** | `~/.copilot/session-store.db`（`sessions.summary`），其次 `session-state/<id>/workspace.yaml` |
| **Claude Code** | JSONL 会话记录（`custom-title`、`summary`，最后取第一条用户消息） |
| **OpenCode** | 原生 ESM 插件会抓取会话标题并随每个事件上报 |
| **任意 Agent** | Hook 负载中显式的 `sessionTitle` / `session_title` / `taskTitle` / `conversationTitle` / `threadName` / `title`，上报脚本的 `--title`，或环境变量 `SEREIN_TASK_TITLE` |

转发任务使用其 `title`（或提示词第一行）作为子任务标题，且真实的标题会覆盖启发式回退结果。
当 Agent 暂时没有标题时，SereinBar 会回退到**工作区文件夹名称**，只有在任务无标题且文件夹名
存在歧义时才以等宽胶囊显示 8 位会话短 ID。同一 Agent 下的重复标题会用会话 ID 的后 4 位加以区分。
标题按会话缓存（因此在 Hook 过期与完成提示动画之后依然保留），并会被规范化为单行、最长 80 字符。

## 可点击展开的父子代理树

存在活跃或刚刚结束的子代理时，父卡片会显示 `↳ N ▾` 胶囊；点击即可在父卡片下方展开子树：

- 弯曲的分支连线按子任务状态着色（运行中为紫色，等待审批或出错为红色，已完成为绿色）；
- 子胶囊带有自己的品牌图标、标题徽标、动态状态文案、运行中的耗时计时器，以及针对通过 SereinBar
  派发的任务的**停止**按钮；
- 已完成的子任务显示静态的绿色完成圆环 —— 不会旋转。

父子关系会被自动识别：

- 通过转发调度中心派发的任务（`SEREIN_PARENT_AGENT` / `SEREIN_PARENT_SESSION` /
  `SEREIN_DISPATCH_TASK_ID`）；
- 依赖宿主环境变量推断出的跨 Agent 或不同会话子进程（`ANTIGRAVITY_CONVERSATION_ID`、
  `CODEX_THREAD_ID`、`CLAUDE_SESSION_ID`、`OPENCODE_SESSION_ID`）；
- 原生子代理数据库 —— Antigravity 的 `conversation_summaries.db`
  （`parent_conversation_id`、`conversation_parents`）与第 0 步 protobuf 元数据，以及 Codex 的
  `state_*.sqlite`（`thread_spawn_edges`、`attached_thread_parent_id`）；
- Hook 负载中显式的 `parentAgent` / `parentSessionId` 标记。

## 不知道怎么安装配置？直接交给 AI！（可选）

大多数用户并不需要这一步：SereinBar 启动后，打开 **设置 → Hook / 插件导入** 并点击
**全部导入** 即可。只有在无界面 Mac、自定义配置，或导入器未覆盖某个 Agent 时，才需要把下面的
提示词复制给能在这台 Mac 上运行命令的 Antigravity、Codex、Claude Code 或 DeepSeek 等助手。

```text
请在我的 Mac 上安装并启动 SereinBar，并配置我已安装的 AI 代理。

1. 从 GitHub Releases 下载 SereinBar-macos-arm64.zip 和 SHA256SUMS.txt，
   校验后解压并启动 SereinBar.app。若要从源码构建，则运行
   git clone --recursive https://github.com/RainYangty/SereinBar.git，
   在仓库根目录执行 ./Scripts/build_app.sh --open。应用包已内置
   serein-bar 插件与 report_status.py，无需再克隆插件子模块。
2. 优先使用内置导入器：打开 SereinBar → 设置 → Hook / 插件导入，
   它只会列出本地检测到的受支持 Agent；点击「全部导入」，或逐个点击
   「导入 / 更新」。
3. 仅在 Agent 未被检测到或需要无界面 / 自定义配置时：阅读
   Plugins/serein-bar/README.md，将 Plugins/serein-bar/scripts/report_status.py
   安装到 ~/.config/serein-bar/report_status.py（权限 755），再把该 Agent 的
   Hook 配置合并进去（例如 ~/.claude/settings.json、~/.codex/hooks.json、
   ~/.gemini/config/plugins/serein-bar/）。修改前先备份，保留现有设置和
   其他工具的 Hook，避免重复注册，遇到冲突先询问我。
4. 提醒我交互式运行一次 codex，检查并批准新 Hook 的信任请求。
5. 访问 http://127.0.0.1:47321/health，确认 ok 为 true 且 service 为
   SereinBar。报告验证结果、改动文件和仍需我操作的步骤。
```

## 克隆仓库（仅源码构建需要）

从 Releases 下载的 `SereinBar.app` 已内置插件 —— 使用一键导入不需要克隆任何内容。
若要从源码构建，代理上报器位于 `Plugins/serein-bar` 子模块中：

```bash
git clone --recursive https://github.com/RainYangty/SereinBar.git
# 或者，在已有的检出目录中：
git submodule update --init --recursive
```

## 构建与运行

GitHub Actions（`.github/workflows/ci-release.yml`）现在改为**标签驱动**：不再在每次推送到 `main` 时构建，只有在推送版本标签（如 `v0.2.0`），或通过 `workflow_dispatch` 手动指定版本标签时才会运行。每次运行会先执行测试，再构建 `SereinBar-macos-arm64.zip` 与 `SHA256SUMS.txt`，并为该标签发布 GitHub Release。Apple 芯片用户可从 [Releases](https://github.com/RainYangty/SereinBar/releases) 下载，或直接使用[内置自动更新](#内置自动更新)。

环境要求：macOS 14+，Xcode 命令行工具（Swift 5.10+）。

```bash
./Scripts/build_app.sh --open                  # release 构建 + ad-hoc 签名的 build/SereinBar.app
./Scripts/build_app.sh --version 0.2.0 --open  # 指定版本号（也可用 SEREIN_VERSION=0.2.0）
swift test                                     # 单元测试
```

`build_app.sh` 会执行 `swift build -c release`，组装 `build/SereinBar.app`
（`LSUIElement = true`，bundle id 为 `com.serein.bar`），将运行时 `serein-bar` 插件打包到
`Contents/Resources/serein-bar/`，对其进行 ad-hoc 签名，并可选地自动打开它。
`CFBundleShortVersionString` 取自 `--version`（或环境变量 `SEREIN_VERSION`），
未指定时回退到最近的 git 标签，再没有则为 `0.1.0`。
应用只存在于菜单栏中，可通过右键状态栏图标的菜单退出。

开发调试时：

```bash
swift build
swift run SereinBar        # 不生成 .app 包，通知功能关闭
swift test
```

## 内置自动更新

SereinBar 可从 `RainYangty/SereinBar` 的 [GitHub Releases](https://github.com/RainYangty/SereinBar/releases) 自动更新：

- **后台检查**：开启「设置 → 软件更新 → 自动检查更新」（默认开启）后，SereinBar 约每 6 小时静默检查一次新的正式版本。草稿、预发布版本以及带 `-rc` / `-beta` 的标签都会被忽略，后台检查失败也不会向用户显示错误。
- **手动检查**：点击设置中的「**检查更新**」可立即检查，并显示已是最新版本或错误信息；旁边的箭头按钮可打开 GitHub 发布页。发现新版本时，控制台也会显示带一键安装按钮的横幅。
- **校验下载**：更新程序会下载 `SereinBar-macos-arm64.zip`，按同一 Release 的 `SHA256SUMS.txt` 校验 SHA-256，解压后再执行代码签名验证（`codesign --verify --deep --strict`）。
- **一键安装并重启**：当 SereinBar 运行在可写的 `.app` 位置时，会就地替换应用包并自动重启；否则会在访达中显示已验证的应用，方便你拖入「应用程序」。

## 工作原理

```
Sources/SereinBar/
├── App/
│   ├── AppState.swift          @MainActor ObservableObject：事件接线、合并、转发状态、通知
│   └── SereinBarApp.swift @main NSApplication (.accessory) + AppDelegate
├── Models/
│   ├── AgentModels.swift       AgentKind（30 个代理类别 + 别名）、AgentRunState、AgentStatusItem、HookEventPayload、DashboardSnapshot
│   ├── ActiveSlotAllocator.swift、CompletionFlashTracker.swift、LivelyStatusCopy.swift
├── Protocols/
│   └── CollectorProtocols.swift  采集器 / 服务端 / 合并器协议 + 快照 DTO
├── Collectors/
│   ├── HookServer.swift        供代理 Hook、任务标题与 /dispatch 路由使用的回环 HTTP 服务端（默认 127.0.0.1:47321）
│   ├── StatusMerger.swift      将 Hook 事件与转发任务合并为 DashboardSnapshot（父子树）
│   ├── HookInstaller.swift     本地 Agent 检测 + 一键 Hook / 插件导入器（11 个目标）与 MCP 调度导入器
│   │                           （10 个目标）+ CLI 安装器 + 可复制片段
│   └── ProcessProbe.swift      旧版进程探测逻辑，实时模式下不使用（仅测试使用）
├── Dispatch/
│   └── AgentDispatcher.swift   本地 Agent 转发调度中心：CLI 目录、逐 Agent 启用列表、深度保护、
│                               超时、取消、实时输出尾部、父子环境注入
├── UI/
│   ├── MenuBarController.swift   NSStatusItem 实时环形指示器、弹出式控制台、右键菜单、初次引导入口
│   ├── DashboardView.swift       代理控制台、子代理树 + 可折叠的设置 / 导入 / 更新卡片
│   ├── OnboardingView.swift      4 步液态玻璃初次打开交互演示与一站式配置引导窗
│   └── VisualEffects.swift       玻璃特效、品牌图标、格式化工具
└── Updates/
    └── ReleaseUpdater.swift      GitHub Releases 更新程序：语义化版本、SHA-256 与代码签名校验
Tests/SereinBarTests/       针对 Hook、标题、合并器、转发调度、安装器、MCP 导入、更新器、UI 辅助功能的单元测试
Scripts/build_app.sh             release 构建 + ad-hoc 签名的 .app 包（将 serein-bar 打包进 Resources）
Plugins/serein-bar/        Hook 上报器 + 调度 MCP 服务端 / CLI 子模块，随 SereinBar.app 打包
```

1. `HookServer` 会保留活跃 Hook 记录 600 秒、错误记录 60 秒、idle/completed 事件 15 秒。`Stop` 会立刻替换掉对应的活跃记录；任务标题按会话缓存，因此在过期与完成提示之后仍然保留。
2. `StatusMerger` 会把子代理（Hook 子代理、转发任务与原生子代理会话）归并到父代理之下，并让父代理保持 delegating 直到所有子代理结束；审批状态具有最高优先级。父会话 ID 能在 Hook 过期或存在并发会话时让同一个父代理保持在同一个槽位上。
3. SereinBar 完全事件驱动：本地 Hook 事件和转发状态变化会立即刷新面板。只为最近一次 Hook 到期、完成提示结束或派发结果展示满 12 秒安排单个定时器；空闲时既不轮询也没有任何常驻定时器。
4. `AppState` 发布 `DashboardSnapshot`，环形指示器与控制台随之响应式更新；当以 `.app` 包的形式运行时，进入 `waitingApproval` / `error` 状态的转换会发送一条 UserNotification（标题中带有任务名）。
5. `HookInstaller` 检测本地已安装的 Agent（配置目录、`PATH` 中的命令行工具、`/Applications`），为 11 个受支持目标合并、更新或移除 SereinBar 管理的 Hook，并为 10 个受支持的 MCP 目标写入 `serein-bar-dispatch` 条目；它直接从 `Contents/Resources/serein-bar/` 读取内置插件。
6. `AgentDispatcher` 通过 `/dispatch/*` 路由唤起本机已安装的 Agent CLI，执行启用状态、递归深度与超时约束，支持取消正在运行的进程，并导出父级上下文让子任务挂在调用方之下。

`AppState` 通过初始化器接收其协作对象，以便测试注入 mock。
`notificationsEnabled` 与环形指示器的扇区配色会持久化保存在 `UserDefaults.standard` 中。

## 手动安装（可选 / 无界面）

常规安装请直接使用上方的内置导入器 —— 它覆盖全部 11 个目标，并让 SereinBar 的条目保持同步。
以下步骤仅适用于独立、无界面或自定义环境，或导入器未检测到的 Agent。上报器位于
`Plugins/serein-bar` 子模块中，各代理的详细说明见
[`Plugins/serein-bar/README.zh-CN.md`](Plugins/serein-bar/README.zh-CN.md)。简要步骤如下：

```sh
mkdir -p ~/.config/serein-bar
install -m 755 Plugins/serein-bar/scripts/report_status.py ~/.config/serein-bar/report_status.py
```

- **Antigravity**：把子模块复制到 `~/.gemini/config/plugins/serein-bar`，其中的 `hooks.json` 会自动运行随附的脚本。
- **Codex**：把 Codex 片段合并进 `~/.codex/hooks.json`，然后完成一次 Hook 信任确认（见下文）。
- **Claude Code**：把 Claude Code 片段合并进 `~/.claude/settings.json`。
- **Gemini CLI / Cursor / Windsurf / GitHub Copilot CLI / Cline / Qwen Code / Droid**：把对应 Hook 合并进上方列出的目标路径（或直接交给内置导入器）；**OpenCode** 只需 `~/.config/opencode/plugins/serein-bar.js`。
- **DeepSeek（`dsh`）**：在你的 `dsh` Hook 配置中注册同样的命令，并加上 `--agent deepseekHarness`。
- **转发调度（无界面环境）**：把 `Plugins/serein-bar/scripts/serein_dispatch.py` 与 `serein_mcp.py` 复制到 `~/.config/serein-bar/`（权限 `755`），再把 MCP 客户端指向 `~/.config/serein-bar/serein_mcp.py`；设置卡片也会自动安装 `~/.local/bin/serein-dispatch` 封装脚本。

### Codex Hook 信任机制

Codex CLI `0.177+` 将 `hooks` 作为 `stable` 功能提供，并移除了 `plugin_hooks`，因此
SereinBar 的 Hook 是注册在 `~/.codex/hooks.json` 中的（不再打包为 Codex 插件）。
新添加的 Hook 需要**一次性信任批准**：先交互式运行一次 `codex` 并接受 Hook 信任提示，
之后 Codex 会把 `trusted_hash` 写入 `~/.codex/config.toml` 的 `[hooks.state]` 下。自那以后，
无论交互式 `codex` 还是非交互式 `codex exec` 都会自动运行这些 Hook，无需额外参数。
若要在交互式信任之前就以自动化方式运行 `codex exec`，请显式传入 `--dangerously-bypass-hook-trust`。

### Antigravity 等待审批监听器

Antigravity 的原生 Hook 没有单独的 `PermissionRequest` 事件，因此
`Plugins/serein-bar/scripts/report_status.py` 会在 `PreToolUse` 期间派生出
一个轻量、脱离父进程、只读的监听器。它每 `0.25 s` 轮询一次当前会话的 SQLite 数据库
（`steps.status == 9`），并在 `PostToolUse` / `Stop` 时立刻取消，从而通过 HTTP 上报
`waitingApproval`。因此 macOS 端的 `SereinBar` 应用本身始终保持纯事件驱动接收方定位，不做任何后台轮询。

应用的 **设置 → Hook / 插件导入** 卡片可一键导入全部 11 个目标，并在 *手动复制 / 测试命令*
中提供可复制的 Claude Code / Codex 片段与测试用 `curl` 命令。
对于其他任意代理，只需按
`--agent NAME --event EVENT [--session-id ID]` 的方式调用该脚本即可。

### Hook 服务端 API

服务端只监听 `127.0.0.1:47321`，提供 `/health`、`/event` 以及
[转发调度 HTTP API](#转发调度-http-api) 中列出的 `/dispatch/*` 路由。

```bash
curl -s http://127.0.0.1:47321/health
# {"ok":true,"service":"SereinBar"}

curl -s -X POST http://127.0.0.1:47321/event \
  -H 'Content-Type: application/json' \
  -d '{"agent":"claudeCode","state":"waitingApproval","toolName":"Bash","detail":"Test event"}'
```

请求体字段：`agent`（可用别名：`claude`/`cc`、`codex`、`antigravity`/`agy`、`opencode`/`oc`、
`vscode`/`code`、`deepseek`/`dsh`、`gemini`/`geminicli`、`cursor`/`cursor-agent`、
`windsurf`、`copilot`/`githubcopilot`、`cline`、`qwen`/`qwencode`、`droid`/`factory`、
`zed`、`kimi`/`kimicode`、`minimax`/`minimaxcode`、`devin`、`goose`、`pi`、`crush`、
`openclaw`、`grok`、`mistral`/`vibe`、`jetbrains`/`air`、`qoder`、`codebuddy`、
`hermes`、`rex`、`magpie`）、`state`（`waitingApproval`、`delegating`、`toolCalling`、
`running`、`error`、`idle`；诸如 `permission_prompt`、`preToolUse`、`agentStop`、
`errorOccurred`、`sessionEnd`、`start`、`stop` 等 Hook 变体名称会被自动映射）、
可选的 `projectPath`、`toolName`、`detail`、`sessionId`、`timestamp`、任务标题字段
（`sessionTitle` / `session_title` / `taskTitle` / `conversationTitle` / `threadName` /
`title`，以及 `sessionTitleFallback`），以及委派标记 `parentAgent` /
`parentSessionId` / `parentSessionTitle`。未知路由返回 404，格式错误的请求体返回 400。

### 父级标记委派

为子进程的**整个生命周期**（包括 `Stop` 事件）设置 `SEREIN_PARENT_AGENT`（以及可选的
`SEREIN_PARENT_SESSION`）：

```sh
SEREIN_PARENT_AGENT=antigravity SEREIN_PARENT_SESSION="$conversation_id" codex exec "Review the changes"
```

这样子进程会被上报为父代理的子代理，而不会占用独立槽位。从宿主代理 shell 启动的子进程还会
通过宿主环境变量（`ANTIGRAVITY_CONVERSATION_ID`、`CODEX_THREAD_ID`、`CLAUDE_SESSION_ID`、
`OPENCODE_SESSION_ID`）以及各 Agent 的原生子代理数据库（Antigravity 的
`conversation_summaries.db` / 第 0 步 protobuf 元数据，Codex 的 `state_*.sqlite`）被自动关联，
因此 `↳ N ▾` 子树无需手动打标即可成形。

## 多智能体协作分工

本项目由多个 AI 模型协同设计与开发完成：

- **Gemini Neon**：负责整体架构设计、任务拆解、问题排查与最终验收
- **ChatGPT 6.3（`gpt-6.3-astra`）**：负责 Swift / SwiftUI 客户端、Python 插件核心实现与单元测试
- **DeepSeek V4.1 Flash**：负责工作区整理、双语文档编写与 README 维护

## 开源协议与第三方图标版权声明

- **项目源码**：采用 **GNU Affero General Public License v3.0 or later（`AGPL-3.0-or-later`）** 开源，详见 [LICENSE](LICENSE)。
- **第三方品牌图标与商标**：**明确不受 AGPL-3.0-or-later 协议涵盖与授权。** 本项目中展示或引用的各第三方品牌标识、矢量图标及商标（包括但不限于 Google / Gemini / Antigravity、OpenAI / Codex、Anthropic / Claude、DeepSeek、OpenCode、VS Code、Magpie、Rex 及 Apple SF Symbols）均已有各自明确的版权与商标归属，仍归其各自权利方独有，仅用于状态识别与兼容展示，不代表本项目与上述任何机构存在官方关联或背书。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
