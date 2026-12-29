import XCTest
@testable import SereinBar

final class AgentDispatcherTests: XCTestCase {
    private func engine(port: UInt16 = 47322) throws -> AgentDispatcher {
        let suite = UUID().uuidString
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let script = """
        #!/bin/sh
        prompt=$(cat)
        case "$prompt" in
          sleep) exec sleep 20 ;;
          slow) sleep 6 ;;
          large) head -c 200000 /dev/zero >&2; echo end; exit 7 ;;
        esac
        echo "$prompt|$SEREIN_HOOK_PORT|$SEREIN_PARENT_AGENT|$SEREIN_PARENT_SESSION|$SEREIN_TASK_TITLE|$SEREIN_DISPATCH_TASK_ID|$SEREIN_DISPATCH_DEPTH"
        """
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        addTeardownBlock {
            try FileManager.default.removeItem(at: file)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        return AgentDispatcher(hookPort: port, searchPaths: [], executableOverrides: ["codex": file.path],
                               defaults: UserDefaults(suiteName: suite)!, minimumTimeoutSeconds: 0.1)
    }

    func testCommands() throws {
        func args(_ slug: String, _ mode: DispatchMode = .readonly) throws -> [String] {
            let command = try AgentDispatcher.buildCommand(slug: slug, prompt: "ask", cwd: "/tmp",
                                                           mode: mode, title: "test", model: "m")
            XCTAssertEqual(command.stdin, ["codex", "cc", "dsh"].contains(slug) ? "ask" : nil)
            return command.arguments
        }
        XCTAssertEqual(try args("codex"), ["exec", "-s", "read-only", "--ephemeral", "-C", "/tmp", "-m", "m", "-"])
        XCTAssertEqual(try args("codex", .edit), ["exec", "--approve-for-me", "--ephemeral", "-C", "/tmp", "-m", "m", "-"])
        XCTAssertEqual(try args("cc"), ["-p", "--permission-mode", "plan", "--model", "m"])
        XCTAssertEqual(try args("cc", .edit), ["-p", "--permission-mode", "acceptEdits", "--model", "m"])
        XCTAssertEqual(try args("opencode"), ["run", "--title", "test", "--model", "m", "ask"])
        XCTAssertEqual(try args("opencode", .edit), ["run", "--auto", "--title", "test", "--model", "m", "ask"])
        XCTAssertEqual(try args("dsh"), ["--profile", "headless", "--approval-policy", "never", "-"])
        XCTAssertEqual(try args("dsh", .edit), ["--profile", "headless", "--permission-mode", "workspace-write", "--approval-policy", "never", "-"])
        for slug in ["gemini", "qwen"] { XCTAssertEqual(try args(slug), ["-p", "ask", "-m", "m"]) }
        for slug in ["copilot", "kimi", "grok"] { XCTAssertEqual(try args(slug), ["-p", "ask"]) }
        XCTAssertEqual(try args("cursor"), ["-p", "ask", "--model", "m"])
        XCTAssertEqual(try args("goose"), ["run", "-t", "ask"])
        XCTAssertEqual(try args("droid"), ["exec", "ask"])
    }

    func testEnvironmentAndTail() async throws {
        let dispatcher = try engine()
        let task = try await dispatcher.startTask(.init(agent: "codex", prompt: "ask", title: "  Clean   task ",
                                                       parentAgent: "cc", parentSessionId: "root", depth: 1))
        let result = await dispatcher.waitForTask(id: task.id, timeoutSeconds: 3)
        XCTAssertEqual(result?.status, .completed)
        XCTAssertEqual(result?.exitCode, 0)
        XCTAssertEqual(result?.output, "ask|47322|\(AgentKind.claudeCode.rawValue)|root|Clean task|\(task.id)|2\n")
        let large = try await dispatcher.startTask(.init(agent: "codex", prompt: "large"))
        let failed = await dispatcher.waitForTask(id: large.id, timeoutSeconds: 3)
        XCTAssertEqual(failed?.exitCode, 7)
        XCTAssertEqual(failed?.output.utf8.count, 65_536)
        XCTAssertTrue(failed?.output.hasSuffix("end\n") == true)
    }

    func testGuards() async throws {
        let dispatcher = try engine()
        await dispatcher.setAgentEnabled(false, slug: "codex")
        for (depth, expected) in [(0, DispatchError.agentDisabled), (3, .recursionLimitExceeded)] {
            do {
                _ = try await dispatcher.startTask(.init(agent: "codex", prompt: "hello", depth: depth))
                XCTFail("Expected rejection")
            } catch { XCTAssertEqual(error as? DispatchError, expected) }
        }
    }

    func testCancelAndTimeout() async throws {
        let dispatcher = try engine()
        let task = try await dispatcher.startTask(.init(agent: "codex", prompt: "sleep"))
        async let result = dispatcher.waitForTask(id: task.id, timeoutSeconds: 10)
        try await Task.sleep(for: .milliseconds(100))
        _ = await dispatcher.cancelTask(id: task.id)
        let cancelled = await result
        XCTAssertEqual(cancelled?.status, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(task.startedAt), 3)
        let stuck = try await dispatcher.startTask(.init(agent: "codex", prompt: "sleep", timeoutSeconds: 0.3))
        let failed = await dispatcher.waitForTask(id: stuck.id, timeoutSeconds: 3)
        XCTAssertEqual(failed?.status, .failed)
        XCTAssertNotNil(failed?.finishedAt)
    }

    private struct Response: Decodable {
        var agents: [DispatchAgentProfile]?
        var tasks: [DispatchTaskRecord]?
        var task: DispatchTaskRecord?
    }

    func testLoopback() async throws {
        let port = UInt16.random(in: 49152...65000)
        let server = try HookServer(port: port, dispatcher: engine(port: port))
        try await server.start()
        addTeardownBlock { await server.stop() }
        func call(_ path: String, _ body: DispatchRunRequest? = nil, status: Int = 200) async throws -> Response {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/dispatch/" + path)!)
            if body != nil || path.hasSuffix("/cancel") { request.httpMethod = "POST" }
            if let body { request.httpBody = try JSONEncoder().encode(body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, status)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Response.self, from: data)
        }
        let profiles = try await call("agents")
        XCTAssertEqual(profiles.agents?.count, 12)
        let started = try await call("run", .init(agent: "codex", prompt: "ask", wait: false), status: 202)
        let first = try XCTUnwrap(started.task)
        let done = try await call("tasks/\(first.id)?wait=1&timeout=5")
        XCTAssertEqual(done.task?.status, .completed)
        let blocked = try await call("run", .init(agent: "codex", prompt: "sleep"), status: 202)
        let second = try XCTUnwrap(blocked.task)
        let active = try await call("tasks?activeOnly=true")
        XCTAssertEqual(active.tasks?.map(\.id), [second.id])
        let cancelled = try await call("tasks/\(second.id)/cancel")
        XCTAssertEqual(cancelled.task?.status, .cancelled)
        let slow = try await call("run", .init(agent: "codex", prompt: "slow", wait: true))
        XCTAssertEqual(slow.task?.status, .completed)
        let all = try await call("tasks")
        XCTAssertEqual(all.tasks?.count, 3)
    }
}
