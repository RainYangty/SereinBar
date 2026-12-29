import XCTest
@testable import SereinBar

final class HookOnlyTests: XCTestCase {
    @MainActor
    func testExpiredHookLeavesIdleTooltip() {
        let now = Date()
        let hook = HookEventRecord(kind: .codex, state: .running, expiresAt: now)
        let merger: any StatusMerging = StatusMerger()
        let snapshot = merger.merge(processes: [], hooks: [hook], now: now, hookOnly: true)
        XCTAssertTrue(snapshot.agents.isEmpty)
        XCTAssertEqual(MenuBarStatusText.tooltip(for: snapshot.agents, snapshot: snapshot),
                       "SereinBar\nNo active agents")
    }

    func testHookOnlyModeIgnoresProcesses() {
        let now = Date()
        let snapshot = StatusMerger().merge(processes: [
            .init(kind: .antigravity, pid: 1, isActive: true)
        ], hooks: [], now: now, hookOnly: true)
        XCTAssertTrue(snapshot.agents.isEmpty)
    }

    func testUniversalParentTagDelegationForAnyAgentPair() async {
        let now = Date()
        let pairs: [(AgentKind, AgentKind)] = [(.antigravity, .codex), (.codex, .antigravity),
                                              (.antigravity, .antigravity), (.claudeCode, .deepseekHarness)]
        for (parent, child) in pairs {
            let server = HookServer()
            await server.ingest(payload: .init(agent: parent.rawValue, state: "Stop", sessionId: "parent"), now: now)
            var payload = HookEventPayload(agent: child.rawValue, state: "running", sessionId: "child",
                                           parentAgent: parent.rawValue, parentSessionId: " parent ")
            await server.ingest(payload: payload, now: now)
            let active = await server.activeEventRecords(now: now)
            XCTAssertEqual(active.count, 2)
            payload.state = "Stop"
            await server.ingest(payload: payload, now: now)
            let finished = await server.activeEventRecords(now: now)
            for hookOnly in [true, false] {
                func items(_ records: [HookEventRecord]) -> [AgentStatusItem] {
                    StatusMerger().merge(processes: [], hooks: records,
                                         now: now, hookOnly: hookOnly).agents
                }
                XCTAssertEqual(items(active).map(\.id), ["\(parent.rawValue):parent"])
                XCTAssertEqual(items(active).map(\.state), [.delegating])
                XCTAssertEqual(items(finished).map(\.state), [.idle])
                var tracker = CompletionFlashTracker()
                _ = tracker.update(items(active), now: now)
                XCTAssertEqual(tracker.update(items(finished), now: now).first?.state, .completed)
                XCTAssertEqual(tracker.update(items(finished), now: now.addingTimeInterval(10)).first?.state, .idle)
            }
        }
    }

    func testLateParentResolutionLeavesNoOrphanAfterStop() async {
        let server = HookServer()
        let now = Date()
        await server.ingest(payload: .init(agent: "antigravity", state: "running", sessionId: "child",
                                           sessionTitle: "Prompt", sessionTitleFallback: true), now: now)
        var child = HookEventPayload(agent: "antigravity", state: "PreToolUse", sessionId: "child",
                                     parentAgent: "antigravity", parentSessionId: "parent",
                                     sessionTitle: "research", sessionTitleFallback: true)
        await server.ingest(payload: child, now: now.addingTimeInterval(1))
        let active = await server.activeEventRecords(now: now.addingTimeInterval(1))
        XCTAssertEqual(active.map(\.sessionTitle), ["research"])
        XCTAssertEqual(active.first?.state, .toolCalling)
        child.state = "Stop"
        await server.ingest(payload: child, now: now.addingTimeInterval(2))
        let later = now.addingTimeInterval(69)
        let records = await server.activeEventRecords(now: later)
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(StatusMerger().merge(processes: [], hooks: records, now: later, hookOnly: true).agents.isEmpty)
    }

    func testParentlessStopResolvesProvisionalChildAndExpires() async {
        let server = HookServer()
        let now = Date()
        var payload = HookEventPayload(agent: "antigravity", state: "running", sessionId: "child",
                                       sessionTitle: "Task")
        await server.ingest(payload: payload, now: now)
        payload.sessionTitle = nil
        payload.parentAgent = "antigravity"
        await server.ingest(payload: payload, now: now)
        payload.parentSessionId = "parent"
        payload.parentSessionTitle = "Plan"
        await server.ingest(payload: payload, now: now)
        let stop = HookEventPayload(agent: "antigravity", state: "Stop", sessionId: "child")
        await server.ingest(payload: stop, now: now.addingTimeInterval(1))
        let records = await server.activeEventRecords(now: now.addingTimeInterval(1))
        XCTAssertEqual(records.map(\.state), [.idle])
        XCTAssertEqual(records.first?.parentSessionId, "parent")
        XCTAssertEqual(records.first?.parentSessionTitle, "Plan")
        XCTAssertEqual(records.first?.sessionTitle, "Task")
        let items = StatusMerger().merge(processes: [], hooks: records, now: now.addingTimeInterval(1)).agents
        XCTAssertEqual(items.map(\.id), ["antigravity:parent"])
        XCTAssertEqual(items.first?.childAgents.map(\.state), [.idle])
        let expired = await server.activeEventRecords(now: now.addingTimeInterval(16))
        XCTAssertTrue(expired.isEmpty)
    }

    func testParentlessWatcherStaysNestedAndIgnoresOlderEvents() async {
        let server = HookServer()
        let now = Date()
        await server.ingest(payload: .init(agent: "antigravity", state: "tool_calling", sessionId: "child",
                                           parentAgent: "antigravity", parentSessionId: "parent"), now: now)
        let later = now.addingTimeInterval(2)
        await server.ingest(payload: .init(agent: "antigravity", state: "waiting_approval", sessionId: "child"),
                            now: later)
        await server.ingest(payload: .init(agent: "antigravity", state: "running", sessionId: "child",
                                           timestamp: now, isSubagent: true), now: later)
        let records = await server.activeEventRecords(now: later)
        XCTAssertEqual(records.map(\.state), [.waitingApproval])
        let items = StatusMerger().merge(processes: [], hooks: records, now: later, hookOnly: true).agents
        XCTAssertEqual(items.map(\.id), ["antigravity:parent"])
        XCTAssertEqual(items.first?.state, .waitingApproval)
        XCTAssertEqual(items.first?.childAgents.map(\.state), [.waitingApproval])
    }

    func testParentCacheCapacityAndExpiry() async {
        let server = HookServer()
        let now = Date()
        for index in 0...256 {
            await server.ingest(payload: .init(agent: "antigravity", state: "idle", sessionId: "\(index)",
                                               parentAgent: "antigravity", parentSessionId: "parent"),
                                now: now.addingTimeInterval(Double(index)))
        }
        let later = now.addingTimeInterval(300)
        for id in ["0", "1"] {
            await server.ingest(payload: .init(agent: "antigravity", state: "running", sessionId: id), now: later)
        }
        let records = await server.activeEventRecords(now: later)
        XCTAssertEqual(records.first { $0.sessionId == "0" }?.isSubagent, false)
        XCTAssertEqual(records.first { $0.sessionId == "1" }?.parentSessionId, "parent")
        let expired = later.addingTimeInterval(1801)
        await server.ingest(payload: .init(agent: "antigravity", state: "running", sessionId: "1"), now: expired)
        let afterExpiry = await server.activeEventRecords(now: expired)
        XCTAssertEqual(afterExpiry.map(\.isSubagent), [false])
    }

    func testConcurrentSessionsAndPromotionWithoutCompletionFlash() {
        let now = Date()
        let expiry = now.addingTimeInterval(600)
        let parent = HookEventRecord(kind: .antigravity, state: .running, expiresAt: expiry, sessionId: "one")
        let second = HookEventRecord(kind: .antigravity, state: .running, expiresAt: expiry, sessionId: "two")
        let independent = StatusMerger().merge(processes: [], hooks: [parent, second], now: now).agents
        XCTAssertEqual(independent.map(\.id), ["antigravity:one", "antigravity:two"])
        var child = second
        child.isSubagent = true
        child.parentKind = .antigravity
        child.parentSessionId = "one"
        let nested = StatusMerger().merge(processes: [], hooks: [parent, second, child], now: now).agents
        XCTAssertEqual(nested.map(\.id), ["antigravity:one"])
        XCTAssertEqual(nested.first?.childAgents.map(\.id), ["child:antigravity:two"])
        for gap in [false, true] {
            var tracker = CompletionFlashTracker()
            _ = tracker.update(independent, now: now)
            if gap {
                _ = tracker.update(Array(independent.prefix(1)), now: now.addingTimeInterval(1))
                XCTAssertNotNil(tracker.nextExpiry)
            }
            let result = tracker.update(nested, now: now.addingTimeInterval(2))
            XCTAssertEqual(result.map(\.state), [.delegating])
            XCTAssertNil(tracker.nextExpiry)
        }
    }

    func testParentPriorityAndDispatchSessionSuppression() {
        let now = Date()
        let expiry = now.addingTimeInterval(600)
        var parent = HookEventRecord(kind: .codex, state: .waitingApproval, expiresAt: expiry, sessionId: "root")
        let orphan = HookEventRecord(kind: .claudeCode, state: .running, expiresAt: expiry, sessionId: "child")
        var live = orphan
        live.dispatchTaskId = "task"
        let task = DispatchTaskRecord(id: "task", targetKind: .claudeCode, targetSlug: "claude",
                                      targetName: "Claude", title: "Task", mode: .readonly, cwd: "/work",
                                      parentKind: .codex, parentSessionId: "root", status: .running, startedAt: now)
        func states() -> [AgentRunState] {
            StatusMerger().merge(processes: [], hooks: [parent, orphan, live], now: now,
                                 dispatchedTasks: [task]).agents.map(\.state)
        }
        XCTAssertEqual(states(), [.waitingApproval])
        parent.state = .error
        XCTAssertEqual(states(), [.error])
        live.state = .waitingApproval
        XCTAssertEqual(states(), [.waitingApproval])
    }

    func testSameSessionChildAndApprovalAfterParentExpiry() async {
        let server = HookServer()
        let now = Date()
        await server.ingest(payload: .init(agent: "codex", state: "idle", sessionId: "same"), now: now)
        for (session, state) in [("same", "running"), ("other", "waiting_approval")] {
            await server.ingest(payload: .init(agent: "codex", state: state, sessionId: session,
                                               parentAgent: "codex", parentSessionId: "same"), now: now)
        }
        let records = await server.activeEventRecords(now: now)
        XCTAssertEqual(records.count, 3)
        let later = now.addingTimeInterval(16)
        let result = StatusMerger().merge(processes: [], hooks: records, now: later, hookOnly: true)
        XCTAssertEqual(result.agents.map(\.state), [.waitingApproval])
        XCTAssertEqual(result.agents.first?.id, "codex:same")
    }
}
