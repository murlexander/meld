import AppKit
import ImageIO

/// Checks for the command line. Commands run as an agent runs them, in processes of their own. Those
/// processes have another home folder, and the system kills them if they touch the owner's real
/// session or write among the photographs.
@MainActor
enum CommandTests {
    private struct Answer {
        let code: Int32, json: [String: Any], explanation: String
        var status: String? { json["status"] as? String }
        var error: String { json["error"] as? String ?? "" }
        var pictures: [[String: Any]] { json["pictures"] as? [[String: Any]] ?? [] }
        var problems: [[String: Any]] { json["problems"] as? [[String: Any]] ?? [] }
        func names(_ key: String) -> [String] { pictures.compactMap { $0[key] as? String } }
    }

    static func run(output: URL) throws {
        let fm = FileManager.default
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            print("PASS: \(message)")
        }
        func wait(_ condition: () -> Bool) { check(SelfTest.settle(condition, step: 0.005), "command workflow settles") }
        func files(_ folder: URL) throws -> [String] { try fm.contentsOfDirectory(atPath: folder.path).sorted() }
        func snapshot(_ folder: URL) throws -> [String] {
            try files(folder).map { name in
                let url = folder.appendingPathComponent(name), values = try fm.attributesOfItem(atPath: url.path)
                return "\(name) \(values[.modificationDate]!) \(SourceHashes.sha256(url) ?? "")"
            }
        }
        func object(_ url: URL) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:] }
        /// Every pixel can be read, so the file is complete.
        func whole(_ url: URL) -> Bool {
            guard let data = try? Data(contentsOf: url), data.suffix(8) == Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)?.dataProvider?.data != nil
        }

        let root = URL(fileURLWithPath: String(cString: realpath(output.path, nil)), isDirectory: true).appendingPathComponent("commands-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let photos = root.appendingPathComponent("photos", isDirectory: true), home = root.appendingPathComponent("home", isDirectory: true)
        let settings = home.appendingPathComponent("Library/Preferences"), support = home.appendingPathComponent("Library/Application Support/studio.meld.draft/Session")
        for folder in [photos, settings, support] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        for i in 0..<7 {
            let material = [Material.stripes, .dots, .rings, .checker][i % 4]
            let layer = Layer(name: material.label, material: material, frequency: Double(4 + i * 2),
                              ink: Ink(0.8 - Double(i) * 0.1, 0.25, 0.1 + Double(i) * 0.1), paper: Ink(0.95, 0.9 - Double(i) * 0.07, 0.6))
            try Renderer.normalizedPNG(Renderer.pattern(layer, w: 1300, h: 900 + i * 40)!, maximum: 1300)!.write(to: photos.appendingPathComponent("Photo \(i).png"))
        }
        // An owner who has a session and has chosen other settings.
        try Data("{\"format\":1}".utf8).write(to: support.appendingPathComponent("session.json"))
        let preferences = settings.appendingPathComponent("studio.meld.draft.plist")
        try PropertyListSerialization.data(fromPropertyList: ["source.path": "/nowhere", "export.size": 4800], format: .binary, options: 0).write(to: preferences)
        let original = try snapshot(photos), originalSession = try snapshot(support), originalSettings = try Data(contentsOf: preferences)

        // The user's real session, by path only. It doesn't have to exist.
        let real = SessionStore.standard.path
        // Not file-write-data: macOS asks for that when it only looks up the type of a file. The hashes
        // at the end show that no photograph was written to.
        let changes = ["create", "unlink", "xattr", "flags", "mode", "times", "owner"].map { "file-write-" + $0 }.joined(separator: " ")
        let rules = """
            (version 1)(allow default)(deny file* (subpath "\(real)") (with send-signal SIGKILL))\
            (deny \(changes) (subpath "\(photos.path)") (with send-signal SIGKILL))\
            (deny mach-lookup (global-name "com.apple.windowserver.active") (global-name "com.apple.dock.server"))
            """
        func start(_ arguments: [String]) throws -> (process: Process, output: Pipe, explanation: Pipe) {
            let process = Process(), output = Pipe(), explanation = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", rules, Bundle.main.executablePath!] + arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
            process.currentDirectoryURL = root
            process.standardOutput = output; process.standardError = explanation
            try process.run()
            return (process, output, explanation)
        }
        /// Waits for a command. Whatever happened, its output must be one JSON object that agrees with its exit code.
        func answer(_ run: (process: Process, output: Pipe, explanation: Pipe), _ name: String) -> Answer {
            let hang = DispatchWorkItem { run.process.terminate(); kill(run.process.processIdentifier, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: hang)
            let data = run.output.fileHandleForReading.readDataToEndOfFile(), explanation = String(decoding: run.explanation.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            run.process.waitUntilExit(); hang.cancel()
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = run.process.terminationStatus, codes: [String: [Int32]] = ["done": [0], "failed": [1], "wrong use": [2], "partial": [3], "unfinished": [3]]
            check(run.process.terminationReason == .exit && codes[json?["status"] as? String ?? ""]?.contains(code) == true && json?["command"] != nil,
                  "“\(name)” prints one JSON object that agrees with its exit code (\(code))")
            return Answer(code: code, json: json!, explanation: explanation)
        }
        func meld(_ arguments: String...) throws -> Answer { try answer(start(arguments), arguments.prefix(1).joined()) }
        func path(_ name: String) -> URL { root.appendingPathComponent(name) }

        // The same seed gives the same pictures, which are the app's own.
        let runs = try ["set", "again"].map { try start(["make", "photos", "--out", $0, "--count", "6", "--seed", "7", "--format", "portrait"]) }
        let set = answer(runs[0], "make"), again = answer(runs[1], "make")
        check(set.code == 0 && again.code == 0 && set.json["seed"] as? Int == 7 && set.names("file").count == 6, "make writes the pictures it was asked for and reports the seed")
        let pictures = set.names("file"), recipes = set.names("recipe")
        check(try files(path("set")) == (pictures + recipes + ["contact-sheet.png", "set.json"]).sorted() && set.json["contactSheet"] as? String == "contact-sheet.png",
              "an output folder has the pictures, their recipes, a contact sheet and set.json, and nothing else")
        check(try pictures.allSatisfy { try Data(contentsOf: path("set/\($0)")) == Data(contentsOf: path("again/\($0)")) }, "the same seed gives the same pictures")
        func session(_ seed: UInt64) -> Studio {
            let studio = Studio(restoreSource: false, starter: false); studio.nextSeed = { seed }
            return studio
        }
        let app = session(7); app.batchAspect = "Portrait"
        app.setSourceFolder(photos); wait { !app.materialsBusy }
        app.makeTrials(count: 6); wait { !app.makingTrials }
        check(try zip(app.trials, pictures).allSatisfy { try PNGExport.data($0.thumbnail) == Data(contentsOf: path("set/\($1)")) } && app.trials.map(\.style.rawValue) == set.names("style"),
              "a set equals the app's own for the same seed")
        let listed = try object(path("set/set.json")), list = listed["pictures"] as! [[String: Any]]
        check(listed["status"] as? String == "done" && list.map { $0["file"] as! String } == pictures && list.allSatisfy { !($0["sources"] as! [String]).isEmpty && $0["format"] as? String == "portrait" }
              && (listed["arguments"] as? [String])?.first == "make", "set.json lists every picture with its photographs")

        // Nothing is overwritten, and nothing is written among the photographs.
        let before = try snapshot(path("set"))
        try fm.createSymbolicLink(at: path("link"), withDestinationURL: photos)
        for out in ["set", "photos/new", "link/new/deeper", "PHOTOS/new", "photos"] {
            let refused = try meld("make", "photos", "--out", out)
            check(refused.code == 2 && refused.error.contains(out == "set" ? "isn’t empty" : "--out"), "--out \(out) is refused")
        }
        let recipe = "set/" + recipes[0], beside = try meld("adjust", recipe, "--contrast", "80", "--out", "photos/new")
        check(try beside.code == 2 && snapshot(path("set")) == before && files(photos).count == 7, "a refused command changes nothing")

        // Rendered recipes equal the app's exports, from the app's recipe and from the command's.
        for size in [ExportSize.standard, .large] {
            let parent = path("app-\(size.rawValue)"); try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            app.exportTrials(size == .large ? [app.trials[1]] : Array(app.trials.prefix(2)), to: parent, size: size); wait { !app.exportingTrials }
            let exported = parent.appendingPathComponent(try files(parent)[0]), cards = try files(exported).filter { $0.hasSuffix(".recipe.json") }
            let mine = size == .large ? [recipes[1]] : Array(recipes.prefix(2)), out = "render-\(size.rawValue)"
            let theirs = try answer(start(["render"] + cards.map { exported.appendingPathComponent($0).path } + ["--out", out, "--size", "\(size.rawValue)"]), "render")
            let own = try answer(start(["render"] + mine.map { "set/" + $0 } + ["--out", out + "-own", "--size", "\(size.rawValue)"]), "render")
            let expected = try cards.map { try Data(contentsOf: exported.appendingPathComponent($0.replacingOccurrences(of: ".recipe.json", with: ".png"))) }
            check(try theirs.code == 0 && theirs.names("file").map { try Data(contentsOf: path("\(out)/\($0)")) } == expected
                  && own.names("file").map { try Data(contentsOf: path("\(out)-own/\($0)")) } == expected, "a recipe rendered at \(size.rawValue) pixels equals the app's export, byte for byte")
            check(own.names("recipe") == mine && own.pictures.allSatisfy { $0["detail"] != nil && $0["from"] != nil }, "rendered pictures keep their numbers and say what they came from")
        }

        // Variations and adjustments are the app's own too.
        let varied = try meld("vary", recipe, "--out", "vary", "--only", "colour", "--count", "3", "--seed", "11")
        let other = session(11)
        other.openRecipes([path(recipe)]); wait { !other.makingTrials }
        let base = other.trials[0]
        other.makeVariations(of: base.id, count: 3, focus: .colour); wait { !other.makingTrials }
        check(try varied.code == 0 && varied.pictures.compactMap { $0["number"] as? Int } == [1, 2, 3]
              && other.trials.filter { $0.id != base.id }.map { PNGExport.data($0.thumbnail) } == varied.names("file").map { try Data(contentsOf: path("vary/\($0)")) }, "variations equal the app's own for the same seed")
        let adjusted = try meld("adjust", recipe, "--out", "adjust", "--distortion", "40%", "--pattern", "150", "--colour=30", "--contrast", "120")
        other.openTrial(base.id)
        other.setRefinement("distortion", value: 0.4); other.setRefinement("pattern", value: 1.5); other.setRefinement("colour", value: 0.3)
        other.change("contrast") { $0.warp.contrast = 1.2 }
        func plain(_ art: Artwork) -> Artwork {
            var art = art
            for i in art.layers.indices { art.layers[i].id = UUID(uuid: UUID_NULL); art.layers[i].image = nil }
            return art
        }
        let reopened = try RecipeReader(folder: nil, cancelled: { false }).artwork(RecipeCard(contentsOf: path("adjust/" + (adjusted.names("recipe").first ?? ""))))
        check(adjusted.code == 0 && plain(reopened) == plain(other.art) && plain(reopened) != plain(base.art), "adjust moves the same four sliders as the app")

        // Photographs that can't be opened or are gone.
        let damaged = path("damaged"); try fm.copyItem(at: photos, to: damaged)
        try Data("not a photograph".utf8).write(to: damaged.appendingPathComponent("Broken.jpg"))
        let partly = try meld("make", "damaged", "--out", "partly", "--count", "24", "--seed", "3")
        check(partly.code == 3 && partly.pictures.count == 24 && partly.problems.count == 1 && (partly.problems[0]["file"] as? String)?.hasSuffix("/Broken.jpg") == true,
              "a photograph that can't be opened is named, and the set is made from the others")
        let used = try object(path("partly/set.json"))["pictures"] as! [[String: Any]], gone = (used[0]["sources"] as! [String])[0]
        let needing = used.filter { ($0["sources"] as! [String]).contains(gone) }.compactMap { $0["recipe"] as? String }, spared = used.compactMap { $0["recipe"] as? String }.filter { !needing.contains($0) }
        try fm.removeItem(atPath: gone)
        let some = try meld("render", "partly/\(needing[0])", "partly/\(spared[0])", "--out", "some", "--size", "preview")
        check(some.code == 3 && some.pictures.count == 1 && (some.problems.first?["why"] as? String)?.contains("\(gone) (missing)") == true, "a recipe without its photograph is skipped, and the others are rendered")
        let none = try meld("vary", "partly/\(needing[0])", "--out", "none")
        check(none.code == 1 && none.error.contains("\(gone) (missing)") && !fm.fileExists(atPath: path("none").path), "without the photograph nothing is made and no folder stays")
        let about = try meld("info", "partly"), states = about.json["photographs"] as? [[String: String]] ?? []
        check(about.code == 0 && about.pictures.count == 24 && about.pictures.filter { $0["canRender"] as? Bool == false }.count == needing.count
              && states.filter { $0["state"] == "missing" }.map { $0["path"] } == [gone] && (about.json["madeBy"] as? [String: Any])?["seed"] as? Int == 3, "info names the missing photograph and the recipes that need it")

        // A command that is stopped.
        for (signal, folder, size) in [(SIGINT, "stopped", "2400"), (SIGKILL, "killed", "preview")] {
            let run = try start(["make", "photos", "--out", folder, "--count", "48", "--seed", "9", "--size", size])
            wait { !run.process.isRunning || ((try? object(path(folder + "/set.json"))["pictures"] as? [Any])?.count ?? 0) >= 2 }
            check(run.process.isRunning, "the command is still running when it is stopped")
            kill(run.process.processIdentifier, signal)
            if signal == SIGINT {
                let stopped = answer(run, "make, stopped")
                check(stopped.status == "unfinished" && stopped.json["contactSheet"] != nil, "a stopped command says so and still writes the contact sheet")
            } else { run.process.waitUntilExit() }
            let set = try object(path(folder + "/set.json")), pictures = set["pictures"] as! [[String: Any]]
            let named = pictures.flatMap { [$0["file"] as! String, $0["recipe"] as! String] }, present = try files(path(folder)).filter { !$0.hasPrefix(".") }
            check(set["status"] as? String == "unfinished" && (2..<48).contains(pictures.count) && Set(named).isSubset(of: present), "set.json is truthful after \(signal == SIGINT ? "Ctrl-C" : "a kill") (\(pictures.count) pictures)")
            check(try present.filter { $0.hasSuffix(".png") }.allSatisfy { whole(path("\(folder)/\($0)")) } && present.filter { $0.hasSuffix(".recipe.json") }.allSatisfy { try CommandRecipe(path("\(folder)/\($0)")).card.canReopen },
                  "every file that a \(signal == SIGINT ? "stopped" : "killed") command left is whole")
            if signal == SIGINT { check(try files(path(folder)).count == named.count + 2, "a stopped command leaves nothing unfinished behind") }
        }

        // Wrong use.
        let wrong: [(arguments: [String], says: String)] = [
            (["paint"], "make, vary"), (["--sizes"], "not a command"), (["make"], "folder of photographs"), (["make", "photos"], "--out"), (["make", "nowhere", "--out", "x"], "nowhere"),
            (["make", "photos", "--out", "x", "--count", "49"], "1 to 48"), (["make", "photos", "--out", "x", "--sede", "1"], "--seed"), (["make", "photos", "--out", "x", "--format", "round"], "landscape"),
            (["make", "photos", "--out", "x", "--seed"], "needs a value"), (["adjust", recipe, "--out", "x"], "--distortion"), (["adjust", recipe, "--out", "x", "--contrast", "20"], "50 to 150"),
            (["vary", recipe, recipe, "--out", "x"], "one recipe"), (["vary", recipe, "--out", "x", "--only", "size"], "composition"), (["render", "--out", "x"], "at least one"), (["help", "paint"], "recipe")]
        for first in stride(from: 0, to: wrong.count, by: 4) {
            let group = Array(wrong[first..<min(wrong.count, first + 4)])
            for (use, run) in zip(group, try group.map { try start($0.arguments) }) {
                let refused = answer(run, use.arguments.joined(separator: " "))
                check(refused.code == 2 && (refused.error + refused.explanation).contains(use.says) && refused.explanation.contains("meld help"), "wrong use says what to do: \(refused.error)")
            }
        }
        check(!fm.fileExists(atPath: path("x").path), "wrong use creates nothing")
        let hopeless = path("hopeless"); try fm.createDirectory(at: hopeless, withIntermediateDirectories: true)
        try Data("not a photograph".utf8).write(to: hopeless.appendingPathComponent("Broken.jpg"))
        let unreadable = try meld("make", "hopeless", "--out", "x")
        check(unreadable.code == 1 && unreadable.error.contains("could be opened") && !fm.fileExists(atPath: path("x").path), "a folder of files that can't be opened is explained")
        let notARecipe = try meld("info", "photos/Photo 0.png"), empty = try meld("make", "home", "--out", "x")
        check(notARecipe.code == 1 && empty.code == 1 && empty.error.contains("no photographs") && !fm.fileExists(atPath: path("x").path), "a file that isn't a recipe and a folder without photographs are explained")

        // Mistakes in an edited recipe.
        func edited(_ change: (inout [String: Any]) -> Void) throws -> URL {
            var card = try object(path(recipe)), art = card["art"] as! [String: Any], warp = art["warp"] as! [String: Any]
            change(&warp); art["warp"] = warp; card["art"] = art
            let url = path("edited.recipe.json"); try JSONSerialization.data(withJSONObject: card).write(to: url)
            return url
        }
        func complaint(_ url: URL) -> String { do { return try CommandRecipe(url).unknownText } catch { return (error as? CommandTool.Failure)?.message ?? "" } }
        check(try complaint(edited { $0["twist"] = 900 }).contains("art.warp.twist (900) is out of range") && complaint(edited { $0["wave"] = "big" }).contains("art.warp.wave:")
              && CommandRecipe(edited { $0["contrst"] = 1 }).unknown == ["art.warp.contrst"] && CommandRecipe(path(recipe)).unknown.isEmpty, "a mistake in an edited recipe is named")

        // The help names everything there is.
        let help = try meld("help"), text = CommandHelp.text(nil)!
        func keys(_ value: some Encodable) throws -> [String] { Array((try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]).keys) }
        let options = ["--out", "--count", "--format", "--seed", "--size", "--only"] + CommandTool.sliders.map { "--\($0.name) \(Int($0.range.lowerBound))-\(Int($0.range.upperBound))" }
        let names = try keys(Warp()) + keys(Effects()) + keys(Structure()) + keys(Layer(name: "", material: .image)) + Material.allCases.map(\.rawValue) + Blend.allCases.map(\.rawValue)
            + MaskKind.allCases.map(\.rawValue) + Symmetry.allCases.map(\.rawValue) + ColourTreatment.allCases.map(\.rawValue) + BlurKind.allCases.map(\.rawValue) + StructureKind.allCases.map(\.rawValue)
        let words = Set(text.split { !$0.isLetter }.map(String.init)), missing = names.filter { !words.contains($0) }
        check(help.code == 0 && help.explanation.contains(text) && options.allSatisfy(text.contains) && missing.isEmpty, "the help names every option, range and recipe setting\(missing.isEmpty ? "" : ": not \(missing)")")
        check(text.split(separator: "\n").allSatisfy { $0.count <= 100 }, "the help fits a terminal")

        // The contact sheet stays small enough to be seen as it is.
        let cell = app.trials[0].thumbnail
        check([1, 2, 5, 36, 48].allSatisfy { count in
            let image = CommandOutput.sheet(Array(repeating: (48, "Halftone", cell), count: count)).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            return image.map { max($0.width, $0.height) <= 1560 } ?? false
        }, "a contact sheet has at most 1560 pixels on its longest side")

        check(try snapshot(photos) == original, "the photographs are untouched")
        check(try snapshot(support) == originalSession && Data(contentsOf: preferences) == originalSettings, "the session and the preferences are untouched")
    }
}
