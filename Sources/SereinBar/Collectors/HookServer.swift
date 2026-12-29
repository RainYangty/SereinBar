//
//  HookServer.swift
//  SereinBar
//
//  Stage 2A: Loopback-only HTTP listener for agent lifecycle hooks.
//

import Foundation
import Network

public actor HookServer: HookServerProtocol {

    public nonisolated let port: UInt16

    private var listener: NWListener?
    private var events: [String: HookEventRecord] = [:]
    private struct CachedTitle {
        var title: String
        var isFallback: Bool
        var updatedAt: Date
    }
    private var knownTitles: [String: CachedTitle] = [:]
    private struct CachedParent {
        let parentKind: AgentKind
        let parentSessionId: String?
        let parentSessionTitle: String?
        let updatedAt: Date
    }
    private var knownParents: [String: CachedParent] = [:]
    private static let parentTTL: TimeInterval = 1800
    private var onEvent: (@Sendable () -> Void)?

    private nonisolated let queue = DispatchQueue(
        label: "com.serein.SereinBar.HookServer",
        qos: .userInitiated
    )

    private var dispatcher: (any AgentDispatching)?

    public func setDispatcher(_ dispatcher: any AgentDispatching) {
        self.dispatcher = dispatcher
    }

    public init(port: UInt16 = 47321, dispatcher: (any AgentDispatching)? = nil) {
        self.dispatcher = dispatcher
        self.port = port
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard listener == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw HookServerError.invalidPort
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Bind strictly to the IPv4 loopback interface.
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener = try NWListener(using: parameters)
        let callbackQueue = queue

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ContinuationGate(continuation)
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    newListener.stateUpdateHandler = nil
                    gate.resume()
                case .failed(let error):
                    newListener.stateUpdateHandler = nil
                    newListener.cancel()
                    gate.fail(error)
                case .cancelled:
                    gate.fail(HookServerError.cancelled)
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: callbackQueue)
                Task { [weak self] in
                    await self?.handle(connection)
                }
            }
            newListener.start(queue: callbackQueue)
        }

        self.listener = newListener
    }

    public func stop() async {
        listener?.cancel()
        listener = nil
    }

    public func setOnEvent(_ handler: (@Sendable () -> Void)?) async {
        onEvent = handler
    }

    // MARK: - Events

    public static func normalizedTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        for line in raw.split(whereSeparator: \.isNewline) {
            let title = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !title.isEmpty { return title.count > 80 ? String(title.prefix(79)) + "…" : title }
        }
        return nil
    }

    public func activeEvents(now: Date) async -> [AgentKind: HookEventRecord] {
        prune(now: now)
        return Dictionary(events.values.map { ($0.kind, $0) },
                          uniquingKeysWith: { $0.receivedAt > $1.receivedAt ? $0 : $1 })
    }

    public func activeEventRecords(now: Date) async -> [HookEventRecord] {
        prune(now: now)
        return Array(events.values)
    }

    /// Stores a hook payload and notifies the `onEvent` callback. Internal so
    /// tests can exercise TTL/pruning without opening a socket.
    func ingest(payload: HookEventPayload, now: Date) {
        let kind = AgentKind.from(rawAgent: payload.agent)
        var state = Self.mapState(payload.state)
        if state == .running || state == .toolCalling,
           let tool = payload.toolName?.lowercased(),
           ["coding_agent", "subagent", "swarm", "codex_"].contains(where: tool.contains) {
            state = .delegating
        }
        let parentKind = payload.parentAgent.flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : AgentKind.from(rawAgent: $0)
        }
        let parentSession = payload.parentSessionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let receivedAt = payload.timestamp ?? now
        var record = HookEventRecord(
            kind: kind,
            state: state,
            projectPath: payload.projectPath,
            toolName: payload.toolName,
            detail: payload.detail,
            receivedAt: receivedAt,
            expiresAt: receivedAt.addingTimeInterval(Self.ttl(for: state)),
            isSubagent: payload.isSubagent || parentKind != nil,
            sessionId: payload.sessionId,
            parentKind: parentKind,
            parentSessionId: parentSession?.isEmpty == false ? parentSession : nil,
            parentSessionTitle: Self.normalizedTitle(payload.parentSessionTitle),
            dispatchTaskId: payload.dispatchTaskId
        )
        let reference = max(now, receivedAt)
        let session = payload.sessionId.flatMap { $0.isEmpty ? nil : $0 }
        let sessionKey = session.map { "\(kind.rawValue)::\($0)" } ?? kind.rawValue
        let dispatchID = record.dispatchTaskId.flatMap { $0.isEmpty ? nil : $0 }
        let isSameSessionChild = record.parentKind == kind && record.parentSessionId == session
        let canPromote = session != nil && !isSameSessionChild && dispatchID == nil
        if canPromote, let cached = knownParents[sessionKey],
           reference.timeIntervalSince(cached.updatedAt) <= Self.parentTTL {
            record.isSubagent = true
            record.parentKind = record.parentKind ?? cached.parentKind
            record.parentSessionId = record.parentSessionId ?? cached.parentSessionId
            record.parentSessionTitle = record.parentSessionTitle ?? cached.parentSessionTitle
        }
        let key: String
        if let dispatchID {
            key = "dispatch::" + dispatchID
        } else if record.isSubagent {
            let identifier = session ?? record.parentKind?.rawValue ?? "default"
            key = "child::\(kind.rawValue)::\(identifier)::\(record.parentSessionId ?? "")"
        } else {
            key = sessionKey
        }
        if let existing = events[key], existing.receivedAt > receivedAt {
            prune(now: reference)
            return
        }

        let incoming = Self.normalizedTitle(payload.sessionTitle)
        if canPromote, record.parentKind != nil {
            events.removeValue(forKey: sessionKey)
            var previousTitle = knownTitles.removeValue(forKey: sessionKey)
            for (oldKey, child) in events where oldKey != key && child.isSubagent
                && child.kind == kind && child.sessionId == session && oldKey.hasPrefix("child::")
                && !(child.parentKind == kind && child.parentSessionId == session) {
                events.removeValue(forKey: oldKey)
                previousTitle = knownTitles.removeValue(forKey: oldKey) ?? previousTitle
            }
            if incoming == nil, knownTitles[key] == nil {
                knownTitles[key] = previousTitle
            }
        }
        if let incoming {
            if knownTitles[key] == nil || !payload.sessionTitleFallback {
                knownTitles[key] = CachedTitle(title: incoming, isFallback: payload.sessionTitleFallback,
                                               updatedAt: receivedAt)
            } else {
                knownTitles[key]?.updatedAt = receivedAt
            }
        } else if knownTitles[key] != nil {
            knownTitles[key]?.updatedAt = receivedAt
        }
        record.sessionTitle = knownTitles[key]?.title ?? events[key]?.sessionTitle
        if let parentKind = record.parentKind {
            let parentKey = record.parentSessionId.map { "\(parentKind.rawValue)::\($0)" } ?? parentKind.rawValue
            if let title = record.parentSessionTitle,
               knownTitles[parentKey] == nil || payload.parentSessionTitle != nil {
                knownTitles[parentKey] = CachedTitle(title: title, isFallback: false, updatedAt: receivedAt)
            }
            record.parentSessionTitle = knownTitles[parentKey]?.title
            if canPromote {
                knownParents[sessionKey] = CachedParent(parentKind: parentKind,
                                                        parentSessionId: record.parentSessionId,
                                                        parentSessionTitle: record.parentSessionTitle,
                                                        updatedAt: receivedAt)
                if knownParents.count > 256,
                   let oldest = knownParents.min(by: { $0.value.updatedAt < $1.value.updatedAt }) {
                    knownParents.removeValue(forKey: oldest.key)
                }
            }
        }
        if knownTitles.count > 256,
           let oldest = knownTitles.min(by: { $0.value.updatedAt < $1.value.updatedAt }) {
            knownTitles.removeValue(forKey: oldest.key)
        }
        events[key] = record
        prune(now: reference)
        if let onEvent {
            onEvent()
        }
    }

    private func prune(now: Date) {
        events = events.filter { $0.value.expiresAt > now }
        knownParents = knownParents.filter { now.timeIntervalSince($0.value.updatedAt) <= Self.parentTTL }
    }

    // MARK: - Connection handling

    private func handle(_ connection: NWConnection) async {
        let timeoutItem = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + 5.0, execute: timeoutItem)

        var buffer = Data()
        for _ in 0..<32 {
            let chunk = await Self.receiveChunk(from: connection)
            if let data = chunk.data, !data.isEmpty {
                buffer.append(data)
            }
            if let request = Self.parseRequest(buffer) {
                timeoutItem.cancel()
                let response = await responseData(for: request)
                await Self.sendResponse(response, on: connection)
                return
            }
            if chunk.isComplete || chunk.error != nil { break }
            if buffer.count > 1_048_576 { break }
        }

        timeoutItem.cancel()
        connection.cancel()
    }

    private struct Request {
        let method: String
        let path: String
        let body: Data
        let query: [URLQueryItem]
        let localClient: Bool

        func value(_ key: String) -> String? { query.first { $0.name == key }?.value }
        func flag(_ key: String) -> Bool { value(key) == "1" || value(key)?.lowercased() == "true" }
    }

    private struct DispatchResponse: Encodable {
        var ok = true
        var agents: [DispatchAgentProfile]?
        var tasks: [DispatchTaskRecord]?
        var task: DispatchTaskRecord?
        var error: String?
    }

    private func dispatchResponse(_ request: Request) async -> Data {
        func reply(_ status: Int, _ result: DispatchResponse) -> Data {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let body = (try? encoder.encode(result)).map { String(decoding: $0, as: UTF8.self) }
            return Self.httpResponse(status: body == nil ? 500 : status,
                                     reason: HTTPURLResponse.localizedString(forStatusCode: status),
                                     json: body ?? #"{"ok":false,"error":"encoding failed"}"#)
        }
        func failure(_ status: Int, _ message: String) -> Data {
            reply(status, DispatchResponse(ok: false, error: message))
        }
        guard request.localClient else { return failure(403, "Local clients only") }
        guard let dispatcher else { return failure(503, "Dispatcher unavailable") }
        switch (request.method, request.path) {
        case ("GET", "/dispatch/agents"):
            return reply(200, DispatchResponse(agents: await dispatcher.availableAgents()))
        case ("POST", "/dispatch/run"):
            do {
                let run = try JSONDecoder().decode(DispatchRunRequest.self, from: request.body)
                let task = try await dispatcher.startTask(run)
                guard run.wait == true else { return reply(202, DispatchResponse(task: task)) }
                let timeout = min(3600, max(10, run.timeoutSeconds ?? 600)) + 2
                let result = await dispatcher.waitForTask(id: task.id, timeoutSeconds: timeout)
                return reply(200, DispatchResponse(task: result ?? task))
            } catch is DecodingError {
                return failure(400, "Invalid dispatch request")
            } catch let error as DispatchError {
                switch error {
                case .agentDisabled: return failure(403, error.localizedDescription)
                case .unknownAgent, .agentNotInstalled: return failure(404, error.localizedDescription)
                default: return failure(400, error.localizedDescription)
                }
            } catch {
                return failure(500, error.localizedDescription)
            }
        case ("GET", "/dispatch/tasks"):
            var tasks = await dispatcher.allTasks()
            if request.flag("activeOnly") { tasks.removeAll { !$0.status.isActive } }
            return reply(200, DispatchResponse(tasks: tasks))
        default:
            let parts = request.path.split(separator: "/")
            guard parts.count >= 3, parts[1] == "tasks" else { return failure(404, "Unknown route") }
            let id = String(parts[2])
            let task: DispatchTaskRecord?
            if request.method == "GET", parts.count == 3 {
                let timeout = request.value("timeout").flatMap(Double.init) ?? 25
                let seconds = request.flag("wait") ? min(30, max(0.1, timeout)) : 0
                task = await dispatcher.waitForTask(id: id, timeoutSeconds: seconds)
            } else if request.method == "POST", parts.count == 4, parts[3] == "cancel" {
                task = await dispatcher.cancelTask(id: id)
            } else {
                return failure(404, "Unknown route")
            }
            guard let task else { return failure(404, "Unknown task") }
            return reply(200, DispatchResponse(task: task))
        }
    }

    private func responseData(for request: Request) async -> Data {
        if request.path.hasPrefix("/dispatch/") { return await dispatchResponse(request) }
        switch (request.method.uppercased(), request.path) {
        case ("GET", "/health"):
            return Self.httpResponse(
                status: 200,
                reason: "OK",
                json: #"{"ok":true,"service":"SereinBar"}"#
            )
        case ("POST", "/event"):
            guard let payload = Self.decodePayload(request.body) else {
                return Self.httpResponse(
                    status: 400,
                    reason: "Bad Request",
                    json: #"{"ok":false,"error":"invalid payload"}"#
                )
            }
            ingest(payload: payload, now: Date())
            return Self.httpResponse(status: 200, reason: "OK", json: #"{"ok":true}"#)
        default:
            return Self.httpResponse(
                status: 404,
                reason: "Not Found",
                json: #"{"ok":false,"error":"not found"}"#
            )
        }
    }

    private static func receiveChunk(from connection: NWConnection) async -> (data: Data?, isComplete: Bool, error: NWError?) {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                continuation.resume(returning: (data, isComplete, error))
            }
        }
    }

    private static func sendResponse(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in
                connection.cancel()
                continuation.resume()
            })
        }
    }

    // MARK: - HTTP parsing

    /// Minimal HTTP/1.1 request parser for loopback hook traffic.
    /// Returns `nil` when the request is incomplete or malformed.
    public static func parseHTTPRequest(_ data: Data) -> (method: String, path: String, body: Data)? {
        guard let request = parseRequest(data) else { return nil }
        return (request.method, request.path, request.body)
    }

    private static func parseRequest(_ data: Data) -> Request? {
        guard !data.isEmpty else { return nil }

        let crlfSeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfSeparator = Data([0x0A, 0x0A])
        guard let separatorRange = data.range(of: crlfSeparator) ?? data.range(of: lfSeparator) else {
            return nil
        }

        let headerData = data.subdata(in: data.startIndex..<separatorRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8)
            ?? String(data: headerData, encoding: .isoLatin1) else {
            return nil
        }

        let lines = headerString
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let requestLine = lines.first else { return nil }

        let parts = requestLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard parts.count >= 2 else { return nil }

        let method = parts[0].uppercased()
        var path = parts[1]
        if let queryIndex = path.firstIndex(of: "?") {
            path = String(path[..<queryIndex])
        }
        if let fragmentIndex = path.firstIndex(of: "#") {
            path = String(path[..<fragmentIndex])
        }
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }

        var localClient = true
        var contentLength: Int?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "origin" || (name == "host" && !["localhost", "127.0.0.1"].contains(
                value.lowercased().components(separatedBy: ":")[0]
            )) { localClient = false }
            if name == "content-length" {
                contentLength = Int(value)
            }
        }

        var body = data.subdata(in: separatorRange.upperBound..<data.endIndex)
        if let contentLength {
            guard contentLength >= 0 else { return nil }
            guard body.count >= contentLength else { return nil }
            if body.count > contentLength {
                let end = body.index(body.startIndex, offsetBy: contentLength)
                body = body.subdata(in: body.startIndex..<end)
            }
        }

        return Request(method: method, path: path, body: body,
                       query: URLComponents(string: parts[1])?.queryItems ?? [], localClient: localClient)
    }

    public static func httpResponse(status: Int, reason: String, json: String) -> Data {
        let body = Data(json.utf8)
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: application/json; charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "\r\n"
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    // MARK: - Payload decoding & mapping

    public static func decodePayload(_ data: Data) -> HookEventPayload? {
        guard !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return dateFromEpoch(seconds)
            }
            if let string = try? container.decode(String.self) {
                if let date = parseISO8601Date(string) { return date }
                if let seconds = Double(string) { return dateFromEpoch(seconds) }
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported date format"
            )
        }
        return try? decoder.decode(HookEventPayload.self, from: data)
    }

    private static func dateFromEpoch(_ value: Double) -> Date {
        if value > 1_000_000_000_000 {
            return Date(timeIntervalSince1970: value / 1000.0)
        }
        return Date(timeIntervalSince1970: value)
    }

    static func parseISO8601Date(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: trimmed) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }

    /// Maps hook state strings to `AgentRunState`.
    public static func mapState(_ raw: String) -> AgentRunState {
        let compact = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        switch compact {
        case "waitingapproval", "waiting", "approval", "needsapproval",
             "permission", "permissionrequest", "permissionprompt", "notification":
            return .waitingApproval
        case "delegating", "delegate", "subagent", "swarm", "callingagent", "agentcall":
            return .delegating
        case "tool", "toolcalling", "toolcall", "tooluse",
             "pretooluse", "posttooluse", "pretool", "posttool":
            return .toolCalling
        case "running", "thinking", "start", "started", "sessionstart",
             "begin", "busy", "working":
            return .running
        case "error", "failed", "failure", "errored":
            return .error
        case "idle", "stop", "stopped", "done", "complete", "completed",
             "finish", "finished", "sessionend", "end":
            return .idle
        default:
            if compact.contains("wait") || compact.contains("approval") || compact.contains("permission") {
                return .waitingApproval
            }
            if compact.contains("tool") { return .toolCalling }
            if compact.contains("error") || compact.contains("fail") { return .error }
            if compact.contains("run") || compact.contains("think") || compact.contains("start") {
                return .running
            }
            if compact.contains("idle") || compact.contains("stop") || compact.contains("done")
                || compact.contains("complete") {
                return .idle
            }
            return .idle
        }
    }

    public static func ttl(for state: AgentRunState) -> TimeInterval {
        switch state {
        case .waitingApproval, .running, .toolCalling, .delegating: return 600
        case .error: return 60
        case .completed, .idle: return 15
        case .offline: return 15
        }
    }
}

// MARK: - Supporting types

public enum HookServerError: Error, LocalizedError {
    case invalidPort
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidPort:
            return "Invalid hook server port."
        case .cancelled:
            return "Hook server was cancelled before it became ready."
        }
    }
}

/// Ensures a checked continuation is resumed exactly once from Network callbacks.
private final class ContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        current?.resume()
    }

    func fail(_ error: Error) {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        current?.resume(throwing: error)
    }
}
