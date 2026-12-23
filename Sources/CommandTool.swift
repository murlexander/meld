import AppKit

/// `Meld <command> …`: the command line for agents. It shows no window and has no session: every
/// `Studio` here is made without a `SessionStore` and without the remembered source folder.
/// Standard output is one JSON object; progress and explanations go to standard error.
/// `CommandHelp` describes the commands, and `CommandOutput` writes the files.
@MainActor
enum CommandTool {
    enum Status: String, Codable {
        case done, partial, failed, wrongUse = "wrong use"
        /// Still being made, or stopped before the end.
        case unfinished
    }
    struct Failure: Error {
        let status: Status, message: String
        init(status: Status = .failed, message: String) { self.status = status; self.message = message }
        static func use(_ message: String) -> Failure { Failure(status: .wrongUse, message: message) }
    }
    /// The four sliders of Refine with their ranges there, in percent.
    static let sliders: [(name: String, range: ClosedRange<Double>)] = [("distortion", 0...175), ("pattern", 0...150), ("colour", 0...200), ("contrast", 50...150)]
    static let sizes = ["preview", "2400", "4800"]
    /// Set by Ctrl-C and by a request to end.
    static let stop = CancellableJob()
    private static var signals: [DispatchSourceSignal] = []
    nonisolated(unsafe) private static var output: Int32 = 1
    /// Taken by whoever prints the answer, and never given back, so there is only one.
    nonisolated private static let answering = NSLock()
    /// An unfinished file or folder of `meld live`, for ending early.
    nonisolated(unsafe) static var discard: URL?

    /// The command, or nil for a normal launch and for the `--` modes that test Meld.
    static var requested: [String]? {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let first = arguments.first else { return nil }
        if first == "--help" || first == "-h" { return ["help"] }
        return first.hasPrefix("-") ? nil : arguments
    }
    /// A mistyped option must not open the app, because that would use the owner's session.
    /// AppKit's own options still do.
    static func refuseUnknownOption() {
        guard let first = CommandLine.arguments.dropFirst().first, !["-NS", "-Apple", "-psn"].contains(where: first.hasPrefix) else { return }
        run([first])
    }

    static func run(_ arguments: [String]) -> Never {
        // A caller may have closed these. The next file opened would take their place and receive the text.
        for descriptor in Int32(0)...2 where fcntl(descriptor, F_GETFD) == -1 {
            let null = open("/dev/null", O_RDWR)
            if null >= 0, null != descriptor { dup2(null, descriptor); close(null) }
        }
        // Anything a system framework prints goes to standard error, so the JSON stays alone.
        output = dup(1); dup2(2, 1)
        signal(SIGPIPE, SIG_IGN) // Whoever read the progress may be gone; the pictures still matter.
        let command = arguments[0]
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [stop] in
                if stop.cancelled { endAtOnce(command) } else { stop.cancel() }
            }
            source.resume(); signals.append(source)
        }
        do {
            if arguments.dropFirst().contains(where: { $0 == "--help" || $0 == "-h" }) { try help([command]) }
            switch command {
            case "help": try help(Array(arguments.dropFirst()))
            case "make": try make(Options(arguments, ["out", "count", "format", "seed", "size"]))
            case "vary": try vary(Options(arguments, ["out", "only", "count", "seed", "size"]))
            case "adjust": try adjust(Options(arguments, ["out", "size"] + sliders.map(\.name)))
            case "render": try render(Options(arguments, ["out", "size"]))
            case "info": try info(Options(arguments, []))
            case "live": try LiveCommand.run(Options(arguments, LiveCommand.options))
            default: throw Failure.use("“\(command)” is not a command. The commands are \(CommandHelp.commands.joined(separator: ", ")).")
            }
        } catch {
            _ = CommandOutput.release()
            let failure = error as? Failure ?? Failure(message: error.localizedDescription)
            say(failure.message + (failure.status == .wrongUse ? " Run `meld help\(CommandHelp.commands.contains(command) ? " " + command : "")`." : ""))
            finish(Refusal(command: command, status: failure.status, error: failure.message), failure.status)
        }
    }
    private struct Refusal: Encodable { let command: String, status: Status, error: String; var folder: String? }
    /// For a second request to stop, while the first waits for a picture or a photograph.
    nonisolated private static func endAtOnce(_ command: String) {
        let folder = CommandOutput.claimed?.folder.path, made = CommandOutput.release()
        if let discard { try? FileManager.default.removeItem(at: discard) }
        finish(made ? Refusal(command: command, status: .unfinished, error: "Stopped at once, so there is no contact sheet. set.json lists the finished pictures.", folder: folder)
               : Refusal(command: command, status: .failed, error: "Stopped before the first picture."), made ? .unfinished : .failed, any: made)
    }
    nonisolated static func finish(_ answer: some Encodable, _ status: Status, any made: Bool = false) -> Never {
        answering.lock()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        let data = ((try? encoder.encode(answer)) ?? Data("{\"status\":\"failed\"}".utf8)) + Data("\n".utf8)
        try? FileHandle(fileDescriptor: output).write(contentsOf: data)
        let code: Int32
        switch status {
        case .done: code = 0
        case .failed: code = 1
        case .wrongUse: code = 2
        case .partial: code = 3
        case .unfinished: code = made ? 3 : 1
        }
        // Not `exit`, which would take the graphics system down under a render that is still running.
        _exit(code)
    }
    static func say(_ text: String) { fputs("meld: \(text)\n", stderr) }

    // MARK: Arguments

    struct Options {
        let arguments: [String]
        private(set) var paths: [String] = []
        private var values: [String: String] = [:]

        init(_ arguments: [String], _ names: [String]) throws {
            self.arguments = arguments
            var rest = arguments.dropFirst()
            while let next = rest.popFirst() {
                guard next.hasPrefix("--") else { paths.append(next); continue }
                let parts = next.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init), name = parts[0]
                guard names.contains(name) else {
                    throw Failure.use("\(arguments[0]) has no option --\(name)." + (names.isEmpty ? "" : " Its options are \(names.map { "--" + $0 }.joined(separator: ", "))."))
                }
                guard values[name] == nil else { throw Failure.use("--\(name) is there twice.") }
                guard let value = parts.count == 2 ? parts[1] : rest.popFirst(), !value.isEmpty, !value.hasPrefix("--") else { throw Failure.use("--\(name) needs a value.") }
                values[name] = value
            }
        }
        subscript(name: String) -> String? { values[name] }
        func choice(_ name: String, _ all: [String], _ standard: String) throws -> String {
            guard let value = values[name] else { return standard }
            guard all.contains(value) else { throw Failure.use("--\(name) is one of \(all.joined(separator: ", ")), not “\(value)”.") }
            return value
        }
        func whole(_ name: String, _ range: ClosedRange<UInt64>) throws -> UInt64? {
            guard let value = values[name] else { return nil }
            guard let number = UInt64(value), range.contains(number) else { throw Failure.use("--\(name) is a whole number from \(range.lowerBound) to \(range.upperBound), not “\(value)”.") }
            return number
        }
        func percent(_ name: String, _ range: ClosedRange<Double>) throws -> Double? {
            guard let value = values[name] else { return nil }
            guard let number = Double(value.hasSuffix("%") ? String(value.dropLast()) : value), range.contains(number) else {
                throw Failure.use("--\(name) is a percentage from \(Int(range.lowerBound)) to \(Int(range.upperBound)), not “\(value)”.")
            }
            return number / 100
        }
        func number(_ name: String, _ range: ClosedRange<Double>) throws -> Double? {
            guard let value = values[name] else { return nil }
            guard let number = Double(value), range.contains(number) else { throw Failure.use("--\(name) is a number from \(Int(range.lowerBound)) to \(Int(range.upperBound)), not “\(value)”.") }
            return number
        }
        /// Every seed fits a JSON number, which many readers keep as a 64-bit float.
        func seed() throws -> UInt64 { try whole("seed", 0...9_007_199_254_740_991) ?? .random(in: 1...999_999_999) }
        func path(_ what: String) throws -> URL {
            guard paths.count == 1 else { throw Failure.use("\(arguments[0]) takes one \(what), not \(paths.count).") }
            return try Self.existing(paths[0])
        }
        static func existing(_ path: String) throws -> URL {
            guard FileManager.default.fileExists(atPath: path) else { throw Failure.use("There is nothing at \(path).") }
            return URL(fileURLWithPath: path)
        }
    }
    /// The folder at `url`, or the one that a link there leads to. Nil when it isn't a folder.
    static func folder(_ url: URL) -> URL? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else { return nil }
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil, let real = realpath(url.path, nil) else { return url }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    // MARK: Commands

    private static func help(_ topics: [String]) throws -> Never {
        guard topics.count <= 1, let text = CommandHelp.text(topics.first) else {
            throw Failure.use("There is help on \((CommandHelp.commands + ["recipe"]).joined(separator: ", ")).")
        }
        struct Answer: Encodable { let command = "help", status = Status.done, commands = CommandHelp.commands, note = "The help text is on standard error." }
        fputs(text + "\n", stderr)
        finish(Answer(), .done)
    }

    private static func make(_ options: Options) throws -> Never {
        let given = try options.path("folder of photographs"), seed = try options.seed(), size = try options.choice("size", sizes, "preview")
        let count = Int(try options.whole("count", 1...48) ?? 36), format = try options.choice("format", Artwork.aspects.map { $0.lowercased() }, "square")
        guard let folder = folder(given) else { throw Failure.use("\(given.path) is not a folder.") }
        let output = try CommandOutput(options, size: size, from: folder, photographs: [folder])
        let scan: MaterialScan
        do { scan = try MaterialLoader.scan(folder, cancelled: { stop.cancelled }) }
        catch { throw Failure(message: stop.cancelled ? "Stopped before the first picture." : "Couldn’t read \(folder.path): \(error.localizedDescription)") }
        guard !scan.urls.isEmpty else { throw Failure(message: "There are no photographs in \(folder.path) or its subfolders. Hidden files and links are skipped.") }
        if scan.unreadableFolders > 0 { output.report.problems.append(.init(file: folder.path, why: "\(counted(scan.unreadableFolders, "subfolder")) couldn’t be read.")) }
        say("Making \(counted(count, "picture")) from \(counted(scan.urls.count, "photograph")), seed \(seed).")

        let studio = Studio(restoreSource: false, starter: false)
        studio.nextSeed = { seed }; studio.batchAspect = format.capitalized
        studio.setSourceFolder(folder)
        settle(studio) { !studio.materialsBusy }
        studio.makeTrials(count: count)
        output.write(from: studio, count: count, seed: seed) { studio.trials }
        let (there, gone) = (studio.unreadablePhotos.filter { SourceOrigin.Stamp($0) != nil }, studio.unreadablePhotos.first { SourceOrigin.Stamp($0) == nil })
        output.report.problems += there.map { .init(file: $0.path, why: "It couldn’t be opened, so other photographs were used. macOS may not support this file.") }
        if let gone {
            if output.report.pictures.count < count { output.lost(gone.path) }
            else { output.report.problems.append(.init(file: gone.path, why: "It is gone, so other photographs were used.")) }
        }
        try output.finish(or: !studio.trials.isEmpty || gone != nil ? "" : "None of the photographs that Meld tried could be opened. macOS may not support them, so try JPEG or TIFF copies.")
    }

    private static func vary(_ options: Options) throws -> Never {
        let recipe = try options.path("recipe"), seed = try options.seed(), size = try options.choice("size", sizes, "preview")
        let count = Int(try options.whole("count", 1...48) ?? 12), only = try options.choice("only", VariationFocus.single.map(\.rawValue), "")
        let card = try CommandRecipe(recipe)
        let output = try CommandOutput(options, size: size, from: recipe, photographs: card.folders)
        output.note(card)
        say("Making \(counted(count, "variation")) of \(recipe.lastPathComponent), seed \(seed).")

        let studio = Studio(restoreSource: false, starter: false)
        studio.nextSeed = { seed }
        studio.openRecipes([recipe])
        settle(studio) { !studio.makingTrials }
        guard let base = studio.trials.first else { throw Failure(message: stop.cancelled ? "Stopped before the first picture." : card.unavailable) }
        studio.makeVariations(of: base.id, count: count, focus: VariationFocus(rawValue: only) ?? .everything)
        output.write(from: studio, count: count, seed: seed) { studio.trials.filter { $0.id != base.id } }
        try output.finish(or: studio.trials.count > 1 ? "" : "The variations couldn’t be rendered. Try another seed.")
    }

    private static func adjust(_ options: Options) throws -> Never {
        let recipe = try options.path("recipe"), size = try options.choice("size", sizes, "preview")
        let values = try sliders.compactMap { slider in try options.percent(slider.name, slider.range).map { (slider.name, $0) } }
        guard !values.isEmpty else { throw Failure.use("adjust needs at least one of \(sliders.map { "--" + $0.name }.joined(separator: ", ")).") }
        let card = try CommandRecipe(recipe)
        let output = try CommandOutput(options, size: size, from: recipe, photographs: card.folders)
        output.note(card)
        let original = try card.artwork(RecipeReader(folder: nil, cancelled: { stop.cancelled }))
        var art = original
        for (name, value) in values {
            let before = art
            // The same steps as `Studio.setRefinement` and the Contrast slider, from a freshly opened recipe.
            if name == "contrast" { art.warp.contrast = value }
            else { Refinement.apply(name, value: value, previous: 1, original: original, to: &art) }
            if art == before { output.report.notes.append("--\(name) \(Int((value * 100).rounded())) changed nothing in this picture.") }
        }
        output.write(card.trial(art))
        try output.finish()
    }

    private static func render(_ options: Options) throws -> Never {
        guard !options.paths.isEmpty else { throw Failure.use("render needs at least one recipe.") }
        let size = try options.choice("size", sizes, "2400"), files = try options.paths.map(Options.existing)
        var cards: [(file: URL, card: CommandRecipe)] = [], problems: [CommandOutput.Problem] = []
        for file in files {
            do { cards.append((file, try CommandRecipe(file))) }
            catch let failure as Failure where failure.status == .failed { problems.append(.init(file: file.path, why: failure.message)) }
        }
        let output = try CommandOutput(options, size: size, from: nil, photographs: cards.flatMap(\.card.folders))
        output.report.problems = problems
        // Pictures keep their numbers unless two have the same one.
        let numbers = cards.compactMap(\.card.number), keep = numbers.count == cards.count && Set(numbers).count == cards.count
        say("Rendering \(counted(cards.count, "picture")) at \(size == "preview" ? "preview size" : "\(size) pixels").")
        var reader = RecipeReader(folder: nil, cancelled: { stop.cancelled })
        let present = cards.map { $0.card.sources.filter { SourceOrigin.Stamp($0) != nil } }
        for (i, (file, card)) in cards.enumerated() where !output.stopped {
            // A reader keeps every photograph it has read, so memory needs a new one now and then.
            if i % 12 == 0 { reader = RecipeReader(folder: nil, cancelled: { stop.cancelled }) }
            output.note(card)
            do { try autoreleasepool { output.write(card.trial(try card.artwork(reader), number: keep ? numbers[i] : i + 1), from: file) } }
            catch let failure as Failure {
                if stop.cancelled { break }
                // Gone since the start, unlike a photograph that was missing all along.
                if let gone = present[i].first(where: { SourceOrigin.Stamp($0) == nil }) { output.lost(gone.path) }
                else { output.report.problems.append(.init(file: file.path, why: failure.message)) }
            }
            output.progress(of: cards.count)
        }
        try output.finish()
    }

    /// Runs the main loop until `condition` holds, passing on a request to stop.
    static func settle(_ studio: Studio, _ condition: () -> Bool) {
        while !condition() {
            if stop.cancelled { studio.cancelTrials(); if !studio.makingTrials { return } }
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    // MARK: Info

    private static func info(_ options: Options) throws -> Never {
        struct Photograph: Encodable { let path: String, state: CommandRecipe.State }
        struct Picture: Encodable {
            let recipe: String, picture: String?, title: String, style: String, format: String, width: Int, height: Int
            let contrast: Int, canRender: Bool, meld: String, exported: Date
        }
        struct Answer: Encodable {
            let command = "info"
            var status = Status.done, path: String, madeBy: CommandOutput.Origin? = nil, pictures: [Picture] = [], photographs: [Photograph] = [], problems: [CommandOutput.Problem] = []
        }
        let url = try options.path("recipe or folder")
        var answer = Answer(path: url.standardized.path), files = [url]
        if let folder = folder(url) {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasSuffix(".recipe.json") && !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.path < $1.path }
            answer.madeBy = CommandOutput.origin(of: url)
            guard !files.isEmpty else { throw Failure(message: "There are no recipes in \(url.path).") }
        }
        var states: [String: CommandRecipe.State] = [:]
        for file in files where !stop.cancelled {
            do {
                let recipe = try CommandRecipe(file), card = recipe.card, picture = file.deletingLastPathComponent().appendingPathComponent(card.output.file)
                for source in card.sources where states[source.path] == nil {
                    states[source.path] = CommandRecipe.state(source); answer.photographs.append(.init(path: source.path, state: states[source.path]!))
                }
                answer.pictures.append(Picture(recipe: file.lastPathComponent, picture: FileManager.default.fileExists(atPath: picture.path) ? card.output.file : nil,
                    title: card.title, style: card.style.rawValue, format: card.art.aspect.lowercased(), width: card.output.width, height: card.output.height,
                    contrast: Int((card.art.warp.contrast * 100).rounded()), canRender: recipe.misplaced == nil && card.sources.allSatisfy { states[$0.path] == .found },
                    meld: card.app.version, exported: card.exported))
                if let misplaced = recipe.misplaced { answer.problems.append(.init(file: file.path, why: misplaced)) }
                if !recipe.unknown.isEmpty { answer.problems.append(.init(file: file.path, why: recipe.unknownText)) }
            } catch let failure as Failure { answer.problems.append(.init(file: file.path, why: failure.message)) }
        }
        if stop.cancelled { throw Failure(message: "Stopped.") }
        guard let first = answer.pictures.isEmpty ? answer.problems.first : nil else {
            if !answer.problems.isEmpty { answer.status = .partial }
            finish(answer, answer.status)
        }
        throw Failure(message: first.why)
    }
}

/// A recipe card for a command, with errors that say which setting is wrong. The app only says that
/// a card is unusable, but an agent may have edited it.
@MainActor
struct CommandRecipe {
    enum State: String, Codable { case found, missing, changed, unverified }
    let file: URL, card: RecipeCard
    /// Settings in the file that Meld doesn't have, for example a misspelt one.
    let unknown: [String]

    init(_ file: URL) throws {
        self.file = file
        do { card = try RecipeCard(contentsOf: file) }
        catch {
            let reason = Self.reason(file) // Stopped, it doesn't know.
            throw CommandTool.Failure(message: CommandTool.stop.cancelled ? "Stopped." : reason.map { "Meld can’t use this recipe. " + $0 } ?? error.localizedDescription)
        }
        func keys(_ value: Any, _ path: String) -> [String] {
            if let list = value as? [Any] { return list.enumerated().flatMap { keys($1, "\(path).\($0)") } }
            guard let dictionary = value as? [String: Any] else { return [path] }
            return [path] + dictionary.filter { !($0.value is NSNull) }.flatMap { keys($0.value, "\(path).\($0.key)") }
        }
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: file)), read = try JSONSerialization.jsonObject(with: card.data())
        unknown = Set(keys(written, "")).subtracting(keys(read, "")).map { String($0.dropFirst()) }.sorted()
    }
    /// A recipe inside another file, such as a performance.
    init(card: RecipeCard, file: URL) throws { self.card = card; self.file = file; unknown = [] }
    var unknownText: String { "Meld doesn’t have \(unknown.prefix(5).joined(separator: ", ")), so \(unknown.count == 1 ? "it was" : "they were") ignored. Check the spelling." }
    /// The number in the title, as in `07 · Flow`.
    var number: Int? { Int(card.title.prefix { $0.isNumber }).flatMap { (1...9999).contains($0) ? $0 : nil } }
    var sources: [URL] { card.sources.map { URL(fileURLWithPath: $0.path) } }
    /// The folders that hold the photographs: the one right above each, and the ones the recipe's set was
    /// made from, found through the `set.json` files that lead back to it.
    var folders: [URL] {
        struct Made: Decodable { struct Picture: Decodable { let from: String? }; let from: String?, pictures: [Picture] }
        var found = Set(sources.map { $0.deletingLastPathComponent() }), seen: Set<URL> = [], next = [file.standardized.deletingLastPathComponent()]
        while let folder = next.popLast() {
            guard seen.insert(folder).inserted, let data = try? Data(contentsOf: folder.appendingPathComponent("set.json")),
                  let made = try? JSONDecoder().decode(Made.self, from: data) else { continue }
            for from in Set([made.from] + made.pictures.map(\.from)).compactMap({ $0 }) {
                let url = URL(fileURLWithPath: from)
                if CommandTool.folder(url) != nil { found.insert(url) } else { next.append(url.deletingLastPathComponent()) }
            }
        }
        return Array(found)
    }
    /// A photograph's layer that doesn't say which photograph, or nil.
    var misplaced: String? {
        for (i, layer) in card.art.layers.enumerated() where layer.settings.material == .image && !(layer.source.map(card.sources.indices.contains) ?? false) {
            return "art.layers.\(i) (\(layer.settings.name)) has \(layer.source.map { "source \($0)" } ?? "no source"), but the recipe has \(counted(card.sources.count, "photograph")), counted from 0."
        }
        return nil
    }
    var unavailable: String {
        if let misplaced { return "This recipe can’t be rendered. " + misplaced }
        let bad = card.sources.map { ($0.path, Self.state($0)) }.filter { $0.1 != .found }
        guard !bad.isEmpty else { return "This recipe couldn’t be rendered." }
        return "This recipe needs exactly the same photographs again: " + bad.map { "\($0.0) (\($0.1.rawValue))" }.joined(separator: ", ")
            + ". Put them back, or if they only moved, change their path under “sources” in the recipe."
    }
    func artwork(_ reader: RecipeReader) throws -> Artwork {
        do { return try reader.artwork(card) } catch { throw CommandTool.Failure(message: CommandTool.stop.cancelled ? "Stopped." : unavailable) }
    }
    func trial(_ art: Artwork, number: Int? = nil) -> Trial {
        Trial(number: number ?? self.number ?? 1, style: card.style, art: art, thumbnail: Renderer.canvas(w: 1, h: 1)!.makeImage()!)
    }

    /// Whether a photograph is the one the recipe was made from, as `RecipeReader` decides it.
    static func state(_ source: RecipeCard.Source) -> State {
        let url = URL(fileURLWithPath: source.path)
        guard let stamp = SourceOrigin.Stamp(url) else { return .missing }
        guard let expected = source.sha256 else { return .unverified }
        return stamp.bytes == source.bytes && SourceHashes.sha256(url) == expected ? .found : .changed
    }
    /// What is wrong with a card that couldn't be read, or nil.
    private static func reason(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let json: Any
        do { json = try JSONSerialization.jsonObject(with: data) }
        catch { return "It isn’t valid JSON: \((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)" }
        func card(_ json: Any) throws -> RecipeCard {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(RecipeCard.self, from: JSONSerialization.data(withJSONObject: json))
        }
        if let format = (json as? [String: Any])?["format"] as? Int, format != RecipeCard.currentFormat {
            return "Its format is \(format), and this Meld reads format \(RecipeCard.currentFormat)."
        }
        func text(_ path: [CodingKey], _ why: String) -> String { path.isEmpty ? why : "\(path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")): \(why)" }
        do {
            let art = try card(json).art
            if !Artwork.aspects.contains(art.aspect) { return "art.aspect is “\(art.aspect)”. It must be \(Artwork.aspects.joined(separator: ", ")), written exactly so." }
            if art.layers.count > RecipeCard.maximumLayers { return "It has \(art.layers.count) layers, and \(RecipeCard.maximumLayers) is the most." }
        }
        catch DecodingError.keyNotFound(let key, let context) { return text(context.codingPath + [key], "missing.") }
        catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context), DecodingError.dataCorrupted(let context) {
            return text(context.codingPath, context.debugDescription)
        } catch { return nil }
        // Something is out of range. A setting that is left out takes its default, so the one whose
        // absence makes the card usable is the one that is wrong.
        func culprit(_ value: Any, _ path: String, _ rebuild: @escaping (Any) -> Any) -> String? {
            if CommandTool.stop.cancelled { return nil }
            if let list = value as? [Any] {
                return list.indices.lazy.compactMap { i in culprit(list[i], "\(path).\(i)") { var copy = list; copy[i] = $0; return rebuild(copy) } }.first
            }
            guard let dictionary = value as? [String: Any] else { return nil }
            for (key, inner) in dictionary.sorted(by: { $0.key < $1.key }) {
                if let found = culprit(inner, "\(path).\(key)", { var copy = dictionary; copy[key] = $0; return rebuild(copy) }) { return found }
                var without = dictionary; without[key] = nil
                if let fixed = try? card(rebuild(without)), fixed.usable { return "\(path).\(key)".dropFirst() + (inner is NSNumber ? " (\(inner))" : "") + " is out of range." }
            }
            return nil
        }
        // Each layer is tried in a card of its own, because every try reads the whole card again.
        guard var rest = json as? [String: Any], var art = rest["art"] as? [String: Any], let layers = art["layers"] as? [Any] else { return nil }
        for (i, layer) in layers.enumerated() {
            func alone(_ layer: Any) -> Any {
                rest.merging(["sources": [Any](), "output": ["file": "", "width": 1, "height": 1],
                              "art": ["aspect": "Square", "background": ["r": 0, "g": 0, "b": 0], "warp": [String: Any](), "effects": [String: Any](), "layers": [layer]]]) { $1 }
            }
            if CommandTool.stop.cancelled { return nil }
            if let one = try? card(alone(layer)), !one.usable { return culprit(layer, ".art.layers.\(i)", alone) ?? "art.layers.\(i): more than one setting is out of range." }
        }
        art["layers"] = [Any](); rest["art"] = art
        return culprit(rest, "", { $0 }) ?? "More than one setting is out of range."
    }
}
