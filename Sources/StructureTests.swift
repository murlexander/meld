import AppKit

/// Checks for the structured styles: distinct looks, the same cells at every size, and controls.
@MainActor
enum StructureTests {
    static func run() throws {
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            print("PASS: \(message)")
        }
        let renderer = Renderer()
        /// Red, green and blue of each pixel, 0 to 255.
        func pixels(_ image: CGImage) -> [UInt8] {
            let context = Renderer.canvas(w: image.width, h: image.height)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
        }
        func step(_ p: [UInt8], _ a: Int, _ b: Int) -> Int { max(abs(Int(p[a]) - Int(p[b])), abs(Int(p[a + 1]) - Int(p[b + 1])), abs(Int(p[a + 2]) - Int(p[b + 2]))) }
        // Photographs with soft shapes of several sizes, so each geometry has something to rebuild.
        func photographs(scale: Double = 1) -> [PreparedMaterial] { (0..<3).map { i -> PreparedMaterial in
            let c = Renderer.canvas(w: Int(900 * scale), h: Int(700 * scale))!; c.scaleBy(x: scale, y: scale)
            c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [Ink(0.08, 0.15 + Double(i) * 0.1, 0.3).cg, Ink(0.95, 0.75, 0.6 - Double(i) * 0.2).cg] as CFArray, locations: [0, 1])!,
                                 start: .zero, end: CGPoint(x: 900, y: 700), options: [])
            var random = RecipeRandom(seed: UInt64(i + 1))
            for _ in 0..<60 {
                c.setFillColor(Ink(random.value(0...1), random.value(0...1), random.value(0...1)).cg.copy(alpha: 0.6)!)
                let size = random.value(30...220)
                c.fillEllipse(in: CGRect(x: random.value(-50...850), y: random.value(-50...650), width: size, height: size * random.value(0.4...1.6)))
            }
            return PreparedMaterial(Layer(name: "shapes \(i)", material: .image, image: SourceImage(c.makeImage()!), sourcePath: "/structures/\(i)"))
        }}
        let materials = photographs()

        // Distinct: with the same photographs, seed and no stages, a structured picture is far from
        // every other style, and its structure changes it. A mosaic keeps the average colour of
        // each area, so it differs from its own picture mostly at edges and in texture.
        var others: [CompositionStyle: Double] = [:], plain: [CompositionStyle: Double] = [:]
        for seed in 1...4 {
            func art(_ style: CompositionStyle) -> Artwork { TrialGenerator.compose(materials, style: style, aspect: "Square", seed: UInt64(seed), plan: StagePlan()) }
            let images = Dictionary(uniqueKeysWithValues: CompositionStyle.allCases.map { ($0, renderer.render(art($0), longEdge: 480)!) })
            for style in CompositionStyle.rotating {
                var off = art(style); off.structure = Structure()
                plain[style] = min(plain[style] ?? 255, FeatureTests.difference(images[style]!, renderer.render(off, longEdge: 480)!))
                for other in CompositionStyle.allCases where other != style { others[style] = min(others[style] ?? 255, FeatureTests.difference(images[style]!, images[other]!)) }
            }
        }
        for style in CompositionStyle.rotating {
            print(String(format: "  %@: at least %.1f/255 from every other style, %.1f/255 from the same picture without structure", style.rawValue, others[style]!, plain[style]!))
        }
        check(others.values.allSatisfy { $0 > 8 } && plain.values.allSatisfy { $0 > 2.5 }, "structured styles look different from every other style and from the unstructured picture")

        // A signature for each geometry, on one photograph.
        var base = Artwork(); base.layers = [materials[0].layer, Layer(name: "texture", material: .noise, opacity: 0.3, blend: .softLight, frequency: 40)]
        func structured(_ kind: StructureKind, _ edit: (inout Structure) -> Void = { _ in }) -> Artwork {
            var art = base; art.structure = .starting(kind, palette: materials[0].colours); edit(&art.structure); return art
        }
        let n = 600
        // Halftone: brightness along a row repeats at the cell width.
        let dots = pixels(renderer.render(structured(.halftone) { $0.cell = 1 / 30.0; $0.angle = 0; $0.amount = 1 }, longEdge: n)!)
        func correlation(_ p: [UInt8], _ lag: Int) -> Double {
            var xy = 0.0, xx = 0.0
            for y in stride(from: 0, to: n, by: 7) {
                let row = (0..<n).map { Double(p[(y * n + $0) * 4 + 1]) }, mean = row.reduce(0, +) / Double(n)
                for x in 0..<(n - lag) { xy += (row[x] - mean) * (row[x + lag] - mean); xx += (row[x] - mean) * (row[x] - mean) }
            }
            return xy / xx
        }
        let plainPixels = pixels(renderer.render(base, longEdge: n)!)
        let repeats = correlation(dots, 20) - correlation(dots, 10), before = correlation(plainPixels, 20) - correlation(plainPixels, 10)
        print(String(format: "  halftone: correlation at one cell minus half a cell %.2f (plain picture %.2f)", repeats, before))
        check(repeats > 0.2 && before < 0.05, "halftone repeats at its cell size")
        // Mosaic: flat cells whose borders lean, while Blocks have borders along rows and columns.
        func flatness(_ p: [UInt8]) -> (flat: Double, aligned: Double) {
            var flat = 0, steps = 0, aligned = 0
            for y in 1..<n { for x in 0..<n - 1 {
                let o = (y * n + x) * 4
                if step(p, o, o + 4) <= 1 { flat += 1; continue }
                // A straight vertical border continues at the same place in the row above.
                steps += 1; if step(p, o - n * 4, o - n * 4 + 4) > 1 { aligned += 1 }
            }}
            return (Double(flat) / Double((n - 1) * (n - 1)), Double(aligned) / Double(max(1, steps)))
        }
        var blocky = base; blocky.warp.pixel = 0.3
        let cells = flatness(pixels(renderer.render(structured(.mosaic), longEdge: n)!)), blocks = flatness(pixels(renderer.render(blocky, longEdge: n)!)), smooth = flatness(plainPixels)
        print(String(format: "  mosaic: %.0f%% flat, %.0f%% of borders straight (Blocks %.0f%% and %.0f%%, plain picture %.0f%% flat)",
                     cells.flat * 100, cells.aligned * 100, blocks.flat * 100, blocks.aligned * 100, smooth.flat * 100))
        check(cells.flat > 0.85 && smooth.flat < 0.5 && cells.aligned < 0.75 && blocks.aligned > 0.95, "mosaic cells are flat with irregular borders, unlike Blocks")
        // Slits: jumps at strip borders, none within a strip.
        let strips = pixels(renderer.render(structured(.slits) { $0.cell = 1 / 30.0; $0.reach = 0.3 }, longEdge: n)!)
        var border = 0.0, inside = 0.0
        // Strips count from the centre of the canvas, 20 pixels each here.
        for y in 0..<n { for k in 1..<30 { border += Double(step(strips, (y * n + k * 20 - 1) * 4, (y * n + k * 20) * 4)); inside += Double(step(strips, (y * n + k * 20 + 9) * 4, (y * n + k * 20 + 10) * 4)) } }
        print(String(format: "  slits: steps across a strip border are %.1f times those within a strip", border / inside))
        check(border > inside * 4, "slits jump at strip borders and run smoothly within a strip")

        // Cells keep their place and size between the preview and the export.
        var worst = 0.0
        for style in CompositionStyle.rotating { for seed in 1...2 {
            let art = TrialGenerator.compose(materials, style: style, aspect: "Landscape", seed: UInt64(seed), plan: StagePlan())
            let small = renderer.render(art, longEdge: 480)!, context = Renderer.canvas(w: small.width, h: small.height)!
            context.interpolationQuality = .high
            context.draw(Renderer.renderAlone(art, longEdge: 2400)!, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
            let difference = Double(zip(pixels(small), pixels(context.makeImage()!)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(small.width * small.height * 3)
            print(String(format: "  %@ seed %d: preview vs export %.2f/255", style.rawValue, seed, difference)); worst = max(worst, difference)
        }}
        check(worst < 8, "structures keep the same cells between previews and full-size exports")

        // Waves and a motion blur under a halftone make the deepest recipe; it must fit the memory target.
        var complete = true
        for seed in 1...12 {
            var art = TrialGenerator.compose(materials, style: .halftone, aspect: "Square", seed: UInt64(seed), plan: StagePlan(layering: .fade, colour: .paletteSwap, surface: .motionBlur))
            art.warp.wave = 0.15
            complete = complete && Renderer.renderAlone(art, longEdge: 2400) != nil
        }
        check(complete, "halftones over waves and blur render at 2400 pixels")
        // A structure added by hand to a core style, with every combination of its stages and
        // photographs of the usual working size. At the usual memory target about one in five of
        // these renders with slits failed.
        let large = photographs(scale: 8.0 / 3)
        var failed: [String] = []
        for (k, plan) in TrialGenerator.plans(count: 36, seed: 1).enumerated() { for kind in [StructureKind.slits, .mosaic, .halftone] where kind == .slits || k % 6 == 0 {
            var art = TrialGenerator.compose(large, style: CompositionStyle.core[k % 5], aspect: Artwork.aspects[k % 3], seed: UInt64(k), plan: plan)
            art.structure = .starting(kind, palette: materials[0].colours)
            if autoreleasepool(invoking: { Renderer.renderAlone(art, longEdge: 2400) }) == nil { failed.append("\(kind) \(k)") }
        }}
        check(failed.isEmpty, "structures added by hand to core styles render at 2400 pixels \(failed)")

        // Controls: 0 turns the structure off, 100% restores the recipe, and variations keep it.
        var controls = true, varied = true
        for (style, control) in [(CompositionStyle.halftone, "pattern"), (.slits, "distortion"), (.mosaic, "distortion")] {
            let original = TrialGenerator.compose(materials, style: style, aspect: "Portrait", seed: 7, plan: StagePlan(layering: .fade, colour: .paletteSwap))
            var art = original
            Refinement.apply(control, value: 0, previous: 1, original: original, to: &art)
            controls = controls && !art.structure.active
            Refinement.apply(control, value: 1.4, previous: 0, original: original, to: &art)
            controls = controls && art.structure.active
            Refinement.apply(control, value: 1, previous: 1.4, original: original, to: &art)
            controls = controls && art == original
            var off = original; Refinement.apply(control, value: 0, previous: 1, original: original, to: &off)
            for seed in 1...30 {
                let relative = TrialGenerator.vary(original, materials: materials, seed: UInt64(seed), amount: 1.8)
                varied = varied && relative.structure.kind == original.structure.kind && relative.structure.active && relative.structure != original.structure
                    && Structure.cells.contains(relative.structure.cell)
                    && !TrialGenerator.vary(off, materials: materials, seed: UInt64(seed), amount: 1.8).structure.active
            }
        }
        check(controls, "Pattern turns halftone off at 0 and Distortion slits and mosaic, and 100% restores the recipe")
        check(varied, "variations nudge a structure without changing its kind or reviving one that a control turned off")

        // Blur smears strips and printed lines, so neither a new picture nor a variation adds it.
        var sharp = true, dotsBlur = false, strong = true, own = true
        for style in [CompositionStyle.slits, .halftone] { for seed in 1...40 {
            let art = TrialGenerator.compose(materials, style: style, aspect: "Square", seed: UInt64(seed), plan: StagePlan(surface: seed % 2 == 0 ? .motionBlur : .zoomBlur))
            if art.structure.blurs { sharp = sharp && art.effects.blur == .none } else { dotsBlur = dotsBlur || art.effects.blur != .none }
            if style == .slits { strong = strong && art.structure.reach >= 0.22 && art.warp.contrast > 1 && art.warp.saturation >= 1.1 }
            guard art.structure.blurs else { continue }
            var relative = art
            for step in 0..<12 {
                relative = TrialGenerator.vary(relative, materials: materials, seed: UInt64(seed * 100 + step), amount: 2)
                sharp = sharp && !(relative.structure.blurs && relative.effects.blur != .none)
            }
            for i in 0..<12 {
                let row = TrialGenerator.vary(art, only: .pattern, materials: materials, seed: UInt64(seed * 100 + i), amount: 1)
                sharp = sharp && !(row.structure.blurs && row.effects.blur != .none)
            }
            var chosen = art; chosen.effects.blur = .motion; chosen.effects.blurAmount = 0.03; chosen.effects.blurMix = 0.6
            own = own && TrialGenerator.vary(chosen, materials: materials, seed: UInt64(seed), amount: 0.5).effects.blur == .motion
        }}
        check(sharp && dotsBlur, "slits and halftone lines are never blurred, halftone dots may be")
        check(own, "a blur set by hand over slits or lines stays in variations")
        check(strong, "slits shift far enough to read, with more contrast and colour than the photograph")

        // Inks from warm photographs: a dark ink on lighter paper, with cool prints among them.
        let warm = [Ink(0.85, 0.2, 0.1), Ink(0.6, 0.4, 0.2), Ink(0.95, 0.85, 0.7), Ink(0.2, 0.12, 0.08)]
        let prints = (0..<8).map { Structure.inks(warm, turn: $0) }
        check(prints.allSatisfy { $0[1].luminance - $0[0].luminance > 0.2 && $0[0].r <= max($0[0].g, $0[0].b) + 0.27 }, "halftone inks stay darker than their paper, and reds stay brick")
        check(prints.filter { $0[0].r < max($0[0].g, $0[0].b) - 0.03 }.count >= 4 && prints.contains { $0[1].luminance < 0.7 }, "warm photographs also print in blue and green, and on darker paper")
        let brown = (0..<3).map { i -> PreparedMaterial in
            let c = Renderer.canvas(w: 400, h: 300)!
            for (k, ink) in warm.enumerated() { c.setFillColor(ink.cg); c.fill(CGRect(x: (k + i) % 4 * 100, y: 0, width: 100, height: 300)) }
            return PreparedMaterial(Layer(name: "warm \(i)", material: .image, image: SourceImage(c.makeImage()!), sourcePath: "/warm/\(i)"))
        }
        var cool = 0, rows = 0
        for seed in 1...6 {
            let base = TrialGenerator.compose(brown, style: .halftone, aspect: "Square", seed: UInt64(seed), plan: StagePlan())
            for i in 0..<12 {
                let ink = TrialGenerator.vary(base, only: .colour, materials: brown, seed: UInt64(seed * 100 + i), amount: 1).structure.inks[0]
                rows += 1; if ink.r < max(ink.g, ink.b) - 0.03 { cool += 1 }
            }
        }
        check(cool * 5 >= rows * 2, "at least two in five colour variations of a warm halftone have a cool ink (\(cool) of \(rows))")
    }
}
