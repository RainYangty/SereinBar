import XCTest
@testable import SereinBar

final class DispatchHierarchyTests: XCTestCase {
    private let now = Date()

    private func task(_ id: String, parent: AgentKind? = .codex) -> DispatchTaskRecord {
        DispatchTaskRecord(id: id, targetKind: .claudeCode, targetSlug: "claude", targetName: "Claude Code",
                           title: "Review", mode: .readonly, cwd: "/tmp", parentKind: parent,
                           parentSessionId: "root", parentSessionTitle: "Plan", status: .running, startedAt: now)
    }

    private func merge(_ tasks: [DispatchTaskRecord], hooks: [HookEventRecord] = []) -> [AgentStatusItem] {
        let merger: any StatusMerging = StatusMerger()
        return merger.merge(processes: [], hooks: hooks, now: now,
                            hookOnly: true, dispatchedTasks: tasks).agents
    }

    @MainActor
    func testDelegationTooltip() async throws {
        var parent = try XCTUnwrap(merge([task("one"), task("two")]).first)
        XCTAssertTrue(MenuBarStatusText.tooltip(for: [parent], snapshot: .empty).hasSuffix(" [↳ 2 subagents]"))
        parent.childAgents.removeLast()
        XCTAssertTrue(MenuBarStatusText.tooltip(for: [parent], snapshot: .empty).hasSuffix(" [↳ 1 subagent]"))
        parent.childAgents = []
        XCTAssertFalse(MenuBarStatusText.tooltip(for: [parent], snapshot: .empty).contains("↳"))
    }

    func testShowsCompletedRing() {
        var item = AgentStatusItem(id: "codex", kind: .codex, name: "Codex", state: .completed)
        XCTAssertTrue(item.showsCompletedRing)

        item.state = .idle
        XCTAssertFalse(item.showsCompletedRing)

        item.isSubagent = true
        XCTAssertTrue(item.showsCompletedRing)

        item.dispatchTaskId = "task"
        XCTAssertFalse(item.showsCompletedRing)
    }

    func testDelegationAndApproval() throws {
        let parent = try XCTUnwrap(merge([task("one")]).first)
        XCTAssertEqual(parent.id, "codex:root")
        XCTAssertEqual(parent.sessionTitle, "Plan")
        XCTAssertEqual(parent.state, .delegating)
        XCTAssertEqual(parent.detail, "委派 Claude Code: Review")
        XCTAssertTrue(parent.childAgents.first?.isSubagent == true)
        var hook = HookEventRecord(kind: .claudeCode, state: .waitingApproval, detail: "Confirm",
                                   expiresAt: now.addingTimeInterval(60), isSubagent: true,
                                   parentKind: .codex, parentSessionId: "root", dispatchTaskId: "one")
        for id in ["one", nil] {
            hook.dispatchTaskId = id
            let result = merge([task("one")], hooks: [hook])
            XCTAssertEqual(result.map(\.state), [.waitingApproval])
            XCTAssertEqual(result.first?.childAgents.map(\.detail), ["Confirm"])
            XCTAssertEqual(result.first?.childAgents.first?.dispatchTaskId, "one")
        }
        XCTAssertEqual(merge([task("one"), task("two")]).first?.detail, "委派 2 个子任务")
    }

    func testNativeSubagentHookPreservesParentTitleAfterParentExpiry() async throws {
        let server = HookServer()
        await server.ingest(
            payload: .init(
                agent: "antigravity",
                state: "running",
                sessionId: "child-conv",
                isSubagent: true,
                parentAgent: "antigravity",
                parentSessionId: "parent-conv",
                parentSessionTitle: "macOS Agent Status Monitor",
                sessionTitle: "research"
            ),
            now: now
        )
        let records = await server.activeEventRecords(now: now)
        let parents = merge([], hooks: records)
        let parent = try XCTUnwrap(parents.first)
        XCTAssertEqual(parent.id, "antigravity:parent-conv")
        XCTAssertEqual(parent.sessionTitle, "macOS Agent Status Monitor")
        XCTAssertEqual(parent.state, .delegating)
        XCTAssertEqual(parent.childAgents.count, 1)
        XCTAssertEqual(parent.childAgents.first?.sessionTitle, "research")
    }

    func testStandaloneAndExpiry() throws {
        var standalone = task("one", parent: nil)
        let item = try XCTUnwrap(merge([standalone]).first)
        XCTAssertEqual(item.id, "dispatch:one")
        XCTAssertFalse(item.isSubagent)
        XCTAssertEqual(item.startedAt, now)
        standalone.status = .failed
        standalone.finishedAt = now
        XCTAssertEqual(merge([standalone]).first?.state, .error)
        standalone.finishedAt = now.addingTimeInterval(-13)
        XCTAssertTrue(merge([standalone]).isEmpty)
    }

    func testDecoding() throws {
        let payload = Data(#"{"agent":"cc","state":"running","dispatch_task_id":"abc"}"#.utf8)
        XCTAssertEqual(HookServer.decodePayload(payload)?.dispatchTaskId, "abc")
        let encoded = try JSONEncoder().encode(merge([task("one")])[0])
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "childAgents")
        let data = try JSONSerialization.data(withJSONObject: legacy)
        XCTAssertTrue(try JSONDecoder().decode(AgentStatusItem.self, from: data).childAgents.isEmpty)
    }

    func testInstall() throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent("dispatch user's " + UUID().uuidString)
        defer { try? manager.removeItem(at: home) }
        let plugin = home.appendingPathComponent("plugin")
        let skill = "skills/serein-dispatch/SKILL.md"
        for name in ["scripts/serein_dispatch.py", "scripts/serein_mcp.py", skill] {
            let file = plugin.appendingPathComponent(name)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(name.utf8).write(to: file)
        }
        try HookInstaller.installDispatchTools(port: 50001, homeDirectory: home, pluginSourceDirectory: plugin)
        XCTAssertTrue(HookInstaller.isDispatchCLIInstalled(homeDirectory: home))
        let wrapper = try String(contentsOf: HookInstaller.dispatchCLIURL(homeDirectory: home), encoding: .utf8)
        XCTAssertTrue(wrapper.contains("--port 50001 \"$@\""))
        XCTAssertFalse(manager.fileExists(atPath: home.appendingPathComponent(".gemini").path))
        let config = home.appendingPathComponent(".gemini/config")
        try manager.createDirectory(at: config, withIntermediateDirectories: true)
        try HookInstaller.installDispatchTools(homeDirectory: home, pluginSourceDirectory: plugin)
        XCTAssertTrue(manager.fileExists(atPath: config.appendingPathComponent(skill).path))
        let snippet = HookInstaller.mcpConfigSnippet(port: 50001, homeDirectory: home)
        let json = try JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: [String: [String: Any]]]
        XCTAssertEqual(json?["mcpServers"]?["serein-bar-dispatch"]?["args"] as? [String],
                       [HookInstaller.sharedMCPScriptURL(homeDirectory: home).path, "--port", "50001"])
        XCTAssertTrue(HookInstaller.defaultExecutableSearchPaths(homeDirectory: home)
            .contains(home.appendingPathComponent(".opencode/bin").path))
    }
}
