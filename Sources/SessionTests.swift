import AppKit

/// Checks that no session is lost. Every session here lives in the test's output folder. Kills and
/// quits happen in child processes (`SessionChild`).
@MainActor
enum SessionTests {
    private static let check = SelfTest.check, wait = SelfTest.wait, fm = FileManager.default
    private static func open(_ folder: URL) -> (studio: Studio, store: SessionStore) {
        let store = SessionStore(folder), studio = Studio(restoreSource: false, session: store)
        var seeds = RecipeRandom(seed: 5); studio.nextSeed = { seeds.next() }
        return (studio, store)
    }
    private static func aside(_ folder: URL) throws -> [URL] { try SelfTest.files(folder).filter { $0.lastPathComponent.hasPrefix("Set aside") } }
    private static func make(_ studio: Studio, _ count: Int) { studio.makeTrials(count: count); wait { !studio.makingTrials } }

    static func run(output: URL) throws {
        let root = try SelfTest.folder("session", in: output), photos = try SelfTest.photographs(10, in: root), home = root.appendingPathComponent("home", isDirectory: true)
        try restored(root, home, photos)
        try missing(root, home, photos)
        try full(root, photos)
        try damaged(root, home)
        try fresh(root, home, photos)
        try processes(root, home, photos)
    }

    /// A session with a set, a row of variations, picks and edits, closed and opened again.
    private static func restored(_ root: URL, _ home: URL, _ photos: URL) throws {
        /// Everything saved about a picture, with photographs compared by the file they came from.
        func plain(_ art: Artwork) -> Artwork {
            var art = art
            for i in art.layers.indices { art.layers[i].image = nil; art.layers[i].waiting = nil }
            return art
        }
        func same(_ a: Trial, _ b: Trial) -> Bool {
            a.number == b.number && a.group == b.group && a.generated == b.generated && a.refinement == b.refinement && plain(a.art) == plain(b.art) && plain(a.original) == plain(b.original)
        }
        func picks(_ studio: Studio) -> [Trial] { studio.orderedTrials.filter { studio.favouriteTrials.contains($0.id) } }
        func export(_ studio: Studio, _ name: String) throws -> [String: Data] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            studio.exportTrials(picks(studio), to: folder); wait { !studio.exportingTrials }
            return Dictionary(uniqueKeysWithValues: try SelfTest.files(SelfTest.files(folder)[0]).filter { $0.pathExtension == "png" }.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let (studio, store) = open(home)
        studio.setSourceFolder(photos); make(studio, 12)
        let edited = studio.trials[3].id
        studio.toggleFavourite(studio.trials[1].id); studio.toggleFavourite(edited)
        studio.openTrial(edited); studio.setRefinement("distortion", value: 0.5); studio.change("contrast") { $0.warp.contrast = 1.37 }; studio.showTrials()
        studio.makeVariations(of: edited); wait { !studio.makingTrials }
        studio.toggleFavourite(studio.orderedTrials[4].id)
        studio.openTrial(studio.orderedTrials[5].id); studio.setRefinement("colour", value: 0.4) // Left open.
        studio.saveNow(); store.release()
        let (back, second) = open(home)
        studio.storeActiveTrial()
        check(back.error == nil && back.groups == studio.groups && back.trials.count == 24 && zip(back.orderedTrials, studio.orderedTrials).allSatisfy(same) && picks(back).map(\.number) == picks(studio).map(\.number),
              "the last session returns with its rows, order, picks and edits, also of the preview that was open")
        check(try picks(back).count == 3 && export(back, "after") == export(studio, "before"), "restored picks export the same pictures")
        back.setSourceFolder(photos); make(back, 6)
        check(back.trials.count == 6 + 3 + 1 && picks(back).count == 3, "a new set keeps every pick and the preview that was adjusted")
        back.saveNow(); second.release()

        // More previews than a session keeps: the oldest ones were picked or adjusted.
        let base = back.trials[0], crowd = root.appendingPathComponent("many")
        var many = SessionStore.Contents(groups: [TrialGroup(id: 1, title: "Many")], nextNumber: 261, nextGroup: 2)
        for number in 1...260 {
            var trial = Trial(number: number, style: base.generated, art: base.original, thumbnail: base.thumbnail)
            trial.group = 1; if (6...10).contains(number) { trial.art.warp.contrast = 1.33 }
            many.trials.append(trial)
        }
        many.picks = Set(many.trials.prefix(5).map(\.id))
        let writer = SessionStore(crowd); writer.save(many) { _ in }; writer.finish(); writer.release()
        let reader = SessionStore(crowd), kept = reader.load().contents!; reader.release()
        check(kept.trials.map(\.number) == Array(1...10) + Array(61...260) && kept.picks.count == 5 && kept.trials.filter(\.adjusted).map(\.number) == Array(6...10), "every pick, every adjusted preview and the newest 200 others are saved")
    }

    /// Photographs that are gone or were replaced.
    private static func missing(_ root: URL, _ home: URL, _ photos: URL) throws {
        func attempt(_ studio: Studio, _ id: UUID) { studio.error = nil; studio.openTrial(id); wait { studio.stage == .refine || studio.error != nil } }
        let away = root.appendingPathComponent("unplugged", isDirectory: true), nowhere = root.appendingPathComponent("export-missing", isDirectory: true)
        try fm.moveItem(at: photos, to: away); try fm.createDirectory(at: nowhere, withIntermediateDirectories: true)
        var (studio, store) = open(home)
        let count = studio.trials.count, picks = studio.favouriteTrials.count
        studio.exportTrials(studio.trials.filter { studio.favouriteTrials.contains($0.id) }, to: nowhere); wait { !studio.exportingTrials && studio.error != nil }
        check(try studio.error?.title == "\(picks) of \(picks) picks weren’t exported" && fm.contentsOfDirectory(atPath: nowhere.path).isEmpty, "an export without the photographs says which picks it can't make")
        studio.toggleFavourite(studio.trials.first { !studio.favouriteTrials.contains($0.id) }!.id); studio.saveNow(); store.release()
        (studio, store) = open(home)
        check(studio.trials.count == count && studio.favouriteTrials.count == picks + 1, "saving while the photographs are away keeps every picture and pick")
        try fm.moveItem(at: away, to: photos)
        let trial = studio.trials.first { studio.favouriteTrials.contains($0.id) }!, victim = URL(fileURLWithPath: trial.art.layers.compactMap(\.sourcePath)[0]), spare = root.appendingPathComponent("spare.png")
        try fm.moveItem(at: victim, to: spare); try fm.copyItem(at: SelfTest.files(photos)[0].path == victim.path ? SelfTest.files(photos)[1] : SelfTest.files(photos)[0], to: victim)
        attempt(studio, trial.id)
        check(studio.stage == .previews && studio.error?.description.contains("\(victim.lastPathComponent) has changed") == true, "a picture is never drawn with another photograph")
        try fm.removeItem(at: victim); try fm.moveItem(at: spare, to: victim)
        attempt(studio, trial.id)
        check(studio.stage == .refine, "it opens again once the photograph is back")
        studio.showTrials(); studio.saveNow(); store.release()
    }

    /// A disk that fills up. A write that doesn't fit leaves half a file, as a full disk does.
    private static func full(_ root: URL, _ photos: URL) throws {
        let folder = root.appendingPathComponent("full", isDirectory: true), file = folder.appendingPathComponent("Session/session.json"), thumbnails = folder.appendingPathComponent("Session/Thumbnails")
        func names() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: thumbnails.path)) ?? []) }
        let (studio, store) = open(folder)
        studio.setSourceFolder(photos); make(studio, 6)
        for trial in studio.trials { studio.toggleFavourite(trial.id) }
        studio.saveNow()
        // New thumbnails take the last space, so nothing is left for session.json.
        let old = names()
        store.put = { data, url in
            if url.pathExtension == "new", !names().isSubset(of: old) { try data.prefix(100).write(to: url); throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url)
        }
        make(studio, 6); studio.saveNow(); wait { studio.sessionProblem != nil }
        let copy = root.appendingPathComponent("full-copy", isDirectory: true)
        try fm.copyItem(at: folder, to: copy)
        let (again, other) = open(copy); other.release()
        check(again.trials.map(\.number) == studio.trials.map(\.number) && again.favouriteTrials.count == 6 && again.sessionNote == nil, "on a full disk the pictures and picks are saved before new thumbnails")
        // Not even session.json fits.
        let whole = try Data(contentsOf: file)
        store.put = { data, url in try data.prefix(100).write(to: url); throw CocoaError(.fileWriteOutOfSpace) }
        studio.toggleFavourite(studio.trials[0].id); studio.saveNow(); wait { studio.sessionProblem?.contains("can’t save this session") == true }
        check(try Data(contentsOf: file) == whole, "a completely full disk keeps the last saved session, and Meld says that it can't save")
        let count = studio.trials.count
        studio.startFresh()
        check(studio.trials.count == count && studio.error != nil, "nothing is cleared when it can't be put away")
        store.release()
    }

    private static func damaged(_ root: URL, _ home: URL) throws {
        let good = try Data(contentsOf: home.appendingPathComponent("Session/session.json"))
        /// Opens a copy of the good session with another session.json.
        func launch(_ data: Data) throws -> (studio: Studio, aside: [URL]) {
            let folder = root.appendingPathComponent("damage-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.copyItem(at: home, to: folder); try data.write(to: folder.appendingPathComponent("Session/session.json"))
            let (studio, store) = open(folder); store.release()
            return (studio, try aside(folder))
        }
        func edited(_ change: (inout [String: Any]) -> Void) throws -> Data {
            var json = try JSONSerialization.jsonObject(with: good) as! [String: Any]
            change(&json); return try JSONSerialization.data(withJSONObject: json)
        }
        let whole = try launch(good).studio, count = whole.trials.count
        for (data, name) in [(good.prefix(good.count / 2), "half-written"), (try edited { $0["format"] = 2 }, "newer")] {
            let (studio, aside) = try launch(data)
            check(try studio.trials.isEmpty && studio.sessionNote != nil && aside.count == 1 && Data(contentsOf: aside[0].appendingPathComponent("session.json")) == data
                  && fm.contentsOfDirectory(atPath: aside[0].appendingPathComponent("Thumbnails").path).count >= count, "a \(name) session is set aside whole, and Meld says so")
        }
        let one = try launch(try edited { json in var pictures = json["pictures"] as! [[String: Any]]; pictures[1]["number"] = "two"; json["pictures"] = pictures })
        check(one.studio.trials.count == count - 1 && one.studio.sessionNote?.hasPrefix("1 picture of your last session") == true && one.aside.count == 1, "one damaged picture doesn't take the others with it")
        for key in ["groups", "photos"] {
            let (studio, aside) = try launch(try edited { json in var entries = json[key] as! [Any]; entries[entries.count - 1] = ["path": 7, "title": 7]; json[key] = entries })
            check(studio.orderedTrials.count == count && studio.favouriteTrials.count == whole.favouriteTrials.count && studio.sessionNote != nil && aside.count == 1, "a damaged entry in \(key) loses no picture and no pick")
        }
    }

    private static func fresh(_ root: URL, _ home: URL, _ photos: URL) throws {
        let file = home.appendingPathComponent("Session/session.json"), (studio, store) = open(home)
        let numbers = studio.orderedTrials.map(\.number), picks = studio.favouriteTrials.count
        // Another copy of Meld.
        let kept = try Data(contentsOf: file), (other, second) = open(home)
        other.setSourceFolder(photos); make(other, 6); other.saveNow(); second.release()
        check(try other.sessionProblem != nil && Data(contentsOf: file) == kept, "a second copy never writes the session, and says so")

        studio.startFresh(); studio.setSourceFolder(photos); make(studio, 6)
        studio.openTrial(studio.trials[0].id); studio.setRefinement("colour", value: 0.3) // Not saved yet.
        studio.bringBackSession()
        check(studio.orderedTrials.map(\.number) == numbers && studio.favouriteTrials.count == picks, "Bring Back Previous Session undoes Start Fresh")
        studio.bringBackSession()
        check(studio.trials.count == 6 && studio.trials.first { $0.number == 1 }?.refinement.colour == 0.3, "bringing back twice returns to the newer session, with its last edit")
        // The older session has picks, and the newer one only an adjusted preview.
        studio.startFresh(); make(studio, 5); studio.startFresh(); store.release()
        let sessions = try aside(home).map { folder -> SessionStore.Contents in
            let copy = root.appendingPathComponent("returned-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: copy, withIntermediateDirectories: true); try fm.copyItem(at: folder, to: copy.appendingPathComponent("Session"))
            let store = SessionStore(copy); defer { store.release() }
            return store.load().contents!
        }
        check(sessions.count == 2 && sessions.contains { Set($0.trials.map(\.number)) == Set(numbers) && $0.picks.count == picks && $0.stale.isEmpty } && sessions.contains { $0.trials.contains { $0.refinement.colour == 0.3 } },
              "Start Fresh sets earlier sessions with picks or adjusted previews aside, complete with their thumbnails")
    }

    /// Kills between the steps of a save, of Start Fresh and of a swap, and a real quit.
    private static func processes(_ root: URL, _ home: URL, _ photos: URL) throws {
        func child(_ arguments: String...) throws -> (killed: Bool, output: String) {
            let process = Process(), pipe = Pipe()
            process.executableURL = Bundle.main.executableURL!; process.arguments = ["--session-child"] + arguments
            process.standardOutput = pipe; try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationReason == .uncaughtSignal, output)
        }
        for step in ["thumbnail", "thumbnails", "new file", "replaced"] {
            let folder = root.appendingPathComponent("kill-\(step)", isDirectory: true), run = try child("save", folder.path, photos.path, step)
            let store = SessionStore(folder), (contents, note) = store.load(); store.release()
            let whole = contents.map { c in c.trials.count == (c.sets % 2 == 0 ? 6 : 4) && c.picks.count == c.trials.count && c.stale.isEmpty } ?? false
            check(run.killed && whole && note == nil, "a kill at “\(step)” of a save leaves a complete session")
        }
        // The current session has five pictures and the previous one three, all picked.
        let base = Trial(number: 1, style: .flow, art: Artwork(), thumbnail: Renderer.canvas(w: 480, h: 480)!.makeImage()!)
        func contents(_ count: Int) -> SessionStore.Contents {
            var contents = SessionStore.Contents(groups: [TrialGroup(id: 1, title: "Set")])
            contents.trials = (1...count).map { var trial = Trial(number: $0, style: .flow, art: base.original, thumbnail: base.thumbnail); trial.group = 1; return trial }
            contents.picks = Set(contents.trials.map(\.id)); return contents
        }
        for (task, steps) in [("fresh", ["thumbnails", "new file", "replaced", "copied", "set aside", "put away"]), ("swap", ["thumbnails", "new file", "replaced", "before swap", "swapped"])] {
            for step in steps {
                let folder = root.appendingPathComponent("\(task)-\(step)", isDirectory: true), store = SessionStore(folder)
                store.save(contents(3)) { _ in }; store.finish(); _ = store.putAway()
                store.save(contents(5)) { _ in }; store.finish(); store.release()
                let run = try child(task, folder.path, step)
                // Every complete session on disk, wherever it is.
                var found: Set<Int> = []
                for item in try SelfTest.files(folder) where item.lastPathComponent == "Session" || item.lastPathComponent.hasPrefix("Set aside 2") {
                    for name in ["session.json", "previous.json"] where fm.fileExists(atPath: item.appendingPathComponent(name).path) {
                        let copy = root.appendingPathComponent("found-\(UUID().uuidString)", isDirectory: true), session = copy.appendingPathComponent("Session")
                        try fm.createDirectory(at: copy, withIntermediateDirectories: true); try fm.copyItem(at: item, to: session)
                        if name == "previous.json" { _ = rename(session.appendingPathComponent(name).path, session.appendingPathComponent("session.json").path) }
                        let store = SessionStore(copy), (contents, note) = store.load(); store.release()
                        if let contents, note == nil, contents.stale.isEmpty, contents.picks.count >= contents.trials.count - 1 { found.insert(contents.trials.count) }
                    }
                }
                let (studio, second) = open(folder), expected = step == "put away" ? 0 : step == "swapped" ? 3 : 5; second.release()
                check(run.killed && found == [3, 5] && studio.trials.count == expected && studio.error == nil && studio.canBringBack, "both sessions survive a kill at “\(step)” of \(task == "fresh" ? "Start Fresh" : "a swap")")
            }
        }
        let folder = root.appendingPathComponent("quit", isDirectory: true), run = try child("quit", folder.path, photos.path), (studio, store) = open(folder); store.release()
        check(!run.killed && !studio.trials.isEmpty && run.output.contains("\(studio.trials.count) previews, \(studio.favouriteTrials.count) picks") && studio.favouriteTrials.count == 3, "quitting while previews are made keeps those made so far and the picks")
    }
}

/// Another Meld process for `SessionTests`: `--session-child <task> …`. It shows no window.
@MainActor
enum SessionChild {
    static func run() -> Never {
        setbuf(stdout, nil)
        let i = CommandLine.arguments.firstIndex(of: "--session-child")!, arguments = Array(CommandLine.arguments[(i + 1)...])
        func wait(_ condition: () -> Bool) { while !condition() { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) } }
        func session(_ photos: String) -> (Studio, SessionStore) {
            let store = SessionStore(URL(fileURLWithPath: arguments[1])), studio = Studio(restoreSource: false, session: store)
            studio.setSourceFolder(URL(fileURLWithPath: photos))
            return (studio, store)
        }
        switch arguments[0] {
        case "save":
            // Endless saves that alternate between six and four picks, each with new thumbnails.
            let (studio, store) = session(arguments[2])
            if studio.trials.isEmpty { studio.makeTrials(count: 6); wait { !studio.makingTrials } }
            var contents = SessionStore.Contents(groups: [TrialGroup(id: 1, title: "Set")])
            for n in 0... {
                contents.sets = n
                contents.trials = (1...(n % 2 == 0 ? 6 : 4)).map { var trial = Trial(number: $0, style: .flow, art: studio.trials[0].original, thumbnail: studio.trials[0].thumbnail); trial.group = 1; return trial }
                contents.picks = Set(contents.trials.map(\.id))
                store.save(contents) { _ in }; store.finish()
                if n == 0 { store.step = { if $0 == arguments[3] { kill(getpid(), SIGKILL) } } }
            }
        case "fresh", "swap":
            let store = SessionStore(URL(fileURLWithPath: arguments[1])), studio = Studio(restoreSource: false, session: store)
            studio.toggleFavourite(studio.trials[0].id)
            store.step = { if $0 == arguments[2] { kill(getpid(), SIGKILL) } }
            if arguments[0] == "fresh" { studio.startFresh() } else { studio.bringBackSession() }
        case "quit":
            NSApplication.shared.setActivationPolicy(.prohibited)
            let (studio, _) = session(arguments[2])
            studio.makeTrials(count: 36); wait { studio.trials.count >= 5 }
            for trial in studio.trials.prefix(3) { studio.toggleFavourite(trial.id) }
            print("\(studio.trials.count) previews, \(studio.favouriteTrials.count) picks")
            NSApp.terminate(nil)
        default: exit(2)
        }
        exit(0)
    }
}
