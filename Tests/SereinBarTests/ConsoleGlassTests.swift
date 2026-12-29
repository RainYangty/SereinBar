import AppKit
import SwiftUI
import XCTest
@testable import SereinBar

private struct GlassFixture: View {
    @Namespace private var namespace
    let expanded: Bool
    let scheme: ColorScheme
    var longTitles = false

    var body: some View {
        Group {
            if expanded {
                VStack(spacing: 8) { cards }
            } else {
                HStack(spacing: 8) { cards }
            }
        }
        .frame(width: 316)
        .environment(\.colorScheme, scheme)
    }

    private var cards: some View {
        ForEach(["one", "two"], id: \.self) { id in
            AgentGlassCapsule(
                item: AgentStatusItem(id: id, kind: .codex, name: "Codex", state: .idle,
                                      sessionTitle: longTitles ? String(repeating: id == "one" ? "重构工作区" : "Refactor workspace ", count: 20) : nil),
                showSession: true, expanded: expanded, morphNS: namespace
            ) {}
        }
    }
}

private struct FamilyFixture: View {
    @Namespace private var namespace
    let childrenExpanded: Bool

    var body: some View {
        let parent = AgentStatusItem(
            id: "root", kind: .antigravity, name: "Antigravity", state: .delegating,
            sessionTitle: String(repeating: "规划工作区 Refactor workspace ", count: 20),
            childAgents: [
                AgentStatusItem(id: "one", kind: .codex, name: "Codex", state: .running,
                                sessionTitle: String(repeating: "重构工作区", count: 30),
                                dispatchTaskId: "one", startedAt: Date()),
                AgentStatusItem(id: "two", kind: .claudeCode, name: "Claude Code", state: .completed,
                                sessionTitle: String(repeating: "Review implementation ", count: 20))
            ]
        )
        AgentFamilyStack(agent: parent, badge: nil, isAnimating: false, morphNS: namespace,
                         childrenExpanded: childrenExpanded, onToggleChildren: {},
                         onActivate: { _ in }, onCancel: { _ in })
    }
}

final class ConsoleGlassTests: XCTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    @MainActor
    private func makeExpandedDispatchState() async throws -> (AppState, URL) {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: home.appendingPathComponent(".antigravity"), withIntermediateDirectories: true)
        try manager.createDirectory(at: home.appendingPathComponent(".codeium/windsurf"), withIntermediateDirectories: true)
        for binary in ["claude", "codex", "opencode", "gemini", "cursor-agent", "copilot", "qwen", "droid", "dsh", "goose"] {
            let file = home.appendingPathComponent(binary)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [home.path])
        for _ in 0..<100 where state.dispatchProfiles.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return (state, home)
    }

    func testHorizontalWheelOffsetTranslation() {
        XCTAssertEqual(
            horizontalScrollWheelOffset(currentOriginX: 10, maxOffset: 100, scrollingDeltaX: 0,
                                        scrollingDeltaY: -1, hasPreciseScrollingDeltas: false),
            24
        )
        XCTAssertEqual(
            horizontalScrollWheelOffset(currentOriginX: 10, maxOffset: 100, scrollingDeltaX: 0,
                                        scrollingDeltaY: -3.5, hasPreciseScrollingDeltas: true),
            13.5
        )
        XCTAssertEqual(
            horizontalScrollWheelOffset(currentOriginX: 2, maxOffset: 100, scrollingDeltaX: 0,
                                        scrollingDeltaY: 1, hasPreciseScrollingDeltas: false),
            0
        )
        XCTAssertEqual(
            horizontalScrollWheelOffset(currentOriginX: 95, maxOffset: 100, scrollingDeltaX: 0,
                                        scrollingDeltaY: -2, hasPreciseScrollingDeltas: false),
            100
        )
        XCTAssertNil(
            horizontalScrollWheelOffset(currentOriginX: 10, maxOffset: 100, scrollingDeltaX: 2,
                                        scrollingDeltaY: 1, hasPreciseScrollingDeltas: true)
        )
        XCTAssertNil(
            horizontalScrollWheelOffset(currentOriginX: 10, maxOffset: 0.5, scrollingDeltaX: 0,
                                        scrollingDeltaY: -1, hasPreciseScrollingDeltas: false)
        )
    }

    @MainActor
    func testMountedDispatchChipScrollViewsTranslateVerticalWheel() async throws {
        let (state, home) = try await makeExpandedDispatchState()
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertEqual(state.dispatchProfiles.filter(\.installed).count, 10)
        XCTAssertEqual(state.detectedMCPTargets.count, 10)

        let host = NSHostingView(rootView: DashboardView(
            appState: state,
            initialMode: .settings,
            dispatchSettingsExpanded: true
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 332, height: 500),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        host.frame = window.contentView?.bounds ?? .zero
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        window.display()
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(host.fittingSize.width, 332)
        let scrollViews = descendants(of: host).compactMap { $0 as? NSScrollView }
        let overflowing = scrollViews.filter { scrollView in
            guard let documentView = scrollView.documentView else { return false }
            return documentView.frame.width - scrollView.contentView.bounds.width > 0.5
        }
        XCTAssertEqual(overflowing.count, 3)

        let bridges = descendants(of: host).compactMap { $0 as? HorizontalWheelScrollView }
        XCTAssertEqual(bridges.count, 3)
        XCTAssertEqual(bridges.compactMap(\.enclosingScrollView).count, 3)
        let strip = try XCTUnwrap(overflowing.first)
        let bridge = try XCTUnwrap(bridges.first { $0.enclosingScrollView === strip })
        let point = strip.convert(
            NSPoint(x: strip.bounds.midX, y: strip.bounds.midY),
            to: nil
        )
        let initialX = strip.contentView.bounds.origin.x
        XCTAssertTrue(bridge.handleScrollWheel(
            eventWindow: window,
            locationInWindow: point,
            modifierFlags: [],
            scrollingDeltaX: 0,
            scrollingDeltaY: -1,
            hasPreciseScrollingDeltas: false,
            phase: []
        ))
        let advancedX = strip.contentView.bounds.origin.x
        XCTAssertGreaterThan(advancedX, initialX)
        XCTAssertEqual(host.fittingSize.width, 332)

        XCTAssertTrue(bridge.handleScrollWheel(
            eventWindow: window,
            locationInWindow: point,
            modifierFlags: [],
            scrollingDeltaX: 0,
            scrollingDeltaY: 1,
            hasPreciseScrollingDeltas: true,
            phase: []
        ))
        XCTAssertLessThan(strip.contentView.bounds.origin.x, advancedX)
    }

    @MainActor
    func testCollapsedSettingsWithLocalAgents() async throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: home) }
        for binary in ["claude", "codex", "opencode", "gemini"] {
            let file = home.appendingPathComponent(binary)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [home.path])
        for _ in 0..<100 where state.dispatchProfiles.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(state.dispatchProfiles.filter(\.installed).count, 4)
        XCTAssertEqual(state.detectedHookTargets.count, 5)
        XCTAssertEqual(state.detectedMCPTargets.count, 5)
        let host = NSHostingView(rootView: DashboardView(appState: state, initialMode: .settings))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, 332)
        XCTAssertLessThan(host.fittingSize.height, 520)
    }

    @MainActor
    func testExpandedDispatchSettingsStayCompactAcrossImportStates() async throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: home) }
        for directory in [".antigravity", ".codeium/windsurf"] {
            try manager.createDirectory(at: home.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        for binary in ["claude", "codex", "opencode", "gemini", "cursor-agent", "copilot", "qwen", "droid", "dsh", "goose"] {
            let file = home.appendingPathComponent(binary)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let state = AppState(enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                             hookApplicationsDirectory: home, hookExecutableSearchPaths: [home.path])
        for _ in 0..<100 where state.dispatchProfiles.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(state.dispatchProfiles.filter(\.installed).count, 10)
        XCTAssertEqual(state.detectedMCPTargets.count, 10)
        func settingsSize(expanded: Bool) -> CGSize {
            let host = NSHostingView(rootView: DashboardView(appState: state, initialMode: .settings,
                                                             dispatchSettingsExpanded: expanded))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let collapsed = settingsSize(expanded: false)
        let before = settingsSize(expanded: true)
        XCTAssertEqual(before.width, 332)
        XCTAssertGreaterThan(before.height - collapsed.height, 3 * 26)
        XCTAssertLessThanOrEqual(before.height - collapsed.height, 160)
        try HookInstaller.installAllSkills(homeDirectory: home, applicationsDirectory: home, executableSearchPaths: [home.path])
        state.refreshDispatchState()
        XCTAssertTrue(state.hasRemovableSkills)
        XCTAssertEqual(settingsSize(expanded: true), before)

        try HookInstaller.installAllMCP(homeDirectory: home, applicationsDirectory: home, executableSearchPaths: [home.path])
        state.refreshDispatchState()
        XCTAssertEqual(state.mcpStatuses.values.filter(\.installed).count, 10)
        XCTAssertEqual(state.mcpStatuses.values.filter(\.skillInstalled).count, 10)
        XCTAssertEqual(settingsSize(expanded: true), before)
    }

    @MainActor
    func testParentChildHierarchyCollapsedAndExpandedLayout() async {
        for expanded in [false, true] {
            let host = NSHostingView(rootView: FamilyFixture(childrenExpanded: expanded))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.fittingSize, CGSize(width: 316, height: expanded ? 152 : 56))
        }
    }

    @MainActor
    func testLongSessionTitlesKeepStackSize() async {
        for expanded in [true, false] {
            let host = NSHostingView(rootView: GlassFixture(expanded: expanded, scheme: .light, longTitles: true))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.fittingSize, CGSize(width: 316, height: expanded ? 120 : 44))
        }
    }

    @MainActor
    func testAgentStackSizesAfterMorph() async throws {
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(rootView: GlassFixture(expanded: true, scheme: scheme))
            XCTAssertEqual(host.fittingSize, CGSize(width: 316, height: 120))
            for expanded in [false, true] {
                withAnimation(.linear(duration: 0.1)) {
                    host.rootView = GlassFixture(expanded: expanded, scheme: scheme)
                }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(200))
                XCTAssertEqual(host.fittingSize, CGSize(width: 316, height: expanded ? 120 : 44))
            }
        }
    }
}
