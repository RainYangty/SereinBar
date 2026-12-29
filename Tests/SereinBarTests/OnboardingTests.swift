import AppKit
import SwiftUI
import XCTest
@testable import SereinBar

final class OnboardingTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let suite = "SereinBarTests.Onboarding.\(UUID().uuidString)"

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: home)
    }

    @MainActor
    private func makeState() throws -> AppState {
        AppState(launchAtLoginManager: LaunchAgentLoginManager(homeDirectory: home),
                 enableBackgroundUpdateCheck: false, hookHomeDirectory: home,
                 hookApplicationsDirectory: home, hookExecutableSearchPaths: [home.path],
                 userDefaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    @MainActor
    func testCompletionAndResetPersistAcrossLaunches() throws {
        let state = try makeState()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertFalse(state.hasCompletedOnboarding)
        state.completeOnboarding()
        XCTAssertTrue(state.hasCompletedOnboarding)
        XCTAssertTrue(defaults.bool(forKey: "SereinBar.hasCompletedOnboarding"))
        let reopened = try makeState()
        XCTAssertTrue(reopened.hasCompletedOnboarding)
        reopened.resetOnboarding()
        XCTAssertFalse(reopened.hasCompletedOnboarding)
        XCTAssertEqual(defaults.object(forKey: "SereinBar.hasCompletedOnboarding") as? Bool, false)
        XCTAssertFalse(try makeState().hasCompletedOnboarding)
    }

    @MainActor
    func testBundleInstallsCLIAndDetectedClientsAndRefreshesPlugin() throws {
        for directory in [".antigravity", ".codex"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(directory),
                                                    withIntermediateDirectories: true)
        }
        let state = try makeState()
        XCTAssertEqual(state.detectedMCPTargets, [.antigravity, .codex])
        XCTAssertFalse(state.dispatchCLIInstalled)
        state.installAllDispatchBundle()
        XCTAssertTrue(state.dispatchCLIInstalled)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: home.appendingPathComponent(".local/bin/serein-dispatch").path))
        for target in [MCPDispatchTarget.antigravity, .codex] {
            let status = try XCTUnwrap(state.mcpStatuses[target])
            XCTAssertTrue(status.installed)
            XCTAssertTrue(status.skillInstalled)
        }
        XCTAssertFalse(state.mcpStatuses[.cursor]?.installed == true)
        XCTAssertTrue(state.hookStatuses[.antigravity]?.installed == true)
        XCTAssertFalse(state.dispatchActionIsError)
        XCTAssertTrue(state.dispatchActionMessage?.contains("已一键配置 CLI、MCP 与调度 Skill") == true)
    }

    @MainActor
    func testBundleReportsPartialSetupWithoutDetectedClients() throws {
        let state = try makeState()
        state.installAllDispatchBundle()
        XCTAssertTrue(state.dispatchCLIInstalled)
        XCTAssertTrue(state.dispatchActionIsError)
        XCTAssertTrue(state.dispatchActionMessage?.contains("已安装 CLI，未检测到") == true)
    }

    @MainActor
    func testMountedPagesAndDispatchWheelStrips() async throws {
        for binary in ["claude", "codex", "opencode", "gemini", "cursor-agent", "copilot", "qwen", "droid"] {
            let file = home.appendingPathComponent(binary)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let state = try makeState()
        for _ in 0..<100 where state.dispatchProfiles.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        let size = CGSize(width: 520, height: 540)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        for step in 0...3 {
            let host = NSHostingView(rootView: OnboardingView(appState: state, initialStep: step))
            window.contentView = host
            window.orderFrontRegardless()
            window.display()
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.fittingSize, size, "Step \(step)")
            guard step == 2 else { continue }
            let bridges = descendants(host).compactMap { $0 as? HorizontalWheelScrollView }
            XCTAssertEqual(bridges.count, 3)
            for bridge in bridges {
                let strip = try XCTUnwrap(bridge.enclosingScrollView)
                XCTAssertEqual(strip.frame.height, 26, accuracy: 0.5)
                let point = strip.convert(NSPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
                let initial = strip.contentView.bounds.minX
                XCTAssertTrue(bridge.handleScrollWheel(eventWindow: window, locationInWindow: point,
                                                       modifierFlags: [], scrollingDeltaX: 0, scrollingDeltaY: -1,
                                                       hasPreciseScrollingDeltas: false, phase: []))
                XCTAssertGreaterThan(strip.contentView.bounds.minX, initial)
            }
        }
        let settings = NSHostingView(rootView: DashboardView(appState: state, initialMode: .settings,
                                                             onShowOnboarding: {}))
        settings.layoutSubtreeIfNeeded()
        XCTAssertEqual(settings.fittingSize.width, 332)
        XCTAssertLessThan(settings.fittingSize.height, 520)
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    @MainActor
    func testEscapeCompletesOnceWithoutOpeningConsole() async throws {
        let state = try makeState()
        var finishes: [Bool] = []
        let controller = OnboardingWindowController(appState: state) { finishes.append($0) }
        defer { controller.close() }
        controller.show()
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate === controller })
        controller.show()
        XCTAssertEqual(NSApp.windows.filter { $0.delegate === controller }.count, 1)
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertTrue(window.canBecomeMain)
        window.cancelOperation(nil)
        for _ in 0..<100 where finishes.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(state.hasCompletedOnboarding)
        XCTAssertEqual(finishes, [false])
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testShowingOnboardingMarksSeenImmediatelyEvenIfQuitWithoutDismiss() throws {
        let state = try makeState()
        XCTAssertFalse(state.hasCompletedOnboarding)
        let controller = OnboardingWindowController(appState: state) { _ in }
        defer { controller.close() }
        controller.show()
        // Even if the app quits or closes without clicking Skip/Finish, it will not auto-pop again.
        XCTAssertTrue(state.hasCompletedOnboarding)
        controller.close()
        let relaunched = try makeState()
        XCTAssertTrue(relaunched.hasCompletedOnboarding)
    }
}
