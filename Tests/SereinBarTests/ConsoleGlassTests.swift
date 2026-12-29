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
