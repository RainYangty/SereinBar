//
//  CollectorTests.swift
//  SereinBarTests
//
//  Stage 2A unit tests for collectors, hook server, installer and merger.
//

import Darwin
import SQLite3
import XCTest
@testable import SereinBar

final class CollectorTests: XCTestCase {

    private var temporaryDirectories: [URL] = []

    override func tearDownWithError() throws {
        for url in temporaryDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryDirectories.removeAll()
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SereinBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private func parseISOString(_ string: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)!
    }

    private func localDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return Calendar.current.date(from: components)!
    }

    // MARK: - ProcessProbe.parsePSOutput

    private let psFixture = """
      PID  %CPU    RSS COMM             ARGS
      101   0.5  51200 /Users/example /opt/homebrew/bin/claude --resume
      102  12.5 204800 /Applications/Vi /Applications/Antigravity.app/Contents/MacOS/Antigravity --enable-features=UseSkiaRenderer
      103   3.0  40960 /Applications/Vi /Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper.app/Contents/MacOS/Antigravity Helper --type=gpu-process
      104   2.0  30000 /Users/example /Users/example/.codex/packages/app-server-daemon/releases/0.179.0/bin/codex app-server --listen unix://
      105   9.0  40000 /usr/local/bin/ /usr/local/bin/claude-mcp --stdio
      106   1.0   2000 /usr/sbin/system /usr/sbin/systemstats --daemon
      201  15.0 102400 /Applications/Vi /Applications/Visual Studio Code.app/Contents/MacOS/Electron
      202   6.0  90000 /Applications/Vi /Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Renderer).app/Contents/MacOS/Code Helper (Renderer) --type=renderer
      203  20.0  50000 /opt/homebrew/bi /opt/homebrew/bin/opencode serve
      204   1.0  20000 /usr/local/bin/ds /usr/local/bin/dsh run
      205   2.0  30000 /usr/local/bin/co /usr/local/bin/cordis --serve
      206   4.0  60000 /Applications/Re /Applications/Rex.app/Contents/MacOS/Rex
      207   2.5  25000 /Applications/ma /Applications/magpie.app/Contents/MacOS/magpie serve
    """

    func testParsePSOutputDetectsAndAggregatesProcesses() throws {
        let probe = ProcessProbe(statePaths: [:])
        let observations = probe.parsePSOutput(psFixture)
        let byKind = Dictionary(uniqueKeysWithValues: observations.map { ($0.kind, $0) })

        XCTAssertEqual(observations.count, 8)
        XCTAssertNil(byKind[.other])

        // Claude CLI: claude-mcp helper noise must not be merged in.
        let claude = try XCTUnwrap(byKind[.claudeCode])
        XCTAssertEqual(claude.pid, 101)
        XCTAssertEqual(claude.cpuPercent, 0.5, accuracy: 0.001)
        XCTAssertEqual(claude.memoryMB, 50.0, accuracy: 0.05)
        XCTAssertFalse(claude.isActive)
        XCTAssertTrue(claude.command.contains("/opt/homebrew/bin/claude --resume"))

        // Antigravity: main + helper aggregated, primary is the main process.
        let antigravity = try XCTUnwrap(byKind[.antigravity])
        XCTAssertEqual(antigravity.pid, 102)
        XCTAssertEqual(antigravity.cpuPercent, 15.5, accuracy: 0.001)
        XCTAssertEqual(antigravity.memoryMB, 240.0, accuracy: 0.05)
        XCTAssertFalse(antigravity.isActive)
        XCTAssertTrue(antigravity.command.contains("Antigravity.app/Contents/MacOS/Antigravity"))

        // Codex app-server via CLI name.
        let codex = try XCTUnwrap(byKind[.codex])
        XCTAssertEqual(codex.pid, 104)
        XCTAssertEqual(codex.cpuPercent, 2.0, accuracy: 0.001)
        XCTAssertEqual(codex.memoryMB, 29.3, accuracy: 0.05)
        XCTAssertFalse(codex.isActive)

        // VS Code main + helper: 15.0 + 6.0 = 21.0%.
        let vscode = try XCTUnwrap(byKind[.vscode])
        XCTAssertEqual(vscode.pid, 201)
        XCTAssertEqual(vscode.cpuPercent, 21.0, accuracy: 0.001)
        XCTAssertEqual(vscode.memoryMB, 187.9, accuracy: 0.05)
        XCTAssertFalse(vscode.isActive)
        XCTAssertTrue(vscode.command.contains("Visual Studio Code.app/Contents/MacOS/Electron"))

        let opencode = try XCTUnwrap(byKind[.opencode])
        XCTAssertEqual(opencode.pid, 203)
        XCTAssertEqual(opencode.cpuPercent, 20.0, accuracy: 0.001)
        XCTAssertFalse(opencode.isActive)

        // dsh + cordis both map to the DeepSeek harness and aggregate.
        let harness = try XCTUnwrap(byKind[.deepseekHarness])
        XCTAssertEqual(harness.cpuPercent, 3.0, accuracy: 0.001)
        XCTAssertEqual(harness.memoryMB, 48.8, accuracy: 0.05)
        XCTAssertFalse(harness.isActive)
        XCTAssertTrue(harness.command.contains("cordis") || harness.command.contains("dsh"))

        let rex = try XCTUnwrap(byKind[.rex])
        XCTAssertEqual(rex.pid, 206)
        XCTAssertEqual(rex.cpuPercent, 4.0, accuracy: 0.001)
        XCTAssertEqual(rex.memoryMB, 58.6, accuracy: 0.05)
        XCTAssertFalse(rex.isActive)

        let magpie = try XCTUnwrap(byKind[.magpie])
        XCTAssertEqual(magpie.pid, 207)
        XCTAssertEqual(magpie.cpuPercent, 2.5, accuracy: 0.001)
        XCTAssertEqual(magpie.memoryMB, 24.4, accuracy: 0.05)
        XCTAssertFalse(magpie.isActive)

        // Sorted by CPU descending.
        XCTAssertEqual(observations.map(\.cpuPercent), observations.map(\.cpuPercent).sorted(by: >))
    }

    func testParsePSOutputPrefersMainAppProcessAsPrimary() throws {
        let output = """
          PID  %CPU    RSS COMM             ARGS
          301   4.0  10000 /Applications/Vi /Applications/Visual Studio Code.app/Contents/MacOS/Electron
          302   9.0  20000 /Applications/Vi /Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Renderer).app/Contents/MacOS/Code Helper (Renderer) --type=renderer
        """
        let probe = ProcessProbe(statePaths: [:])
        let observations = probe.parsePSOutput(output)
        let vscode = try XCTUnwrap(observations.first { $0.kind == .vscode })
        XCTAssertEqual(vscode.pid, 301)
        XCTAssertEqual(vscode.cpuPercent, 13.0, accuracy: 0.001)
        XCTAssertEqual(vscode.memoryMB, 30000.0 / 1024.0, accuracy: 0.1)
        XCTAssertFalse(vscode.isActive)
    }

    func testParsePSOutputTreatsStandaloneClaudeMCPAsClaudeCode() throws {
        let output = """
          PID  %CPU    RSS COMM             ARGS
          401   1.0  12000 /usr/local/bin/ /usr/local/bin/claude-mcp --stdio
        """
        let probe = ProcessProbe(statePaths: [:])
        let observations = probe.parsePSOutput(output)
        let claude = try XCTUnwrap(observations.first { $0.kind == .claudeCode })
        XCTAssertEqual(claude.pid, 401)
        XCTAssertTrue(claude.command.contains("claude-mcp"))
    }

    func testOpenAppsAndDaemonHeartbeatsLeaveRingEmpty() throws {
        let home = try makeTempDirectory()
        var paths = ProcessProbe.defaultStatePaths(home: home)
        for name in ["state_5.sqlite-wal", "logs_2.sqlite-wal"] {
            let file = home.appendingPathComponent(".codex/" + name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("heartbeat".utf8).write(to: file)
            paths[.codex, default: []].append(file)
        }
        let rows = ProcessProbe(statePaths: paths).parsePSOutput("""
        PID PPID %CPU RSS COMM ARGS
        601 1 0 1024 app /Applications/Antigravity.app/Contents/MacOS/Antigravity
        602 601 45 1024 app /Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper --type=gpu-process
        603 1 25 1024 app /Applications/Visual Studio Code.app/Contents/MacOS/Electron
        604 1 20 1024 app /Applications/OpenCode.app/Contents/MacOS/OpenCode
        605 1 22 1024 app /Applications/Rex.app/Contents/MacOS/Rex
        606 1 35 1024 app /Applications/magpie.app/Contents/MacOS/magpie
        607 1 0 1024 codex codex app-server-daemon
        """)
        XCTAssertEqual(Set(rows.map(\.kind)), [.antigravity, .vscode, .opencode, .rex, .magpie, .codex])
        XCTAssertTrue(rows.allSatisfy { !$0.isActive && !$0.hasActiveSubagent })
        let snapshot = StatusMerger().merge(processes: rows, hooks: [:], now: Date())
        XCTAssertEqual(snapshot.activeCount, 0)
        XCTAssertTrue(snapshot.agents.allSatisfy { $0.state == .idle })
        var allocator = ActiveSlotAllocator()
        XCTAssertTrue(allocator.allocate(liveAgents: snapshot.agents).isEmpty)
    }

    func testOnlyRecentConversationFilesActivateLiveProcesses() throws {
        let home = try makeTempDirectory()
        let probe = ProcessProbe(statePaths: ProcessProbe.defaultStatePaths(home: home))
        let files = [
            ".claude/projects/demo/session.jsonl",
            ".codex/sessions/2026/12/18/rollout.jsonl",
            ".gemini/antigravity/brain/conv1/.system_generated/logs/transcript.jsonl"
        ].map { home.appendingPathComponent($0) }
        for file in files {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-14)], ofItemAtPath: file.path)
            try Data("{}".utf8).write(to: file.deletingLastPathComponent().appendingPathComponent("metadata.json"))
        }
        XCTAssertFalse(probe.parsePSOutput(psFixture).contains(where: \.isActive))
        for file in files { try Data("{}".utf8).write(to: file) }
        XCTAssertTrue(probe.parsePSOutput("").isEmpty)
        let active = probe.parsePSOutput(psFixture).filter(\.isActive)
        XCTAssertEqual(Set(active.map(\.kind)), [.claudeCode, .codex, .antigravity])
    }

    private func stepDatabase(_ statuses: [Int], in directory: URL, name: String = "demo") throws -> URL {
        let file = directory.appendingPathComponent(name + ".db")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        let schema = "CREATE TABLE steps (idx INTEGER PRIMARY KEY, status INTEGER)"
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        for status in statuses {
            let sql = "INSERT INTO steps (status) VALUES (\(status))"
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        return file
    }

    private func checkStepState(_ directory: URL, expected: AgentRunState) throws {
        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        var row = try XCTUnwrap(probe.parsePSOutput(psFixture).first { $0.kind == .antigravity })
        XCTAssertEqual(row.observedState, expected)
        XCTAssertEqual(row.isActive, expected.isActive)
        let now = Date()
        func merged() -> AgentStatusItem? {
            StatusMerger().merge(processes: [row], hooks: [:], now: now).agents.first
        }
        XCTAssertEqual(merged()?.state, expected)
        if expected == .waitingApproval { XCTAssertEqual(merged()?.detail, "等待批准") }
        row.hasActiveSubagent = true
        XCTAssertEqual(merged()?.state, expected == .waitingApproval ? .waitingApproval : .delegating)
    }

    func testAntigravityToolHookFollowsSQLiteApprovalStatus() throws {
        for (status, expected) in [(2, AgentRunState.toolCalling), (9, .waitingApproval)] {
            let directory = try makeTempDirectory()
            _ = try stepDatabase([status], in: directory)
            let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
            let row = try XCTUnwrap(probe.parsePSOutput(psFixture).first { $0.kind == .antigravity })
            XCTAssertEqual(row.observedState, status == 9 ? .waitingApproval : .running)

            let now = Date()
            let hook = HookEventRecord(kind: .antigravity, state: .toolCalling,
                                       expiresAt: now.addingTimeInterval(90))
            let snapshot = StatusMerger().merge(processes: [row],
                                                hooks: [.antigravity: hook], now: now)
            XCTAssertEqual(snapshot.agents.first?.state, expected)
            XCTAssertEqual(snapshot.waitingCount, status == 9 ? 1 : 0)
        }
    }

    func testAntigravityPendingApprovalSurvivesTwoMinutes() throws {
        let directory = try makeTempDirectory()
        let file = try stepDatabase([2, 9], in: directory)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: file.path)
        try checkStepState(directory, expected: .waitingApproval)
    }

    func testAntigravityRunningWithinLastEightSteps() throws {
        let directory = try makeTempDirectory()
        _ = try stepDatabase([9, 3, 3, 3, 3, 3, 3, 7, 2], in: directory)
        try checkStepState(directory, expected: .running)
    }

    func testAntigravityFreshWALSelectsCompletedConversation() throws {
        let directory = try makeTempDirectory()
        let file = try stepDatabase([3, 3], in: directory)
        let other = try stepDatabase([1], in: directory, name: "other")
        let wal = URL(fileURLWithPath: file.path + "-wal")
        try Data().write(to: wal)
        for (url, age) in [(file, 700.0), (other, 30.0), (wal, 1.0)] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        // A newer idle WAL must not hide another active conversation.
        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        let rows = probe.parsePSOutput(psFixture).filter { $0.kind == .antigravity }
        XCTAssertEqual(rows.map(\.sessionId), ["other"])
        XCTAssertEqual(rows.map(\.observedState), [.running])
        try FileManager.default.removeItem(at: other)
        try checkStepState(directory, expected: .idle)
    }

    private func addParentReference(to file: URL, parent: String, root: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var data = Data([0x0a, 0x24])
        data.append(contentsOf: parent.utf8)
        data.append(contentsOf: [0x10, 0x01, 0x32, 0x24])
        data.append(contentsOf: root.utf8)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let sql = "CREATE TABLE parent_references(data BLOB); INSERT INTO parent_references VALUES (X'\(hex)')"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testAntigravitySelfRootParentReferenceIsNotTreatedAsChild() throws {
        let directory = try makeTempDirectory()
        let id = "9fa16288-11be-4a37-bee1-7a297dc2dd13"
        let parent = "79845f01-1dba-4255-a03d-3af42a96f54e"
        let file = try stepDatabase([2], in: directory, name: id)
        try addParentReference(to: file, parent: parent, root: id)
        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        for parentExists in [false, true] {
            if parentExists { _ = try stepDatabase([3], in: directory, name: parent) }
            let rows = probe.parsePSOutput(psFixture).filter { $0.kind == .antigravity }
            XCTAssertEqual(rows.map(\.isSubagent), [false])
            let snapshot = StatusMerger().merge(processes: rows, hooks: [], now: Date())
            XCTAssertEqual(snapshot.agents.map(\.id), ["antigravity:\(id)"])
            XCTAssertEqual(snapshot.agents.map(\.state), [.running])
        }
    }

    func testAntigravityOnlyConfirmedParentSuppressesLiveHook() throws {
        let directory = try makeTempDirectory()
        let id = UUID().uuidString
        let parent = UUID().uuidString
        let file = try stepDatabase([2], in: directory, name: id)
        try addParentReference(to: file, parent: parent, root: parent)
        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        let hook = HookEventRecord(kind: .antigravity, state: .running,
                                   expiresAt: Date().addingTimeInterval(60), sessionId: id)
        for parentExists in [false, true] {
            if parentExists { _ = try stepDatabase([3], in: directory, name: parent) }
            let rows = probe.parsePSOutput(psFixture).filter { $0.kind == .antigravity }
            XCTAssertEqual(rows.map(\.isSubagent), [parentExists])
            let snapshot = StatusMerger().merge(processes: rows, hooks: [hook], now: Date())
            XCTAssertEqual(snapshot.agents.map(\.id), parentExists ? [] : ["antigravity:\(id)"])
        }
    }

    func testConcurrentAntigravityDatabasesExcludeChildAndStaleSessions() throws {
        let directory = try makeTempDirectory()
        _ = try stepDatabase([2], in: directory, name: "conv-1")
        _ = try stepDatabase([9], in: directory, name: "conv-2")
        let stale = try stepDatabase([1], in: directory, name: "stale")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-610)],
                                              ofItemAtPath: stale.path)
        let child = try stepDatabase([9], in: directory, name: "child")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(child.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = "CREATE TABLE parent_references(id TEXT); INSERT INTO parent_references VALUES ('conv-1')"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        let rows = probe.parsePSOutput(psFixture).filter { $0.kind == .antigravity }
        XCTAssertEqual(rows.filter(\.isSubagent).map(\.sessionId), ["child"])
        let parents = rows.filter { !$0.isSubagent }
        XCTAssertEqual(parents.map(\.sessionId), ["conv-1", "conv-2"])
        XCTAssertTrue(parents.allSatisfy(\.isActive))
        XCTAssertEqual(parents.map(\.observedState), [.running, .waitingApproval])
        let childHook = HookEventRecord(kind: .antigravity, state: .running,
                                        expiresAt: Date().addingTimeInterval(60), sessionId: "child")
        let snapshot = StatusMerger().merge(processes: rows, hooks: [childHook], now: Date())
        XCTAssertEqual(snapshot.agents.map(\.id), ["antigravity:conv-2", "antigravity:conv-1"])
    }

    func testAntigravityConversationActivityExpiresAndIgnoresSharedMemory() throws {
        let home = try makeTempDirectory()
        let directory = home.appendingPathComponent(".gemini/antigravity/conversations")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let probe = ProcessProbe(statePaths: ProcessProbe.defaultStatePaths(home: home))
        func active() throws -> Bool {
            try XCTUnwrap(probe.parsePSOutput(psFixture).first { $0.kind == .antigravity }).isActive
        }
        try Data().write(to: directory.appendingPathComponent("demo.db-shm"))
        XCTAssertFalse(try active())
        for ext in ["db-wal", "db", "pb"] {
            let file = directory.appendingPathComponent("demo.\(ext)")
            try Data().write(to: file)
            XCTAssertTrue(try active(), ext)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-14)], ofItemAtPath: file.path)
            XCTAssertFalse(try active(), ext)
        }
    }

    func testAntigravityRecentStepsDirectoryOrChildActivatesProcess() throws {
        let brain = try makeTempDirectory().appendingPathComponent("brain")
        let steps = brain.appendingPathComponent("demo/.system_generated/steps")
        let child = steps.appendingPathComponent("236")
        let probe = ProcessProbe(statePaths: [.antigravity: [brain]])
        func active() throws -> Bool {
            try XCTUnwrap(probe.parsePSOutput(psFixture).first { $0.kind == .antigravity }).isActive
        }
        try FileManager.default.createDirectory(at: steps, withIntermediateDirectories: true)
        XCTAssertTrue(try active())
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let old = Date().addingTimeInterval(-14)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: steps.path)
        XCTAssertTrue(try active())
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: child.path)
        XCTAssertFalse(try active())
    }

    func testIdleStopHookStillShowsDelegatingWhileSubagentActive() {
        let now = Date()
        let hook = HookEventRecord(kind: .antigravity, state: .idle,
                                   expiresAt: now.addingTimeInterval(60), sessionId: "demo")
        var row = ProcessAgentObservation(kind: .antigravity, pid: 901, hasActiveSubagent: true,
                                          observedState: .idle)
        let merger = StatusMerger()
        let waiting = merger.merge(processes: [row], hooks: [hook], now: now)
        XCTAssertEqual(waiting.agents.map(\.state), [.delegating])
        row.observedState = .waitingApproval
        let approval = merger.merge(processes: [row], hooks: [hook], now: now)
        XCTAssertEqual(approval.agents.map(\.state), [.waitingApproval])
        row.observedState = .idle
        row.hasActiveSubagent = false
        let finished = merger.merge(processes: [row], hooks: [hook], now: now)
        XCTAssertEqual(finished.agents.map(\.state), [.idle])
    }

    func testProcessProbeMarksAntigravityDelegatingWhenDatabasesIdleButRexWorkerActive() throws {
        let directory = try makeTempDirectory()
        _ = try stepDatabase([3], in: directory)
        let probe = ProcessProbe(statePaths: [.antigravity: [directory]])
        for parent in [901, 1] {
            let rows = probe.parsePSOutput("""
            PID PPID %CPU RSS COMM ARGS
            901 1 0 1024 language_server_macos /bin/language_server_macos
            902 \(parent) 0 1024 zsh /bin/zsh
            903 902 0 1024 rex rex run --wait -- codex exec task
            904 1 0 1024 server /Applications/Rex Server.app/Contents/MacOS/Rex Server
            905 904 25 1024 codex codex exec task
            906 1 0 1024 claude claude
            """)
            let row = try XCTUnwrap(rows.first { $0.kind == .antigravity })
            XCTAssertTrue(row.isActive)
            XCTAssertTrue(row.hasActiveSubagent)
            XCTAssertEqual(row.observedState, .delegating)
        }
    }

    func testAntigravityDelegatesAcrossRexSocketWithoutActivatingCodexDaemon() throws {
        let home = try makeTempDirectory()
        for path in [".gemini/antigravity/brain/demo/.system_generated/logs/transcript.jsonl",
                     ".codex/sessions/2026/12/18/rollout.jsonl"] {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}\n".utf8).write(to: file)
        }
        let probe = ProcessProbe(statePaths: ProcessProbe.defaultStatePaths(home: home))
        let server = """
        PID PPID %CPU RSS COMM ARGS
        901 1 1 1024 app /Applications/Antigravity.app/Contents/MacOS/Antigravity
        902 901 0 1024 zsh /bin/zsh
        904 1 0 1024 server /Applications/Rex Server.app/Contents/MacOS/Rex Server --daemon
        905 904 25 1024 codex /usr/local/bin/codex exec -m gpt-6.3-astra task
        906 1 1 1024 codex codex app-server-daemon
        """
        let client = "\n903 902 9 1024 rex /usr/local/bin/rex run --wait -- codex exec -m gpt-6.3-astra task"
        let now = Date()
        for fixture in [server + client, server] {
            let rows = probe.parsePSOutput(fixture)
            XCTAssertEqual(rows.first { $0.pid == 905 }?.isSubagent, true)
            XCTAssertEqual(rows.first { $0.pid == 906 }?.isActive, false)
            XCTAssertEqual(rows.first { $0.kind == .rex }?.pid, 904)
            let snapshot = StatusMerger().merge(processes: rows, hooks: [:], now: now)
            XCTAssertEqual(snapshot.activeCount, 1)
            var allocator = ActiveSlotAllocator()
            let displayedRingAgents = allocator.allocate(liveAgents: snapshot.agents)
            XCTAssertEqual(displayedRingAgents.map(\.kind), [.antigravity])
            XCTAssertEqual(displayedRingAgents.map(\.state), [.delegating])
        }
        let interactive = probe.parsePSOutput(server + client + "\n907 1 0 1024 codex codex --resume")
        XCTAssertTrue(interactive.contains { $0.kind == .codex && !$0.isSubagent && $0.isActive })
    }

    func testRexClientAncestorTakesPrecedenceOverRecentAntigravity() throws {
        let file = try makeTempDirectory().appendingPathComponent("transcript.jsonl")
        try Data("{}".utf8).write(to: file)
        let probe = ProcessProbe(statePaths: [.antigravity: [file], .claudeCode: [file]])
        let rows = probe.parsePSOutput("""
        PID PPID %CPU RSS COMM ARGS
        911 1 1 1024 app /Applications/Antigravity.app/Contents/MacOS/Antigravity
        912 1 0 1024 app /Applications/Visual Studio Code.app/Contents/MacOS/Electron
        913 912 0 1024 zsh /bin/zsh
        914 913 0 1024 rex rex run --wait
        915 1 0 1024 server /Applications/Rex Server.app/Contents/MacOS/Rex Server
        916 915 10 1024 claude claude --print task
        """)
        XCTAssertEqual(rows.filter(\.hasActiveSubagent).map(\.kind), [.vscode])
        XCTAssertFalse(rows.contains { $0.kind == .claudeCode && !$0.isSubagent })
    }

    func testAntigravityDelegatesOnlyToVerifiedChild() {
        let probe = ProcessProbe(statePaths: [:])
        let rows = probe.parsePSOutput("""
        PID PPID %CPU RSS COMM ARGS
        701 1 0 1024 app /Applications/Antigravity.app/Contents/MacOS/Antigravity
        702 701 0 1024 claude claude -p hello
        """)
        XCTAssertTrue(rows.contains { $0.kind == .antigravity && $0.isActive && $0.hasActiveSubagent })
        XCTAssertTrue(rows.contains { $0.kind == .claudeCode && $0.isSubagent })
        let snapshot = StatusMerger().merge(processes: rows, hooks: [:], now: Date())
        XCTAssertEqual(snapshot.agents.map(\.kind), [.antigravity])
        XCTAssertEqual(snapshot.agents.map(\.state), [.delegating])
        let unrelated = probe.parsePSOutput(psFixture + "\n702 0 1024 claude claude -p hello")
        XCTAssertFalse(unrelated.contains(where: \.hasActiveSubagent))
    }

    func testParsePSOutputUsesRecentSessionStateForActivity() throws {
        let root = try makeTempDirectory()
        let recentURL = root.appendingPathComponent("recent-session.jsonl")
        let staleURL = root.appendingPathComponent("stale-session.jsonl")
        try Data("recent".utf8).write(to: recentURL)
        try Data("stale".utf8).write(to: staleURL)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: recentURL.path)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-120)],
            ofItemAtPath: staleURL.path
        )

        let output = """
          PID  %CPU    RSS COMM             ARGS
          501   0.2  20000 /Users/example /opt/homebrew/bin/claude --resume
          502   0.3  25000 /Users/example /usr/local/bin/codex app-server
        """
        let probe = ProcessProbe(statePaths: [
            .claudeCode: [recentURL],
            .codex: [staleURL]
        ])
        let observations = probe.parsePSOutput(output)
        let claude = try XCTUnwrap(observations.first { $0.kind == .claudeCode })
        let codex = try XCTUnwrap(observations.first { $0.kind == .codex })
        XCTAssertTrue(claude.isActive)
        XCTAssertFalse(codex.isActive)
    }

    func testParsePSOutputIgnoresEmptyAndUnrelatedOutput() {
        let probe = ProcessProbe(statePaths: [:])
        XCTAssertTrue(probe.parsePSOutput("").isEmpty)
        XCTAssertTrue(
            probe.parsePSOutput("""
              PID  %CPU    RSS COMM             ARGS
                1   0.1  16368 /sbin/launchd    /sbin/launchd
              151   0.0    768 /usr/sbin/distno /usr/sbin/distnoted agent
            """).isEmpty
        )
    }

    func testParsePSOutputRecognizesRexServerAppDaemon() throws {
        // Standalone "Rex Server.app" daemon: the bundle path contains a space,
        // so the plain `rex.app/` check would miss it.
        let probe = ProcessProbe(statePaths: [:])
        let parsed = probe.parsePSOutput("""
          PID  %CPU    RSS COMM             ARGS
          301   0.2  12000 /Applications/Re /Applications/Rex Server.app/Contents/MacOS/Rex Server --daemon
        """)
        XCTAssertEqual(parsed.map(\.kind), [.rex])
        let rex = try XCTUnwrap(parsed.first)
        XCTAssertEqual(rex.pid, 301)
        XCTAssertEqual(rex.cpuPercent, 0.2, accuracy: 0.001)
        XCTAssertTrue(rex.command.contains("Rex Server.app/Contents/MacOS/Rex Server --daemon"))
        XCTAssertFalse(rex.isActive)
    }

    // MARK: - HookServer.parseHTTPRequest

    func testParseHTTPRequest() throws {
        let getRequest = Data("GET /health HTTP/1.1\r\nHost: 127.0.0.1:47321\r\nAccept: */*\r\n\r\n".utf8)
        let parsedGet = try XCTUnwrap(HookServer.parseHTTPRequest(getRequest))
        XCTAssertEqual(parsedGet.method, "GET")
        XCTAssertEqual(parsedGet.path, "/health")
        XCTAssertEqual(parsedGet.body, Data())

        // Query strings and trailing slashes are normalized away.
        let queryRequest = Data("GET /health/?verbose=1 HTTP/1.1\r\n\r\n".utf8)
        let parsedQuery = try XCTUnwrap(HookServer.parseHTTPRequest(queryRequest))
        XCTAssertEqual(parsedQuery.method, "GET")
        XCTAssertEqual(parsedQuery.path, "/health")

        // POST with Content-Length body.
        let body = Data(#"{"agent":"codex","state":"tool_calling","toolName":"Bash"}"#.utf8)
        var postRequest = Data(
            "POST /event HTTP/1.1\r\nHost: 127.0.0.1:47321\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8
        )
        postRequest.append(body)
        let parsedPost = try XCTUnwrap(HookServer.parseHTTPRequest(postRequest))
        XCTAssertEqual(parsedPost.method, "POST")
        XCTAssertEqual(parsedPost.path, "/event")
        XCTAssertEqual(parsedPost.body, body)

        // Incomplete body must wait for more bytes.
        let truncated = postRequest.subdata(in: postRequest.startIndex..<(postRequest.endIndex - 5))
        XCTAssertNil(HookServer.parseHTTPRequest(truncated))

        // Incomplete headers.
        XCTAssertNil(HookServer.parseHTTPRequest(Data("POST /event HTTP/1.1\r\nContent-Length: 10\r\n".utf8)))

        // Unknown route still parses; routing decides 404 later.
        let unknown = try XCTUnwrap(HookServer.parseHTTPRequest(Data("GET /missing HTTP/1.1\r\n\r\n".utf8)))
        XCTAssertEqual(unknown.path, "/missing")

        // LF-only requests are tolerated.
        let lfOnly = try XCTUnwrap(HookServer.parseHTTPRequest(Data("GET /health HTTP/1.1\nHost: x\n\n".utf8)))
        XCTAssertEqual(lfOnly.path, "/health")

        XCTAssertNil(HookServer.parseHTTPRequest(Data()))
        XCTAssertNil(HookServer.parseHTTPRequest(Data("hello world".utf8)))
    }

    // MARK: - HookServer live loopback round-trip

    private func freeLoopbackPort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return nil }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameResult == 0 else { return nil }
        return UInt16(bigEndian: bound.sin_port)
    }

    func testHookServerHealthAndEventEndpoints() async throws {
        let port = try XCTUnwrap(freeLoopbackPort())
        let server = HookServer(port: port)
        try await server.start()

        let healthURL = URL(string: "http://127.0.0.1:\(port)/health")!
        let (healthData, healthResponse) = try await URLSession.shared.data(from: healthURL)
        XCTAssertEqual((healthResponse as? HTTPURLResponse)?.statusCode, 200)
        let healthJSON = try JSONSerialization.jsonObject(with: healthData) as? [String: Any]
        XCTAssertEqual(healthJSON?["ok"] as? Bool, true)
        XCTAssertEqual(healthJSON?["service"] as? String, "SereinBar")

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/event")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"agent":"claude","state":"waiting_approval","projectPath":"/tmp/live","toolName":"Bash"}"#.utf8)
        let (eventData, eventResponse) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((eventResponse as? HTTPURLResponse)?.statusCode, 200)
        let eventJSON = try JSONSerialization.jsonObject(with: eventData) as? [String: Any]
        XCTAssertEqual(eventJSON?["ok"] as? Bool, true)

        let active = await server.activeEvents(now: Date())
        XCTAssertEqual(active[.claudeCode]?.state, .waitingApproval)
        XCTAssertEqual(active[.claudeCode]?.projectPath, "/tmp/live")

        let missingURL = URL(string: "http://127.0.0.1:\(port)/nope")!
        let (_, missingResponse) = try await URLSession.shared.data(from: missingURL)
        XCTAssertEqual((missingResponse as? HTTPURLResponse)?.statusCode, 404)

        await server.stop()
    }

    // MARK: - HookServer payload decoding / state mapping

    func testHookEventPayloadDecoding() throws {
        let payloadJSON = Data(#"{"agent":"codex","state":"tool_calling","projectPath":"/tmp/project","toolName":"Bash","detail":"ls -la","sessionId":"abc123"}"#.utf8)
        let payload = try XCTUnwrap(HookServer.decodePayload(payloadJSON))
        XCTAssertEqual(payload.agent, "codex")
        XCTAssertEqual(payload.state, "tool_calling")
        XCTAssertEqual(payload.projectPath, "/tmp/project")
        XCTAssertEqual(payload.toolName, "Bash")
        XCTAssertEqual(payload.detail, "ls -la")
        XCTAssertEqual(payload.sessionId, "abc123")
        XCTAssertNil(payload.timestamp)

        let withTimestamp = Data(#"{"agent":"claudeCode","state":"running","timestamp":"2026-12-18T11:30:00Z"}"#.utf8)
        let timed = try XCTUnwrap(HookServer.decodePayload(withTimestamp))
        XCTAssertEqual(timed.timestamp, parseISOString("2026-12-18T11:30:00Z"))

        let numericTimestamp = Data(#"{"agent":"claude","state":"running","timestamp":1766057000}"#.utf8)
        let numeric = try XCTUnwrap(HookServer.decodePayload(numericTimestamp))
        XCTAssertEqual(numeric.timestamp, Date(timeIntervalSince1970: 1766057000))

        XCTAssertNil(HookServer.decodePayload(Data()))
        XCTAssertNil(HookServer.decodePayload(Data("not json".utf8)))
        XCTAssertNil(HookServer.decodePayload(Data("{}".utf8)))
    }

    func testHookStateMappingAndTTL() {
        XCTAssertEqual(HookServer.mapState("waiting_approval"), .waitingApproval)
        XCTAssertEqual(HookServer.mapState("waitingApproval"), .waitingApproval)
        XCTAssertEqual(HookServer.mapState("permission"), .waitingApproval)
        XCTAssertEqual(HookServer.mapState("permission_prompt"), .waitingApproval)

        XCTAssertEqual(HookServer.mapState("tool"), .toolCalling)
        XCTAssertEqual(HookServer.mapState("tool_calling"), .toolCalling)
        XCTAssertEqual(HookServer.mapState("toolCalling"), .toolCalling)
        XCTAssertEqual(HookServer.mapState("pre_tool_use"), .toolCalling)

        XCTAssertEqual(HookServer.mapState("running"), .running)
        XCTAssertEqual(HookServer.mapState("thinking"), .running)
        XCTAssertEqual(HookServer.mapState("start"), .running)

        XCTAssertEqual(HookServer.mapState("error"), .error)
        XCTAssertEqual(HookServer.mapState("failed"), .error)

        XCTAssertEqual(HookServer.mapState("idle"), .idle)
        XCTAssertEqual(HookServer.mapState("stop"), .idle)
        XCTAssertEqual(HookServer.mapState("done"), .idle)
        XCTAssertEqual(HookServer.mapState("complete"), .idle)

        XCTAssertEqual(HookServer.ttl(for: .waitingApproval), 600)
        XCTAssertEqual(HookServer.ttl(for: .running), 600)
        XCTAssertEqual(HookServer.ttl(for: .toolCalling), 600)
        XCTAssertEqual(HookServer.ttl(for: .error), 60)
        XCTAssertEqual(HookServer.ttl(for: .idle), 15)
    }

    func testHookServerIngestStoresRecordPrunesAndNotifies() async throws {
        let server = HookServer(port: 47321)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let counter = LockedCounter()
        await server.setOnEvent { counter.increment() }

        await server.ingest(
            payload: HookEventPayload(
                agent: "claude",
                state: "waiting_approval",
                projectPath: "/tmp/proj",
                toolName: "Bash",
                detail: nil
            ),
            now: t0
        )
        XCTAssertEqual(counter.value, 1)

        let active = await server.activeEvents(now: t0.addingTimeInterval(10))
        let record = try XCTUnwrap(active[.claudeCode])
        XCTAssertEqual(record.kind, .claudeCode)
        XCTAssertEqual(record.state, .waitingApproval)
        XCTAssertEqual(record.projectPath, "/tmp/proj")
        XCTAssertEqual(record.toolName, "Bash")
        XCTAssertEqual(record.receivedAt, t0)
        XCTAssertEqual(record.expiresAt, t0.addingTimeInterval(600))

        // Still active one second before expiry.
        let stillActive = await server.activeEvents(now: t0.addingTimeInterval(599))
        XCTAssertNotNil(stillActive[.claudeCode])

        // Pruned exactly at expiry.
        let expired = await server.activeEvents(now: t0.addingTimeInterval(600))
        XCTAssertNil(expired[.claudeCode])

        // Idle events have a short 15s TTL.
        await server.ingest(payload: HookEventPayload(agent: "codex", state: "stop"), now: t0)
        let idleActive = await server.activeEvents(now: t0.addingTimeInterval(10))
        XCTAssertEqual(idleActive[.codex]?.state, .idle)
        let idleExpired = await server.activeEvents(now: t0.addingTimeInterval(16))
        XCTAssertNil(idleExpired[.codex])
    }

    // MARK: - HookInstaller

    func testHookInstallerSnippets() throws {
        let port: UInt16 = 47321

        for (agent, snippet) in [("claudeCode", HookInstaller.claudeSnippet(port: port)),
                                 ("codex", HookInstaller.codexSnippet(port: 50000))] {
            let object = try JSONSerialization.jsonObject(with: Data(snippet.utf8))
            let hooks = try XCTUnwrap((object as? [String: Any])?["hooks"] as? [String: Any])
            let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop"]
                + (agent == "claudeCode" ? ["Notification", "SessionEnd"] : [])
            for event in events {
                let groups = try XCTUnwrap(hooks[event] as? [[String: Any]])
                let entries = try XCTUnwrap(groups.first?["hooks"] as? [[String: String]])
                let command = try XCTUnwrap(entries.first?["command"])
                XCTAssertTrue(command.contains("~/.config/serein-bar/report_status.py --agent \(agent) --event \(event)"))
                XCTAssertTrue(command.contains("SEREIN_HOOK_PORT=\(agent == "codex" ? 50000 : 47321)"))
            }
        }

        let testCommand = HookInstaller.testCurlCommand(port: port)
        XCTAssertTrue(testCommand.hasPrefix("curl -s -X POST http://127.0.0.1:47321/event"))
        XCTAssertTrue(testCommand.contains("-H 'Content-Type: application/json'"))
        XCTAssertFalse(testCommand.hasSuffix("&"))
    }

    // MARK: - StatusMerger

    func testMergePriorityRules() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let processes: [ProcessAgentObservation] = [
            ProcessAgentObservation(kind: .claudeCode, pid: 101, cpuPercent: 12, memoryMB: 100, command: "claude", isActive: true),
            ProcessAgentObservation(kind: .codex, pid: 102, cpuPercent: 5, memoryMB: 50, command: "codex", isActive: false),
            ProcessAgentObservation(kind: .opencode, pid: 103, cpuPercent: 20, memoryMB: 80, command: "opencode", isActive: true)
        ]
        let hooks: [AgentKind: HookEventRecord] = [
            .claudeCode: HookEventRecord(
                kind: .claudeCode,
                state: .waitingApproval,
                projectPath: "/tmp/project",
                toolName: "Bash",
                detail: nil,
                receivedAt: now.addingTimeInterval(-3),
                expiresAt: now.addingTimeInterval(297)
            )
        ]

        let snapshot = StatusMerger().merge(processes: processes, hooks: hooks, now: now)

        XCTAssertEqual(snapshot.agents.map(\.kind), [.claudeCode, .opencode, .codex])

        let claude = snapshot.agents[0]
        XCTAssertEqual(claude.state, .waitingApproval)
        XCTAssertEqual(claude.projectPath, "/tmp/project")
        XCTAssertEqual(claude.detail, "Tool: Bash")
        XCTAssertEqual(claude.pid, 101)
        XCTAssertEqual(claude.cpuPercent, 12)
        XCTAssertEqual(claude.memoryMB, 100)
        XCTAssertEqual(claude.source, .merged)
        XCTAssertEqual(claude.lastActiveAt, now.addingTimeInterval(-3))

        let codex = snapshot.agents[2]
        XCTAssertEqual(codex.state, .idle)
        XCTAssertEqual(codex.pid, 102)
        XCTAssertEqual(codex.source, .process)

        let opencode = snapshot.agents[1]
        XCTAssertEqual(opencode.state, .running)
        XCTAssertEqual(opencode.source, .process)
        XCTAssertEqual(opencode.pid, 103)
        XCTAssertNil(opencode.model)

        XCTAssertEqual(snapshot.activeCount, 2)
        XCTAssertEqual(snapshot.waitingCount, 1)
        XCTAssertEqual(snapshot.errorCount, 0)
        XCTAssertEqual(snapshot.lastUpdatedAt, now)
    }

    func testMergeIgnoresExpiredHook() throws {
        let now = Date()
        let processes: [ProcessAgentObservation] = [
            ProcessAgentObservation(kind: .codex, pid: 200, cpuPercent: 2, memoryMB: 40, command: "codex", isActive: true),
            ProcessAgentObservation(kind: .claudeCode, pid: 201, cpuPercent: 1, memoryMB: 20, command: "claude", isActive: false)
        ]
        let expiredHook = HookEventRecord(
            kind: .claudeCode,
            state: .waitingApproval,
            projectPath: "/tmp/old",
            receivedAt: now.addingTimeInterval(-301),
            expiresAt: now.addingTimeInterval(-1)
        )

        let snapshot = StatusMerger().merge(
            processes: processes,
            hooks: [.claudeCode: expiredHook],
            now: now
        )
        let byKind = Dictionary(uniqueKeysWithValues: snapshot.agents.map { ($0.kind, $0) })

        let codex = try XCTUnwrap(byKind[.codex])
        XCTAssertEqual(codex.state, .running)
        XCTAssertEqual(codex.source, .process)

        // Expired hook is ignored; idle process means idle and no project path.
        let claude = try XCTUnwrap(byKind[.claudeCode])
        XCTAssertEqual(claude.state, .idle)
        XCTAssertEqual(claude.source, .process)
        XCTAssertNil(claude.projectPath)
    }
}

// MARK: - Test support

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

extension CollectorTests {
    private func item(_ kind: AgentKind, _ state: AgentRunState = .running, child: Bool = false) -> AgentStatusItem {
        AgentStatusItem(id: kind.rawValue, kind: kind, name: kind.displayName, state: state, isSubagent: child)
    }

    func testStableSlotsIgnoreOverflowAndReplaceOnlyVacatedSlot() {
        var allocator = ActiveSlotAllocator()
        let a = item(.codex), b = item(.antigravity), c = item(.claudeCode), d = item(.rex, .waitingApproval)
        XCTAssertEqual(allocator.allocate(liveAgents: [a]), [a])
        XCTAssertEqual(allocator.allocate(liveAgents: [b, a]), [a, b])
        XCTAssertEqual(allocator.allocate(liveAgents: [c, b, a]), [a, b, c])
        XCTAssertEqual(allocator.allocate(liveAgents: [d, c, a, b]), [a, b, c])
        let updated = item(.codex, .delegating)
        XCTAssertEqual(allocator.allocate(liveAgents: [d, c, item(.antigravity, .idle), updated]), [updated, d, c])
    }

    func testSlotsExcludeChildrenAndRetainHoleAcrossRefreshes() {
        var allocator = ActiveSlotAllocator()
        let a = item(.codex), b = item(.rex), c = item(.claudeCode, .error)
        XCTAssertEqual(allocator.allocate(liveAgents: [a, b, c]), [a, b, c])
        XCTAssertEqual(allocator.allocate(liveAgents: [c, item(.rex, child: true), a, item(.other, .offline)]), [a, c])
        let d = item(.opencode, .toolCalling)
        XCTAssertEqual(allocator.allocate(liveAgents: [c, d, a, a]), [a, d, c])
        XCTAssertEqual(allocator.allocate(liveAgents: [a, b], maxSlots: 0), [])
        XCTAssertEqual(allocator.allocate(liveAgents: [b, c], maxSlots: 1), [b])
    }

    func testDelegationMappingAndChildHooks() async throws {
        for alias in ["delegating", "delegate", "subagent", "swarm", "calling_agent", "agent_call"] {
            XCTAssertEqual(HookServer.mapState(alias), .delegating)
        }
        XCTAssertTrue(AgentRunState.delegating.isActive)
        XCTAssertGreaterThan(AgentRunState.error.priority, AgentRunState.delegating.priority)
        XCTAssertGreaterThan(AgentRunState.delegating.priority, AgentRunState.toolCalling.priority)
        let json = #"{"agent":"claude","state":"running","isSubagent":true}"#
        let child = try XCTUnwrap(HookServer.decodePayload(Data(json.utf8)))
        XCTAssertTrue(child.isSubagent)
        let server = HookServer()
        let now = Date()
        await server.ingest(payload: child, now: now)
        for tool in ["coding_agent", "invoke_subagent", "SWARM", "codex_exec", "subagent"] {
            await server.ingest(payload: .init(agent: "rex", state: "toolCalling", toolName: tool), now: now)
            let hooks = await server.activeEvents(now: now)
            XCTAssertEqual(hooks[.rex]?.state, .delegating)
            XCTAssertEqual(hooks[.claudeCode]?.isSubagent, true)
            let snapshot = StatusMerger().merge(processes: [], hooks: hooks, now: now)
            XCTAssertEqual(snapshot.agents.map(\.kind), [.rex])
        }
        await server.ingest(payload: .init(agent: "rex", state: "error", toolName: "swarm"), now: now)
        let hooks = await server.activeEvents(now: now)
        XCTAssertEqual(hooks[.rex]?.state, .error)
    }

    func testLegacyModelsDefaultToTopLevel() throws {
        func legacy<T: Codable>(_ value: T) throws -> T {
            let data = try JSONEncoder().encode(value)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            json.removeValue(forKey: "isSubagent")
            json.removeValue(forKey: "hasActiveSubagent")
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertFalse(try legacy(item(.rex, child: true)).isSubagent)
        XCTAssertFalse(try legacy(HookEventPayload(agent: "rex", state: "running")).isSubagent)
        XCTAssertFalse(try legacy(HookEventRecord(kind: .rex, state: .running, expiresAt: Date())).isSubagent)
        XCTAssertFalse(try legacy(ProcessAgentObservation(kind: .rex, pid: 123)).isSubagent)
    }

    func testBridgedChildAndInteractiveClaudeStaySeparate() throws {
        let probe = ProcessProbe(statePaths: [:])
        let processes = probe.parsePSOutput("""
        PID PPID %CPU RSS COMM ARGS
        711 1 12 1024 rex /usr/bin/rex
        712 711 0 1024 node node /usr/bin/coding-mcp-server.js
        713 712 30 1024 claude /usr/bin/claude -p hello
        714 1 1 1024 claude /usr/bin/claude --resume
        """)
        XCTAssertEqual(processes.first { $0.pid == 713 }?.isSubagent, true)
        XCTAssertEqual(processes.first { $0.pid == 714 }?.isSubagent, false)
        let snapshot = StatusMerger().merge(processes: processes, hooks: [:], now: Date())
        XCTAssertEqual(snapshot.agents.map(\.state), [.delegating, .idle])
        XCTAssertEqual(snapshot.agents.map(\.pid), [711, 714])
    }

    func testBridgeActivityRequiresBusyServerOrChildAndPreservesAlerts() {
        let probe = ProcessProbe(statePaths: [:])
        let now = Date()
        func merge(cpu: Int, alert: Bool = false) -> AgentRunState? {
            let rows = probe.parsePSOutput("""
            PID PPID %CPU RSS COMM ARGS
            811 1 12 1024 codex codex app-server
            812 811 \(cpu) 1024 node node /usr/bin/codex-mcp-server
            """)
            let hook = HookEventRecord(kind: .codex, state: .waitingApproval, expiresAt: now.addingTimeInterval(30))
            return StatusMerger().merge(processes: rows,
                                        hooks: alert ? [.codex: hook] : [:], now: now).agents.first?.state
        }
        XCTAssertEqual(merge(cpu: 0), .idle)
        XCTAssertEqual(merge(cpu: 15), .delegating)
        XCTAssertEqual(merge(cpu: 15, alert: true), .waitingApproval)
    }

    func testHeadlessCommandsAreChildrenWithoutParentMetadata() {
        let probe = ProcessProbe(statePaths: [:])
        XCTAssertEqual(probe.parsePSOutput("721 10 1024 claude claude -p hello").first?.isSubagent, true)
        XCTAssertEqual(probe.parsePSOutput("721 10 1024 claude --print hello").first?.isSubagent, true)
        for command in ["claude -p hello", "claude --print hello", "codex exec hello", "codex --subagent"] {
            let rows = probe.parsePSOutput("721 10 1024 cli /usr/bin/\(command)")
            XCTAssertEqual(rows.first?.isSubagent, true, command)
        }
    }

    @MainActor
    func testRingSpansTopHorseshoe() {
        for count in 0...3 {
            let arcs = (0..<max(1, count)).map { MenuBarRingView.outerArc(index: $0, count: count) }
            let offset = count <= 1 ? 360.0 : 0
            XCTAssertEqual(arcs[0].middle - arcs[0].sweep / 2 + offset, 138, accuracy: 0.001)
            XCTAssertEqual(arcs[arcs.count - 1].middle + arcs[arcs.count - 1].sweep / 2 + offset, 402, accuracy: 0.001)
            for (left, right) in zip(arcs, arcs.dropFirst()) {
                XCTAssertEqual(left.sweep, right.sweep)
                XCTAssertEqual(right.middle - left.middle - left.sweep, count == 2 ? 16 : 14, accuracy: 0.001)
            }
        }
    }

    func testDefaultRingSectorColors() {
        let expected: [AgentKind: String] = [
            .codex: "#22C55E", .antigravity: "#A855F7", .claudeCode: "#F97316", .deepseekHarness: "#3B82F6",
            .geminiCLI: "#4285F4", .cursor: "#38BDF8", .windsurf: "#06B6D4", .zed: "#3B82F6",
            .copilot: "#8B5CF6", .cline: "#10B981", .kimiCode: "#0EA5E9", .qwenCode: "#6366F1",
            .minimaxCode: "#EC4899", .devin: "#22D3EE", .droid: "#F97316", .goose: "#14B8A6",
            .pi: "#8B5CF6", .crush: "#F43F5E", .openClaw: "#EF4444", .grok: "#94A3B8",
            .mistralVibe: "#F59E0B", .jetbrains: "#EC4899", .qoder: "#3B82F6",
            .codeBuddy: "#10B981", .hermes: "#F59E0B"
        ]
        for kind in AgentKind.allCases {
            XCTAssertEqual(kind.defaultRingSectorHex, expected[kind] ?? "#9CA3AF", kind.rawValue)
        }
    }
}
