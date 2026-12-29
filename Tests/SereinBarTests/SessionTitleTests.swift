import XCTest
@testable import SereinBar

final class SessionTitleTests: XCTestCase {
    func testPayloadAliasesAndRoundTrip() throws {
        for key in ["sessionTitle", "session_title", "taskTitle", "task_title", "conversationTitle",
                    "conversation_title", "threadName", "thread_name", "title"] {
            let json = #"{"agent":"codex","state":"running","\#(key)":"Task","session_title_fallback":true}"#
            let payload = try JSONDecoder().decode(HookEventPayload.self, from: Data(json.utf8))
            XCTAssertEqual(payload.sessionTitle, "Task")
            XCTAssertTrue(payload.sessionTitleFallback)
            let encoded = try JSONEncoder().encode(payload)
            XCTAssertEqual(try JSONDecoder().decode(HookEventPayload.self, from: encoded), payload)
        }
        let json = #"{"agent":"codex","state":"idle","sessionTitle":"Name","title":"Ignored"}"#
        let payload = try JSONDecoder().decode(HookEventPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.sessionTitle, "Name")
        XCTAssertFalse(payload.sessionTitleFallback)
    }

    func testCacheLifecycle() async {
        let server = HookServer()
        let now = Date()
        func send(_ title: String?, _ fallback: Bool, _ expected: String,
                  state: String = "running", at date: Date) async {
            let payload = HookEventPayload(agent: "codex", state: state, sessionId: "id",
                                           sessionTitle: title, sessionTitleFallback: fallback)
            await server.ingest(payload: payload, now: date)
            let records = await server.activeEventRecords(now: date)
            XCTAssertEqual(records.first?.sessionTitle, expected)
        }
        await send("\n  First\t prompt \nmore", true, "First prompt", at: now)
        await send("测试", true, "First prompt", at: now)
        await send("Task", false, "Task", at: now)
        await send("推送", true, "Task", at: now)
        await send(nil, false, "Task", state: "tool_calling", at: now)
        await send("Rename", false, "Rename", at: now)
        await send(nil, false, "Rename", state: "idle", at: now)
        let later = now.addingTimeInterval(16)
        let expired = await server.activeEventRecords(now: later)
        XCTAssertTrue(expired.isEmpty)
        await send(nil, false, "Rename", at: later)
        XCTAssertEqual(HookServer.normalizedTitle(String(repeating: "文", count: 81)),
                       String(repeating: "文", count: 79) + "…")
    }

    func testMergeAndCompletion() throws {
        let now = Date()
        let hook = HookEventRecord(kind: .codex, state: .running, receivedAt: now,
                                   expiresAt: now.addingTimeInterval(60), sessionId: "id", sessionTitle: "Task")
        let snapshot = StatusMerger().merge(processes: [], hooks: [hook], now: now, hookOnly: true)
        let active = try XCTUnwrap(snapshot.agents.first { $0.id == "codex:id" })
        XCTAssertEqual(active.sessionTitle, "Task")
        for title in [nil, "New"] {
            var tracker = CompletionFlashTracker()
            _ = tracker.update([active], now: now)
            var stop = active
            stop.state = .idle
            stop.sessionTitle = title
            let flash = tracker.update([stop], now: now).first
            XCTAssertEqual(flash?.state, .completed)
            XCTAssertEqual(flash?.sessionTitle, title ?? "Task")
        }
    }

    func testBadges() {
        var first = AgentStatusItem(id: "codex:012345678", kind: .codex, name: "Codex", state: .running,
                                    projectPath: "/work/Alpha")
        var second = AgentStatusItem(id: "codex:abcd", kind: .codex, name: "Codex", state: .running,
                                     projectPath: "/work/Beta")
        func badges() -> [String: AgentStatusItem.SessionBadge] {
            AgentStatusItem.sessionBadges(for: [first, second])
        }
        XCTAssertTrue(AgentStatusItem.sessionBadges(for: [first]).isEmpty)
        XCTAssertEqual(badges()[first.id], .init(text: "Alpha"))
        XCTAssertEqual(badges()[second.id], .init(text: "Beta"))
        second.projectPath = "/other/alpha"
        XCTAssertEqual(badges()[first.id], .init(text: "12345678", isMonospacedFallback: true))
        first.sessionTitle = " Alpha "
        XCTAssertEqual(AgentStatusItem.sessionBadges(for: [first])[first.id], .init(text: "Alpha"))
        XCTAssertEqual(badges()[second.id], .init(text: "abcd", isMonospacedFallback: true))
        second.sessionTitle = "Other"
        XCTAssertEqual(badges()[second.id], .init(text: "Other"))
        second.sessionTitle = "ALPHA"
        XCTAssertEqual(badges()[first.id], .init(text: "Alpha · 5678"))
        XCTAssertEqual(badges()[second.id], .init(text: "ALPHA · abcd"))
    }

    @MainActor
    func testTooltipAndNotificationTitles() async {
        let app = AppState(enableBackgroundUpdateCheck: false)
        var item = AgentStatusItem(id: "codex:id", kind: .codex, name: "Codex", state: .waitingApproval)
        app.snapshot = DashboardSnapshot(agents: [item])
        XCTAssertEqual(MenuBarStatusText.tooltip(for: app), "SereinBar\nCodex · Waiting for Approval")
        XCTAssertEqual(AppState.notificationTitle(for: item), "SereinBar · Codex 等待你的批准")
        item.sessionTitle = "Task"
        app.snapshot = DashboardSnapshot(agents: [item])
        XCTAssertEqual(MenuBarStatusText.tooltip(for: app), "SereinBar\nCodex（Task）· Waiting for Approval")
        XCTAssertEqual(AppState.notificationTitle(for: item), "SereinBar · Codex（Task）等待你的批准")
        item.state = .error
        item.sessionTitle = String(repeating: "文", count: 29)
        XCTAssertEqual(AppState.notificationTitle(for: item), "SereinBar · Codex（\(String(repeating: "文", count: 27))…）执行出错")
        item.sessionTitle = nil
        XCTAssertEqual(AppState.notificationTitle(for: item), "SereinBar · Codex 执行出错")
    }
}
