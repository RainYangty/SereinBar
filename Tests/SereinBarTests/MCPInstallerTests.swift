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
        HookInstaller.mcpStatus(for: target, homeDirectory: home, applicationsDirectory: home, executableSearchPaths: [])
    }

    private func seed(_ path: String, _ text: String) throws -> URL {
        let url = home.appendingPathComponent(path)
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
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: home.path).sorted(), [".codex", ".config", ".cursor"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: home.appendingPathComponent(".config").path), ["serein-bar"])
    }

    @MainActor
    func testPluginAndMCPBadgesRefreshTogether() throws {
        try manager.createDirectory(at: home.appendingPathComponent(".antigravity"), withIntermediateDirectories: true)
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [])
        XCTAssertEqual(state.detectedMCPTargets, [.antigravity])
        state.installAllMCP()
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
