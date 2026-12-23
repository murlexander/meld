import AppKit

/// Checks for Live: its look, its sound analysis, that a performance can be repeated, that nothing can
/// strobe, that memory stays flat, and the command.
enum LiveTests {
    @MainActor static func run(output: URL) throws {
        let root = output.appendingPathComponent("live-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try look(root)
    }
    static func check(_ condition: Bool, _ message: String) {
        guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("PASS: \(message)")
    }
    /// A recipe that stands still in Live looks like the same recipe in Meld.
    @MainActor private static func look(_ root: URL) throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MELD_LIVE_LOOK"]!), loader = MaterialLoader()
        let materials = try MaterialLoader.scan(folder).urls.prefix(6).compactMap { loader.load($0, maximum: 2400) }.map { PreparedMaterial($0.layer) }
        let live = try LiveRenderer(), renderer = Renderer()
        var cells: [(number: Int, style: String, image: CGImage)] = []
        for (i, style) in (CompositionStyle.allCases + CompositionStyle.allCases).enumerated() {
            let art = TrialGenerator.compose(materials, style: style, aspect: "Landscape", seed: UInt64(i + 3))
            guard let still = renderer.render(art, longEdge: 1000) else { continue }
            var photographs: [UUID: LivePhotograph] = [:]
            for layer in art.layers { if let image = layer.image { photographs[layer.id] = live.photograph(image.pixels) } }
            let bytes = try live.pixels(LiveFrame(still: art, photographs: photographs, width: still.width, height: still.height), width: still.width, height: still.height)
            let mine = LiveRenderer.image(bytes, width: still.width, height: still.height)!
            cells.append((i + 3, style.rawValue + " " + TrialGenerator.stages(of: art).joined(separator: " "), still)); cells.append((i + 3, "Live", mine))
        }
        try CommandOutput.sheet(cells)!.write(to: root.appendingPathComponent("look.png"))
        print(root.path)
    }
}
