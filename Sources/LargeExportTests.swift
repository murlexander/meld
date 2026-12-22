import AppKit
import ImageIO

/// Checks for 4800-pixel exports: no gaps, the preview's look, real detail and honest fallbacks.
@MainActor
enum LargeExportTests {
    static func run(output: URL) throws {
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            print("PASS: \(message)")
        }
        func wait(_ condition: () -> Bool) {
            check(SelfTest.settle(condition, step: 0.005), "large export workflow settles")
        }
        func rgba(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
            let context = Renderer.canvas(w: w, h: h)!
            context.interpolationQuality = .high; context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        }
        func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
            Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
        }
        func files(_ folder: URL) throws -> [String: URL] {
            Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { ($0.lastPathComponent, $0) })
        }
        func image(_ url: URL) -> CGImage { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)! }

        // No transparency or background at 4800 pixels: every style with every forced stage plan.
        let solids = TrialTests.solidSources(), shapes = ["Square", "Portrait", "Landscape"]
        var gaps: [String] = []
        for (s, style) in CompositionStyle.allCases.enumerated() { for (p, plan) in TrialTests.forcedPlans.enumerated() {
            let aspect = shapes[(s + p) % 3]
            let art = TrialGenerator.compose(solids, style: style, aspect: aspect, seed: UInt64(s * 10 + p), plan: plan)
            if TrialTests.reveals(art, render: { Renderer.renderAlone($0, longEdge: 4800)! }) { gaps.append("\(style.rawValue) \(aspect) plan \(p)") }
        }}
        // Blocks use a reduced copy above 2400 pixels; check its edges for several sizes and centres.
        for (k, aspect) in shapes.enumerated() { for seed in 1...4 {
            let art = TrialGenerator.compose(solids, style: .blocks, aspect: aspect, seed: UInt64(k * 10 + seed), plan: StagePlan())
            if TrialTests.reveals(art, render: { Renderer.renderAlone($0, longEdge: 4800)! }) { gaps.append("Blocks \(aspect) seed \(seed)") }
        }}
        check(gaps.isEmpty, "4800-pixel exports have no transparent or background pixels in any style, stage or shape \(gaps)")

        // Photographs with fine lines, larger than the working copies.
        let root = output.appendingPathComponent("large-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let folder = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func photo(_ i: Int, spacing: Int, _ url: URL) throws {
            let c = Renderer.canvas(w: 5200, h: 3714)!
            c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [Ink(0.1, 0.2 + Double(i) * 0.2, 0.35).cg, Ink(0.95, 0.8, 0.6 - Double(i) * 0.2).cg] as CFArray, locations: [0, 1])!,
                                 start: .zero, end: CGPoint(x: 5200, y: 3714), options: [])
            c.setStrokeColor(CGColor(red: 0.05, green: 0.05, blue: 0.1, alpha: 0.25)); c.setLineWidth(CGFloat(spacing) / 4)
            for x in stride(from: -2000, to: 6400, by: spacing) { c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x + i * 900, y: 3714)) }
            c.strokePath()
            try PNGExport.data(c.makeImage()!)!.write(to: url)
        }
        for i in 0..<3 { try photo(i, spacing: 12, folder.appendingPathComponent("lines-\(i).png")) }
        let fine = root.appendingPathComponent("fine.png")
        try photo(1, spacing: 5, fine)
        let photos = try files(folder), originals = try photos.mapValues { try Data(contentsOf: $0) }
        let studio = Studio(restoreSource: false, starter: false)
        var seeds = RecipeRandom(seed: 11); studio.nextSeed = { seeds.next() }
        studio.setSourceFolder(folder)
        studio.makeTrials(); wait { !studio.makingTrials }

        // The large export looks like the preview, and Blocks look like their 2400-pixel export.
        var worst = (0.0, ""), blocks = 0.0
        for style in CompositionStyle.allCases {
            let art = studio.trials.first { $0.style == style }!.art
            let (small, standard) = (Renderer().render(art, longEdge: 480)!, Renderer.renderAlone(art, longEdge: 2400)!)
            let large = try autoreleasepool { Renderer.renderAlone(try LargeExport.prepare(art, edge: 4800, cancelled: { false }), longEdge: 4800)! }
            let reduced = rgba(large, small.width, small.height)
            let difference = meanDifference(reduced, rgba(small, small.width, small.height))
            print(String(format: "  %@: 4800 export vs preview %.2f/255, vs 2400 export %.2f/255", style.rawValue, difference,
                         meanDifference(reduced, rgba(standard, small.width, small.height))))
            if difference > worst.0 { worst = (difference, style.rawValue) }
            // From the same pixels, so only the way large blocks are made can differ.
            if style == .blocks { blocks = meanDifference(rgba(Renderer.renderAlone(art, longEdge: 4800)!, 1200, 1200), rgba(standard, 1200, 1200)) }
        }
        check(worst.0 < 8, "4800-pixel exports keep the preview's look in every style")
        print(String(format: "  Blocks at 4800 vs 2400: mean difference %.2f/255", blocks))
        check(blocks < 1, "Blocks keep the same blocks and colours at 4800 pixels")

        // Real detail: a plain crop is sharper than its enlarged 2400-pixel export.
        var plain = Artwork(); plain.aspect = "Landscape"
        plain.layers = [MaterialLoader().load(fine, maximum: 2400)!.layer]
        func sharpness(_ image: CGImage) -> Double {
            let p = rgba(image, 4800, 3428)
            var sum = 0
            for y in stride(from: 500, to: 2900, by: 7) { for x in 500..<4300 { let o = (y * 4800 + x) * 4; sum += abs(Int(p[o + 1]) - Int(p[o + 5])) } }
            return Double(sum)
        }
        let prepared = try LargeExport.prepare(plain, edge: 4800, cancelled: { false })
        let gain = sharpness(Renderer.renderAlone(prepared, longEdge: 4800)!) / sharpness(Renderer.renderAlone(plain, longEdge: 2400)!)
        print(String(format: "  fine lines at 4800 pixels: %.1f times the contrast of an enlarged 2400-pixel export", gain))
        check(gain > 2, "a 4800-pixel export shows detail that the working copy doesn't have")
        check(LargeExport.detail(prepared, edge: 4800) == 1 && LargeExport.detail(plain, edge: 4800) < 0.51, "detail compares a photograph's pixels with the size it is shown at")
        plain.layers[0].scale = 3
        let zoomed = try LargeExport.prepare(plain, edge: 4800, cancelled: { false })
        check(zoomed.layers[0].image!.pixels.width == 5200 && (0.3...0.4).contains(LargeExport.detail(zoomed, edge: 4800)),
              "a photograph is decoded at no more than its own size, and the enlargement is measured")

        // Exports through the model, with a changed and a missing photograph.
        func export(_ trials: [Trial], _ name: String) throws -> [String: URL] {
            let parent = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            studio.exportTrials(trials, to: parent, size: .large); wait { !studio.exportingTrials }
            return try files(try files(parent).values.first!)
        }
        let picks = Array(studio.trials.prefix(3))
        let written = try export(picks, "large")
        check(studio.error == nil && written.count == 7 && picks.allSatisfy { image(written["\($0.title).png"]!).width == 4800 }, "picks export at 4800 pixels under their own names")
        let details = try picks.map { try RecipeCard(contentsOf: written["\($0.title).recipe.json"]!).output.detail! }
        let said = studio.result?.text ?? ""
        check(said.contains("at 4800 px") && said.contains("enlarged beyond the photos’ own pixels") == details.contains { $0 < 1 },
              "the export status says how many pictures are enlarged beyond their photos' pixels")
        func uses(_ name: String) -> (Trial) -> Bool { { $0.art.layers.contains { $0.opacity > 0 && $0.sourcePath?.hasSuffix(name) == true } } }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: photos["lines-0.png"]!.path)
        try FileManager.default.removeItem(at: photos["lines-2.png"]!)
        let broken = Array(studio.trials.filter { uses("lines-0.png")($0) || uses("lines-2.png")($0) }.prefix(2))
        // Every preview uses at least two of the three photographs, so the intact pick is cut down to one.
        var intact = studio.trials.first { trial in uses("lines-1.png")(trial) && !broken.contains { $0.id == trial.id } }!
        intact.art.layers.removeAll { $0.sourcePath?.hasSuffix("lines-1.png") != true }
        intact.art.effects.grain = 0.3 // The largest file by far, for the full disk below.
        let mixed = try export(broken + [intact], "mixed")
        check(broken.allSatisfy { trial in
            guard let url = mixed["\(trial.title) (2400 px).png"], mixed["\(trial.title).png"] == nil, mixed["\(trial.title) (2400 px).recipe.json"] != nil else { return false }
            let expected = Renderer.renderAlone(trial.art, longEdge: 2400)!, w = expected.width, h = expected.height
            return max(w, h) == 2400 && image(url).width == w && rgba(image(url), w, h) == rgba(expected, w, h)
        }, "a pick whose photograph changed or is missing is saved at 2400 pixels from memory, with the size in its name")
        check(studio.error?.description.contains("2 of 3 picks were saved at 2400 px") == true && studio.error?.description.contains("lines-") == true,
              "one message names the photographs that kept picks at 2400 pixels")
        check(studio.result?.text.hasPrefix("Exported 3 pictures, 1 at 4800 px") == true && image(mixed["\(intact.title).png"]!).width == 4800, "the status counts only the pictures saved at 4800 pixels")
        // A disk that fills up: the large picture no longer fits, so writing it stops the export.
        do {
            let sizes = try mixed.values.map { try Data(contentsOf: $0).count }.sorted()
            var limit = rlimit(); getrlimit(RLIMIT_FSIZE, &limit)
            let unlimited = limit.rlim_cur
            signal(SIGXFSZ, SIG_IGN); limit.rlim_cur = rlim_t(sizes[sizes.count - 2] + 1000); setrlimit(RLIMIT_FSIZE, &limit)
            studio.error = nil
            let full = Result { try export(broken + [intact], "full") }
            limit.rlim_cur = unlimited; setrlimit(RLIMIT_FSIZE, &limit)
            let left = try full.get()
            check(left.count == broken.count * 2 && !left.keys.contains("\(intact.title).png"), "a picture that no longer fits on the disk leaves no partial file \(left.keys.sorted())")
            check(studio.error?.description.hasPrefix("Couldn’t finish exporting your picks") == true && studio.result?.text == "Exported \(broken.count) of 3 pictures"
                  && studio.error?.description.contains("were saved at 2400 px because") == true, "a failed export still says which picks were saved at 2400 pixels")
        }
        studio.error = nil
        studio.openTrial(broken[0].id)
        studio.export(to: root.appendingPathComponent("Single.png"), size: .large); wait { !studio.exporting }
        check(studio.error != nil && FileManager.default.fileExists(atPath: root.appendingPathComponent("Single (2400 px).png").path)
              && !FileManager.default.fileExists(atPath: root.appendingPathComponent("Single.png").path), "a single export falls back in the same way")
        studio.export(to: root.appendingPathComponent("Single.png"), size: .large); wait { !studio.exporting }
        check(studio.error?.description.contains("Single (2400 px) 2.png") == true && FileManager.default.fileExists(atPath: root.appendingPathComponent("Single (2400 px) 2.recipe.json").path),
              "a repeated fallback takes the next free name")
        studio.error = nil; studio.showTrials()
        for (name, url) in photos { try originals[name]!.write(to: url) }

        // Memory stays level over several large exports, and stopping leaves only finished files.
        let fresh = Studio(restoreSource: false, starter: false)
        fresh.nextSeed = { seeds.next() }; fresh.setSourceFolder(folder)
        fresh.makeTrials(); wait { !fresh.makingTrials }
        var footprints: [Double] = []
        let run = root.appendingPathComponent("level", isDirectory: true)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let level = TrialExporter.write(Array(fresh.trials.prefix(8)), into: run, size: .large, cancelled: { false }) { _ in footprints.append(Benchmark.footprint().now) }
        // Single readings vary by up to 900 MB with what Core Image is still releasing; the lowest ones don't.
        print("  footprint after each large export: " + footprints.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " MB")
        check(level.failure == nil && level.exported.count == 8 && footprints[4...].min()! - footprints[..<4].min()! < 300, "eight large exports don't accumulate memory")
        let stopped = root.appendingPathComponent("stopped", isDirectory: true)
        try FileManager.default.createDirectory(at: stopped, withIntermediateDirectories: true)
        fresh.exportTrials(fresh.trials, to: stopped, size: .large)
        wait { fresh.trialExportProgress >= 1 || !fresh.exportingTrials }
        fresh.cancelTrialExport(); wait { !fresh.exportingTrials }
        let kept = try files(try files(stopped).values.first!)
        check(fresh.trialExportProgress < 36 && kept.count == fresh.trialExportProgress * 2 + 1 && fresh.error == nil
              && kept.values.filter { $0.pathExtension == "png" }.allSatisfy { NSImage(contentsOf: $0) != nil }, "stopping large exports leaves only finished files")
        check(try photos.allSatisfy { try Data(contentsOf: $1) == originals[$0] }, "large exports leave the photographs unchanged")
        try FileManager.default.removeItem(at: root)
    }
}
