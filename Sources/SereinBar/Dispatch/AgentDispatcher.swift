import Foundation
import Darwin

public enum DispatchMode: String, Codable, CaseIterable, Sendable {
    case readonly, edit
}

public enum DispatchTaskStatus: String, Codable, CaseIterable, Sendable {
    case queued, running, completed, failed, cancelled
    public var isTerminal: Bool { self == .completed || self == .failed || self == .cancelled }
    public var isActive: Bool { self == .queued || self == .running }
}

public struct DispatchAgentProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: String { slug }
    public let slug: String
    public let kind: AgentKind
    public let displayName: String
    public let executablePath: String?
    public let installed: Bool
    public var enabled: Bool

    public init(
        slug: String,
        kind: AgentKind,
        displayName: String,
        executablePath: String? = nil,
        installed: Bool,
        enabled: Bool
    ) {
        self.slug = slug
        self.kind = kind
        self.displayName = displayName
        self.executablePath = executablePath
        self.installed = installed
        self.enabled = enabled
    }
}

public struct DispatchTaskRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let targetKind: AgentKind
    public let targetSlug: String
    public let targetName: String
    public var title: String
    public let mode: DispatchMode
    public let cwd: String
    public let model: String?
    public let parentKind: AgentKind?
    public let parentSessionId: String?
    public let parentSessionTitle: String?
    public var status: DispatchTaskStatus
    public let startedAt: Date
    public var finishedAt: Date?
    public var exitCode: Int32?
    public var output: String
    public var errorMessage: String?
    public var pid: Int32?

    public init(
        id: String,
        targetKind: AgentKind,
        targetSlug: String,
        targetName: String,
        title: String,
        mode: DispatchMode,
        cwd: String,
        model: String? = nil,
        parentKind: AgentKind? = nil,
        parentSessionId: String? = nil,
        parentSessionTitle: String? = nil,
        status: DispatchTaskStatus,
        startedAt: Date,
        finishedAt: Date? = nil,
        exitCode: Int32? = nil,
        output: String = "",
        errorMessage: String? = nil,
        pid: Int32? = nil
    ) {
        self.id = id
        self.targetKind = targetKind
        self.targetSlug = targetSlug
        self.targetName = targetName
        self.title = title
        self.mode = mode
        self.cwd = cwd
        self.model = model
        self.parentKind = parentKind
        self.parentSessionId = parentSessionId
        self.parentSessionTitle = parentSessionTitle
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.exitCode = exitCode
        self.output = output
        self.errorMessage = errorMessage
        self.pid = pid
    }
}

public struct DispatchRunRequest: Codable, Equatable, Sendable {
    public var agent: String
    public var prompt: String
    public var title: String?
    public var cwd: String?
    public var mode: DispatchMode?
    public var model: String?
    public var parentAgent: String?
    public var parentSessionId: String?
    public var parentSessionTitle: String?
    public var wait: Bool?
    public var timeoutSeconds: Double?
    public var depth: Int?

    public init(
        agent: String,
        prompt: String,
        title: String? = nil,
        cwd: String? = nil,
        mode: DispatchMode? = nil,
        model: String? = nil,
        parentAgent: String? = nil,
        parentSessionId: String? = nil,
        parentSessionTitle: String? = nil,
        wait: Bool? = nil,
        timeoutSeconds: Double? = nil,
        depth: Int? = nil
    ) {
        self.agent = agent
        self.prompt = prompt
        self.title = title
        self.cwd = cwd
        self.mode = mode
        self.model = model
        self.parentAgent = parentAgent
        self.parentSessionId = parentSessionId
        self.parentSessionTitle = parentSessionTitle
        self.wait = wait
        self.timeoutSeconds = timeoutSeconds
        self.depth = depth
    }
}

public enum DispatchError: LocalizedError, Equatable {
    case emptyPrompt, agentDisabled, agentNotInstalled, unknownAgent, invalidDirectory, recursionLimitExceeded

    public var errorDescription: String? {
        switch self {
        case .emptyPrompt: return "Prompt cannot be empty."
        case .agentDisabled: return "Agent is disabled."
        case .agentNotInstalled: return "Agent executable not installed."
        case .unknownAgent: return "Unknown dispatch agent."
        case .invalidDirectory: return "Working directory does not exist."
        case .recursionLimitExceeded: return "Dispatch depth must be between 0 and 2."
        }
    }
}

public protocol AgentDispatching: Sendable {
    func availableAgents() async -> [DispatchAgentProfile]
    func setAgentEnabled(_ enabled: Bool, slug: String) async
    func startTask(_ request: DispatchRunRequest) async throws -> DispatchTaskRecord
    func cancelTask(id: String) async -> DispatchTaskRecord?
    func waitForTask(id: String, timeoutSeconds: Double) async -> DispatchTaskRecord?
    func allTasks() async -> [DispatchTaskRecord]
    func activeAndRecentTasks(now: Date, recentWindow: TimeInterval) async -> [DispatchTaskRecord]
    func setOnChange(_ handler: (@Sendable () -> Void)?) async
}

public actor AgentDispatcher: AgentDispatching {
    private static let catalog: [(slug: String, kind: AgentKind, binary: String, name: String)] = [
        ("codex", .codex, "codex", "Codex"),
        ("claude", .claudeCode, "claude", "Claude Code"),
        ("opencode", .opencode, "opencode", "OpenCode"),
        ("deepseek", .deepseekHarness, "dsh", "DeepSeek Harness"),
        ("gemini", .geminiCLI, "gemini", "Gemini CLI"),
        ("copilot", .copilot, "copilot", "GitHub Copilot CLI"),
        ("cursor", .cursor, "cursor-agent", "Cursor"),
        ("qwen", .qwenCode, "qwen", "Qwen Code"),
        ("droid", .droid, "droid", "Droid"),
        ("goose", .goose, "goose", "Goose"),
        ("grok", .grok, "grok", "Grok"),
        ("kimi", .kimiCode, "kimi", "Kimi Code")
    ]
    private let homeDirectory: URL
    private let hookPort: UInt16
    private let searchPaths: [String]
    private let executableOverrides: [String: String]
    private let defaults: UserDefaults
    private let minimumTimeoutSeconds: Double
    private let disabledKey = "SereinBar.dispatchDisabledAgents"
    private var onChange: (@Sendable () -> Void)?
    private var records: [String: DispatchTaskRecord] = [:]
    private struct Running {
        let process: Process
        let output: OutputTail
        let timeout: Task<Void, Never>
    }
    private struct Waiter {
        let continuation: CheckedContinuation<DispatchTaskRecord?, Never>
        let timer: Task<Void, Never>
    }
    private var running: [String: Running] = [:]
    private var waiters: [String: [UUID: Waiter]] = [:]

    public init(
        hookPort: UInt16 = 47321,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        searchPaths: [String]? = nil,
        executableOverrides: [String: String] = [:],
        defaults: UserDefaults = .standard,
        minimumTimeoutSeconds: Double = 10
    ) {
        self.hookPort = hookPort
        self.homeDirectory = homeDirectory
        self.searchPaths = searchPaths ?? HookInstaller.defaultExecutableSearchPaths(homeDirectory: homeDirectory)
        self.executableOverrides = executableOverrides
        self.defaults = defaults
        self.minimumTimeoutSeconds = minimumTimeoutSeconds
    }

    public func setOnChange(_ handler: (@Sendable () -> Void)?) { onChange = handler }

    public func availableAgents() -> [DispatchAgentProfile] {
        let disabled = Set(defaults.stringArray(forKey: disabledKey) ?? [])
        return Self.catalog.map { spec in
            let paths = executableOverrides[spec.slug].map { [$0] }
                ?? searchPaths.map { URL(fileURLWithPath: $0).appendingPathComponent(spec.binary).path }
            let path = paths.first { candidate in
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: candidate, isDirectory: &directory)
                    && !directory.boolValue && FileManager.default.isExecutableFile(atPath: candidate)
            }
            return DispatchAgentProfile(slug: spec.slug, kind: spec.kind, displayName: spec.name,
                                        executablePath: path, installed: path != nil, enabled: !disabled.contains(spec.slug))
        }
    }

    public func setAgentEnabled(_ enabled: Bool, slug: String) {
        guard let spec = Self.catalog.first(where: { $0.kind == AgentKind.from(rawAgent: slug) }) else { return }
        var disabled = Set(defaults.stringArray(forKey: disabledKey) ?? [])
        if enabled { disabled.remove(spec.slug) } else { disabled.insert(spec.slug) }
        defaults.set(disabled.sorted(), forKey: disabledKey)
        onChange?()
    }

    public static func buildCommand(
        slug: String, prompt: String, cwd: String, mode: DispatchMode = .readonly,
        title: String? = nil, model: String? = nil
    ) throws -> (arguments: [String], stdin: String?) {
        let shortModel = model.map { ["-m", $0] } ?? []
        let longModel = model.map { ["--model", $0] } ?? []
        switch AgentKind.from(rawAgent: slug) {
        case .codex:
            let flags = mode == .readonly ? ["-s", "read-only"] : ["--approve-for-me"]
            return (["exec"] + flags + ["--ephemeral", "-C", cwd] + shortModel + ["-"], prompt)
        case .claudeCode:
            return (["-p", "--permission-mode", mode == .edit ? "acceptEdits" : "plan"] + longModel, prompt)
        case .opencode:
            let base = mode == .edit ? ["run", "--auto"] : ["run"]
            return (base + (title.map { ["--title", $0] } ?? []) + longModel + [prompt], nil)
        case .deepseekHarness:
            let flags = mode == .edit ? ["--permission-mode", "workspace-write"] : []
            return (["--profile", "headless"] + flags + ["--approval-policy", "never", "-"], prompt)
        case .geminiCLI, .qwenCode: return (["-p", prompt] + shortModel, nil)
        case .cursor: return (["-p", prompt] + longModel, nil)
        case .copilot, .grok, .kimiCode: return (["-p", prompt], nil)
        case .droid: return (["exec", prompt], nil)
        case .goose: return (["run", "-t", prompt], nil)
        default: throw DispatchError.unknownAgent
        }
    }

    public func startTask(_ request: DispatchRunRequest) throws -> DispatchTaskRecord {
        guard !request.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DispatchError.emptyPrompt
        }
        let depth = request.depth ?? 0
        guard (0..<3).contains(depth) else { throw DispatchError.recursionLimitExceeded }
        let kind = AgentKind.from(rawAgent: request.agent)
        guard let target = availableAgents().first(where: { $0.kind == kind }) else { throw DispatchError.unknownAgent }
        guard let path = target.executablePath else { throw DispatchError.agentNotInstalled }
        guard target.enabled else { throw DispatchError.agentDisabled }
        let cwd = request.cwd ?? homeDirectory.path
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &directory), directory.boolValue else {
            throw DispatchError.invalidDirectory
        }
        let title = HookServer.normalizedTitle(request.title) ?? HookServer.normalizedTitle(request.prompt) ?? target.displayName
        let mode = request.mode ?? .readonly
        let command = try Self.buildCommand(slug: target.slug, prompt: request.prompt, cwd: cwd,
                                            mode: mode, title: title, model: request.model)
        let id = UUID().uuidString
        let parent = request.parentAgent.flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : AgentKind.from(rawAgent: $0)
        }
        var record = DispatchTaskRecord(
            id: id, targetKind: kind, targetSlug: target.slug, targetName: target.displayName,
            title: title, mode: mode, cwd: cwd, model: request.model, parentKind: parent,
            parentSessionId: request.parentSessionId, parentSessionTitle: request.parentSessionTitle,
            status: .running, startedAt: Date()
        )
        var environment = ProcessInfo.processInfo.environment
        var seen = Set<String>()
        let paths = searchPaths + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        environment["PATH"] = paths.filter { seen.insert($0).inserted }.joined(separator: ":")
        environment["SEREIN_HOOK_PORT"] = String(hookPort)
        environment["SEREIN_TASK_TITLE"] = title
        environment["SEREIN_DISPATCH_TASK_ID"] = id
        environment["SEREIN_DISPATCH_DEPTH"] = String(depth + 1)
        environment["SEREIN_PARENT_AGENT"] = parent?.rawValue
        environment["SEREIN_PARENT_SESSION"] = record.parentSessionId

        let process = Process()
        process.environment = environment
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = command.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let output = OutputTail()
        process.standardOutput = output.pipe
        process.standardError = output.pipe
        let input = Pipe()
        process.standardInput = input
        process.terminationHandler = { [weak self] process in
            Task { await self?.exited(id, code: process.terminationStatus, normal: process.terminationReason == .exit) }
        }
        try process.run()
        record.pid = process.processIdentifier
        DispatchQueue.global().async {
            let writer = input.fileHandleForWriting
            defer { try? writer.close() }
            if let text = command.stdin {
                _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? writer.write(contentsOf: Data(text.utf8))
            }
        }
        let seconds = min(3600, max(minimumTimeoutSeconds, request.timeoutSeconds ?? 600))
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self.stop(id, timedOut: true)
        }
        running[id] = Running(process: process, output: output, timeout: timeout)
        records[id] = record
        prune()
        onChange?()
        return record
    }

    private func exited(_ id: String, code: Int32, normal: Bool) {
        guard running[id] != nil else { return }
        records[id]?.exitCode = code
        let success = normal && code == 0
        finish(id, status: success ? .completed : .failed, error: success ? nil : "Process exited with status \(code)")
    }

    @discardableResult
    public func cancelTask(id: String) -> DispatchTaskRecord? {
        stop(id, timedOut: false)
        return records[id]
    }

    private func stop(_ id: String, timedOut: Bool) {
        guard let process = running[id]?.process else { return }
        guard process.isRunning else {
            exited(id, code: process.terminationStatus, normal: process.terminationReason == .exit)
            return
        }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        finish(id, status: timedOut ? .failed : .cancelled, error: timedOut ? "Dispatch timed out" : nil)
    }

    private func finish(_ id: String, status: DispatchTaskStatus, error: String?) {
        guard let job = running.removeValue(forKey: id) else { return }
        job.timeout.cancel()
        records[id]?.output = job.output.snapshot()
        records[id]?.status = status
        records[id]?.finishedAt = Date()
        records[id]?.errorMessage = error
        if let pending = waiters.removeValue(forKey: id) {
            for waiter in pending.values {
                waiter.timer.cancel()
                waiter.continuation.resume(returning: records[id])
            }
        }
        prune()
        onChange?()
    }

    private func prune() {
        let oldest = records.values.filter { $0.status.isTerminal }.sorted {
            ($0.finishedAt ?? $0.startedAt) < ($1.finishedAt ?? $1.startedAt)
        }
        for record in oldest.prefix(max(0, records.count - 100)) { records.removeValue(forKey: record.id) }
    }

    private func current(_ id: String) -> DispatchTaskRecord? {
        var record = records[id]
        if let job = running[id] { record?.output = job.output.snapshot() }
        return record
    }

    public func waitForTask(id: String, timeoutSeconds: Double) async -> DispatchTaskRecord? {
        guard running[id] != nil, timeoutSeconds > 0 else { return current(id) }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let timer = Task {
                    do { try await Task.sleep(for: .seconds(min(timeoutSeconds, 3605))) } catch { return }
                    self.resumeWaiter(id, token)
                }
                waiters[id, default: [:]][token] = Waiter(continuation: continuation, timer: timer)
            }
        } onCancel: {
            Task { await self.resumeWaiter(id, token) }
        }
    }

    private func resumeWaiter(_ id: String, _ token: UUID) {
        guard let waiter = waiters[id]?.removeValue(forKey: token) else { return }
        if waiters[id]?.isEmpty == true { waiters[id] = nil }
        waiter.timer.cancel()
        waiter.continuation.resume(returning: current(id))
    }

    public func allTasks() -> [DispatchTaskRecord] {
        records.keys.compactMap(current).sorted { $0.startedAt > $1.startedAt }
    }

    public func activeAndRecentTasks(now: Date, recentWindow: TimeInterval = 15) -> [DispatchTaskRecord] {
        allTasks().filter { $0.status.isActive || ($0.finishedAt ?? .distantPast) >= now.addingTimeInterval(-recentWindow) }
    }
}

private final class OutputTail: @unchecked Sendable {
    let pipe = Pipe()
    private let queue = DispatchQueue(label: "SereinBar.dispatch.output")
    private let source: DispatchSourceRead
    private var tail = Data()
    private let limit = 65_536

    init() {
        let reader = pipe.fileHandleForReading
        let descriptor = reader.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.drain() }
        source.setCancelHandler { try? reader.close() }
        source.resume()
    }

    deinit { source.cancel() }

    private func drain() {
        guard !source.isCancelled else { return }
        var buffer = [UInt8](repeating: 0, count: 16384)
        for _ in 0..<64 {
            let count = read(pipe.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
            if count == 0 { source.cancel() }
            guard count > 0 else { break }
            tail.append(buffer, count: count)
            if tail.count > limit { tail.removeFirst(tail.count - limit) }
        }
    }

    func snapshot() -> String {
        queue.sync {
            drain()
            let result = String(decoding: tail, as: UTF8.self)
            var bytes = result.utf8.suffix(limit)
            while let first = bytes.first, first & 0xC0 == 0x80 { bytes = bytes.dropFirst() }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
