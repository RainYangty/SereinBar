//
//  StatusMerger.swift
//  SereinBar
//
//

import Foundation

public struct StatusMerger: StatusMerging, Sendable {

    static let dispatchWindow: TimeInterval = 12

    public init() {}

    public func merge(
        processes: [ProcessAgentObservation],
        hooks: [AgentKind: HookEventRecord],
        now: Date,
        hookOnly: Bool = false,
        dispatchedTasks: [DispatchTaskRecord] = []
    ) -> DashboardSnapshot {
        merge(processes: processes, hooks: Array(hooks.values), now: now,
              hookOnly: hookOnly, dispatchedTasks: dispatchedTasks)
    }

    private struct Instance: Hashable {
        let kind: AgentKind
        let session: String?

        init(_ kind: AgentKind, _ session: String? = nil) {
            self.kind = kind
            self.session = session?.isEmpty == false ? session : nil
        }

        var id: String { session.map { "\(kind.rawValue):\($0)" } ?? kind.rawValue }
    }

    public func merge(
        processes: [ProcessAgentObservation],
        hooks: [HookEventRecord],
        now: Date,
        hookOnly: Bool = false,
        dispatchedTasks: [DispatchTaskRecord] = []
    ) -> DashboardSnapshot {
        let processes = hookOnly ? [] : processes
        let tasks = dispatchedTasks.filter {
            $0.status.isActive || ($0.finishedAt?.addingTimeInterval(Self.dispatchWindow) ?? .distantPast) > now
        }
        let pids = Set(tasks.compactMap(\.pid))
        let processesFiltered = processes.filter { !pids.contains($0.pid) }
        var live: [String: HookEventRecord] = [:]
        var validHooks: [HookEventRecord] = []
        for hook in hooks where hook.expiresAt > now {
            var match = Self.nonEmpty(hook.dispatchTaskId)
            if match == nil, hook.isSubagent {
                let candidates = tasks.filter {
                    $0.status.isActive && $0.targetKind == hook.kind && $0.parentKind == hook.parentKind
                        && Self.nonEmpty($0.parentSessionId) == Self.nonEmpty(hook.parentSessionId)
                }
                if candidates.count == 1 { match = candidates.first?.id }
            }
            if let match {
                if live[match] == nil || live[match]!.receivedAt < hook.receivedAt { live[match] = hook }
            } else {
                validHooks.append(hook)
            }
        }
        var childSessions = Set(processesFiltered.filter(\.isSubagent).map { Instance($0.kind, $0.sessionId) }
            .filter { $0.session != nil })
        for hook in validHooks.filter(\.isSubagent) + live.values {
            let child = Instance(hook.kind, hook.sessionId)
            guard child.session != nil,
                  !(hook.kind == hook.parentKind && hook.sessionId == hook.parentSessionId) else { continue }
            childSessions.insert(child)
        }
        var activeHooks: [Instance: HookEventRecord] = [:]
        for hook in validHooks where !hook.isSubagent {
            let key = Instance(hook.kind, hook.sessionId)
            if childSessions.contains(key) { continue }
            if let old = activeHooks[key], old.receivedAt > hook.receivedAt { continue }
            activeHooks[key] = hook
        }
        var observations: [Instance: ProcessAgentObservation] = [:]
        for row in processesFiltered where !row.isSubagent {
            let key = Instance(row.kind, row.sessionId)
            if let old = observations[key] {
                if old.isActive != row.isActive ? old.isActive : old.cpuPercent >= row.cpuPercent { continue }
            }
            observations[key] = row
        }

        // Kind-wide signals must not create a phantom session alongside named ones.
        var instances = Set(activeHooks.keys).union(observations.keys)
        for kind in Set(instances.map(\.kind)) {
            let generic = Instance(kind)
            let named = instances.filter { $0.kind == kind && $0.session != nil }
            if !named.isEmpty {
                instances.remove(generic)
                // Legacy hooks can be paired unambiguously with a single database.
                if named.count == 1, let key = named.first, activeHooks[key] == nil {
                    activeHooks[key] = activeHooks[generic]
                }
            }
        }

        var items: [AgentStatusItem] = []
        var delegation: [Instance: [AgentStatusItem]] = [:]
        var parentTitles: [Instance: String] = [:]

        func attach(_ child: AgentStatusItem, parent: AgentKind, session: String?, title: String?) {
            let target = Self.nonEmpty(session).map { Instance(parent, $0) }
                ?? activeHooks.filter { $0.key.kind == parent && $0.value.state.isActive }
                    .max { $0.value.receivedAt < $1.value.receivedAt }?.key ?? Instance(parent)
            instances.insert(target)
            delegation[target, default: []].append(child)
            if let title = Self.nonEmpty(title), parentTitles[target] == nil { parentTitles[target] = title }
        }

        for task in tasks {
            let hook = live[task.id]
            let state: AgentRunState
            switch task.status {
            case .queued, .running:
                state = hook?.state == .waitingApproval ? .waitingApproval :
                    (hook?.state == .toolCalling ? .toolCalling : .running)
            case .completed: state = .completed
            case .failed: state = .error
            case .cancelled: state = .idle
            }
            let item = AgentStatusItem(
                id: "dispatch:\(task.id)", kind: task.targetKind, name: task.targetName, state: state,
                model: task.model, projectPath: task.cwd,
                detail: task.status.isActive ? hook.flatMap(Self.hookDetail) : task.errorMessage,
                pid: task.pid, lastActiveAt: task.finishedAt ?? hook?.receivedAt ?? task.startedAt,
                source: .hook, isSubagent: task.parentKind != nil, sessionTitle: task.title,
                dispatchTaskId: task.id, startedAt: task.startedAt
            )
            if let parent = task.parentKind {
                attach(item, parent: parent, session: task.parentSessionId, title: task.parentSessionTitle)
            } else {
                items.append(item)
            }
        }
        for hook in validHooks where hook.isSubagent {
            guard let parent = hook.parentKind else { continue }
            let item = AgentStatusItem(
                id: "child:\(Instance(hook.kind, hook.sessionId).id)", kind: hook.kind,
                name: hook.kind.displayName, state: hook.state, projectPath: hook.projectPath,
                detail: Self.hookDetail(for: hook), lastActiveAt: hook.receivedAt,
                source: .hook, isSubagent: true, sessionTitle: hook.sessionTitle, startedAt: hook.receivedAt
            )
            attach(item, parent: parent, session: hook.parentSessionId, title: hook.parentSessionTitle)
        }

        for key in instances {
            let kind = key.kind
            let hook = activeHooks[key]
            let process = observations[key] ?? observations[Instance(kind)]
            var state: AgentRunState
            let projectPath: String?
            var detail: String?
            var source: StatusSource
            let lastActiveAt: Date?

            if let hook {
                if process?.observedState == .waitingApproval, hook.state.isActive || hook.state == .idle {
                    state = .waitingApproval
                    detail = process?.detail ?? "等待批准"
                } else if hook.state == .idle, process?.hasActiveSubagent == true {
                    state = .delegating
                    detail = process?.detail ?? "等待子任务完成"
                } else {
                    state = hook.state
                    detail = Self.hookDetail(for: hook)
                }
                projectPath = hook.projectPath
                source = process != nil ? .merged : .hook
                lastActiveAt = hook.receivedAt
            } else if let process, let observed = process.observedState {
                state = observed == .idle && process.hasActiveSubagent ? .delegating : observed
                projectPath = nil
                detail = process.detail
                source = .process
                lastActiveAt = state.isActive ? now : nil
            } else if delegation[key] != nil {
                state = .idle
                projectPath = nil
                detail = nil
                source = .hook
                lastActiveAt = nil
            } else if let process {
                state = process.isActive ? .running : .idle
                projectPath = nil
                detail = process.detail
                source = .process
                lastActiveAt = process.isActive ? now : nil
            } else {
                continue
            }

            if process?.hasActiveSubagent == true, state == .running || state == .toolCalling {
                state = .delegating
            }
            let attached = (delegation[key] ?? []).sorted { lhs, rhs in
                if lhs.state.isActive != rhs.state.isActive { return lhs.state.isActive }
                if (lhs.state == .waitingApproval) != (rhs.state == .waitingApproval) {
                    return lhs.state == .waitingApproval
                }
                if lhs.startedAt == rhs.startedAt { return lhs.id < rhs.id }
                return (lhs.startedAt ?? .distantPast) > (rhs.startedAt ?? .distantPast)
            }
            let active = attached.filter { $0.state.isActive }
            if let first = active.first, state != .waitingApproval,
               state != .error || first.state == .waitingApproval {
                state = first.state == .waitingApproval ? .waitingApproval : .delegating
                detail = active.count == 1
                    ? "委派 \(first.name)\(first.normalizedSessionTitle.map { ": \($0)" } ?? "")"
                    : "委派 \(active.count) 个子任务"
                source = process == nil ? .hook : .merged
            }

            items.append(
                AgentStatusItem(
                    id: key.id,
                    kind: kind,
                    name: kind.displayName,
                    state: state,
                    projectPath: projectPath,
                    detail: detail,
                    pid: process?.pid,
                    cpuPercent: process?.cpuPercent,
                    memoryMB: process?.memoryMB,
                    lastActiveAt: lastActiveAt,
                    source: source,
                    sessionTitle: Self.nonEmpty(hook?.sessionTitle) ?? parentTitles[key],
                    childAgents: attached
                )
            )
        }

        items.sort { lhs, rhs in
            if lhs.state.priority != rhs.state.priority {
                return lhs.state.priority > rhs.state.priority
            }
            if lhs.kind.displayName != rhs.kind.displayName {
                return lhs.kind.displayName < rhs.kind.displayName
            }
            return lhs.id < rhs.id
        }

        return DashboardSnapshot(
            agents: items,
            activeCount: items.filter { $0.state.isActive }.count,
            waitingCount: items.filter { $0.state == .waitingApproval }.count,
            errorCount: items.filter { $0.state == .error }.count,
            lastUpdatedAt: now
        )
    }

    // MARK: - Detail helpers

    private static func hookDetail(for hook: HookEventRecord) -> String? {
        if let detail = nonEmpty(hook.detail) {
            return detail
        }
        if let tool = nonEmpty(hook.toolName) {
            return "Tool: \(tool)"
        }
        switch hook.state {
        case .waitingApproval: return "Waiting approval"
        case .delegating: return "Delegating"
        case .toolCalling: return "Calling tool"
        case .running: return "Running"
        case .error: return "Error"
        case .completed: return "Completed"
        case .idle: return "Idle"
        case .offline: return "Offline"
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
