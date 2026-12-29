import AppKit
import QuartzCore
import SwiftUI

private final class OnboardingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }

    override func performClose(_ sender: Any?) {
        _ = delegate?.windowShouldClose?(self)
    }
}

@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private let onFinish: @MainActor (Bool) -> Void
    private var window: OnboardingWindow?
    private var dismissing = false

    public init(appState: AppState, onFinish: @escaping @MainActor (Bool) -> Void) {
        self.appState = appState
        self.onFinish = onFinish
        super.init()
    }

    public func show() {
        appState.refreshHookStatuses()
        appState.refreshDispatchState()
        appState.refreshNotificationPermission()
        appState.refreshLaunchAtLogin()
        appState.completeOnboarding()
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window {
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = OnboardingWindow(contentRect: NSRect(origin: .zero, size: OnboardingView.size),
                                      styleMask: [.borderless, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        self.window = window
        window.delegate = self
        window.title = "欢迎使用 SereinBar"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace]
        window.animationBehavior = .none

        let host = NSHostingView(rootView: OnboardingView(appState: appState) { [weak self] in
            self?.dismiss(openConsole: $0)
        })
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: OnboardingView.size)
        host.wantsLayer = true
        window.contentView = host
        window.center()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let target = window.frame
        window.alphaValue = 0
        window.setFrame(target.offsetBy(dx: 0, dy: -14), display: false)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        let timing = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        if let layer = host.layer {
            let centerX = layer.bounds.width * (0.5 - layer.anchorPoint.x)
            let centerY = layer.bounds.height * (0.5 - layer.anchorPoint.y)
            let translate = CATransform3DMakeTranslation(centerX, centerY, 0)
            let scaled = CATransform3DScale(translate, 0.95, 0.95, 1)
            let animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = CATransform3DTranslate(scaled, -centerX, -centerY, 0)
            animation.toValue = CATransform3DIdentity
            animation.duration = 0.34
            animation.timingFunction = timing
            layer.add(animation, forKey: "onboardingEntrance")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = timing
            window.animator().alphaValue = 1
            window.animator().setFrame(target, display: true)
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss(openConsole: false)
        return false
    }

    private func dismiss(openConsole: Bool) {
        guard let window, !dismissing else { return }
        dismissing = true
        appState.completeOnboarding()
        window.ignoresMouseEvents = true
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            close()
            onFinish(openConsole)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.20
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            window.animator().alphaValue = 0
            window.animator().setFrame(window.frame.offsetBy(dx: 0, dy: -8), display: true)
        }, completionHandler: { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window, self.window === window else { return }
                self.close()
                self.onFinish(openConsole)
            }
        })
    }

    public func close() {
        window?.delegate = nil
        window?.close()
        window?.contentView = nil
        window = nil
        dismissing = false
    }
}

@MainActor
struct OnboardingView: View {
    static let size = CGSize(width: 520, height: 540)
    private static let titles = ["一眼掌控所有本地 AI Agent", "一键导入 Hook / 插件",
                                 "免额外 API Key · 多 Agent 协同", "最后一步，按习惯微调"]
    @ObservedObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var progress
    @State private var step: Int
    @State private var forward = true
    @State private var demoPaused = false
    let onFinish: @MainActor (Bool) -> Void

    init(appState: AppState, initialStep: Int = 0, onFinish: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.appState = appState
        _step = State(initialValue: initialStep)
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 58)
            Spacer().frame(height: 12)
            ZStack {
                VStack(spacing: 10) {
                    Text(Self.titles[step])
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                    switch step {
                    case 0: StatusDemo(paused: $demoPaused)
                    case 1: hooks
                    case 2: dispatch
                    default: preferences
                    }
                }
                .frame(width: 472, height: 378, alignment: .top)
                .id(step)
                .transition(stageTransition)
            }
            .frame(width: 472, height: 378)
            .clipped()
            Spacer().frame(height: 14)
            footer.frame(height: 38)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { glass }
        .clipShape(cardShape)
        .overlay {
            cardShape.strokeBorder(.linearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08),
                                                           .white.opacity(0.24)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing))
                .allowsHitTesting(false)
        }
        .onExitCommand { onFinish(false) }
    }

    private var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: 30, style: .continuous) }

    @ViewBuilder private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: cardShape)
        } else {
            cardShape.fill(.ultraThinMaterial)
        }
        #else
        cardShape.fill(.ultraThinMaterial)
        #endif
    }

    private static var appIconImage: NSImage? {
        Bundle.main.image(forResource: "AppIcon") ?? NSApp?.applicationIconImage
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 9) {
                Group {
                    if let icon = Self.appIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        AgentIconWell()
                            .overlay { AgentStatusRing(state: .delegating, isAnimating: false, lineWidth: 3) }
                    }
                }
                .frame(width: 28, height: 28)
                Text("欢迎使用 SereinBar").font(.headline)
                Text("\(step + 1) / 4").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("跳过") { onFinish(false) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(Self.titles.indices, id: \.self) { index in
                    Button { navigate(to: index) } label: {
                        Capsule().fill(Color.primary.opacity(0.11))
                            .overlay {
                                if step == index {
                                    Capsule().fill(Color.accentColor.gradient)
                                        .matchedGeometryEffect(id: "step", in: progress)
                                }
                            }
                            .frame(height: 5)
                            .frame(height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.titles[index])
                    .accessibilityAddTraits(index == step ? .isSelected : [])
                    .help(Self.titles[index])
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84), value: step)
        }
    }

    private var stageTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        func slide(_ edge: Edge) -> AnyTransition {
            .move(edge: edge).combined(with: .opacity).combined(with: .scale(scale: 0.98))
        }
        return .asymmetric(insertion: slide(forward ? .trailing : .leading),
                           removal: slide(forward ? .leading : .trailing))
    }

    private func navigate(to index: Int) {
        guard index != step else { return }
        if step == 0 { demoPaused = true }
        forward = index > step
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
            step = index
        }
    }

    private var footer: some View {
        HStack {
            Button { navigate(to: step - 1) } label: {
                Label("上一步", systemImage: "chevron.left")
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(step == 0)
            .opacity(step == 0 ? 0 : 1)
            .accessibilityHidden(step == 0)
            Spacer()
            Button {
                if step == 3 { onFinish(true) } else { navigate(to: step + 1) }
            } label: {
                HStack(spacing: 6) {
                    Text(step == 3 ? "开始使用" : "下一步").contentTransition(.opacity)
                    Image(systemName: step == 3 ? "checkmark" : "arrow.right")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 120, height: 34)
                .background(Color.accentColor.gradient, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
    }
}

private extension View {
    func frostedPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return self
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.22)).allowsHitTesting(false) }
    }

    func guideChip() -> some View {
        self.font(.system(size: 11, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.9)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Color.primary.opacity(0.065), in: Capsule())
    }
}

@MainActor
private struct StatusDemo: View {
    private static let states: [AgentRunState] = [.running, .delegating, .waitingApproval, .completed]
    private static let labels = ["运行中", "摇人协作", "等待批准", "大功告成"]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var paused: Bool
    @State private var index = 0
    @State private var expanded = false

    private var state: AgentRunState { Self.states[index] }
    private var children: [AgentStatusItem] {
        [
            AgentStatusItem(id: "review", kind: .codex, name: "Codex",
                            state: state == .waitingApproval ? .waitingApproval : state == .completed ? .completed : .running,
                            isSubagent: true, sessionTitle: "审查改动"),
            AgentStatusItem(id: "research", kind: .antigravity, name: "Antigravity",
                            state: state == .completed ? .completed : .running,
                            isSubagent: true, sessionTitle: "research")
        ]
    }

    var body: some View {
        Text("点击状态切换圆环，点击 ↳ 2 展开或收起子任务。")
            .foregroundStyle(.secondary)
        VStack(spacing: 4) {
            parent
            if expanded {
                ChildAgentTreeView(parentName: "Claude Code", children: children,
                                   isAnimating: !reduceMotion, onActivate: { _ in toggleTree() }, onCancel: { _ in })
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -8)))
            }
        }
        .frame(width: DashboardView.contentWidth, height: 212)
        .background {
            RadialGradient(colors: [state.consoleColor.opacity(0.15), .clear],
                           center: .center, startRadius: 5, endRadius: 180)
        }
        .frostedPanel()
        HStack(spacing: 8) {
            ForEach(Self.states.indices, id: \.self) { choice in
                let color = Self.states[choice].consoleColor
                Button {
                    paused = true
                    select(choice)
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(Self.labels[choice]).font(.system(size: 12, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(index == choice ? color.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                    .overlay { Capsule().strokeBorder(index == choice ? color.opacity(0.45) : .clear) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == choice ? .isSelected : [])
            }
        }
        .padding(.horizontal, 1)
        .padding(.top, 4)
        .task(id: paused || reduceMotion) {
            guard !paused, !reduceMotion else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(3400)) } catch { return }
                guard !paused, !Task.isCancelled else { return }
                select((index + 1) % Self.states.count)
            }
        }
    }

    private var parent: some View {
        LiquidGlassCapsule(height: 56, interactive: true, contentPadding: EdgeInsets()) {
            Button(action: toggleTree) {
                HStack(spacing: 9) {
                    AgentIconWell()
                        .overlay { AgentBrandIcon(kind: .claudeCode, size: 22) }
                        .overlay { AgentStatusRing(state: state) }
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Claude Code").font(.headline)
                            Text("你好喵！").guideChip()
                        }
                        Text(Self.labels[index]).font(.caption).foregroundStyle(state.consoleColor)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .bold))
                        Text("2").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .foregroundStyle(Color(hex: "#A855F7"))
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(Color(hex: "#A855F7").opacity(0.14), in: Capsule())
                }
                .padding(.horizontal, 10)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "收起子任务" : "展开子任务")
        }
    }

    private func toggleTree() {
        paused = true
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
            expanded.toggle()
        }
    }

    private func select(_ choice: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { index = choice }
    }
}

private extension OnboardingView {
    var hookSummary: String {
        let targets = appState.detectedHookTargets
        let installed = targets.filter { appState.hookStatuses[$0]?.installed == true }
        return "\(installed.count)/\(targets.count)"
    }

    @ViewBuilder var hooks: some View {
        let targets = appState.detectedHookTargets
        Text("让本机 AI Agent 自动上报运行、委派、审批与完成状态。")
            .multilineTextAlignment(.center).foregroundStyle(.secondary)
        VStack(spacing: 8) {
            HStack {
                Circle().fill(appState.hookServerRunning ? Color.green : .orange).frame(width: 7, height: 7)
                Text(appState.hookServerRunning ? "监听中" : "未监听")
                Text("已接入 \(hookSummary)").guideChip()
                Spacer()
                Button { appState.installAllHooks() } label: {
                    Text("全部一键接入")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Color.accentColor.gradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(targets.isEmpty)
                .opacity(targets.isEmpty ? 0.45 : 1)
            }
            Divider()
            if targets.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.title)
                    Text("未检测到本地 Agent").font(.headline)
                    Text("安装并启动 Codex、Claude Code 等客户端后，再刷新列表。")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("重新检测") { appState.refreshNow() }.buttonBorderShape(.capsule)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(targets) { target in
                            HookTargetRow(appState: appState, target: target, trustLabel: "打开终端信任")
                        }
                    }
                    .padding(.trailing, 10)
                }
            }
        }
        .padding(14).frame(height: 224).frostedPanel()
        feedback(appState.hookActionMessage, error: appState.hookActionIsError)
    }

    @ViewBuilder var dispatch: some View {
        Text("直接复用本机已登录 CLI，通过 MCP 或 CLI 让 Agent 之间互相委派并实时展示父子树。")
            .multilineTextAlignment(.center).foregroundStyle(.secondary)
        VStack(spacing: 8) {
            Button { appState.installAllDispatchBundle() } label: {
                Label("一键配置全部（MCP + Skill + CLI）", systemImage: "wand.and.stars")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(Color.accentColor.gradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            HStack {
                Text(verbatim: "~/.local/bin/serein-dispatch").font(.system(.caption, design: .monospaced))
                Label(appState.dispatchCLIInstalled ? "已安装" : "未安装",
                      systemImage: appState.dispatchCLIInstalled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(appState.dispatchCLIInstalled ? Color.green : .secondary)
                    .guideChip()
                Button(appState.dispatchCLIInstalled ? "更新 CLI" : "安装 CLI") { appState.installDispatchTools() }
                    .controlSize(.small).buttonBorderShape(.capsule)
            }
        }
        DispatchChipRows(appState: appState)
            .padding(14).frostedPanel()
        Text("在任意已接入客户端对 AI 说：「用 serein_dispatch_agent 调度 codex 审查改动」")
            .font(.system(size: 11.5)).multilineTextAlignment(.center)
            .textSelection(.enabled).foregroundStyle(.secondary)
        feedback(appState.dispatchActionMessage, error: appState.dispatchActionIsError)
    }

    @ViewBuilder var preferences: some View {
        let permission = appState.notificationPermission
        VStack(spacing: 10) {
            HStack {
                Label("桌面通知提醒", systemImage: "bell.badge")
                Spacer()
                if permission == .denied || permission == .authorizedBannerMuted {
                    Text(permission == .denied ? "系统未允许" : "横幅已关闭")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("前往设置") { appState.openSystemNotificationSettings() }
                }
                if permission.canDeliver {
                    Button("测试") { appState.sendTestNotification() }
                }
                Toggle("桌面通知提醒", isOn: Binding(get: { appState.effectiveNotificationsEnabled },
                                                   set: { appState.setNotificationsEnabled($0) }))
                    .labelsHidden()
            }
            .buttonBorderShape(.capsule)
            Divider()
            HStack {
                Label("开机自启动", systemImage: "power")
                Spacer()
                Toggle("开机自启动", isOn: Binding(get: { appState.launchAtLoginEnabled },
                                                set: { appState.setLaunchAtLogin($0) }))
                    .labelsHidden()
            }
            Divider()
            HStack {
                Label("自动检查更新", systemImage: "arrow.triangle.2.circlepath")
                Spacer()
                Toggle("自动检查更新", isOn: $appState.autoUpdateEnabled)
                    .labelsHidden()
            }
        }
        .toggleStyle(.switch)
        .font(.system(size: 13, weight: .medium))
        .padding(18).frostedPanel()
        feedback(appState.launchAtLoginError ?? appState.notificationFeedback,
                 error: appState.launchAtLoginError != nil || appState.notificationFeedbackIsError)
        let clients = appState.detectedMCPTargets.compactMap { appState.mcpStatuses[$0] }
        HStack {
            Text("Hook \(hookSummary)").guideChip()
            Text("MCP \(clients.filter(\.installed).count)/\(clients.count)").guideChip()
            Text("Skill \(clients.filter(\.skillInstalled).count)/\(clients.count)").guideChip()
            Text(appState.dispatchCLIInstalled ? "CLI 已安装" : "CLI 未安装").guideChip()
        }
        .monospacedDigit()
        Label("完成后点击顶部菜单栏的 SereinBar 圆环即可随时展开控制台。", systemImage: "arrow.up.circle")
            .font(.callout).foregroundStyle(.secondary).padding(.top, 8)
    }

    func feedback(_ message: String?, error: Bool) -> some View {
        HStack(spacing: 6) {
            if let message {
                Image(systemName: error ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(error ? Color.orange : .green)
                Text(message).font(.callout).lineLimit(2).help(message)
            }
        }
        .frame(height: 32)
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(message == nil ? 0 : 0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}
