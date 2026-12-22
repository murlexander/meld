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
            check(SelfTest.settle(condition, step: 0.005), "recipe workflow settles")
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
            try Renderer.normalizedPNG(Renderer.pattern(layer, w: 2700, h: 1800 + i * 100)!, maximum: 2700)!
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
                let card = RecipeCard(title: "t", style: style, art: art, output: .init(file: "t.png", width: 1, height: 1), hashes: hashes)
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

        // Export, open in another session and export again: an edited preview, a variation and an echo.
        func session() -> Studio {
            let studio = Studio(restoreSource: false, starter: false); studio.setSourceFolder(folder, scan: false)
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
        studio.showTrials()

        // Refusals name the reason and leave the session alone.
        func refused(_ url: URL, _ reason: String, _ message: String) {
            let trials = studio.trials.map(\.id), picks = studio.favouriteTrials, groups = studio.groups
            studio.openRecipes([url]); wait { !studio.makingTrials }
            check(studio.error?.contains(reason) == true && studio.trials.map(\.id) == trials && studio.favouriteTrials == picks && studio.groups == groups, message)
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
        let used = URL(fileURLWithPath: singleCard.sources[0].path), bytes = try Data(contentsOf: used)
        let aside = root.appendingPathComponent("aside", isDirectory: true)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: used, to: aside.appendingPathComponent(used.lastPathComponent))
        refused(root.appendingPathComponent("One picture.recipe.json"), used.lastPathComponent, "a recipe with a missing photograph is refused and names the file")
        let moved = Studio(restoreSource: false, starter: false)
        moved.setSourceFolder(root, scan: false)
        moved.openRecipes([root.appendingPathComponent("One picture.recipe.json")]); wait { !moved.makingTrials }
        check(moved.error == nil && moved.trials.count == 1, "a moved photograph is found by name inside the source folder")
        try originals[(photos.firstIndex { $0.lastPathComponent == used.lastPathComponent }! + 1) % photos.count].write(to: used)
        refused(root.appendingPathComponent("One picture.recipe.json"), used.lastPathComponent, "a recipe with a replaced photograph is refused")
        let changed = try export(studio, chosen, "changed")
        check(try changed.filter { $0.pathExtension == "json" }.contains { try !RecipeCard(contentsOf: $0).canReopen } && studio.status.contains("can’t be reopened"),
              "an export whose photographs changed says its recipe can't be reopened")
        try bytes.write(to: used)

        // A card from 0.7, kept word for word, with settings left out: later versions must still open it.
        let kept = """
        {"format":1,"app":{"version":"0.7","renderer":1,"macOS":"27.3.0"},"title":"07 · Vortex","style":"Vortex","exported":"2026-12-22T10:15:00Z",
        "output":{"file":"07 · Vortex.png","width":2400,"height":2400},
        "sources":[{"path":"PATH","bytes":1,"sha256":"HASH","width":2700,"height":2100,"workingMaximum":2400,"development":"image"}],
        "art":{"aspect":"Square","background":{"r":0.9,"g":0.8,"b":0.7},"warp":{"twist":1.5,"bulge":0.2},"effects":{"symmetry":"vertical"},
        "layers":[{"source":0,"settings":{"name":"photo","material":"image","scale":1.6,"rotation":12}},
        {"settings":{"name":"Rings","material":"rings","opacity":0.2,"blend":"softLight","frequency":7,"ink":{"r":0.1,"g":0.2,"b":0.3},"paper":{"r":0.9,"g":0.7,"b":0.4}}}]}}
        """
        let old = root.appendingPathComponent("kept.recipe.json")
        try Data(kept.replacingOccurrences(of: "PATH", with: used.path).replacingOccurrences(of: "HASH", with: SourceHashes.sha256(used)!).utf8).write(to: old)
        var expected = Artwork()
        expected.background = Ink(0.9, 0.8, 0.7); expected.warp.twist = 1.5; expected.warp.bulge = 0.2; expected.effects.symmetry = .vertical
        expected.layers = [Layer(name: "photo", material: .image, sourcePath: used.path, scale: 1.6, rotation: 12),
                           Layer(name: "Rings", material: .rings, opacity: 0.2, blend: .softLight, frequency: 7, ink: Ink(0.1, 0.2, 0.3), paper: Ink(0.9, 0.7, 0.4))]
        check(sameRecipe(try RecipeReader(folder: nil, cancelled: { false }).artwork(RecipeCard(contentsOf: old)), expected),
              "a 0.7 card with settings left out opens with their defaults")
        check(try zip(photos, originals).allSatisfy { try Data(contentsOf: $0) == $1 }, "exporting and opening recipes leaves the photographs unchanged")
    }
}
