import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A test copy stays behind whatever the user is doing.
        let testing = CommandLine.arguments.contains("--ui-test")
        NSApp.setActivationPolicy(.regular)
        if !testing { NSApp.activate(ignoringOtherApps: true) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// Explicit alias avoids the SDK's State macro with command-line toolchains.
private typealias AppState<Value> = SwiftUI.State<Value>

@main struct MeldApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @AppState private var studio: Studio
    init() {
        if let command = CommandTool.requested { CommandTool.run(command) }
        if CommandLine.arguments.contains("--self-test") { SelfTest.run(); exit(0) }
        if CommandLine.arguments.contains("--session-child") { SessionChild.run() }
        if CommandLine.arguments.contains("--benchmark") { Benchmark.run() }
        if CommandLine.arguments.contains("--live-benchmark") { LiveBenchmark.run() }
        if CommandLine.arguments.contains("--ui-snapshot") { UISnapshot.run() }
        if CommandLine.arguments.contains("--ui-benchmark") { UIBenchmark.run() }
        let isolated = CommandLine.arguments.contains("--ui-test")
        if !isolated { CommandTool.refuseUnknownOption() }
        let model = Studio(restoreSource: !isolated, starter: false, session: isolated ? nil : SessionStore(SessionStore.standard))
        if isolated, let i = CommandLine.arguments.firstIndex(of: "--ui-test-source"), i+1 < CommandLine.arguments.count {
            model.setSourceFolder(URL(fileURLWithPath: CommandLine.arguments[i+1]))
        }
        _studio = AppState(initialValue: model)
    }
    var body: some Scene {
        Window("Meld", id: "studio") {
            StudioView(studio: studio)
        }.defaultSize(width: 1280, height: 820).windowStyle(.automatic).windowToolbarStyle(.unified(showsTitle: false))
            .commands { MeldCommands(studio: studio) }
    }
}
