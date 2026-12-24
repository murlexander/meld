import AppKit

/// `meld live`: plays a folder, recipes or an earlier performance in a window, or writes it as a video
/// with `--render`. Only the window needs the person at the Mac.
@MainActor
enum LiveCommand {
    static let options = ["render", "seconds", "size", "fps", "seed", "change", "wild", "motion", "sound", "cues"]
    static let rates = [24, 25, 30, 50, 60]
    static let longest = 4 * 3600.0

    struct Report: Encodable {
        struct Drawing: Encodable {
            let frames: Int, median: Double, percentile99: Double
            init?(_ times: [Double]) {
                guard !times.isEmpty else { return nil }
                let sorted = times.sorted()
                func rounded(_ v: Double) -> Double { (v * 100).rounded() / 100 }
                frames = sorted.count; median = rounded(sorted[sorted.count / 2]); percentile99 = rounded(sorted[min(sorted.count - 1, sorted.count * 99 / 100)])
            }
        }
        let command = "live"
        var status = CommandTool.Status.done, file: String?, performance: String?, contactSheet: String?
        var seconds = 0.0, width: Int?, height: Int?, fps: Int?
        var seed: UInt64, change: Double, wild: Int, motion: String, sound: String?
        var pictures: [String] = []
        /// Milliseconds on the graphics card.
        var drawing: Drawing?
        /// Flashes of the whole picture in its worst second, and the largest share of any field of ten degrees
        /// that flashed more than three times in a second, in percent. See `LiveFlashes`.
        var flashesPerSecond: Int?, flashingArea: Double?
        var problems: [CommandOutput.Problem] = [], notes: [String] = []
    }

    /// Where the pictures come from. It is made again for every shape, because placement depends on it.
    @MainActor struct Source {
        var folder: String?, photographs: [URL] = [], recipes: [CommandRecipe] = []
        /// Folders that nothing may be written in.
        var places: [URL] = []
        func material(_ settings: LiveSettings, ratio: Double, renderer: LiveRenderer) -> LiveMaterial {
            guard !recipes.isEmpty else { return LiveFolder(photographs, name: folder ?? "the performance", seed: settings.seed, ratio: ratio, renderer: renderer) }
            let stop = CommandTool.stop
            return LivePictures(recipes.map(\.card).map { card in
                // A reader keeps what it has read, so each picture gets its own.
                LivePictures.Entry(title: card.title) { try RecipeReader(folder: nil, cancelled: { stop.cancelled }).artwork(card) }
            }, seed: settings.seed, ratio: ratio, renderer: renderer)
        }
    }

    static func run(_ options: CommandTool.Options) throws -> Never {
        typealias Failure = CommandTool.Failure
        guard !options.paths.isEmpty else { throw Failure.use("live needs a folder of photographs, recipes or a performance.") }
        let files = try options.paths.map(CommandTool.Options.existing)
        var source = Source(), settings = LiveSettings(), cues: [LiveCueAt] = [], starts: [LiveStart] = [], played = 0.0
        var sound: URL?, heard: [LiveHearing]?, parts: [LivePerformance.Part] = []
        var seconds = 60.0, shape = LiveFilm.Shape(width: 1920, height: 1080), notes: [String] = [], muted = false
        let earlier = files.count == 1 && files[0].lastPathComponent.hasSuffix(".performance.json")
        if earlier {
            let performance: LivePerformance
            do { performance = try LivePerformance(contentsOf: files[0]) } catch { throw Failure(message: error.localizedDescription) }
            if let missing = performance.missing { throw Failure(message: "This performance needs the same photographs again: \(missing)") }
            settings = performance.settings; cues = performance.cues; seconds = performance.seconds
            shape = performance.film!; starts = performance.starts ?? []; played = seconds
            source.folder = performance.folder; source.photographs = (performance.photographs ?? []).map { URL(fileURLWithPath: $0.path) }
            source.recipes = try (performance.recipes ?? []).map { try CommandRecipe(card: $0, file: files[0]) }
            source.places = Array(Set(source.photographs.map { $0.deletingLastPathComponent() })) + (performance.folder.map { [URL(fileURLWithPath: $0)] } ?? [])
            heard = performance.sound?.heard.flatMap(LivePerformance.unpack)
            parts = performance.sound?.parts ?? performance.sound?.file.map { [.init(file: $0, at: performance.sound?.at ?? 0)] } ?? []
            for part in parts where !FileManager.default.fileExists(atPath: part.file) { throw Failure(message: "This performance needs its sound again: \(part.file) can’t be found.") }
            // Without a record of what was heard, the file is heard again.
            if heard == nil { sound = parts.first.map { URL(fileURLWithPath: $0.file) } }
            if performance.format < 2 { notes.append("Made with the first version of Live, which showed blocks and mirrors over the whole picture and changed at one pace, so it looks different now.") }
            muted = performance.sound?.fromStart == false
            if performance.app.renderer != RecipeCard.currentRenderer || performance.app.macOS != RecipeCard.currentApp.macOS { notes.append("Made with another version of Meld or macOS, so it may look slightly different.") }
        } else if files.count == 1, let folder = CommandTool.folder(files[0]) {
            let scan = try MaterialLoader.scan(folder, cancelled: { CommandTool.stop.cancelled })
            guard !scan.urls.isEmpty else { throw Failure(message: "There are no photographs in \(folder.path) or its subfolders. Hidden files and links are skipped.") }
            source.folder = folder.path; source.photographs = scan.urls; source.places = [folder]
        } else {
            source.recipes = try files.map { file in
                guard CommandTool.folder(file) == nil else { throw Failure.use("live takes one folder, or one or more recipes.") }
                return try CommandRecipe(file)
            }
        }
        for recipe in source.recipes {
            source.places += recipe.folders
            guard recipe.misplaced == nil, recipe.card.sources.allSatisfy({ CommandRecipe.state($0) == .found }) else { throw Failure(message: recipe.unavailable) }
        }

        // What is given on the line comes before what the performance has.
        if options["seed"] != nil || !earlier { settings.seed = try options.seed() }
        if let change = try options.number("change", LiveSettings.changes) { settings.change = change }
        if let wild = try options.percent("wild", 0...100) { settings.wild = wild }
        let render = options["render"].map { URL(fileURLWithPath: $0).standardized }
        // A video doesn't depend on how this Mac is set.
        let system = render == nil && !earlier && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        settings.slow = try options.choice("motion", ["full", "slow"], settings.slow || system ? "slow" : "full") == "slow"
        if let text = options["cues"] { cues = try Self.cues(text) }
        if let text = options["size"] {
            guard let size = LiveFilm.Shape(text) else { throw Failure.use("--size is \(LiveFilm.Shape.named.keys.sorted().joined(separator: ", ")) or a size with even numbers such as 1080x1920, not “\(text)”.") }
            shape = size
        }
        if let given = try options.number("seconds", 1...longest) { seconds = given }
        let fps = Int(try options.choice("fps", rates.map(String.init), "60"))!
        let microphone = options["sound"] == "microphone"
        if let text = options["sound"] {
            sound = nil; heard = nil; muted = false; parts = []
            if microphone { if render != nil { throw Failure.use("A video can’t listen to the microphone. Give --sound a sound file, or render the performance file of what you played.") } }
            else if text != "none" { sound = try CommandTool.Options.existing(text) }
        }

        // Other pictures at other moments than the performance had.
        for name in ["seed", "change", "wild", "motion", "cues"] where options[name] != nil { starts = [] }
        let renderer = try LiveRenderer()
        var track: LiveSound.Track?
        if let sound { do { track = try LiveSound.Track(sound) } catch { throw Failure(message: error.localizedDescription) } }

        guard let file = render else {
            for name in ["seconds", "fps"] where options[name] != nil { throw Failure.use("--\(name) belongs to --render. In the window Live plays until you end it.") }
            perform(LiveSession.Program(settings: settings, cues: cues, starts: starts, played: played, folder: source.folder, photographs: source.photographs, recipes: { source.recipes.map(\.card) }),
                    material: { source.material(settings, ratio: $0, renderer: renderer) }, renderer: renderer, sound: track, parts: parts, heard: heard, muted: muted, microphone: microphone)
        }
        if let track { parts = Self.parts(track.file, cues, muted: muted) }
        try film(file, source, settings, cues, starts, played, renderer, track, parts, heard, muted, shape, fps, seconds, notes)
    }

    /// The stretches of a file that a video has when the cues turn the sound off and on. It waits meanwhile.
    static func parts(_ file: URL, _ cues: [LiveCueAt], muted: Bool) -> [LivePerformance.Part] {
        var parts: [LivePerformance.Part] = muted ? [] : [.init(file: file.path, at: 0)], place = 0.0
        for cue in cues.sorted(by: { $0.at < $1.at }) where cue.cue == .sound {
            if let last = parts.last, last.until == nil {
                if cue.at > last.at { parts[parts.count - 1].until = cue.at; place = last.from + cue.at - last.at } else { parts.removeLast() }
            } else { parts.append(.init(file: file.path, at: cue.at, from: place)) }
        }
        return parts
    }

    /// Plays in a window until it is closed, or until Ctrl-C.
    private static func perform(_ program: LiveSession.Program, material: (Double) -> LiveMaterial, renderer: LiveRenderer, sound: LiveSound.Track?, parts: [LivePerformance.Part], heard: [LiveHearing]?, muted: Bool, microphone: Bool) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu(), item = NSMenuItem(), own = NSMenu(title: "Meld")
        own.addItem(withTitle: "Quit Meld", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = own; menu.addItem(item); app.mainMenu = menu
        let display = NSScreen.screens.first { $0 != NSScreen.main } ?? NSScreen.main, ratio = display.map { $0.frame.width / $0.frame.height } ?? 16 / 9
        let session = LiveSession(program, material: material, renderer: renderer, ratio: ratio, sound: sound, parts: parts, heard: heard, muted: muted)
        session.whenEnded = { session in
            var report = Report(seed: program.settings.seed, change: program.settings.change, wild: Int((program.settings.wild * 100).rounded()), motion: program.settings.slow ? "slow" : "full", sound: sound?.file.path)
            report.seconds = (session.seconds * 10).rounded() / 10; report.pictures = session.titles; report.drawing = Report.Drawing(session.screen.drawing)
            // Nobody asked for a file here, so it is kept where Meld keeps its own things, and named.
            if let kept = session.kept { report.performance = kept.path; CommandTool.say("The performance is kept in \(kept.path). `meld live` plays it again.") }
            report.problems = session.complaints.map { .init(file: program.folder ?? "", why: $0) }
            CommandTool.finish(report, .done, any: true)
        }
        let watch = Timer(timeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { if CommandTool.stop.cancelled { session.end() } } }
        RunLoop.main.add(watch, forMode: .common)
        CommandTool.say("Seed \(program.settings.seed). → next, Space hold, ↑ ↓ wilder and calmer, P palette, B black, S sound, F full screen, Esc end.")
        DispatchQueue.main.async {
            session.open(); app.activate(ignoringOtherApps: true)
            if microphone { session.listen(to: .microphone) }
        }
        app.run()
        exit(0)
    }

    private static func film(_ file: URL, _ source: Source, _ settings: LiveSettings, _ cues: [LiveCueAt], _ starts: [LiveStart], _ played: Double, _ renderer: LiveRenderer, _ track: LiveSound.Track?, _ parts: [LivePerformance.Part], _ heard: [LiveHearing]?, _ muted: Bool,
                             _ shape: LiveFilm.Shape, _ fps: Int, _ seconds: Double, _ notes: [String]) throws -> Never {
        typealias Failure = CommandTool.Failure
        let files = FileManager.default, name = file.deletingPathExtension().lastPathComponent, folder = file.deletingLastPathComponent()
        guard ["mp4", "mov"].contains(file.pathExtension.lowercased()) else { throw Failure.use("--render needs a file that ends in .mp4, or in .mov for a ProRes master.") }
        if let inside = CommandOutput.container(of: folder, among: source.places) { throw Failure.use("--render is inside \(inside.path), which holds the photographs, and Meld never writes there. Choose another folder.") }
        let performance = folder.appendingPathComponent(name + ".performance.json"), sheet = folder.appendingPathComponent(name + ".frames.png")
        for url in [file, performance, sheet] where Self.taken(url) { throw Failure.use("\(url.path) is already there\(files.fileExists(atPath: url.path) ? "" : " as a link that leads nowhere"), and Meld never overwrites. Choose another name.") }
        do { try files.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw Failure.use("--render can’t be used. \(error.localizedDescription)") }
        let staging = folder.appendingPathComponent(".meld-\(UUID().uuidString.prefix(8))", isDirectory: true)
        guard mkdir(staging.path, 0o755) == 0 else { throw Failure.use("Nothing can be written in \(folder.path): \(String(cString: strerror(errno))).") }
        CommandTool.discard = staging
        defer { try? files.removeItem(at: staging) }

        let player = LivePlayer(settings, material: source.material(settings, ratio: shape.ratio, renderer: renderer), cues: cues, starts: starts, played: played, input: heard.map { .record($0) } ?? track.map { .file($0, clock: nil) } ?? .none, waits: true)
        if muted { player.startMuted() }
        player.show.end = seconds
        CommandTool.say("Rendering \(Int(seconds)) seconds at \(shape.width) × \(shape.height), \(fps) frames a second, seed \(settings.seed).")
        let draft = staging.appendingPathComponent(file.lastPathComponent)
        var said = Date()
        let outcome: LiveFilm.Outcome
        do {
            outcome = try LiveFilm.write(player, renderer: renderer, shape: shape, fps: fps, seconds: seconds, sound: parts, to: draft, stop: { CommandTool.stop.cancelled }) { done in
                guard Date().timeIntervalSince(said) > 5 else { return }
                said = Date(); CommandTool.say("\(percent(done))")
            }
        } catch { try? files.removeItem(at: staging); throw Failure(message: error.localizedDescription) }
        guard outcome.frames > 0 else { try? files.removeItem(at: staging); throw Failure(message: "Stopped before the first frame.") }

        let played = Double(outcome.frames) / Double(fps)
        var report = Report(seed: settings.seed, change: settings.change, wild: Int((settings.wild * 100).rounded()), motion: settings.slow ? "slow" : "full", sound: track?.file.path)
        report.notes = notes
        var stays = false
        /// Moves a finished file to its name, or to the next free one. What took an hour is never thrown away:
        /// if it can't be moved at all, it stays where it is.
        func publish(_ url: URL, _ target: URL, _ ending: String) -> URL {
            let base = String(target.lastPathComponent.dropLast(ending.count))
            for n in 1...99 {
                let place = n == 1 ? target : folder.appendingPathComponent("\(base) \(n)\(ending)")
                var moved = renamex_np(url.path, place.path, UInt32(RENAME_EXCL)) == 0
                if !moved, errno == ENOTSUP || errno == EINVAL, !Self.taken(place) { moved = rename(url.path, place.path) == 0 } // Some network and USB volumes can't do it in one step.
                if moved {
                    if n > 1 { report.problems.append(.init(file: target.path, why: "Something else took this name meanwhile, so the file is \(place.path).")) }
                    return place
                }
                guard errno == EEXIST || Self.taken(place) else { break }
            }
            report.problems.append(.init(file: target.path, why: "It couldn’t be moved there: \(String(cString: strerror(errno))). The finished file is \(url.path)."))
            stays = true
            return url
        }
        CommandTool.discard = nil // From here on there is something to keep.
        let film = publish(draft, file, "." + file.pathExtension)
        var record = LivePerformance(seconds: played, settings: settings, shape: [shape.width, shape.height])
        record.cues = player.show.log; record.starts = player.starts
        if source.recipes.isEmpty { record.folder = source.folder; record.photographs = LivePerformance.photographs(source.photographs) } else { record.recipes = source.recipes.map(\.card) }
        if let track { record.sound = .init(file: track.file.path, fromStart: !muted) }
        else if heard != nil { record.sound = .init(heard: heard.flatMap(LivePerformance.pack), parts: parts.isEmpty ? nil : parts) }
        /// The files beside the video. The video stays when they can't be written, for example on a full disk.
        func beside(_ target: URL, _ ending: String, _ data: () throws -> Data) -> String? {
            let new = staging.appendingPathComponent(target.lastPathComponent)
            do { try data().write(to: new); return publish(new, target, ending).path }
            catch { try? files.removeItem(at: new); report.problems.append(.init(file: target.path, why: "It couldn’t be written: \(error.localizedDescription)")); return nil }
        }
        let list = beside(performance, ".performance.json", record.data)
        if let data = CommandOutput.sheet(outcome.stills) { report.contactSheet = beside(sheet, ".frames.png") { data } }
        if !stays { try? files.removeItem(at: staging) }
        report.file = film.path; report.performance = list; report.seconds = played
        report.width = shape.width; report.height = shape.height; report.fps = fps; report.pictures = player.titles
        report.drawing = .init(outcome.drawing)
        report.flashesPerSecond = LiveLight.flashes(outcome.light, fps: Double(fps))
        report.flashingArea = outcome.flashes.map { ($0.worst * 1000).rounded() / 10 }
        report.problems += player.complaints.map { .init(file: source.folder ?? "", why: $0) }
        report.status = outcome.stopped ? .unfinished : report.problems.isEmpty ? .done : .partial
        CommandTool.say("\(outcome.stopped ? "Stopped. " : "")\(Int(played)) seconds in \(film.path)")
        for problem in report.problems { CommandTool.say(problem.why) }
        CommandTool.finish(report, report.status, any: true)
    }

    /// Whether there is anything with this name, also a link that leads nowhere.
    private static func taken(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 }

    /// `12:next 30.5:palette`, with spaces or commas between them.
    static func cues(_ text: String) throws -> [LiveCueAt] {
        try text.split(whereSeparator: { $0 == " " || $0 == "," }).map { part in
            let pair = part.split(separator: ":")
            guard pair.count == 2, let at = Double(pair[0]), (0...longest).contains(at), let cue = LiveCue(rawValue: String(pair[1])) else {
                throw CommandTool.Failure.use("--cues is a list like \"12:next 30:palette\". “\(part)” isn’t a time in seconds and one of \(LiveCue.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return LiveCueAt(at: at, cue: cue)
        }
    }
}
