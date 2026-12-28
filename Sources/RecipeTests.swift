import AppKit
import ImageIO

/// A recipe is the only way back to a picture: it must hold everything, open the same picture later,
/// and refuse what it can't open the same.
@MainActor
enum RecipeTests {
    static func run(output: URL) throws {
        let check = SelfTest.check, wait = SelfTest.wait, files = SelfTest.files
        func read(_ url: URL) -> CGImage { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)! }
        func largestDifference(_ a: CGImage, _ b: CGImage) -> Int {
            guard a.width == b.width, a.height == b.height else { return 255 }
            let (p, q) = (a.dataProvider!.data! as Data, b.dataProvider!.data! as Data)
            return p.withUnsafeBytes { (p: UnsafeRawBufferPointer) in q.withUnsafeBytes { (q: UnsafeRawBufferPointer) in
                zip(p, q).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
            }}
        }
        /// The same recipe, ignoring layer identities, with images compared by the file they came from.
        func sameRecipe(_ a: Artwork, _ b: Artwork) -> Bool {
            func plain(_ art: Artwork) -> Artwork {
                var art = art
                for i in art.layers.indices { art.layers[i].id = UUID(uuid: UUID_NULL); art.layers[i].image = nil }
                return art
            }
            return plain(a) == plain(b)
        }

        let root = try SelfTest.folder("recipes", in: output), folder = try SelfTest.photographs(4, width: 2700, in: root)
        let photos = try files(folder), originals = try photos.map { try Data(contentsOf: $0) }

        // Every setting survives the card, for every style, stage and variation.
        let materials = photos.map { PreparedMaterial(MaterialLoader().load($0, maximum: 2400)!.layer) }
        let hashes = SourceHashes(), encoded = root.appendingPathComponent("card.recipe.json")
        var exact = true
        for (s, style) in CompositionStyle.allCases.enumerated() {
            for (i, plan) in TrialGenerator.plans(count: 36, seed: UInt64(s + 1)).prefix(12).enumerated() {
                var art = TrialGenerator.compose(materials, style: style, aspect: Artwork.aspects[i % 3], seed: UInt64(i + 1), plan: plan)
                if i % 2 == 1 { art = TrialGenerator.vary(art, materials: materials, seed: UInt64(i), amount: 1.6) }
                let card = RecipeCard(Trial(number: 1, style: style, art: art, thumbnail: materials[0].layer.image!.thumbnail), output: .init(file: "t.png", width: 1, height: 1), hashes: hashes)
                try card.data().write(to: encoded)
                let back = try RecipeCard(contentsOf: encoded)
                exact = try exact && sameRecipe(RecipeReader(folder: nil, cancelled: { false }).artwork(back), art) && back.style == style
            }
        }
        check(exact, "a recipe card keeps every setting exactly, for all styles, stages and variations")
        ranges(materials, hashes)

        // Export, open in another session and export again: an edited preview, a variation and an echo.
        func session() -> Studio {
            let studio = Studio(restoreSource: false); studio.setSourceFolder(folder)
            var seeds = RecipeRandom(seed: 5); studio.nextSeed = { seeds.next() }
            return studio
        }
        func export(_ studio: Studio, _ trials: [Trial], _ name: String) throws -> [URL] {
            let parent = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            studio.exportTrials(trials, to: parent); wait { !studio.exportingTrials }
            return try files(files(parent)[0])
        }
        let studio = session()
        studio.makeTrials(); wait { !studio.makingTrials }
        let edited = studio.trials[0].id
        studio.openTrial(edited)
        studio.setRefinement("distortion", value: 0.6)
        studio.change("colour") { $0.warp.saturation = 1.7 }
        studio.updateLayer("mask") { $0.stretch = 1.4; $0.stretchAngle = 20 }
        studio.addPattern(.stripes)
        studio.showTrials()
        let echo = studio.trials.first { TrialGenerator.stages(of: $0.art).contains("echo") }!.id
        studio.makeVariations(of: echo); wait { !studio.makingTrials }
        let varied = studio.trials.first { $0.group == studio.groups[0].id }!.id
        let chosen = [edited, echo, varied].map { id in studio.trials.first { $0.id == id }! }.sorted { "\($0.title).recipe.json" < "\($1.title).recipe.json" }
        let first = try export(studio, chosen, "first"), other = session()
        other.openRecipes(first.filter { $0.pathExtension == "json" }); wait { !other.makingTrials }
        let second = try export(other, other.trials, "second")
        check(other.trials.count == 3 && zip(other.trials, chosen).allSatisfy { again, before in
            largestDifference(read(second.first { $0.lastPathComponent == "\(again.title).png" }!), read(first.first { $0.lastPathComponent == "\(before.title).png" }!)) <= 1
        }, "reopened recipes export the same pixels, including an edited preview, a variation and an echo")

        // A card the user wasn't asked about is never replaced.
        studio.openTrial(edited)
        let picture = root.appendingPathComponent("One picture.png"), recipe = RecipeCard.url(beside: picture)
        studio.export(to: picture); wait { !studio.exporting }
        let card = try RecipeCard(contentsOf: recipe), kept = try Data(contentsOf: recipe)
        try FileManager.default.removeItem(at: picture)
        studio.change("contrast") { $0.warp.contrast = 1.3 }
        studio.export(to: picture); wait { !studio.exporting }
        check(try Data(contentsOf: recipe) == kept && RecipeCard(contentsOf: root.appendingPathComponent("One picture 2.recipe.json")).art.warp.contrast == 1.3, "a new PNG never replaces another picture's recipe card")

        // Refused, and the session is left alone.
        func refused(_ url: URL, _ reason: String, _ message: String) {
            let trials = studio.trials.map(\.id)
            studio.openRecipes([url]); wait { !studio.makingTrials }
            check(studio.error?.description.contains(reason) == true && studio.trials.map(\.id) == trials, message)
            studio.error = nil
        }
        func rewritten(_ edits: [([Any], Any)]) throws -> URL {
            func changed(_ node: Any, _ rest: ArraySlice<Any>, _ value: Any) -> Any {
                guard let key = rest.first else { return value }
                if let i = key as? Int { var list = node as! [Any]; list[i] = changed(list[i], rest.dropFirst(), value); return list }
                var map = node as! [String: Any]; map[key as! String] = changed(map[key as! String] ?? 0, rest.dropFirst(), value); return map
            }
            var json = try JSONSerialization.jsonObject(with: kept)
            for (path, value) in edits { json = changed(json, path[...], value) }
            let url = root.appendingPathComponent("rewritten.recipe.json")
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            return url
        }
        refused(try rewritten([(["format"], 2)]), "newer Meld", "a card with a later format is refused")
        // Damaged settings crashed or hung a render before they were checked.
        let pattern: [Any] = ["art", "layers", card.art.layers.firstIndex { $0.settings.material != .image }!, "settings"]
        for (name, edits) in [("rings 0.5", [(pattern + ["material"], "rings"), (pattern + ["frequency"], 0.5)]), ("dots -5", [(pattern + ["material"], "dots"), (pattern + ["frequency"], -5)]),
                              ("frequency 1e8", [(pattern + ["frequency"], 1e8)]), ("wavelength 1e308", [(["art", "warp", "wavelength"], 1e308), (["art", "warp", "wave"], 0.3)]),
                              ("scale 1e300", [(pattern + ["scale"], 1e300)]), ("tiles -1", [(pattern + ["tiles"], -1)]), ("levels", [(["art", "effects", "levels"], -3)])] as [(String, [([Any], Any)])] {
            refused(try rewritten(edits), "settings that Meld can’t use", "a card with damaged settings is refused: \(name)")
        }
        let used = photos.first { $0.path == card.sources[0].path }!, bytes = try Data(contentsOf: used)
        try originals.first { $0 != bytes }!.write(to: used)
        refused(recipe, used.lastPathComponent, "a recipe with a replaced photograph is refused")
        try bytes.write(to: used)

        // A card from 0.7, kept word for word, with settings left out: later versions must still open it.
        let old = root.appendingPathComponent("kept.recipe.json")
        try Data("""
        {"format":1,"app":{"version":"0.7","renderer":1,"macOS":"27.3.0"},"title":"07 · Vortex","style":"Vortex","exported":"2026-12-22T10:15:00Z",
        "output":{"file":"07 · Vortex.png","width":2400,"height":2400},
        "sources":[{"path":"\(used.path)","bytes":\(bytes.count),"sha256":"\(SourceHashes.sha256(used)!)","width":2700,"height":2100,"workingMaximum":2400,"development":"image"}],
        "art":{"aspect":"Square","background":{"r":0.9,"g":0.8,"b":0.7},"warp":{"twist":1.5,"bulge":0.2},"effects":{"symmetry":"vertical"},
        "layers":[{"source":0,"settings":{"name":"photo","material":"image","scale":1.6,"rotation":12}},
        {"settings":{"name":"Rings","material":"rings","opacity":0.2,"blend":"softLight","frequency":7,"ink":{"r":0.1,"g":0.2,"b":0.3},"paper":{"r":0.9,"g":0.7,"b":0.4}}}]}}
        """.utf8).write(to: old)
        var expected = Artwork()
        // The defaults are written out: changing one would change every picture whose card leaves it out.
        expected.background = Ink(0.9, 0.8, 0.7); expected.effects.symmetry = .vertical
        expected.warp = Warp(wave: 0, wavelength: 3, twist: 1.5, bulge: 0.2, pixel: 0, saturation: 1, contrast: 1, centerX: 0.5, centerY: 0.5)
        expected.layers = [Layer(name: "photo", material: .image, sourcePath: used.path, opacity: 1, scale: 1.6, rotation: 12, x: 0, y: 0, frequency: 12),
                           Layer(name: "Rings", material: .rings, opacity: 0.2, blend: .softLight, frequency: 7, ink: Ink(0.1, 0.2, 0.3), paper: Ink(0.9, 0.7, 0.4))]
        check(try sameRecipe(RecipeReader(folder: nil, cancelled: { false }).artwork(RecipeCard(contentsOf: old)), expected), "a 0.7 card with settings left out opens with their defaults")
        noise()
        check(try files(folder) == photos && zip(photos, originals).allSatisfy { try Data(contentsOf: $0) == $1 }, "making, exporting and opening pictures leaves the photographs unchanged")
    }

    /// Everything Meld can make fits the ranges that cards and saved sessions are checked against. A picture
    /// outside them would be lost at the next launch and could never be opened from its card.
    private static func ranges(_ materials: [PreparedMaterial], _ hashes: SourceHashes) {
        let thumbnail = materials[0].layer.image!.thumbnail
        let long = [(4000, 200), (200, 4000)].map { w, h in PreparedMaterial(Layer(name: "long", material: .image, image: SourceImage(Renderer.canvas(w: w, h: h)!.makeImage()!))) }
        var tried = 0, refused: [String] = []
        func test(_ art: Artwork, _ style: CompositionStyle, _ name: String) {
            tried += 1
            let card = RecipeCard(Trial(number: 1, style: style, art: art, thumbnail: thumbnail), output: .init(file: "t.png", width: 2400, height: 1714, detail: 0.4), hashes: hashes)
            if !card.usable { refused.append(name) }
        }
        for style in CompositionStyle.allCases { for seed in 1...40 {
            let pool = seed % 3 == 0 ? long : materials, plans = TrialGenerator.plans(count: 36, seed: UInt64(seed))
            var art = TrialGenerator.compose(pool, style: style, aspect: Artwork.aspects[seed % 3], seed: UInt64(seed), plan: plans[seed % 36])
            test(art, style, "\(style) \(seed)")
            for step in 0..<12 {
                art = TrialGenerator.vary(art, only: VariationFocus.allCases[step % 4], materials: pool, seed: UInt64(seed * 100 + step), amount: 2)
                test(art, style, "\(style) \(seed) variation \(step)")
            }
            // Reopening makes the distorted picture the new original, so Distortion can multiply again.
            for value in [1.75, 1.75, 1.75, 0] {
                let original = art
                for (key, most) in [("distortion", 1.75), ("pattern", 1.5), ("colour", 2.0)] { Refinement.apply(key, value: min(value, most), previous: 1, original: original, to: &art) }
                test(art, style, "\(style) \(seed) sliders \(value)")
            }
        }}
        // Every slider and stepper in the Canvas tab at its lowest and highest value.
        for high in [false, true] { for kind in StructureKind.allCases {
            func end(_ range: ClosedRange<Double>) -> Double { high ? range.upperBound : range.lowerBound }
            var photo = materials[0].layer, art = Artwork()
            photo.opacity = end(0...1); photo.scale = end(0.1...3); photo.rotation = end(-180...180); photo.x = end(-0.75...0.75); photo.y = photo.x
            photo.stretch = end(1...Refinement.maximumStretch); photo.stretchAngle = end(-90...90); photo.tiles = high ? 8 : 1
            photo.maskPosition = end(-0.5...1); photo.maskSoftness = end(0.01...0.5); photo.maskAngle = end(-180...180); photo.maskX = end(0...1); photo.maskY = end(0...1)
            var pattern = photo; pattern.material = .rings; pattern.image = nil; pattern.frequency = end(2...60); pattern.ink = Ink(end(0...1), 0, 0)
            art.layers = [photo, pattern]
            art.warp = Warp(wave: end(0...1), wavelength: end(1...12), twist: end(-5...5), bulge: end(-0.9...0.9), pixel: end(0...1), saturation: end(0...2), contrast: end(0.5...1.5), centerX: end(0...1), centerY: end(0...1))
            art.effects = Effects(symmetry: .both, splitX: end(0.25...0.75), splitY: end(0.25...0.75), colour: .hue, colourMix: end(0...1), levels: high ? 8 : 2, hue: end(-180...180),
                                  blur: .motion, blurAmount: end(0...0.1), blurAngle: end(-90...90), blurMix: end(0...1), grain: end(0...0.3))
            art.structure = .starting(kind, palette: materials[0].colours)
            art.structure.cell = 1 / end(10...80); art.structure.amount = end(0...1); art.structure.reach = end(0...0.5); art.structure.squeeze = end(0.2...1); art.structure.angle = end(-90...90)
            test(art, .flow, "\(kind) sliders \(high ? "high" : "low")")
        }}
        SelfTest.check(refused.isEmpty, "all \(tried) generated, varied and slider-extreme recipes pass the card's range check \(refused.prefix(5))")
    }

    /// Noise has no seed in a recipe, so another sequence or cell size would change every old picture that has it.
    private static func noise() {
        func rgba(_ image: CGImage) -> [UInt8] {
            let context = Renderer.canvas(w: image.width, h: image.height)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
        }
        var worst = 0, mean = 0.0
        for (w, h, frequency) in [(240, 240, 60.0), (480, 384, 23.0), (300, 500, 7.0)] {
            let layer = Layer(name: "n", material: .noise, frequency: frequency, ink: Ink(0.17, 0.23, 0.38), paper: Ink(0.95, 0.76, 0.42))
            let reference = Renderer.canvas(w: w, h: h)!
            reference.setFillColor(layer.paper.cg); reference.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let cell = Double(max(w, h)) / frequency / 8
            var seed: UInt64 = 812367
            for y in 0..<Int(ceil(Double(h) / cell)) { for x in 0..<Int(ceil(Double(w) / cell)) {
                seed = seed &* 6364136223846793005 &+ 1
                reference.setFillColor(layer.paper.mixed(with: layer.ink, amount: Double((seed >> 33) % 1000) / 999).cg)
                reference.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: cell, height: cell))
            }}
            let differences = zip(rgba(Renderer.pattern(layer, w: w, h: h)!), rgba(reference.makeImage()!)).map { abs(Int($0) - Int($1)) }
            worst = max(worst, differences.max()!); mean = max(mean, Double(differences.reduce(0, +)) / Double(differences.count))
        }
        SelfTest.check(worst <= 3 && mean < 0.25, "noise looks as it did in the first version (at most \(worst) levels of 255 apart)")
    }
}
