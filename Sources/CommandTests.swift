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
        func picture(_ url: URL) -> CGImage? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
        /// The same picture to the eye. Core Image doesn't promise the same bytes: from run to run, a few
        /// pixels can differ by one level of 255.
        func alike(_ a: CGImage?, _ b: CGImage?) -> Bool {
            guard let a, let b, a.width == b.width, a.height == b.height else { return false }
            func bytes(_ image: CGImage) -> [UInt8] {
                var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
                bytes.withUnsafeMutableBytes {
                    CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                }
                return bytes
            }
            let (x, y) = (bytes(a), bytes(b))
            return x.indices.reduce(0) { $0 + (abs(Int(x[$1]) - Int(y[$1])) > 2 ? 1 : 0) } * 1000 < x.count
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
        /// `closing` is a shell redirection, for example `2>&-`.
        func start(_ arguments: [String], closing: String? = nil) throws -> (process: Process, output: Pipe, explanation: Pipe) {
            let process = Process(), output = Pipe(), explanation = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", rules] + (closing.map { ["/bin/sh", "-c", "exec \"$0\" \"$@\" \($0)"] } ?? []) + [Bundle.main.executablePath!] + arguments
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
        check(pictures.allSatisfy { alike(picture(path("set/\($0)")), picture(path("again/\($0)"))) } && !alike(picture(path("set/\(pictures[0])")), picture(path("set/\(pictures[1])"))),
              "the same seed gives pictures that look the same")
        func session(_ seed: UInt64) -> Studio {
            let studio = Studio(restoreSource: false, starter: false); studio.nextSeed = { seed }
            return studio
        }
        let app = session(7); app.batchAspect = "Portrait"
        app.setSourceFolder(photos); wait { !app.materialsBusy }
        app.makeTrials(count: 6); wait { !app.makingTrials }
        check(zip(app.trials, pictures).allSatisfy { alike($0.thumbnail, picture(path("set/\($1)"))) } && app.trials.count == pictures.count && app.trials.map(\.style.rawValue) == set.names("style"),
              "a set looks the same as the app's own for the same seed")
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

        // The photographs' folder is known even when all of them are in its subfolders, also from a recipe
        // that was made from another one.
        for name in ["a", "b"] { try fm.createDirectory(at: path("nest"), withIntermediateDirectories: true); try fm.copyItem(at: photos, to: path("nest/" + name)) }
        let nested = "nested/" + (try meld("make", "nest", "--out", "nested", "--count", "1", "--seed", "5").names("recipe").first ?? "")
        let calmer = "calmer/" + (try meld("adjust", nested, "--contrast", "90", "--out", "calmer").names("recipe").first ?? "")
        for arguments in [["vary", nested], ["adjust", nested, "--contrast", "80"], ["render", nested], ["render", calmer]] {
            let refused = try answer(start(arguments + ["--out", "nest/new"]), arguments[0])
            check(try refused.code == 2 && refused.error.contains("holds the photographs") && files(path("nest")) == ["a", "b"], "\(arguments[0]) doesn't write above the photographs' own folders (\(arguments[1].prefix(6)))")
        }

        // Two commands with one new folder.
        let rivals = try ["12", "4"].map { try start(["make", "photos", "--out", "shared", "--count", $0, "--seed", $0]) }.map { answer($0, "make, at the same time") }
        let winner = rivals.first { $0.code == 0 }
        check(try rivals.map(\.code).sorted() == [0, 2] && files(path("shared")) == (winner!.names("file") + winner!.names("recipe") + ["contact-sheet.png", "set.json"]).sorted(),
              "of two commands with one output folder, one is refused and leaves nothing there")

        // A caller that closed the standard streams, and a link to the photographs.
        let closed = try answer(start(["make", "link", "--out", "closed", "--count", "1"], closing: "<&- 2>&-"), "make, without standard error")
        check(closed.code == 0 && closed.pictures.count == 1, "a link to a folder of photographs works, and progress never mixes with the answer")
        try fm.createSymbolicLink(at: path("set-link"), withDestinationURL: path("set"))
        check(try meld("info", "set-link").pictures.count == 6, "info follows a link to an output folder")

        // Rendered recipes look the same as the app's exports, from the app's recipe and from the command's.
        for size in [ExportSize.standard, .large] {
            let parent = path("app-\(size.rawValue)"); try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            app.exportTrials(size == .large ? [app.trials[1]] : Array(app.trials.prefix(2)), to: parent, size: size); wait { !app.exportingTrials }
            let exported = parent.appendingPathComponent(try files(parent)[0]), cards = try files(exported).filter { $0.hasSuffix(".recipe.json") }
            let mine = size == .large ? [recipes[1]] : Array(recipes.prefix(2)), out = "render-\(size.rawValue)"
            let theirs = try answer(start(["render"] + cards.map { exported.appendingPathComponent($0).path } + ["--out", out, "--size", "\(size.rawValue)"]), "render")
            let own = try answer(start(["render"] + mine.map { "set/" + $0 } + ["--out", out + "-own", "--size", "\(size.rawValue)"]), "render")
            let pairs = zip(cards.map { exported.appendingPathComponent($0.replacingOccurrences(of: ".recipe.json", with: ".png")) }, zip(theirs.names("file"), own.names("file")))
            check(theirs.code == 0 && theirs.pictures.count == cards.count && own.pictures.count == cards.count && pairs.allSatisfy { export, files in
                let expected = picture(export)
                return alike(picture(path("\(out)/\(files.0)")), expected) && alike(picture(path("\(out)-own/\(files.1)")), expected)
            }, "a recipe rendered at \(size.rawValue) pixels looks the same as the app's export")
            check(own.names("recipe") == mine && own.pictures.allSatisfy { $0["detail"] != nil && $0["from"] != nil }, "rendered pictures keep their numbers and say what they came from")
        }

        // Variations and adjustments are the app's own too.
        let varied = try meld("vary", recipe, "--out", "vary", "--only", "colour", "--count", "3", "--seed", "11")
        let other = session(11)
        other.openRecipes([path(recipe)]); wait { !other.makingTrials }
        let base = other.trials[0]
        other.makeVariations(of: base.id, count: 3, focus: .colour); wait { !other.makingTrials }
        let relatives = other.trials.filter { $0.id != base.id }
        check(varied.code == 0 && varied.pictures.compactMap { $0["number"] as? Int } == [1, 2, 3]
              && relatives.count == 3 && zip(relatives, varied.names("file")).allSatisfy { alike($0.thumbnail, picture(path("vary/\($1)"))) }, "variations look the same as the app's own for the same seed")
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

        // A drive that is disconnected, or a folder that is moved, while a command runs.
        try fm.copyItem(at: photos, to: path("drive"))
        let leaving = try start(["make", "drive", "--out", "left", "--count", "24", "--seed", "3", "--size", "4800"])
        wait { !leaving.process.isRunning || fm.fileExists(atPath: path("left/set.json").path) }
        try fm.moveItem(at: path("drive"), to: path("elsewhere"))
        let left = answer(leaving, "make, without its photographs")
        check(try left.status == "partial" && (1..<24).contains(left.pictures.count) && left.problems.count == 1 && (left.problems[0]["why"] as? String)?.contains("is gone") == true
              && files(path("left")) == (left.names("file") + left.names("recipe") + ["contact-sheet.png", "set.json"]).sorted(), "photographs that disappear are reported once, and the command stops (\(left.pictures.count) pictures)")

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

        func rewritten(_ change: (inout [String: Any], inout [String: Any]) -> Void) throws -> URL {
            var card = try object(path(recipe)), art = card["art"] as! [String: Any]
            change(&card, &art); card["art"] = art
            let url = path("rewritten.recipe.json"); try JSONSerialization.data(withJSONObject: card).write(to: url)
            return url
        }
        check(try complaint(rewritten { card, _ in card["format"] = 2 }).contains("format is 2") && complaint(rewritten { $1["aspect"] = "portrait" }).contains("Square, Portrait, Landscape"),
              "another format and an unknown shape are named, and not a setting that is fine")
        for source in [nil, -1, 99] as [Int?] {
            let url = try rewritten { _, art in
                var layers = art["layers"] as! [[String: Any]]
                let i = layers.firstIndex { ($0["settings"] as! [String: Any])["material"] as? String == "image" }!
                layers[i]["source"] = source; art["layers"] = layers
            }
            let described = try meld("info", url.path), refused = try meld("render", url.path, "--out", "x", "--size", "preview"), says = source.map { "source \($0)" } ?? "no source"
            check(described.pictures.first?["canRender"] as? Bool == false && (described.problems.first?["why"] as? String)?.contains(says) == true
                  && refused.code == 1 && refused.error.contains("art.layers.") && refused.error.contains(says) && !fm.fileExists(atPath: path("x").path), "a layer with \(says) is named by info and render")
        }

        // The help names everything there is.
        let help = try meld("help"), text = CommandHelp.text(nil)!
        func keys(_ value: some Encodable) throws -> [String] { Array((try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]).keys) }
        let options = LiveCommand.options.map { "--\($0)" } + LiveCue.allCases.map(\.rawValue) + ["--out", "--count", "--format", "--seed", "--size", "--only"] + CommandTool.sliders.map { "--\($0.name) \(Int($0.range.lowerBound))-\(Int($0.range.upperBound))" }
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
