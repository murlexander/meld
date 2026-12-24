import AppKit
import ImageIO

/// Checks for recipe cards: exact settings, exact pixels after reopening, and refusals.
@MainActor
enum RecipeTests {
    static func run(output: URL) throws {
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            print("PASS: \(message)")
        }
        func wait(_ condition: () -> Bool) {
            if !SelfTest.settle(condition, step: 0.005) { check(false, "recipe workflow settles") }
        }
        func read(_ url: URL) -> CGImage {
            CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
        }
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
        func files(_ folder: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        }

        let root = output.appendingPathComponent("recipes-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let folder = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, material) in [Material.stripes, .dots, .rings, .checker].enumerated() {
            let layer = Layer(name: material.label, material: material, frequency: Double(5 + i * 3),
                              ink: Ink(0.7 - Double(i) * 0.2, 0.25, 0.2 + Double(i) * 0.2), paper: Ink(0.95, 0.85 - Double(i) * 0.1, 0.6))
            try SelfTest.normalizedPNG(Renderer.pattern(layer, w: 2700, h: 1800 + i * 100)!, maximum: 2700)!
                .write(to: folder.appendingPathComponent("\(material.label).png"))
        }
        let photos = try files(folder), originals = try photos.map { try Data(contentsOf: $0) }

        // Every setting survives the card, for every style, stage and variation.
        let loader = MaterialLoader()
        let materials = photos.map { PreparedMaterial(loader.load($0, maximum: 2400)!.layer) }
        let origin = materials[0].layer.image!.origin!
        check(origin.nativeWidth == 2700 && origin.nativeHeight == 2100 && origin.workingMaximum == 2400 && origin.development == .image && origin.unchanged,
              "a working copy remembers its file, full size and decoding size")
        let hashes = SourceHashes()
        let encoded = root.appendingPathComponent("card.recipe.json")
        var exact = true, shared = true
        for (s, style) in CompositionStyle.allCases.enumerated() {
            for (i, plan) in TrialGenerator.plans(count: 36, seed: UInt64(s + 1)).enumerated() {
                var art = TrialGenerator.compose(materials, style: style, aspect: ["Square", "Portrait", "Landscape"][i % 3], seed: UInt64(i + 1), plan: plan)
                if i % 2 == 1 { art = TrialGenerator.vary(art, materials: materials, seed: UInt64(i), amount: 1.6) }
                let card = RecipeCard(Trial(number: 1, style: style, art: art, thumbnail: materials[0].layer.image!.thumbnail), output: .init(file: "t.png", width: 1, height: 1), hashes: hashes)
                try card.data().write(to: encoded)
                let back = try RecipeCard(contentsOf: encoded)
                let reopened = try RecipeReader(folder: nil, cancelled: { false }).artwork(back)
                exact = exact && sameRecipe(reopened, art) && back.style == style
                // An echo shares its photograph with the base, which stage detection relies on.
                shared = shared && TrialGenerator.stages(of: reopened) == TrialGenerator.stages(of: art)
                if i == 11 { break }
            }
        }
        check(exact, "a recipe card keeps every setting exactly, for all styles, stages and variations")
        check(shared, "layers that share a photograph share it again after reopening")
        try rangeChecks(materials, check: check)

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
        let chosen = [edited, echo, varied].map { id in studio.trials.first { $0.id == id }! }
        let first = try export(studio, chosen, "first")
        let cards = first.filter { $0.pathExtension == "json" }
        check(studio.error == nil && first.count == 7 && Set(cards.map(\.lastPathComponent)) == Set(chosen.map { "\($0.title).recipe.json" }),
              "each exported PNG has its recipe card beside it")
        let other = session()
        other.openRecipes(cards); wait { !other.makingTrials }
        check(other.error == nil && other.trials.count == 3 && other.groups.map(\.title) == ["Recipes"]
              && other.favouriteTrials == Set(other.trials.map(\.id)) && other.stage == .previews, "recipes open in a new session as a row of picks")
        let dropped = session()
        dropped.importImages(cards); wait { !dropped.makingTrials && !dropped.importing }
        check(dropped.error == nil && dropped.trials.count == 3 && dropped.groups.map(\.title) == ["Recipes"], "recipes dropped on the window open as recipes, together in one row")
        dropped.importImages([cards[0], photos[0]]); wait { !dropped.makingTrials && !dropped.importing }
        check(dropped.error?.description.contains("Only the recipes") == true && dropped.trials.count == 4, "a photo dropped with a recipe is named as left out")
        let byTitle = chosen.sorted { "\($0.title).recipe.json" < "\($1.title).recipe.json" }
        check(zip(other.trials, byTitle).allSatisfy { $0.style == $1.style && sameRecipe($0.art, $1.art) && $0.original == $0.art },
              "a reopened recipe has its adjustments and starts as its own original")
        let second = try export(other, other.trials, "second")
        let worst = zip(other.trials, byTitle).map { again, before in
            largestDifference(read(second.first { $0.lastPathComponent == "\(again.title).png" }!), read(first.first { $0.lastPathComponent == "\(before.title).png" }!))
        }.max()!
        print("  reopened exports differ by at most \(worst)/255 per channel")
        check(worst <= 1, "reopened recipes export the same pixels, including an edited preview, a variation and an echo")
        other.makeTrials(); wait { !other.makingTrials }
        check(other.trials.count == 39, "a new set keeps reopened recipes, because they are picks")

        // One PNG from refinement has a card of its own.
        studio.openTrial(edited)
        let single = root.appendingPathComponent("One picture.png")
        studio.export(to: single); wait { !studio.exporting }
        let singleCard = try RecipeCard(contentsOf: root.appendingPathComponent("One picture.recipe.json"))
        check(studio.error == nil && singleCard.canReopen && singleCard.output.file == "One picture.png" && singleCard.output.width == 2400 && singleCard.title == chosen[0].title,
              "a single export writes its card beside the chosen file name")
        let singleURL = root.appendingPathComponent("One picture.png"), singlePNG = try Data(contentsOf: singleURL)

        // A card the user wasn't asked about is never replaced; replacing a PNG replaces its card.
        try FileManager.default.removeItem(at: singleURL)
        let keptCard = try Data(contentsOf: RecipeCard.url(beside: singleURL))
        studio.export(to: singleURL); wait { !studio.exporting }
        let renamed = root.appendingPathComponent("One picture 2.png")
        check(try studio.error == nil && !FileManager.default.fileExists(atPath: singleURL.path) && (Data(contentsOf: RecipeCard.url(beside: singleURL))) == keptCard
              && (Data(contentsOf: renamed)) == singlePNG && (RecipeCard(contentsOf: RecipeCard.url(beside: renamed)).output.file) == "One picture 2.png"
              && studio.result?.text == "Exported One picture 2.png, because One picture.recipe.json already exists", "a new PNG never replaces another picture's recipe card, and the status gives its name")
        try singlePNG.write(to: singleURL)
        studio.change("test") { $0.warp.contrast = 1.3 }
        studio.export(to: singleURL); wait { !studio.exporting }
        check(try studio.error == nil && studio.result?.text == "Exported One picture.png" && (RecipeCard(contentsOf: RecipeCard.url(beside: singleURL)).art.warp.contrast) == 1.3
              && (Data(contentsOf: singleURL)) != singlePNG, "replacing a PNG replaces its card too")
        studio.undo(); studio.export(to: singleURL); wait { !studio.exporting }

        // The name follows the structure: in the title, the file, the card and after reopening.
        let number = String(format: "%02d", studio.activeTrial!.number)
        studio.change("structure") { $0.structure = .starting(.mosaic, palette: []) }
        check(studio.activeTitle == "\(number) · Mosaic", "adding a structure renames the open preview at once")
        studio.showTrials()
        let mosaic = try export(studio, [studio.trials.first { $0.id == edited }!], "renamed")
        let again = session()
        again.openRecipes(mosaic.filter { $0.pathExtension == "json" }); wait { !again.makingTrials }
        check(try mosaic.contains { $0.lastPathComponent == "\(number) · Mosaic.png" } && again.trials.map(\.style) == [.mosaic]
              && (RecipeCard(contentsOf: mosaic.first { $0.pathExtension == "json" }!).style) == .mosaic, "the file name, the recipe card and the reopened preview use the new name")
        again.openTrial(again.trials[0].id); again.change("structure") { $0.structure = Structure() }
        check(again.activeTitle.map { !$0.contains("Mosaic") } == true, "removing a structure removes its name")
        let core = studio.trials.first { CompositionStyle.core.contains($0.style) }!
        studio.openTrial(core.id)
        studio.change("structure") { $0.structure = .starting(.slits, palette: []) }; studio.change("off") { $0.structure = Structure() }; studio.showTrials()
        check(studio.trials.first { $0.id == core.id }!.title == core.title, "a core style gets its own name back")

        // One pick that can't be rendered is skipped by name; the others and the contact sheet are written.
        studio.renderExport = { $0.warp.contrast == 0.77 ? nil : Renderer.renderAlone($0, longEdge: $1) }
        var failing = chosen; failing[1].art.warp.contrast = 0.77
        let skipped = try export(studio, failing, "skipped")
        check(skipped.filter { $0.pathExtension == "png" }.count == 3 && skipped.contains { $0.lastPathComponent == "Contact sheet.png" }
              && !skipped.contains { $0.lastPathComponent.hasPrefix(failing[1].title) } && studio.error == Problem(title: "1 of 3 picks wasn’t exported", message: "1 pick couldn’t be rendered and was skipped: \(failing[1].title).")
              && studio.result?.text == "Exported 2 pictures", "a pick that can't be rendered is skipped and named, and the rest is exported")
        studio.error = nil; studio.renderExport = Renderer.renderAlone

        // Refusals name the reason and leave the session alone.
        func refused(_ url: URL, _ reason: String, _ message: String) {
            let trials = studio.trials.map(\.id), picks = studio.favouriteTrials, groups = studio.groups
            studio.openRecipes([url]); wait { !studio.makingTrials }
            check(studio.error?.description.contains(reason) == true && studio.trials.map(\.id) == trials && studio.favouriteTrials == picks && studio.groups == groups, message)
            studio.error = nil
        }
        func rewritten(_ name: String, _ change: (inout [String: Any]) -> Void) throws -> URL {
            var json = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("One picture.recipe.json"))) as! [String: Any]
            change(&json)
            let url = root.appendingPathComponent("\(name).recipe.json")
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            return url
        }
        refused(try rewritten("later", { $0["format"] = 2 }), "newer Meld", "a card with a later format is refused")
        refused(try rewritten("unknown style", { $0["style"] = "Fresco" }), "newer Meld", "a card with an unknown style is refused")
        try Data("{\"a\": 1}".utf8).write(to: root.appendingPathComponent("other.json"))
        refused(root.appendingPathComponent("other.json"), "isn’t a Meld recipe", "another JSON file is refused")
        // Damaged settings crashed or hung a render before they were checked.
        func set(_ path: [Any], _ value: Any, in json: inout [String: Any]) {
            func changed(_ node: Any, _ rest: ArraySlice<Any>) -> Any {
                guard let key = rest.first else { return value }
                if let i = key as? Int { var list = node as! [Any]; list[i] = changed(list[i], rest.dropFirst()); return list }
                var map = node as! [String: Any]; map[key as! String] = changed(map[key as! String] ?? 0, rest.dropFirst()); return map
            }
            json = changed(json, path[...]) as! [String: Any]
        }
        let pattern = singleCard.art.layers.firstIndex { $0.settings.material != .image }!
        let settings: [Any] = ["art", "layers", pattern, "settings"]
        for (name, edits) in [("rings 0.5", [(settings + ["material"], "rings" as Any), (settings + ["frequency"], 0.5)]), ("dots -5", [(settings + ["material"], "dots"), (settings + ["frequency"], -5)]),
                              ("frequency 1e300", [(settings + ["frequency"], 1e300)]), ("frequency 1e8", [(settings + ["frequency"], 1e8)]), ("wavelength 1e308", [(["art", "warp", "wavelength"], 1e308), (["art", "warp", "wave"], 0.3)]),
                              ("scale 1e300", [(settings + ["scale"], 1e300)]), ("tiles -1", [(settings + ["tiles"], -1)]), ("levels", [(["art", "effects", "levels"], -3)]), ("bytes", [(["sources", 0, "bytes"], -1)]),
                              ("too many layers", [(["art", "layers"], Array(repeating: ["settings": ["name": "x", "material": "noise"]], count: RecipeCard.maximumLayers + 1))])] as [(String, [([Any], Any)])] {
            refused(try rewritten("damaged") { json in for (path, value) in edits { set(path, value, in: &json) } }, "settings that Meld can’t use", "a card with damaged settings is refused: \(name)")
        }
        refused(try rewritten("aspect", { set(["art", "aspect"], "Circle", in: &$0) }), "newer Meld", "a card with an unknown shape is refused")
        refused(try rewritten("device", { set(["sources", 0, "path"], "/dev/zero", in: &$0); set(["sources", 0, "bytes"], 0, in: &$0) }), "zero", "a card that names a device instead of a photograph is refused without reading it")
        var asked = 0
        check(SourceHashes.sha256(photos[0], cancelled: { asked += 1; return asked > 1 }) == nil && SourceHashes.sha256(photos[0]) != nil, "stopping also stops the reading of a large photograph")
        let used = URL(fileURLWithPath: singleCard.sources[0].path), bytes = try Data(contentsOf: used)
        let aside = root.appendingPathComponent("aside", isDirectory: true)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: used, to: aside.appendingPathComponent(used.lastPathComponent))
        refused(root.appendingPathComponent("One picture.recipe.json"), used.lastPathComponent, "a recipe with a missing photograph is refused and names the file")
        let moved = Studio(restoreSource: false)
        moved.setSourceFolder(root)
        moved.openRecipes([root.appendingPathComponent("One picture.recipe.json")]); wait { !moved.makingTrials }
        check(moved.error == nil && moved.trials.count == 1, "a moved photograph is found by name inside the source folder")
        try originals[(photos.firstIndex { $0.lastPathComponent == used.lastPathComponent }! + 1) % photos.count].write(to: used)
        refused(root.appendingPathComponent("One picture.recipe.json"), used.lastPathComponent, "a recipe with a replaced photograph is refused")
        let changed = try export(studio, chosen, "changed")
        check(try changed.filter { $0.pathExtension == "json" }.contains { try !RecipeCard(contentsOf: $0).canReopen } && studio.result?.text.contains("can’t be reopened") == true,
              "an export whose photographs changed says its recipe can't be reopened")
        try bytes.write(to: used)

        // A card from 0.7, kept word for word, with settings left out: later versions must still open it.
        let kept = """
        {"format":1,"app":{"version":"0.7","renderer":1,"macOS":"27.3.0"},"title":"07 · Vortex","style":"Vortex","exported":"2026-12-22T10:15:00Z",
        "output":{"file":"07 · Vortex.png","width":2400,"height":2400},
        "sources":[{"path":"PATH","bytes":BYTES,"sha256":"HASH","width":2700,"height":2100,"workingMaximum":2400,"development":"image"}],
        "art":{"aspect":"Square","background":{"r":0.9,"g":0.8,"b":0.7},"warp":{"twist":1.5,"bulge":0.2},"effects":{"symmetry":"vertical"},
        "layers":[{"source":0,"settings":{"name":"photo","material":"image","scale":1.6,"rotation":12}},
        {"settings":{"name":"Rings","material":"rings","opacity":0.2,"blend":"softLight","frequency":7,"ink":{"r":0.1,"g":0.2,"b":0.3},"paper":{"r":0.9,"g":0.7,"b":0.4}}}]}}
        """
        let old = root.appendingPathComponent("kept.recipe.json")
        try Data(kept.replacingOccurrences(of: "PATH", with: used.path).replacingOccurrences(of: "HASH", with: SourceHashes.sha256(used)!).replacingOccurrences(of: "BYTES", with: "\(bytes.count)").utf8).write(to: old)
        var expected = Artwork()
        // The defaults are written out: changing one would change every picture whose card leaves it out.
        expected.background = Ink(0.9, 0.8, 0.7); expected.effects.symmetry = .vertical
        expected.warp = Warp(wave: 0, wavelength: 3, twist: 1.5, bulge: 0.2, pixel: 0, saturation: 1, contrast: 1, centerX: 0.5, centerY: 0.5)
        expected.layers = [Layer(name: "photo", material: .image, sourcePath: used.path, opacity: 1, scale: 1.6, rotation: 12, x: 0, y: 0, frequency: 12),
                           Layer(name: "Rings", material: .rings, opacity: 0.2, blend: .softLight, frequency: 7, ink: Ink(0.1, 0.2, 0.3), paper: Ink(0.9, 0.7, 0.4))]
        check(try sameRecipe(RecipeReader(folder: nil, cancelled: { false }).artwork(RecipeCard(contentsOf: old)), expected),
              "a 0.7 card with settings left out opens with their defaults")
        check(try zip(photos, originals).allSatisfy { try Data(contentsOf: $0) == $1 }, "exporting and opening recipes leaves the photographs unchanged")
    }

    /// Everything Meld can make fits the ranges a card is checked against: generated recipes, long
    /// chains of variations, distorted and reopened recipes, very long photographs and every slider at both ends.
    private static func rangeChecks(_ materials: [PreparedMaterial], check: (Bool, String) -> Void) throws {
        let hashes = SourceHashes(), thumbnail = materials[0].layer.image!.thumbnail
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
        check(refused.isEmpty, "all \(tried) generated, varied and slider-extreme recipes pass the card's range check \(refused.prefix(5))")
    }
}
