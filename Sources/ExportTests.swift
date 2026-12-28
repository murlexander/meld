import AppKit
import ImageIO

/// An export looks like the preview, holds the pixels it promises, and leaves only whole files.
@MainActor
enum ExportTests {
    static func run(output: URL) throws {
        let check = SelfTest.check, wait = SelfTest.wait, fm = FileManager.default
        func rgba(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
            let context = Renderer.canvas(w: w, h: h)!
            context.interpolationQuality = .high; context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        }
        func image(_ url: URL) -> CGImage { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)! }

        // Photographs with fine lines, larger than the working copies.
        let root = try SelfTest.folder("exports", in: output), folder = root.appendingPathComponent("photos", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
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
        let studio = Studio(restoreSource: false)
        var seeds = RecipeRandom(seed: 11); studio.nextSeed = { seeds.next() }
        studio.setSourceFolder(folder)
        studio.makeTrials(); wait { !studio.makingTrials }
        /// The files of one export by name.
        func export(_ trials: [Trial], _ name: String, _ size: ExportSize, while running: () -> Void = {}) throws -> [String: URL] {
            let parent = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            studio.exportTrials(trials, to: parent, size: size); running(); wait { !studio.exportingTrials }
            return Dictionary(uniqueKeysWithValues: try SelfTest.files(SelfTest.files(parent)[0]).map { ($0.lastPathComponent, $0) })
        }

        // The size decides nothing but the size.
        var worst = (0.0, "")
        for style in CompositionStyle.allCases {
            let art = studio.trials.first { $0.style == style }!.art, small = Renderer().render(art, longEdge: 480)!
            let large = try autoreleasepool { Renderer.renderAlone(try LargeExport.prepare(art, edge: 4800, cancelled: { false }), longEdge: 4800)! }
            let (a, b) = (rgba(large, small.width, small.height), rgba(small, small.width, small.height))
            let difference = Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
            if difference > worst.0 { worst = (difference, style.rawValue) }
        }
        check(worst.0 < 8, "4800-pixel exports keep the preview's look in every style (at most \(String(format: "%.1f", worst.0)) levels of 255 apart, \(worst.1))")
        // Real detail: a plain crop is sharper than its enlarged 2400-pixel export.
        let fine = root.appendingPathComponent("fine.png"); try photo(1, spacing: 5, fine)
        var plain = Artwork(); plain.aspect = "Landscape"; plain.layers = [MaterialLoader().load(fine, maximum: 2400)!.layer]
        func sharpness(_ image: CGImage) -> Double {
            let p = rgba(image, 4800, 3428)
            var sum = 0
            for y in stride(from: 500, to: 2900, by: 7) { for x in 500..<4300 { let o = (y * 4800 + x) * 4; sum += abs(Int(p[o + 1]) - Int(p[o + 5])) } }
            return Double(sum)
        }
        check(try sharpness(Renderer.renderAlone(LargeExport.prepare(plain, edge: 4800, cancelled: { false }), longEdge: 4800)!) / sharpness(Renderer.renderAlone(plain, longEdge: 2400)!) > 2,
              "a 4800-pixel export shows detail that the working copy doesn't have")

        // Several pictures are rendered and compressed at once. Each file has its own picture's pixels.
        let picks = Array(studio.trials.prefix(8)), together = try export(picks, "together", .standard)
        check(picks.allSatisfy { trial in
            guard let url = together["\(trial.title).png"], let expected = Renderer.renderAlone(trial.art, longEdge: 2400) else { return false }
            let written = image(url), w = expected.width, h = expected.height
            return written.width == w && written.height == h && zip(rgba(written, w, h), rgba(expected, w, h)).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
        }, "every exported PNG decodes to exactly the rendered picture of its title")
        // Stopping keeps finished files and allows no late writes.
        let stopped = try export(studio.trials, "stopped", .standard) { wait { studio.trialExportProgress >= 2 || !studio.exportingTrials }; studio.cancelTrialExport() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        check(try studio.trialExportProgress < 36 && stopped.count == studio.trialExportProgress * 2 + 1 && SelfTest.files(stopped.values.first!.deletingLastPathComponent()).count == stopped.count
              && stopped.values.filter { $0.pathExtension == "png" }.allSatisfy { CGImageSourceCreateWithURL($0 as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.dataProvider?.data != nil },
              "stopping an export leaves only finished files, and none come later")

        // A changed and a missing photograph: never a working copy enlarged to 4800 pixels.
        func uses(_ name: String) -> (Trial) -> Bool { { $0.art.layers.contains { $0.opacity > 0 && $0.sourcePath?.hasSuffix(name) == true } } }
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: folder.appendingPathComponent("lines-0.png").path)
        try fm.removeItem(at: folder.appendingPathComponent("lines-2.png"))
        let broken = Array(studio.trials.filter { uses("lines-0.png")($0) || uses("lines-2.png")($0) }.prefix(2))
        // Every preview uses at least two of the three photographs, so the intact pick is cut down to one.
        var intact = studio.trials.first { trial in uses("lines-1.png")(trial) && !broken.contains { $0.id == trial.id } }!
        intact.art.layers.removeAll { $0.sourcePath?.hasSuffix("lines-1.png") != true }
        intact.art.effects.grain = 0.3 // The largest file by far, for the full disk below.
        let mixed = try export(broken + [intact], "mixed", .large)
        check(broken.allSatisfy { trial in
            guard let url = mixed["\(trial.title) (2400 px).png"], mixed["\(trial.title).png"] == nil else { return false }
            return max(image(url).width, image(url).height) == 2400
        } && mixed["\(intact.title).png"].map { max(image($0).width, image($0).height) } == 4800 && studio.error?.description.contains("2 of 3 picks were saved at 2400 px") == true,
              "a pick whose photograph changed or is missing is saved at 2400 pixels, and its name and a message say so")
        // A disk that fills up: the large picture no longer fits, so writing it stops the export.
        let sizes = try mixed.values.map { try Data(contentsOf: $0).count }.sorted()
        var limit = rlimit(); getrlimit(RLIMIT_FSIZE, &limit)
        let unlimited = limit.rlim_cur
        signal(SIGXFSZ, SIG_IGN); limit.rlim_cur = rlim_t(sizes[sizes.count - 2] + 1000); setrlimit(RLIMIT_FSIZE, &limit)
        studio.error = nil
        let full = Result { try export(broken + [intact], "full", .large) }
        limit.rlim_cur = unlimited; setrlimit(RLIMIT_FSIZE, &limit)
        check(try full.get().count == broken.count * 2 && full.get()["\(intact.title).png"] == nil && studio.error?.description.hasPrefix("Couldn’t finish exporting your picks") == true,
              "a picture that no longer fits on the disk leaves no partial file, and that is said")
        try fm.removeItem(at: root)
    }
}
