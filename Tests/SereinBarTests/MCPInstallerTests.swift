import XCTest
@testable import SereinBar

final class MCPInstallerTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let manager = FileManager.default
    private let server = "serein-bar-dispatch"

    override func setUpWithError() throws {
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try manager.removeItem(at: home)
    }

    private func status(_ target: MCPDispatchTarget) -> MCPTargetStatus {
        status(target, in: home)
    }

    private func status(_ target: MCPDispatchTarget, in homeDirectory: URL) -> MCPTargetStatus {
        HookInstaller.mcpStatus(for: target, homeDirectory: homeDirectory, applicationsDirectory: homeDirectory,
                                executableSearchPaths: [])
    }

    private func seed(_ path: String, _ text: String, in directory: URL? = nil) throws -> URL {
        let url = (directory ?? home).appendingPathComponent(path)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testJSONTargetsPreserveSettingsAndSiblingServers() throws {
        let paths: [MCPDispatchTarget: String] = [
            .claudeCode: ".claude.json", .opencode: ".config/opencode/opencode.json",
            .geminiCLI: ".gemini/settings.json", .cursor: ".cursor/mcp.json",
            .windsurf: ".codeium/windsurf/mcp_config.json", .copilot: ".copilot/mcp-config.json",
            .qwenCode: ".qwen/settings.json", .droid: ".factory/mcp.json"
        ]
        let python = HookInstaller.resolvedPythonPath(executableSearchPaths: [])
        let script = home.appendingPathComponent(".config/serein-bar/serein_mcp.py").path
        for (target, path) in paths {
            let key = target == .opencode ? "mcp" : "mcpServers"
            let url = try seed(path, """
            {"theme":"dark","hooks":{"Start":[]},"hooksConfig":{"enabled":true},"\(key)":{"other":{"command":"keep"}}}
            """)
            let original = try json(url)
            XCTAssertFalse(status(target).installed)
            for port: UInt16 in [47321, 49001, 49001, 47321] {
                try HookInstaller.installMCP(target: target, port: port, homeDirectory: home, executableSearchPaths: [])
                XCTAssertTrue(status(target).installed, target.displayName)
                let args = [script] + (port == 47321 ? [] : ["--port", String(port)])
                var expected: [String: Any] = ["command": python, "args": args]
                switch target {
                case .claudeCode, .droid: expected["type"] = "stdio"
                case .copilot:
                    expected["type"] = "local"
                    expected["tools"] = ["*"]
                case .opencode: expected = ["type": "local", "command": [python] + args, "enabled": true]
                default: break
                }
                var root = try json(url)
                var servers = try XCTUnwrap(root[key] as? [String: Any])
                XCTAssertEqual(servers.removeValue(forKey: server) as? NSDictionary, expected as NSDictionary)
                root[key] = servers
                XCTAssertEqual(root as NSDictionary, original as NSDictionary)
            }
            try HookInstaller.uninstallMCP(target: target, homeDirectory: home)
            XCTAssertFalse(status(target).installed)
            XCTAssertEqual(try json(url) as NSDictionary, original as NSDictionary)
        }
        for file in [script, HookInstaller.sharedDispatchScriptURL(homeDirectory: home).path] {
            XCTAssertEqual(try manager.attributesOfItem(atPath: file)[.posixPermissions] as? Int, 0o755)
        }
    }

    func testCodexReplacesQuotedAndNestedTablesOnly() throws {
        let before = """
        # preserve these settings
        [features]
        hooks = true
        [model_providers.example]
        name = "Example"
        """
        let after = """
        [mcp_servers.other]
        command = "other"
        [hooks.state.example]
        trusted = true
        """
        let url = try seed(".codex/config.toml", """
        \(before)
        [mcp_servers."serein-bar-dispatch"]
        command = "obsolete"
        [mcp_servers.serein-bar-dispatch.env]
        OLD = "obsolete"
        \(after)
        [mcp_servers.serein-bar-dispatch]
        command = "obsolete"
        """)
        XCTAssertFalse(status(.codex).installed)
        var previous = ""
        for port: UInt16 in [47321, 49001, 49001] {
            try HookInstaller.installMCP(target: .codex, port: port, homeDirectory: home)
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(status(.codex).installed)
            XCTAssertTrue(text.contains(before))
            XCTAssertTrue(text.contains(after))
            XCTAssertFalse(text.contains("obsolete"))
            XCTAssertEqual(text.components(separatedBy: "[mcp_servers.serein-bar-dispatch]").count, 2)
            XCTAssertEqual(text.contains("--port"), port != 47321)
            if previous.contains("49001") { XCTAssertEqual(text, previous) }
            previous = text
        }
        XCTAssertTrue(previous.contains("49001"))
        try HookInstaller.uninstallMCP(target: .codex, homeDirectory: home)
        XCTAssertFalse(status(.codex).installed)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), before + "\n" + after + "\n")
    }

    func testAntigravityKeepsPluginWhenRemoved() throws {
        let plugin = home.appendingPathComponent(".gemini/config/plugins/serein-bar")
        let url = plugin.appendingPathComponent("mcp_config.json")
        XCTAssertFalse(status(.antigravity).installed)
        for port: UInt16 in [47321, 49001, 49001, 47321] {
            try HookInstaller.installMCP(target: .antigravity, port: port, homeDirectory: home)
            XCTAssertTrue(status(.antigravity).installed)
            let servers = try XCTUnwrap(try json(url)["mcpServers"] as? [String: [String: Any]])
            let args = try XCTUnwrap(servers[server]?["args"] as? [String])
            XCTAssertEqual(Array(args.dropFirst()), port == 47321 ? [] : ["--port", String(port)])
        }
        try HookInstaller.uninstallMCP(target: .antigravity, homeDirectory: home)
        XCTAssertFalse(status(.antigravity).installed)
        XCTAssertFalse(manager.fileExists(atPath: url.path))
        for path in ["plugin.json", "hooks.json", "assets/logo.svg", "scripts/report_status.py",
                     "skills/serein-dispatch/SKILL.md", "scripts/serein_dispatch.py", "scripts/serein_mcp.py"] {
            let file = plugin.appendingPathComponent(path)
            XCTAssertTrue(manager.fileExists(atPath: file.path), path)
            if path.hasSuffix(".py") { XCTAssertTrue(manager.isExecutableFile(atPath: file.path)) }
        }
    }

    func testBulkImportOnlyDetectedTargets() throws {
        try manager.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        try manager.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        XCTAssertEqual(HookInstaller.detectedMCPTargets(homeDirectory: home, applicationsDirectory: home,
                                                        executableSearchPaths: []), [.codex, .cursor])
        try HookInstaller.installAllMCP(homeDirectory: home, applicationsDirectory: home, executableSearchPaths: [])
        XCTAssertEqual(MCPDispatchTarget.allCases.filter { status($0).installed }, [.codex, .cursor])
        XCTAssertEqual(MCPDispatchTarget.allCases.filter { status($0).skillInstalled }, [.codex, .cursor])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: home.path).sorted(), [".codex", ".config", ".cursor"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: home.appendingPathComponent(".config").path), ["serein-bar"])
    }

    func testInstallMCPSyncsSkillForEveryTargetAndUninstallPreservesSiblings() throws {
        let plugin = try XCTUnwrap(HookInstaller.defaultPluginSourceDirectory())
        let expectedSkill = try Data(contentsOf: plugin.appendingPathComponent("skills/serein-dispatch/SKILL.md"))
        let configDirectories: [MCPDispatchTarget: String] = [
            .antigravity: ".gemini/config", .claudeCode: ".claude", .codex: ".codex",
            .opencode: ".config/opencode", .geminiCLI: ".gemini", .cursor: ".cursor",
            .windsurf: ".codeium/windsurf", .copilot: ".copilot", .qwenCode: ".qwen", .droid: ".factory"
        ]

        for target in MCPDispatchTarget.allCases {
            let targetHome = home.appendingPathComponent(target.rawValue)
            let config = try XCTUnwrap(configDirectories[target])
            XCTAssertEqual(target.skillRelativePath, "\(config)/skills/serein-dispatch/SKILL.md")
            let standaloneSkill = targetHome.appendingPathComponent(target.skillRelativePath)
            let skillDirectory = standaloneSkill.deletingLastPathComponent()
            let sibling = try seed("\(config)/skills/other/SKILL.md", "keep-sibling", in: targetHome)

            XCTAssertFalse(status(target, in: targetHome).skillInstalled, target.displayName)
            XCTAssertEqual(status(target, in: targetHome).skillPath, standaloneSkill.path)

            try HookInstaller.installMCP(target: target, homeDirectory: targetHome, executableSearchPaths: [])
            let installed = status(target, in: targetHome)
            XCTAssertTrue(installed.installed, target.displayName)
            XCTAssertTrue(installed.skillInstalled, target.displayName)

            if target == .antigravity {
                let pluginSkill = targetHome.appendingPathComponent(
                    ".gemini/config/plugins/serein-bar/skills/serein-dispatch/SKILL.md")
                XCTAssertEqual(installed.skillPath, pluginSkill.path)
                XCTAssertEqual(try Data(contentsOf: pluginSkill), expectedSkill)
                XCTAssertFalse(manager.fileExists(atPath: standaloneSkill.path),
                               "Antigravity should avoid duplicate standalone skill entries")
                try HookInstaller.uninstallMCP(target: target, homeDirectory: targetHome)
                XCTAssertFalse(status(target, in: targetHome).installed)
                XCTAssertTrue(manager.fileExists(atPath: pluginSkill.path))
                XCTAssertTrue(status(target, in: targetHome).skillInstalled)
            } else {
                XCTAssertEqual(installed.skillPath, standaloneSkill.path)
                XCTAssertEqual(try Data(contentsOf: standaloneSkill), expectedSkill)
                try HookInstaller.uninstallMCP(target: target, homeDirectory: targetHome)
                let removed = status(target, in: targetHome)
                XCTAssertFalse(removed.installed, target.displayName)
                XCTAssertFalse(removed.skillInstalled, target.displayName)
                XCTAssertFalse(manager.fileExists(atPath: skillDirectory.path), target.displayName)
            }
            XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep-sibling", target.displayName)
        }
    }

    func testInstallAllSkillsOnlyTouchesDetectedTargetsAndUninstallKeepsSiblings() throws {
        let base = home.appendingPathComponent("skills-bulk")
        try manager.createDirectory(at: base.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try manager.createDirectory(at: base.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let sibling = try seed(".claude/skills/other/SKILL.md", "keep-sibling", in: base)
        let untouched = try seed(".gemini/skills/serein-dispatch/SKILL.md", "preexisting", in: base)

        XCTAssertEqual(HookInstaller.detectedMCPTargets(homeDirectory: base, applicationsDirectory: base,
                                                        executableSearchPaths: []), [.claudeCode, .cursor])
        XCTAssertTrue(status(.geminiCLI, in: base).skillInstalled)
        XCTAssertFalse(status(.geminiCLI, in: base).detected)

        try HookInstaller.installAllSkills(homeDirectory: base, applicationsDirectory: base,
                                           executableSearchPaths: [])
        let plugin = try XCTUnwrap(HookInstaller.defaultPluginSourceDirectory())
        let expectedSkill = try Data(contentsOf: plugin.appendingPathComponent("skills/serein-dispatch/SKILL.md"))
        for target in [MCPDispatchTarget.claudeCode, .cursor] {
            let status = status(target, in: base)
            XCTAssertTrue(status.detected, target.displayName)
            XCTAssertTrue(status.skillInstalled, target.displayName)
            XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(target.skillRelativePath)), expectedSkill)
        }
        for target in [MCPDispatchTarget.codex, .droid] {
            XCTAssertFalse(status(target, in: base).skillInstalled, target.displayName)
            XCTAssertFalse(manager.fileExists(atPath: base.appendingPathComponent(target.skillRelativePath).path))
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: base.path).sorted(), [".claude", ".cursor", ".gemini"])
        XCTAssertEqual(try String(contentsOf: untouched, encoding: .utf8), "preexisting")

        try HookInstaller.uninstallAllSkills(homeDirectory: base, applicationsDirectory: base,
                                             executableSearchPaths: [])
        for target in [MCPDispatchTarget.claudeCode, .cursor] {
            XCTAssertFalse(status(target, in: base).skillInstalled, target.displayName)
            XCTAssertFalse(manager.fileExists(
                atPath: base.appendingPathComponent(target.skillRelativePath).path), target.displayName)
        }
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep-sibling")
        XCTAssertEqual(try String(contentsOf: untouched, encoding: .utf8), "preexisting")
        XCTAssertTrue(status(.geminiCLI, in: base).skillInstalled)
    }

    func testAntigravityBulkSkillUpdateAndRemovalRespectPlugin() throws {
        let source = home.appendingPathComponent("source")
        let relative = "skills/serein-dispatch/SKILL.md"
        let sourceFile = try seed(relative, "v1", in: source)
        let standalone = home.appendingPathComponent(".gemini/config/" + relative)
        let plugin = home.appendingPathComponent(".gemini/config/plugins/serein-bar")
        let bundled = plugin.appendingPathComponent(relative)
        try manager.createDirectory(at: home.appendingPathComponent(".antigravity"), withIntermediateDirectories: true)
        try HookInstaller.installAllSkills(homeDirectory: home, applicationsDirectory: home,
                                           executableSearchPaths: [], pluginSourceDirectory: source)
        XCTAssertEqual(status(.antigravity).skillPath, standalone.path)
        XCTAssertTrue(status(.antigravity).skillInstalled)
        XCTAssertFalse(manager.fileExists(atPath: plugin.path))

        let manifest = try seed("plugin.json", "keep", in: plugin)
        XCTAssertEqual(status(.antigravity).skillPath, standalone.path)
        for version in ["v2", "v3"] {
            try Data(version.utf8).write(to: sourceFile)
            try HookInstaller.installAllSkills(homeDirectory: home, applicationsDirectory: home,
                                               executableSearchPaths: [], pluginSourceDirectory: source)
            XCTAssertEqual(status(.antigravity).skillPath, bundled.path)
            XCTAssertEqual(try String(contentsOf: bundled, encoding: .utf8), version)
            XCTAssertEqual(try String(contentsOf: standalone, encoding: .utf8), "v1")
        }
        try HookInstaller.uninstallAllSkills(homeDirectory: home, applicationsDirectory: home,
                                            executableSearchPaths: [])
        XCTAssertFalse(manager.fileExists(atPath: standalone.deletingLastPathComponent().path))
        XCTAssertEqual(try String(contentsOf: bundled, encoding: .utf8), "v3")
        XCTAssertEqual(try String(contentsOf: manifest, encoding: .utf8), "keep")
        XCTAssertTrue(status(.antigravity).skillInstalled)
        XCTAssertEqual(status(.antigravity).skillPath, bundled.path)
    }

    func testMissingSkillSourceAndMCPRemovalWithoutConfig() throws {
        let skill = try seed(".codex/skills/serein-dispatch/SKILL.md", "old")
        let sibling = try seed(".codex/skills/other/SKILL.md", "keep")
        XCTAssertThrowsError(try HookInstaller.installSkill(target: .codex, homeDirectory: home,
                                                            pluginSourceDirectory: home)) { error in
            XCTAssertEqual(error as? HookInstallerError, .pluginSourceNotFound)
        }
        XCTAssertEqual(try String(contentsOf: skill, encoding: .utf8), "old")
        try HookInstaller.uninstallMCP(target: .codex, homeDirectory: home)
        try HookInstaller.uninstallMCP(target: .codex, homeDirectory: home)
        XCTAssertFalse(manager.fileExists(atPath: skill.deletingLastPathComponent().path))
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep")
    }

    func testInstallMCPWithInvalidJSONLeavesConfigAndSkillUntouched() throws {
        let base = home.appendingPathComponent("invalid-skills")
        let config = try seed(".claude.json", #"{"mcpServers":[]}"#, in: base)
        let originalConfig = try Data(contentsOf: config)
        let existingSkill = try seed(".claude/skills/serein-dispatch/SKILL.md", "old-skill", in: base)
        let sibling = try seed(".claude/skills/other/SKILL.md", "keep-sibling", in: base)
        let cursorConfig = try seed(".cursor/mcp.json", "{", in: base)
        let originalCursorConfig = try Data(contentsOf: cursorConfig)

        XCTAssertThrowsError(try HookInstaller.installMCP(target: .claudeCode, homeDirectory: base,
                                                          executableSearchPaths: [])) { error in
            guard case HookInstallerError.invalidJSON = error else {
                return XCTFail("Expected invalidJSON, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: config), originalConfig)
        XCTAssertEqual(try String(contentsOf: existingSkill, encoding: .utf8), "old-skill")
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep-sibling")

        XCTAssertThrowsError(try HookInstaller.installMCP(target: .cursor, homeDirectory: base,
                                                          executableSearchPaths: [])) { error in
            guard case HookInstallerError.invalidJSON = error else {
                return XCTFail("Expected invalidJSON, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: cursorConfig), originalCursorConfig)
        XCTAssertFalse(manager.fileExists(
            atPath: base.appendingPathComponent(".cursor/skills/serein-dispatch").path))
    }

    @MainActor
    func testAppStateToggleMCPOnlyChangesSelectedClient() throws {
        _ = try seed(".codex/config.toml", "# keep")
        try HookInstaller.installMCP(target: .cursor, homeDirectory: home, executableSearchPaths: [])
        let cursorConfig = home.appendingPathComponent(".cursor/mcp.json")
        let original = try Data(contentsOf: cursorConfig)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertEqual(state.detectedMCPTargets, [.codex, .cursor])

        state.toggleMCP(for: .codex)
        XCTAssertEqual(state.mcpStatuses[.codex]?.installed, true)
        XCTAssertTrue(status(.codex).skillInstalled)
        XCTAssertEqual(state.dispatchActionMessage, "已导入 Codex MCP 与 Skill，重启会话后生效")
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertEqual(try Data(contentsOf: cursorConfig), original)

        state.toggleMCP(for: .codex)
        XCTAssertEqual(state.mcpStatuses[.codex]?.installed, false)
        XCTAssertFalse(status(.codex).skillInstalled)
        XCTAssertEqual(state.dispatchActionMessage, "已移除 Codex MCP 调度配置")
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertEqual(try Data(contentsOf: cursorConfig), original)
        XCTAssertTrue(status(.cursor).skillInstalled)
    }

    @MainActor
    func testAppStateUninstallAllMCPOnlyRemovesDetectedInstallations() throws {
        for target in [MCPDispatchTarget.codex, .cursor] {
            try HookInstaller.installMCP(target: target, homeDirectory: home, executableSearchPaths: [])
        }
        let skill = try seed(MCPDispatchTarget.copilot.skillRelativePath, "keep-skill")
        let undetected = try seed(".claude.json", #"{"mcpServers":{"serein-bar-dispatch":{"args":["serein_mcp.py"]}}}"#)
        let original = try Data(contentsOf: undetected)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertEqual(state.detectedMCPTargets, [.codex, .cursor, .copilot])
        XCTAssertEqual(state.mcpStatuses[.claudeCode]?.installed, true)

        state.uninstallAllMCP()
        XCTAssertEqual(state.dispatchActionMessage, "已移除已检测 Agent 的 MCP 调度配置")
        XCTAssertFalse(state.dispatchActionIsError)
        for target in [MCPDispatchTarget.codex, .cursor] {
            XCTAssertEqual(state.mcpStatuses[target]?.installed, false)
            XCTAssertFalse(status(target).skillInstalled)
        }
        XCTAssertEqual(try String(contentsOf: skill, encoding: .utf8), "keep-skill")
        XCTAssertEqual(try Data(contentsOf: undetected), original)
    }

    @MainActor
    func testAppStateUninstallAllMCPWithoutDetectedAgents() {
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertTrue(state.detectedMCPTargets.isEmpty)
        state.uninstallAllMCP()
        XCTAssertTrue(state.dispatchActionIsError)
        XCTAssertEqual(state.dispatchActionMessage, "未检测到可移除 MCP 调度的本地 Agent")
    }

    @MainActor
    func testAppStateSkillActionsOnlyChangeSelectedClient() throws {
        let config = try seed(".codex/config.toml", "# keep")
        let cursorSkill = try seed(MCPDispatchTarget.cursor.skillRelativePath, "keep-cursor")
        let codexSkill = home.appendingPathComponent(MCPDispatchTarget.codex.skillRelativePath)
        let sibling = try seed(".codex/skills/other/SKILL.md", "keep-sibling")
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertEqual(state.detectedMCPTargets, [.codex, .cursor])

        state.installSkill(for: .codex)
        let source = try XCTUnwrap(HookInstaller.defaultPluginSourceDirectory())
        XCTAssertEqual(try Data(contentsOf: codexSkill),
                       try Data(contentsOf: source.appendingPathComponent("skills/serein-dispatch/SKILL.md")))
        XCTAssertEqual(state.mcpStatuses[.codex]?.skillInstalled, true)
        XCTAssertEqual(state.dispatchActionMessage, "已导入 Codex 调度 Skill")
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertEqual(try String(contentsOf: cursorSkill, encoding: .utf8), "keep-cursor")

        state.uninstallSkill(for: .codex)
        XCTAssertFalse(manager.fileExists(atPath: codexSkill.deletingLastPathComponent().path))
        XCTAssertEqual(state.mcpStatuses[.codex]?.skillInstalled, false)
        XCTAssertEqual(state.mcpStatuses[.cursor]?.skillInstalled, true)
        XCTAssertTrue(state.hasRemovableSkills)
        XCTAssertEqual(state.dispatchActionMessage, "已移除 Codex 调度 Skill")
        XCTAssertFalse(state.dispatchActionIsError)

        state.toggleSkill(for: .codex)
        XCTAssertTrue(manager.fileExists(atPath: codexSkill.path))
        XCTAssertEqual(state.mcpStatuses[.codex]?.skillInstalled, true)
        XCTAssertEqual(state.dispatchActionMessage, "已导入 Codex 调度 Skill")
        state.toggleSkill(for: .codex)
        XCTAssertFalse(manager.fileExists(atPath: codexSkill.path))
        XCTAssertEqual(state.mcpStatuses[.codex]?.skillInstalled, false)
        XCTAssertEqual(state.dispatchActionMessage, "已移除 Codex 调度 Skill")
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "# keep")
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep-sibling")
        XCTAssertEqual(try String(contentsOf: cursorSkill, encoding: .utf8), "keep-cursor")
        state.toggleSkill(for: .cursor)
        XCTAssertFalse(state.hasRemovableSkills)
    }

    @MainActor
    func testAppStateAntigravityToggleRemovesStandaloneThenSyncsBundledSkill() throws {
        try manager.createDirectory(at: home.appendingPathComponent(".antigravity"), withIntermediateDirectories: true)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        state.installMCP(for: .antigravity)
        let bundled = home.appendingPathComponent(".gemini/config/plugins/serein-bar/skills/serein-dispatch/SKILL.md")
        let expected = try Data(contentsOf: bundled)
        try Data("outdated".utf8).write(to: bundled)
        let standalone = try seed(MCPDispatchTarget.antigravity.skillRelativePath, "standalone")
        state.refreshDispatchState()
        XCTAssertTrue(state.hasRemovableSkills)

        state.toggleSkill(for: .antigravity)
        XCTAssertEqual(state.dispatchActionMessage, "已移除 Antigravity 调度 Skill")
        XCTAssertFalse(manager.fileExists(atPath: standalone.path))
        XCTAssertFalse(state.hasRemovableSkills)
        XCTAssertEqual(try String(contentsOf: bundled, encoding: .utf8), "outdated")
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.skillInstalled, true)

        state.toggleSkill(for: .antigravity)
        XCTAssertEqual(state.dispatchActionMessage, "Antigravity 调度 Skill 随插件内置，已同步最新")
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertEqual(try Data(contentsOf: bundled), expected)
        XCTAssertFalse(manager.fileExists(atPath: standalone.path))
        XCTAssertFalse(state.hasRemovableSkills)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.skillPath, bundled.path)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.installed, true)
        XCTAssertEqual(state.hookStatuses[.antigravity]?.installed, true)
    }

    @MainActor
    func testAppStateInstallAndUninstallAllSkillsUpdateStatusesAndMessage() throws {
        let base = home.appendingPathComponent("state-skills")
        try manager.createDirectory(at: base.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try manager.createDirectory(at: base.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let sibling = try seed(".claude/skills/other/SKILL.md", "keep-sibling", in: base)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: base,
                             hookApplicationsDirectory: base, hookExecutableSearchPaths: [])

        XCTAssertEqual(state.detectedMCPTargets, [.claudeCode, .cursor])
        XCTAssertEqual(state.mcpStatuses[.claudeCode]?.skillInstalled, false)
        XCTAssertEqual(state.mcpStatuses[.cursor]?.skillInstalled, false)

        state.installAllSkills()
        XCTAssertTrue(state.hasRemovableSkills)
        XCTAssertEqual(state.mcpStatuses[.claudeCode]?.skillInstalled, true)
        XCTAssertEqual(state.mcpStatuses[.cursor]?.skillInstalled, true)
        XCTAssertEqual(state.mcpStatuses[.codex]?.skillInstalled, false)
        XCTAssertEqual(state.dispatchActionMessage, "已导入 2 个 Agent 的调度 Skill")
        XCTAssertFalse(state.dispatchActionIsError)

        state.uninstallAllSkills()
        XCTAssertEqual(state.mcpStatuses[.claudeCode]?.skillInstalled, false)
        XCTAssertEqual(state.mcpStatuses[.cursor]?.skillInstalled, false)
        XCTAssertEqual(state.dispatchActionMessage, "已移除独立安装的调度 Skill")
        XCTAssertFalse(state.hasRemovableSkills)
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "keep-sibling")
    }

    @MainActor
    func testSkillActionsWithoutDetectedAgents() {
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertTrue(state.detectedMCPTargets.isEmpty)
        state.installAllSkills()
        XCTAssertTrue(state.dispatchActionIsError)
        XCTAssertEqual(state.dispatchActionMessage, "未检测到可导入调度 Skill 的本地 Agent")
        state.uninstallAllSkills()
        XCTAssertTrue(state.dispatchActionIsError)
        XCTAssertEqual(state.dispatchActionMessage, "未检测到可导入调度 Skill 的本地 Agent")
        XCTAssertFalse(state.hasRemovableSkills)
    }

    @MainActor
    func testPluginAndMCPBadgesRefreshTogether() throws {
        try manager.createDirectory(at: home.appendingPathComponent(".antigravity"), withIntermediateDirectories: true)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertEqual(state.detectedMCPTargets, [.antigravity])
        state.installAllMCP()
        XCTAssertEqual(state.dispatchActionMessage, "已一键导入 1 个 Agent 的 MCP 与 Skill")
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.skillInstalled, true)
        XCTAssertFalse(state.hasRemovableSkills)
        let standalone = try seed(MCPDispatchTarget.antigravity.skillRelativePath, "standalone")
        state.refreshDispatchState()
        XCTAssertTrue(state.hasRemovableSkills)
        state.uninstallAllSkills()
        XCTAssertFalse(manager.fileExists(atPath: standalone.path))
        XCTAssertFalse(state.hasRemovableSkills)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.skillInstalled, true)
        XCTAssertEqual(state.hookStatuses[.antigravity]?.installed, true)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.installed, true)
        state.uninstallMCP(for: .antigravity)
        XCTAssertEqual(state.hookStatuses[.antigravity]?.installed, true)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.installed, false)
        state.installHook(for: .antigravity)
        XCTAssertEqual(state.mcpStatuses[.antigravity]?.installed, true)
    }

    func testInvalidInputsLeaveConfigIntact() throws {
        let url = try seed(".claude.json", #"{"mcpServers":[]}"#)
        let original = try Data(contentsOf: url)
        XCTAssertThrowsError(try HookInstaller.installMCP(target: .claudeCode, homeDirectory: home,
                                                         pluginSourceDirectory: home)) { error in
            XCTAssertEqual(error as? HookInstallerError, .pluginSourceNotFound)
        }
        XCTAssertThrowsError(try HookInstaller.installMCP(target: .claudeCode, homeDirectory: home))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}
