//
//  CollectorProtocols.swift
//  SereinBar
//
//  Stage 1: Collector / probe / hook / merger contracts shared between stages.
//

import Foundation

// MARK: - ProcessAgentObservation

public struct ProcessAgentObservation: Codable, Equatable, Sendable {
    public var kind: AgentKind
    public var sessionId: String?
    public var pid: Int32
    public var cpuPercent: Double
    public var memoryMB: Double
    public var command: String
    public var isActive: Bool
    public var detail: String?
    @DefaultFalse public var isSubagent: Bool
    @DefaultFalse public var hasActiveSubagent: Bool
    public var observedState: AgentRunState?

    public init(
        kind: AgentKind,
        pid: Int32,
        cpuPercent: Double = 0,
        memoryMB: Double = 0,
        command: String = "",
        isActive: Bool = false,
        detail: String? = nil,
        isSubagent: Bool = false,
        hasActiveSubagent: Bool = false,
        observedState: AgentRunState? = nil,
        sessionId: String? = nil
    ) {
        self.kind = kind
        self.sessionId = sessionId
        self.pid = pid
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
        self.command = command
        self.isActive = isActive
        self.detail = detail
        self.isSubagent = isSubagent
        self.hasActiveSubagent = hasActiveSubagent
        self.observedState = observedState
    }
}

// MARK: - HookEventRecord

public struct HookEventRecord: Codable, Equatable, Sendable {
    public var kind: AgentKind
    public var sessionId: String?
    public var parentKind: AgentKind?
    public var dispatchTaskId: String? = nil
    public var sessionTitle: String? = nil
    public var parentSessionId: String?
    public var parentSessionTitle: String? = nil
    public var state: AgentRunState
    public var projectPath: String?
    public var toolName: String?
    public var detail: String?
    public var receivedAt: Date
    public var expiresAt: Date
    @DefaultFalse public var isSubagent: Bool

    public init(
        kind: AgentKind,
        state: AgentRunState,
        projectPath: String? = nil,
        toolName: String? = nil,
        detail: String? = nil,
        receivedAt: Date = Date(),
        expiresAt: Date,
        isSubagent: Bool = false,
        sessionId: String? = nil,
        parentKind: AgentKind? = nil,
        parentSessionId: String? = nil,
        parentSessionTitle: String? = nil,
        sessionTitle: String? = nil,
        dispatchTaskId: String? = nil
    ) {
        self.kind = kind
        self.sessionId = sessionId
        self.parentKind = parentKind
        self.dispatchTaskId = dispatchTaskId
        self.sessionTitle = sessionTitle
        self.parentSessionId = parentSessionId
        self.parentSessionTitle = parentSessionTitle
        self.state = state
        self.projectPath = projectPath
        self.toolName = toolName
        self.detail = detail
        self.receivedAt = receivedAt
        self.expiresAt = expiresAt
        self.isSubagent = isSubagent
    }
}

// MARK: - Collector Protocols

public protocol ProcessProbeProtocol: Sendable {
    func probe() async -> [ProcessAgentObservation]
}

public protocol HookServerProtocol: Sendable {
    var port: UInt16 { get }
    func start() async throws
    func stop() async
    func activeEventRecords(now: Date) async -> [HookEventRecord]
    func setOnEvent(_ handler: (@Sendable () -> Void)?) async
}

public protocol StatusMerging: Sendable {
    func merge(
        processes: [ProcessAgentObservation],
        hooks: [HookEventRecord],
        now: Date,
        hookOnly: Bool,
        dispatchedTasks: [DispatchTaskRecord]
    ) -> DashboardSnapshot
}

public extension StatusMerging {
    func merge(
        processes: [ProcessAgentObservation], hooks: [HookEventRecord], now: Date, hookOnly: Bool
    ) -> DashboardSnapshot {
        merge(processes: processes, hooks: hooks, now: now, hookOnly: hookOnly, dispatchedTasks: [])
    }
}
