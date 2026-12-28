import AppKit

/// The checks behind `--self-test`. Each one guards against a break that nobody would notice until
/// photographs, sessions, recipes or exports were lost or wrong, or Live flashed.
@MainActor
enum SelfTest {
    static func check(_ condition: Bool, _ message: String) {
        guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("PASS: \(message)")
    }
    static func wait(_ condition: () -> Bool) {
        if !settle(condition, step: 0.005) { check(false, "the work ends") }
    }
    /// Runs the main loop until `condition` holds. It fails after 60 seconds without any
    /// finished render, so a slow machine (for example throttled on battery) may take longer
    /// while renders keep completing, but a real hang still fails.
    static func settle(_ condition: () -> Bool, step: TimeInterval) -> Bool {
        var lastFinished = Renderer.finished, deadline = Date().addingTimeInterval(60)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(step))
            let finished = Renderer.finished
            if finished != lastFinished { lastFinished = finished; deadline = Date().addingTimeInterval(60) }
        }
        return condition()
    }
    /// A new folder in `output`, by its real path, because the sandbox compares real paths.
    static func folder(_ name: String, in output: URL) throws -> URL {
        let url = URL(fileURLWithPath: String(cString: realpath(output.path, nil)), isDirectory: true).appendingPathComponent("\(name)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func files(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
    }
    /// A folder of patterns as PNG files, all different.
    static func photographs(_ count: Int, width: Int = 1300, in root: URL) throws -> URL {
        let folder = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<count {
            let material = [Material.stripes, .dots, .rings, .checker][i % 4], part = Double(i) / Double(count)
            let layer = Layer(name: material.label, material: material, frequency: Double(4 + i * 2), ink: Ink(0.8 - part * 0.8, 0.25, 0.1 + part * 0.8), paper: Ink(0.95, 0.9 - part * 0.5, 0.6))
            try PNGExport.data(Renderer.pattern(layer, w: width, h: width * 7 / 10 + i * 40)!)!.write(to: folder.appendingPathComponent("Photo \(i).png"))
        }
        return folder
    }
    static func run() {
        setbuf(stdout, nil)
        let output = URL(fileURLWithPath: CommandLine.arguments.last ?? "/private/tmp/meld-checks", isDirectory: true)
        // MELD_SUITES=recipes,session runs only those suites, so that independent ones can run side by side.
        let suites: [(name: String, run: (URL) throws -> Void)] = [
            ("recipes", RecipeTests.run), ("exports", ExportTests.run), ("session", SessionTests.run), ("commands", CommandTests.run), ("live", LiveTests.run)]
        let wanted = ProcessInfo.processInfo.environment["MELD_SUITES"]?.split(separator: ",").map(String.init) ?? suites.map(\.name)
        for name in wanted where !suites.contains(where: { $0.name == name }) { fputs("FAIL: there is no suite \(name)\n", stderr); exit(1) }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            for suite in suites where wanted.contains(suite.name) { try suite.run(output) }
        } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        print(wanted.count == suites.count ? "All checks passed." : "Passed: \(wanted.joined(separator: ", ")).")
    }
}
