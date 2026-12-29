//
//  DashboardView.swift
//  SereinBar
//
//  Floating Liquid Glass capsule stack (DuoBar style): each agent, settings
//  section and bottom action is its own frosted capsule,
//  with fully transparent gaps between them.
//

import AppKit
import SwiftUI

func horizontalScrollWheelOffset(
    currentOriginX: CGFloat,
    maxOffset: CGFloat,
    scrollingDeltaX: CGFloat,
    scrollingDeltaY: CGFloat,
    hasPreciseScrollingDeltas: Bool
) -> CGFloat? {
    guard maxOffset > 0.5,
          abs(scrollingDeltaY) > abs(scrollingDeltaX),
          abs(scrollingDeltaY) > 0.01 else {
        return nil
    }

    let scale: CGFloat = hasPreciseScrollingDeltas ? 1 : 14
    let delta = -scrollingDeltaY * scale
    return min(max(0, currentOriginX + delta), maxOffset)
}

struct HorizontalWheelScrollBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> HorizontalWheelScrollView {
        HorizontalWheelScrollView()
    }

    func updateNSView(_ nsView: HorizontalWheelScrollView, context: Context) {}
}

final class HorizontalWheelScrollView: NSView {
    private weak var scrollView: NSScrollView?
    private var localMonitor: Any?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scrollView = enclosingScrollView
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeLocalMonitor()
        guard window != nil else {
            scrollView = nil
            return
        }

        scrollView = enclosingScrollView
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return self.handleScrollWheel(event)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            removeLocalMonitor()
            scrollView = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    deinit {
        removeLocalMonitor()
    }

    @discardableResult
    func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
        handleScrollWheel(
            eventWindow: event.window,
            locationInWindow: event.locationInWindow,
            modifierFlags: event.modifierFlags,
            scrollingDeltaX: event.scrollingDeltaX,
            scrollingDeltaY: event.scrollingDeltaY,
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            phase: event.phase
        ) ? nil : event
    }

    @discardableResult
    func handleScrollWheel(
        eventWindow: NSWindow?,
        locationInWindow: NSPoint,
        modifierFlags: NSEvent.ModifierFlags,
        scrollingDeltaX: CGFloat,
        scrollingDeltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        phase: NSEvent.Phase
    ) -> Bool {
        guard let scrollView = self.scrollView ?? enclosingScrollView,
              let window,
              eventWindow === scrollView.window,
              eventWindow === window,
              !isHiddenOrHasHiddenAncestor,
              !scrollView.isHiddenOrHasHiddenAncestor,
              superview != nil,
              let documentView = scrollView.documentView else {
            return false
        }
        self.scrollView = scrollView
        let point = scrollView.convert(locationInWindow, from: nil)
        guard scrollView.bounds.contains(point),
              !modifierFlags.contains(.shift),
              phase != .cancelled else {
            return false
        }

        let clipView = scrollView.contentView
        let documentWidth = documentView.frame.width
        let clipWidth = clipView.bounds.width
        let maxOffset = max(0, documentWidth - clipWidth)
        guard let newX = horizontalScrollWheelOffset(
            currentOriginX: clipView.bounds.origin.x,
            maxOffset: maxOffset,
            scrollingDeltaX: scrollingDeltaX,
            scrollingDeltaY: scrollingDeltaY,
            hasPreciseScrollingDeltas: hasPreciseScrollingDeltas
        ) else {
            return false
        }

        clipView.scroll(to: NSPoint(x: newX, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
        return true
    }

    private func removeLocalMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}

// MARK: - Console mode

enum ConsoleMode: Equatable {
    case agents
    case settings
}

// MARK: - Height reporting

private struct ConsoleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// Report the presentation height on each spring tick so AppKit follows SwiftUI.
private struct ConsoleHeightReporter: View, Animatable {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    var body: some View {
        Color.clear.preference(key: ConsoleHeightKey.self, value: height)
    }
}

// MARK: - DashboardView

@MainActor
public struct DashboardView: View {
    static let contentWidth: CGFloat = 316
    private static let outerPadding: CGFloat = 8
    static let panelWidth = contentWidth + 2 * outerPadding

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var appState: AppState
    public let onHeightChange: (@MainActor (CGFloat) -> Void)?
    public let onShowOnboarding: (@MainActor () -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var morphNS
    @State private var agentsExpanded = true
    @State private var expandedParentIDs: Set<String> = []

    @State private var mode: ConsoleMode = .agents
    @State private var copiedKey: String?
    @State private var manualCopyExpanded = false
    @State private var dispatchSettingsExpanded = false
    @State private var hooksSettingsExpanded = false

    init(appState: AppState, initialMode: ConsoleMode, dispatchSettingsExpanded: Bool = false,
         onShowOnboarding: (@MainActor () -> Void)? = nil) {
        self.init(appState: appState, onShowOnboarding: onShowOnboarding)
        _mode = State(initialValue: initialMode)
        _dispatchSettingsExpanded = State(initialValue: dispatchSettingsExpanded)
    }

    public init(
        appState: AppState,
        onHeightChange: (@MainActor (CGFloat) -> Void)? = nil,
        onShowOnboarding: (@MainActor () -> Void)? = nil
    ) {
        self.appState = appState
        self.onHeightChange = onHeightChange
        self.onShowOnboarding = onShowOnboarding
    }

    private var runningTestCurl: String {
        let payload = #"{"agent":"claudeCode","state":"running","toolName":"Bash","detail":"Running from SereinBar"}"#
        return "curl -s -X POST http://127.0.0.1:\(appState.hookPort)/event -H 'Content-Type: application/json' -d '\(payload)'"
    }

    public var body: some View {
        VStack(spacing: 8) {
            switch mode {
            case .agents:
                updateBanner
                agentsStack
            case .settings:
                settingsStack
            }

            bottomBar
        }
        .frame(width: Self.contentWidth)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Self.outerPadding)
        .background(
            GeometryReader { proxy in
                ConsoleHeightReporter(height: proxy.size.height)
            }
        )
        .onChange(of: appState.displayedRingAgents.map { "\($0.id):\($0.childAgents.count)" }) {
            expandedParentIDs.formIntersection(
                appState.displayedRingAgents.filter { !$0.childAgents.isEmpty }.map(\.id)
            )
        }
        .onPreferenceChange(ConsoleHeightKey.self) { height in
            guard height > 0 else { return }
            MainActor.assumeIsolated {
                onHeightChange?(height)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func setExpanded(_ expanded: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82)) {
            agentsExpanded = expanded
        }
    }

    // MARK: Agents stack

    @ViewBuilder
    private var agentsStack: some View {
        let agents = appState.displayedRingAgents

        if agents.isEmpty {
            LiquidGlassCapsule(
                height: 56,
                contentPadding: EdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 10)
            ) {
                HStack(spacing: 9) {
                    ZStack {
                        AgentIconWell()
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5) }
                        Image(systemName: "sparkles")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Color(hex: "#1F2937").opacity(0.82))
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("全员摸鱼中")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.primary)
                        let listening = appState.hookServerRunning
                        ConsoleSubtitle(
                            color: listening ? .green : .gray,
                            text: listening
                                ? "LOLLYGAGGING · 本地监听中 · 127.0.0.1:\(appState.hookPort)"
                                : "LOLLYGAGGING · 监听服务未启动"
                        )
                    }
                    Spacer(minLength: 0)
                }
            }
        } else if agentsExpanded {
            VStack(spacing: 8) {
                agentCards(agents, expanded: true)
            }
            .transition(.identity)
        } else {
            HStack(spacing: 8) {
                agentCards(agents, expanded: false)
            }
            .transition(.identity)
        }
    }

    private func toggleChildren(for agentID: String) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
            expandedParentIDs.formSymmetricDifference([agentID])
        }
    }

    private func agentCards(_ agents: [AgentStatusItem], expanded: Bool) -> some View {
        let badges = AgentStatusItem.sessionBadges(for: agents)
        return ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
            Group {
                if expanded {
                    AgentFamilyStack(
                        agent: agent, badge: badges[agent.id], isAnimating: appState.isConsoleVisible,
                        morphNS: morphNS, childrenExpanded: expandedParentIDs.contains(agent.id),
                        onToggleChildren: { toggleChildren(for: agent.id) },
                        onActivate: { appState.activateAgent($0) },
                        onCancel: { appState.cancelDispatchTask(id: $0) }
                    )
                } else {
                    AgentGlassCapsule(item: agent, sessionBadge: badges[agent.id], expanded: false,
                                      isAnimating: appState.isConsoleVisible, morphNS: morphNS) {
                        setExpanded(true)
                    }
                }
            }
            .transaction { transaction in
                if !reduceMotion {
                    // Fold the lowest row first so it clears the rising action bar.
                    let order = expanded ? index : agents.count - 1 - index
                    transaction.animation = transaction.animation?.delay(Double(order) * 0.035)
                }
            }
        }
    }

}

private struct CountPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: String
    var dot: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let dot { Circle().fill(dot).frame(width: 5, height: 5) }
            Text(label)
                .font(.system(size: dot == nil ? 9.5 : 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(dot == nil ? Color.secondary : Color.primary)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Color.primary.opacity(colorScheme == .light ? 0.08 : 0.12), in: Capsule())
        .fixedSize()
    }

}

extension DashboardView {
    private func settingsCard<Content: View>(
        _ title: String, expanded: Binding<Bool>, active: Int, total: Int,
        warning: Bool = false, mcp: String? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        let padding: CGFloat = expanded.wrappedValue ? 12 : 11
        let dot = warning ? Color(hex: "#FF9F0A") : (active > 0 ? Color(hex: "#22C55E") : Color.secondary)
        return LiquidGlassCapsule(
            cornerRadius: 28,
            contentPadding: EdgeInsets(top: padding, leading: 14, bottom: padding, trailing: 12)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                        expanded.wrappedValue.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        CountPill(label: "\(active)/\(total)", dot: dot)
                        if let mcp { CountPill(label: "MCP \(mcp)") }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .rotationEffect(.degrees(expanded.wrappedValue ? 180 : 0))
                    }
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded.wrappedValue {
                    VStack(alignment: .leading, spacing: 8) { content() }
                        .transition(.opacity)
                }
            }
            .foregroundStyle(Color.primary)
        }
    }

    private func importAllButton(empty: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("全部导入")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.accentColor.opacity(empty ? 0.06 : 0.16), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(empty ? 0.14 : 0.30), lineWidth: 0.8))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(empty)
        .opacity(empty ? 0.55 : 1)
    }

    private var dispatchSettingsCapsule: some View {
        let installed = appState.dispatchProfiles.filter(\.installed)
        let enabledCount = installed.filter(\.enabled).count
        let detected = appState.detectedMCPTargets
        let mcpCount = detected.filter { appState.mcpStatuses[$0]?.installed == true }.count
        let summary = "\(mcpCount)/\(detected.count)"
        return settingsCard("Agent 转发调度", expanded: $dispatchSettingsExpanded,
                            active: enabledCount, total: installed.count,
                            mcp: detected.isEmpty ? nil : summary) {
            Text("唤起本机已登录 Agent，无需额外 API Key")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
            DispatchChipRows(appState: appState)
            HStack(spacing: 8) {
                Button { appState.installDispatchTools() } label: {
                    HStack(spacing: 5) {
                        if appState.dispatchCLIInstalled {
                            Circle().fill(Color(hex: "#22C55E")).frame(width: 6, height: 6)
                        }
                        Text(appState.dispatchCLIInstalled ? "更新 CLI" : "安装 CLI")
                    }
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(Color.primary.opacity(0.09), in: Capsule())
                    .contentShape(Capsule())
                }
                .help("安装 ~/.local/bin/serein-dispatch 与共享脚本")
                Button { copyToPasteboard(appState.mcpConfigSnippet, key: "dispatch-mcp") } label: {
                    Text(copiedKey == "dispatch-mcp" ? "已复制 MCP" : "复制 MCP 配置")
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .contentShape(Capsule())
                }
                .help("复制可粘贴到 Claude / Codex / Cursor / OpenCode 的 MCP 配置")
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            if let message = appState.dispatchActionMessage {
                let failed = appState.dispatchActionIsError
                HStack(spacing: 5) {
                    Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(Color(hex: failed ? "#FF3B30" : "#22C55E"))
                    Text(message).foregroundStyle(Color.primary).lineLimit(2)
                }
                .font(.system(size: 10.5, weight: .medium))
            }
        }
    }
}

@MainActor
struct DispatchChipRows: View {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let installed = appState.dispatchProfiles.filter(\.installed)
        let enabledCount = installed.filter(\.enabled).count
        let detected = appState.detectedMCPTargets
        let mcpCount = detected.filter { appState.mcpStatuses[$0]?.installed == true }.count
        let skillCount = detected.filter { appState.mcpStatuses[$0]?.skillInstalled == true }.count
        let summary = "\(mcpCount)/\(detected.count)"
        return VStack(spacing: 6) {
            dispatchChipRow("Agent", icon: "cpu", count: "\(enabledCount)/\(installed.count)") {
                if installed.isEmpty {
                    Text("未检测到本地 CLI").foregroundStyle(Color.secondary)
                } else {
                    ForEach(installed) { profile in
                        agentChip(for: profile)
                    }
                }
            }
            dispatchChipRow("MCP", icon: "puzzlepiece.extension", count: summary) {
                dispatchImportChip(installed: mcpCount, total: detected.count) {
                    appState.installAllMCP()
                }
                .help("一键导入 MCP 调度配置与 Skill")
                ForEach(detected) { target in
                    if let status = appState.mcpStatuses[target] {
                        mcpChip(for: status)
                    }
                }
                if mcpCount > 0 {
                    dispatchRemoveChip { appState.uninstallAllMCP() }
                        .help("移除已检测 Agent 的 MCP 调度配置与配套 Skill，保留 Antigravity 插件内置 Skill")
                }
            }
            dispatchChipRow("Skill", icon: "sparkles", count: "\(skillCount)/\(detected.count)") {
                dispatchImportChip(installed: skillCount, total: detected.count) {
                    appState.installAllSkills()
                }
                .help("将 serein-dispatch Skill 同步导入所有已检测到的本地 Agent")
                ForEach(detected) { target in skillChip(for: target) }
                if appState.hasRemovableSkills {
                    dispatchRemoveChip { appState.uninstallAllSkills() }
                        .help("移除所有独立安装的调度 Skill，保留 Antigravity 插件内置 Skill")
                }
            }
        }
    }

    private func dispatchChipRow<Chips: View>(
        _ title: String, icon: String, count: String, @ViewBuilder chips: () -> Chips
    ) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 34, alignment: .leading)
                CountPill(label: count)
            }
            .frame(width: 96, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) { chips() }
                    .padding(.trailing, 12)
                    .frame(height: 26)
                    .background(HorizontalWheelScrollBridge())
            }
            .buttonStyle(.plain)
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 12)
                }
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .lineLimit(1)
        .frame(height: 26)
    }

    private func dispatchImportChip(installed: Int, total: Int, action: @escaping () -> Void) -> some View {
        let empty = total == 0
        return Button(action: action) {
            Text(!empty && installed == total ? "全部更新" : "全部导入")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Color.accentColor.opacity(empty ? 0.06 : 0.15), in: Capsule())
                .contentShape(Capsule())
        }
        .disabled(empty)
        .opacity(empty ? 0.55 : 1)
    }

    private func dispatchRemoveChip(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("移除全部")
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
    }

    private func selectableChip(
        kind: AgentKind, name: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        let label: String
        switch kind {
        case .deepseekHarness: label = "DeepSeek"
        case .copilot: label = "Copilot CLI"
        default: label = name
        }
        let green = Color(hex: "#22C55E")
        let fill = selected ? green.opacity(colorScheme == .light ? 0.14 : 0.20)
            : Color.primary.opacity(colorScheme == .light ? 0.07 : 0.12)
        let stroke = selected ? green.opacity(0.35) : Color.primary.opacity(0.10)
        return Button(action: action) {
            HStack(spacing: 4) {
                AgentBrandIcon(kind: kind, size: 13)
                Text(label)
                    .foregroundStyle(Color.primary)
                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? green : Color.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .fixedSize()
    }

    private func agentChip(for profile: DispatchAgentProfile) -> some View {
        let action = "点击\(profile.enabled ? "禁用" : "启用")唤起 \(profile.displayName)"
        return selectableChip(kind: profile.kind, name: profile.displayName, selected: profile.enabled) {
            appState.setDispatchAgentEnabled(!profile.enabled, slug: profile.slug)
        }
        .accessibilityLabel(action)
        .help("\(action)\n\(profile.executablePath ?? profile.slug)")
    }

    private func mcpChip(for status: MCPTargetStatus) -> some View {
        let target = status.target
        let action = "点击\(status.installed ? "移除" : "导入") \(target.displayName) MCP 调度配置"
        let config = "MCP: \(status.configPath) · \(status.installed ? "已接入" : "未接入")"
        let skill = "Skill: \(status.skillPath) · \(status.skillInstalled ? "已导入" : "未导入")"
        return selectableChip(kind: target.agentKind, name: target.displayName, selected: status.installed) {
            appState.toggleMCP(for: target)
        }
        .accessibilityLabel(action)
        .help("\(action)\n\(config)\n\(skill)")
        .contextMenu {
            if status.installed {
                Button("更新 \(target.displayName) MCP") { appState.installMCP(for: target) }
                Button("移除 \(target.displayName) MCP") { appState.uninstallMCP(for: target) }
            }
        }
    }

    private func skillChip(for target: MCPDispatchTarget) -> some View {
        let status = appState.mcpStatuses[target]
        let installed = status?.skillInstalled == true
        let pluginOnly = appState.isPluginOnlySkill(for: target)
        let standalone = appState.hookHomeDirectory.appendingPathComponent(target.skillRelativePath).path
        let path = installed && !pluginOnly ? standalone : (status?.skillPath ?? standalone)
        let action = pluginOnly ? "随 Antigravity 插件内置，点击同步最新 Skill"
            : "点击\(installed ? "移除" : "导入") \(target.displayName) 调度 Skill"
        return selectableChip(kind: target.agentKind, name: target.displayName, selected: installed) {
            appState.toggleSkill(for: target)
        }
        .accessibilityLabel(action)
        .help("\(action)\n\(path)")
    }

}

extension DashboardView {
    private var hooksQuickCopyCapsule: some View {
        let detected = appState.detectedHookTargets
        let installed = detected.compactMap { appState.hookStatuses[$0] }.filter(\.installed)
        return settingsCard("Hook / 插件导入", expanded: $hooksSettingsExpanded,
                            active: installed.count, total: detected.count,
                            warning: installed.contains { $0.warningLabel != nil }) {
            HStack {
                Text("已检测 \(detected.count) 个本地 Agent")
                    .font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                Spacer(minLength: 0)
                importAllButton(empty: detected.isEmpty) { appState.installAllHooks() }
                    .help("一键导入已检测到的本地 Agent Hook / 插件")
            }
            if detected.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                    Text("未检测到可自动导入的本地 Agent")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            } else {
                ForEach(detected) { target in
                    HookTargetRow(appState: appState, target: target)
                }
            }

            if let message = appState.hookActionMessage {
                HStack(spacing: 5) {
                    Image(systemName: appState.hookActionIsError
                          ? "exclamationmark.circle.fill"
                          : "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(appState.hookActionIsError ? Color(hex: "#FF453A") : Color(hex: "#22C55E"))
                    Text(message)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }

            DisclosureGroup(isExpanded: $manualCopyExpanded) {
                VStack(alignment: .leading, spacing: 4) {
                    hookRow(
                        key: "claude",
                        kind: .claudeCode,
                        title: "Claude Code",
                        snippet: HookInstaller.claudeSnippet(port: appState.hookPort)
                    )
                    hookRow(
                        key: "codex",
                        kind: .codex,
                        title: "Codex",
                        snippet: HookInstaller.codexSnippet(port: appState.hookPort)
                    )
                    hookRow(
                        key: "curl",
                        kind: nil,
                        title: "Test curl · 等待确认",
                        snippet: HookInstaller.testCurlCommand(port: appState.hookPort)
                    )
                    hookRow(
                        key: "curlRunning",
                        kind: nil,
                        title: "Test curl · 运行中",
                        snippet: runningTestCurl
                    )
                }
                .padding(.top, 4)
            } label: {
                Text("手动复制 / 测试命令")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.secondary)
            }
            .tint(Color.secondary)
        }
    }

}

@MainActor
struct HookTargetRow: View {
    @ObservedObject var appState: AppState
    let target: HookTarget
    var trustLabel = "终端授权"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let status = appState.hookStatuses[target]
        let installed = status?.installed ?? false
        let needsTrust = installed && (status?.needsTrust ?? false)
        let hasWarning = installed && (status?.warningLabel != nil)

        return HStack(spacing: 8) {
            AgentBrandIcon(kind: target.agentKind, size: 17)

            Text(target.displayName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Circle()
                    .fill(
                        hasWarning
                            ? Color(hex: "#FF9F0A")
                            : (installed ? Color(hex: "#22C55E") : Color.secondary.opacity(0.5))
                    )
                    .frame(width: 5, height: 5)
                Text(
                    hasWarning
                        ? (status?.warningLabel ?? "待信任")
                        : (installed ? "已接入" : "未接入")
                )
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fixedSize()
            }
            .help(status?.warningDetail ?? (needsTrust ? "Codex Hook 尚未在终端完成首次信任授权" : (status?.configPath ?? target.displayName)))

            if needsTrust {
                Button {
                    appState.launchCodexTrustInTerminal()
                } label: {
                    Text(trustLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.accentColor.opacity(0.20)))
                        .overlay(
                            Capsule().strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.8)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("打开终端运行 codex 以确认首次 Hook 信任")
            }

            Button {
                appState.installHook(for: target)
            } label: {
                Text(installed ? "更新" : "导入")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14))
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14),
                            lineWidth: 0.8
                        )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(installed ? "更新 \(target.displayName) Hook" : "导入 \(target.displayName) Hook")

            if installed {
                Button {
                    appState.uninstallHook(for: target)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("移除 \(target.displayName) Hook / 插件")
            }
        }
        .padding(.vertical, 3)
    }

}

extension DashboardView {
    private func hookRow(key: String, kind: AgentKind?, title: String, snippet: String) -> some View {
        let copied = copiedKey == key

        return HStack(spacing: 8) {
            if let kind {
                AgentBrandIcon(kind: kind, size: 17)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 17, height: 17)
            }

            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                copyToPasteboard(snippet, key: key)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 9, weight: .bold))
                    Text(copied ? "已复制" : "复制")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        copied ? Color(hex: "#34D399").opacity(0.18) : Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        copied ? Color(hex: "#34D399").opacity(0.4) : Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14),
                        lineWidth: 0.8
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("复制到剪贴板")
        }
        .padding(.vertical, 3)
    }

    private func copyToPasteboard(_ text: String, key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        withAnimation(.easeOut(duration: 0.15)) {
            copiedKey = key
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if copiedKey == key {
                withAnimation(.easeOut(duration: 0.15)) {
                    copiedKey = nil
                }
            }
        }
    }

    @ViewBuilder
    private var updateBanner: some View {
        switch appState.updatePhase {
        case .available(let release), .downloading(let release), .verifying(let release), .installing(let release):
            LiquidGlassCapsule(height: 48, contentPadding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 10)) {
                HStack {
                    Image(systemName: "arrow.down.circle")
                    Text("发现新版本 \(release.displayTagName)").lineLimit(1)
                    Spacer(minLength: 0)
                    updateButton(compact: true)
                }
                .font(.system(size: 13, weight: .semibold))
            }
        default: EmptyView()
        }
    }

    private var updateStatus: String {
        switch appState.updatePhase {
        case .idle: "尚未检查更新"
        case .checking: "正在检查…"
        case .upToDate(_, let date): "已是最新版本 · \(date.formatted(date: .omitted, time: .shortened))"
        case .available(let release): "发现新版本 \(release.displayTagName)"
        case .downloading: "正在下载…"
        case .verifying: "正在验证…"
        case .installing: "正在安装…"
        case .readyToRelaunch: "正在重启…"
        case .manualInstallRequired(_, let message), .failed(let message): message
        }
    }

    private func updateButton(compact: Bool) -> some View {
        let phase = appState.updatePhase
        return Button {
            if case .available = phase {
                appState.installAvailableUpdate()
            } else {
                appState.checkForUpdates()
            }
        } label: {
            Group {
                if case .available(let release) = phase {
                    Text(compact ? "更新" : "立即安装 \(release.displayTagName)")
                } else {
                    Text(phase.isBusy ? updateStatus : "检查更新")
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(phase.isBusy)
    }

    private var updateSettings: some View {
        LiquidGlassCapsule(
            cornerRadius: 28,
            contentPadding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("软件更新").fontWeight(.semibold)
                    Spacer()
                    Text("v\(SemanticVersion.displayVersion(from: appState.currentAppVersion))")
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                }
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .frame(width: 16, alignment: .center)
                    Text("自动检查更新")
                    Spacer(minLength: 0)
                    Toggle("自动检查更新", isOn: $appState.autoUpdateEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                HStack(spacing: 8) {
                    if !appState.updatePhase.isBusy {
                        Text(updateStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(2).help(updateStatus)
                    }
                    Spacer(minLength: 0)
                    updateButton(compact: false).fixedSize()
                    Button(action: appState.openReleasesPage) {
                        Label("打开 GitHub 发布页", systemImage: "arrow.up.right.square").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                    .help("打开 GitHub 发布页")
                }
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    @ViewBuilder
    private var notificationSyncRow: some View {
        switch appState.notificationPermission {
        case .denied:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "#FF9F0A"))
                Text(appState.notificationFeedback ?? "系统设置中未允许通知")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                notificationPillButton(title: "前往开启", accent: true) {
                    appState.openSystemNotificationSettings()
                }
            }
        case .notDetermined:
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(appState.notificationFeedbackIsError ? Color(hex: "#FF9F0A") : Color.accentColor)
                Text(appState.notificationFeedback ?? "尚未授予系统通知权限")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                notificationPillButton(title: "请求权限", accent: true) {
                    appState.requestNotificationPermission()
                }
                notificationPillButton(title: "测试", accent: false) {
                    appState.sendTestNotification()
                }
            }
        case .authorizedBannerMuted:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "#FF9F0A"))
                Text(appState.notificationFeedback ?? "提醒样式为“无”，不会弹横幅")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                notificationPillButton(title: "前往设置", accent: true) {
                    appState.openSystemNotificationSettings()
                }
            }
        case .authorized:
            if appState.notificationFeedbackIsError, let feedback = appState.notificationFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "#FF453A"))
                    Text(feedback)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
            }
        case .unavailable:
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text(appState.notificationFeedback ?? "当前运行环境不支持系统通知")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    private func notificationPillButton(title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        accent
                            ? Color.accentColor.opacity(0.20)
                            : Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        accent
                            ? Color.accentColor.opacity(0.35)
                            : Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14),
                        lineWidth: 0.8
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    // MARK: Settings stack

    @ViewBuilder
    private var settingsStack: some View {
        VStack(spacing: 6) {
            LiquidGlassCapsule(
                cornerRadius: 28,
                contentPadding: EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14)
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.badge.fill")
                            .frame(width: 16, alignment: .center)
                        Text("桌面通知提醒")
                        Spacer(minLength: 0)
                        if appState.notificationPermission.canDeliver {
                            notificationPillButton(title: "测试", accent: false) {
                                appState.sendTestNotification()
                            }
                        }
                        Toggle("桌面通知提醒", isOn: Binding(
                            get: { appState.effectiveNotificationsEnabled },
                            set: { appState.setNotificationsEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.primary)

                    notificationSyncRow

                    HStack(spacing: 8) {
                        Image(systemName: "power.circle.fill")
                            .frame(width: 16, alignment: .center)
                        Text("开机自启动")
                        Spacer(minLength: 0)
                        Toggle("开机自启动", isOn: Binding(
                            get: { appState.launchAtLoginEnabled },
                            set: { appState.setLaunchAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.primary)

                    if let error = appState.launchAtLoginError {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(hex: "#FF453A"))
                            Text(error)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(2)
                        }
                    }
                }
            }

            updateSettings

            LiquidGlassCapsule(
                cornerRadius: 28,
                contentPadding: EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14)
            ) {
                VStack(spacing: 6) {
                    statusRow(
                        icon: "antenna.radiowaves.left.and.right",
                        title: "本地监听服务",
                        value: "127.0.0.1:\(appState.hookPort)",
                        online: appState.hookServerRunning,
                        onlineText: "监听中",
                        offlineText: "未监听"
                    )

                    HStack(spacing: 6) {
                        if let onShowOnboarding {
                            Button { onShowOnboarding() } label: {
                                Label("使用引导", systemImage: "book.closed")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 32)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        refreshButton
                    }
                }
            }

            dispatchSettingsCapsule
            hooksQuickCopyCapsule
        }
    }

    private var refreshButton: some View {
        Button {
            appState.refreshNow()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                Text("手动刷新")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Text("立即采集")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.secondary)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func statusRow(
        icon: String,
        title: String,
        value: String,
        online: Bool,
        onlineText: String,
        offlineText: String
    ) -> some View {
        let color = online ? Color(hex: "#34D399") : Color(hex: "#8E99AB")

        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.primary)
                Text(value)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(online ? onlineText : offlineText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    // MARK: Bottom floating action bar

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Group {
                if mode == .agents {
                    if appState.displayedRingAgents.isEmpty {
                        ConsoleAction(title: "立即刷新", icon: "arrow.clockwise") {
                            appState.refreshNow()
                        }
                    } else {
                        ConsoleAction(
                            title: agentsExpanded ? "收起" : "展开",
                            icon: agentsExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                        ) {
                            setExpanded(!agentsExpanded)
                        }
                    }
                } else {
                    ConsoleAction(title: "返回状态", icon: "chevron.left") {
                        toggleMode(.agents)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            ConsoleAction(
                icon: "gearshape",
                active: mode == .settings
            ) {
                toggleMode(.settings)
            }

            ConsoleAction(
                icon: "power",
                destructive: true
            ) {
                NSApp.terminate(nil)
            }
        }
    }

    private func toggleMode(_ target: ConsoleMode) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            mode = (mode == target) ? .agents : target
        }
        if mode == .settings {
            appState.refreshHookStatuses()
            appState.refreshDispatchState()
            appState.refreshNotificationPermission()
        }
    }

}

private struct ConsoleAction: View {
    var title: String? = nil
    let icon: String
    var active = false
    var destructive = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let quitting = destructive && hovering
        let foreground = quitting ? Color(hex: "#FF3B30") : (active ? Color.accentColor : .primary)
        Button(action: action) {
            LiquidGlassCapsule(
                height: 38,
                highlighted: active || hovering,
                interactive: true,
                tint: active || quitting ? foreground : nil,
                contentPadding: EdgeInsets()
            ) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                    if let title { Text(title) }
                }
                .font(.system(size: title == nil ? 15 : 13, weight: .medium))
                .foregroundStyle(foreground)
            }
            .frame(maxWidth: title == nil ? nil : .infinity)
            .frame(width: title == nil ? 38 : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? (destructive ? "退出" : "设置"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .scaleEffect(hovering ? 1.025 : 1)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ConsoleSubtitle: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11.5).monospacedDigit())
                .minimumScaleFactor(0.75)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
    }
}

struct AgentIconWell: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: "#FBFCFF").opacity(0.95))
            Circle()
                .fill(AngularGradient(colors: [
                    Color(hex: "#BAE6FD"), Color(hex: "#E9D5FF"),
                    Color(hex: "#FBCFE8"), Color(hex: "#FEF3C7"),
                    Color(hex: "#A7F3D0"), Color(hex: "#BAE6FD")
                ], center: .center))
                .opacity(0.33)
            Circle().fill(RadialGradient(
                colors: [Color.white.opacity(0.85), .clear],
                center: .topLeading, startRadius: 0, endRadius: 28
            ))
        }
    }
}

struct AgentFamilyStack: View {
    let agent: AgentStatusItem
    let badge: AgentStatusItem.SessionBadge?
    let isAnimating: Bool
    let morphNS: Namespace.ID
    let childrenExpanded: Bool
    let onToggleChildren: () -> Void
    let onActivate: (AgentStatusItem) -> Void
    let onCancel: (String) -> Void

    var body: some View {
        VStack(spacing: 4) {
            AgentGlassCapsule(
                item: agent, sessionBadge: badge, expanded: true, isAnimating: isAnimating,
                morphNS: morphNS, childrenExpanded: childrenExpanded,
                onToggleChildren: agent.childAgents.isEmpty ? nil : onToggleChildren,
                onActivate: { onActivate(agent) }
            )
            if childrenExpanded && !agent.childAgents.isEmpty {
                ChildAgentTreeView(parentName: agent.name, children: agent.childAgents,
                                   isAnimating: isAnimating, onActivate: onActivate, onCancel: onCancel)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
            }
        }
        .frame(width: DashboardView.contentWidth)
    }
}

// MARK: - AgentGlassCapsule

@MainActor
struct AgentGlassCapsule: View {
    @Environment(\.colorScheme) private var colorScheme
    let item: AgentStatusItem
    let showSession: Bool
    let sessionBadge: AgentStatusItem.SessionBadge?
    let expanded: Bool
    var isAnimating: Bool = true
    let morphNS: Namespace.ID
    let childrenExpanded: Bool
    let onToggleChildren: (() -> Void)?
    let onActivate: () -> Void

    init(item: AgentStatusItem, showSession: Bool = false, sessionBadge: AgentStatusItem.SessionBadge? = nil,
         expanded: Bool, isAnimating: Bool = true, morphNS: Namespace.ID,
         childrenExpanded: Bool = false, onToggleChildren: (() -> Void)? = nil,
         onActivate: @escaping () -> Void) {
        self.item = item
        self.showSession = showSession
        self.sessionBadge = sessionBadge
        self.expanded = expanded
        self.isAnimating = isAnimating
        self.morphNS = morphNS
        self.childrenExpanded = childrenExpanded
        self.onToggleChildren = onToggleChildren
        self.onActivate = onActivate
    }

    private var effectiveBadge: AgentStatusItem.SessionBadge? {
        if let sessionBadge { return sessionBadge }
        if let title = item.normalizedSessionTitle { return .init(text: title) }
        guard showSession else { return nil }
        let project = item.projectDisplayName
        return .init(text: project ?? item.shortSessionIdentifier, isMonospacedFallback: project == nil)
    }

    private var statusLabel: String {
        [item.name, effectiveBadge?.text, item.state.consoleLabel].compactMap { $0 }.joined(separator: " · ")
    }

    @State private var hovering = false

    var body: some View {
        LiquidGlassCapsule(height: expanded ? 56 : 44, highlighted: hovering,
                           interactive: true, contentPadding: EdgeInsets()) {
            HStack(spacing: 6) {
                Button(action: onToggleChildren ?? onActivate) {
                    HStack(spacing: 9) {
                        AgentIconWell()
                            .overlay { AgentBrandIcon(kind: item.kind, size: expanded ? 22 : 19) }
                            .overlay { AgentStatusRing(state: item.state, isAnimating: isAnimating) }
                            .matchedGeometryEffect(id: "icon-\(item.id)", in: morphNS)
                            .frame(width: expanded ? 38 : 32, height: expanded ? 38 : 32)
                            .overlay(alignment: .bottomTrailing) {
                                if !expanded && !item.childAgents.isEmpty {
                                    Text("\(item.childAgents.count)")
                                        .font(.system(size: 9, weight: .bold))
                                        .minimumScaleFactor(0.5).lineLimit(1)
                                        .foregroundStyle(.white)
                                        .frame(width: 14, height: 14)
                                        .background(delegationTint, in: Circle())
                                }
                            }
                        if expanded {
                            details.transition(.opacity.combined(with: .offset(x: 12)))
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .help(expanded ? statusLabel : "展开 Agent 列表")
                .accessibilityLabel(statusLabel)

                if expanded, let onToggleChildren {
                    Button(action: onActivate) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 20, height: 28)
                            .contentShape(Rectangle())
                    }
                    .help("打开 \(item.name)")
                    .accessibilityLabel("打开 \(item.name)")
                    Button(action: onToggleChildren) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .bold))
                            Text("\(item.childAgents.count)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .rotationEffect(.degrees(childrenExpanded ? 180 : 0))
                        }
                        .foregroundStyle(delegationTint)
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(delegationTint.opacity(0.14), in: Capsule())
                        .contentShape(Capsule())
                        .fixedSize()
                    }
                    .help(childrenExpanded ? "收起子 Agent" : "展开 \(item.childAgents.count) 个子 Agent")
                    .accessibilityLabel("\(childrenExpanded ? "收起" : "展开") \(item.childAgents.count) 个子任务")
                }
            }
            .padding(.horizontal, expanded ? 9 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var delegationTint: Color {
        let states = item.childAgents.map(\.state)
        if states.contains(.waitingApproval) || states.contains(.error) { return Color(hex: "#FF3B30") }
        if states.contains(where: \.isActive) { return Color(hex: "#A855F7") }
        if item.childAgents.allSatisfy(\.showsCompletedRing) { return Color(hex: "#22C55E") }
        return .secondary
    }

    private var details: some View {
        let copy = LivelyStatusCopy(item)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .layoutPriority(1)
                if let badge = effectiveBadge {
                    Text(badge.text)
                        .font(badge.isMonospacedFallback
                              ? .system(size: 10, design: .monospaced)
                              : .system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(colorScheme == .light ? 0.08 : 0.13), in: Capsule())
                }
            }
            HStack(spacing: 4) {
                Text(copy.phrase)
                    .font(.system(size: 11.5))
                    .tracking(0.2)
                    .foregroundStyle(item.state.consoleColor)
                    .fixedSize()
                if let metadata = copy.metadata {
                    Text("· \(metadata)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .lineLimit(1)
    }
}

struct TreeBranchShape: Shape {
    let isLast: Bool
    var topOverhang: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 16, y: -topOverhang))
            path.addLine(to: CGPoint(x: 16, y: rect.midY - 6))
            path.addQuadCurve(to: CGPoint(x: 22, y: rect.midY), control: CGPoint(x: 16, y: rect.midY))
            path.addLine(to: CGPoint(x: 25, y: rect.midY))
            if !isLast {
                path.move(to: CGPoint(x: 16, y: rect.midY - 6))
                path.addLine(to: CGPoint(x: 16, y: rect.maxY + 4))
            }
        }
    }
}

extension AgentStatusItem {
    var showsCompletedRing: Bool {
        state == .completed || (isSubagent && state == .idle && dispatchTaskId == nil)
    }
}

struct ChildAgentTreeView: View {
    @Environment(\.colorScheme) private var colorScheme
    let parentName: String
    let children: [AgentStatusItem]
    let isAnimating: Bool
    let onActivate: (AgentStatusItem) -> Void
    let onCancel: (String) -> Void

    var body: some View {
        let childBadges = AgentStatusItem.sessionBadges(for: children)
        VStack(spacing: 4) {
            ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                HStack(spacing: 0) {
                    TreeBranchShape(isLast: index == children.count - 1, topOverhang: index == 0 ? 4 : 0)
                        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 26, height: 44)
                        .overlay { Circle().frame(width: 3.5, height: 3.5).position(x: 25, y: 22) }
                        .foregroundStyle(branchColor(child))
                        .accessibilityHidden(true)
                    ChildAgentGlassCapsule(parentName: parentName, child: child, badge: childBadges[child.id],
                                           isAnimating: isAnimating, onActivate: onActivate, onCancel: onCancel)
                }
            }
        }
    }

    private func branchColor(_ child: AgentStatusItem) -> Color {
        let state = child.state
        if state == .waitingApproval || state == .error { return Color(hex: "#FF3B30").opacity(0.60) }
        if state.isActive { return Color(hex: "#A855F7").opacity(colorScheme == .light ? 0.55 : 0.65) }
        if child.showsCompletedRing { return Color(hex: "#22C55E").opacity(0.55) }
        return Color.primary.opacity(0.24)
    }
}

struct ChildAgentGlassCapsule: View {
    let parentName: String
    let child: AgentStatusItem
    let badge: AgentStatusItem.SessionBadge?
    let isAnimating: Bool
    let onActivate: (AgentStatusItem) -> Void
    let onCancel: (String) -> Void
    @State private var hovering = false
    @State private var hoveringStop = false

    var body: some View {
        let label = "\(parentName) ↳ \(child.name)\(badge.map { " · \($0.text)" } ?? "") · \(child.state.consoleLabel)"
        LiquidGlassCapsule(height: 44, highlighted: hovering, interactive: true, contentPadding: EdgeInsets()) {
            HStack(spacing: 8) {
                Button { onActivate(child) } label: {
                    HStack(spacing: 8) {
                        AgentIconWell()
                            .overlay { AgentBrandIcon(kind: child.kind, size: 16) }
                            .overlay {
                                AgentStatusRing(state: child.showsCompletedRing ? .completed : child.state,
                                                isAnimating: isAnimating, lineWidth: 1.8)
                            }
                            .frame(width: 28, height: 28)
                        details
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .help(label)
                .accessibilityLabel(label)

                if let taskID = child.dispatchTaskId, child.state.isActive {
                    Button { onCancel(taskID) } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(hoveringStop ? Color(hex: "#FF3B30") : Color.secondary)
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .onHover { hoveringStop = $0 }
                    .help("停止此子任务")
                    .accessibilityLabel("停止 \(child.name) 子任务")
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(width: DashboardView.contentWidth - 26)
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var details: some View {
        let copy = LivelyStatusCopy(child)
        return VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 5) {
                Text(child.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .layoutPriority(1)
                if let badge {
                    Text(badge.text)
                        .font(.system(size: 10, weight: .medium, design: badge.isMonospacedFallback ? .monospaced : .default))
                        .foregroundStyle(Color.secondary)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.09), in: Capsule())
                }
            }
            HStack(spacing: 4) {
                Text(copy.phrase).foregroundStyle(child.state.consoleColor).fixedSize()
                if let metadata = copy.metadata {
                    Text("· \(metadata)")
                } else if child.state.isActive, isAnimating, let start = child.startedAt {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        let seconds = max(0, Int(context.date.timeIntervalSince(start)))
                        Text(seconds < 60 ? "· \(seconds)s" : String(format: "· %dm %02ds", seconds / 60, seconds % 60))
                    }
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Color.secondary)
        }
        .lineLimit(1)
    }
}

extension AgentRunState {
    var consoleColor: Color {
        switch self {
        case .waitingApproval, .error: return .red
        case .running, .toolCalling: return Color(hex: "#007AFF")
        case .completed: return .green
        case .delegating: return .purple
        case .idle, .offline: return .gray
        }
    }
}

struct AgentStatusRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: AgentRunState
    var isAnimating: Bool = true
    var lineWidth: CGFloat = 2.2

    private var paused: Bool { reduceMotion || !isAnimating }

    private static let spectrum = AngularGradient(
        colors: [
            Color(hex: "#38BDF8"), Color(hex: "#60A5FA"), Color(hex: "#818CF8"),
            Color(hex: "#C084FC"), Color(hex: "#2DD4BF"), Color(hex: "#38BDF8")
        ],
        center: .center
    )

    var body: some View {
        switch state {
        case .running, .toolCalling:
            spinningGradientRing(color: Color(hex: "#007AFF"), period: 1.5)
        case .waitingApproval:
            spinningGradientRing(color: Color(hex: "#FF3B30"), period: 1.0)
        case .completed:
            Circle().strokeBorder(Color(hex: "#22C55E"), lineWidth: lineWidth)
        case .error:
            Circle().strokeBorder(Color(hex: "#FF3B30"), lineWidth: lineWidth)
        case .delegating:
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
                let seconds = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    Circle()
                        .strokeBorder(Color.purple.opacity(0.14), lineWidth: lineWidth)
                    Circle()
                        .strokeBorder(Self.spectrum, lineWidth: lineWidth)
                        .rotationEffect(.degrees(paused ? -45 : (seconds / 4.0) * 360))
                }
            }
        case .idle, .offline:
            Circle().strokeBorder(Color.gray.opacity(0.45), lineWidth: lineWidth)
        }
    }

    @ViewBuilder
    private func spinningGradientRing(color: Color, period: Double) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let gradient = AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: color.opacity(0.02), location: 0.0),
                    .init(color: color.opacity(0.18), location: 0.35),
                    .init(color: color.opacity(0.65), location: 0.72),
                    .init(color: color, location: 0.96),
                    .init(color: color.opacity(0.02), location: 1.0)
                ]),
                center: .center
            )

            ZStack {
                Circle()
                    .strokeBorder(color.opacity(0.14), lineWidth: lineWidth)
                Circle()
                    .strokeBorder(gradient, lineWidth: lineWidth)
                    .rotationEffect(.degrees(paused ? -45 : (seconds / period) * 360))
            }
        }
    }
}
