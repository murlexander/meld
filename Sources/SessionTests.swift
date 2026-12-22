import AppKit

/// Checks for session recovery. Every session here lives in the test's output folder. Kills, quits
/// and launches happen in child processes (`SessionChild`).
@MainActor
enum SessionTests {
    static func run(output: URL) throws {
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            print("PASS: \(message)")
        }
        func wait(_ condition: () -> Bool) { check(SelfTest.settle(condition, step: 0.005), "session workflow settles") }
        let fm = FileManager.default
        func files(_ folder: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        /// Everything saved about a picture, with photographs compared by the file they came from.
        func plain(_ art: Artwork) -> Artwork {
            var art = art
            for i in art.layers.indices { art.layers[i].image = nil; art.layers[i].waiting = nil }
            return art
        }
        func same(_ a: Trial, _ b: Trial) -> Bool {
            a.number == b.number && a.group == b.group && a.generated == b.generated && a.refinement == b.refinement && a.adjusted == b.adjusted
                && plain(a.art) == plain(b.art) && plain(a.original) == plain(b.original)
                && a.thumbnail.width == b.thumbnail.width && a.thumbnail.height == b.thumbnail.height
        }

        let root = output.appendingPathComponent("session-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let photos = root.appendingPathComponent("photos", isDirectory: true), away = root.appendingPathComponent("unplugged", isDirectory: true)
        try fm.createDirectory(at: photos, withIntermediateDirectories: true)
        for i in 0..<10 {
            let material = [Material.stripes, .dots, .rings, .checker][i % 4]
            let layer = Layer(name: material.label, material: material, frequency: Double(4 + i * 2),
                              ink: Ink(0.8 - Double(i) * 0.08, 0.25, 0.1 + Double(i) * 0.08), paper: Ink(0.95, 0.9 - Double(i) * 0.05, 0.6))
            try Renderer.normalizedPNG(Renderer.pattern(layer, w: 1300, h: 900 + i * 40)!, maximum: 1300)!.write(to: photos.appendingPathComponent("Photo \(i).png"))
        }
        let home = root.appendingPathComponent("home", isDirectory: true), saved = home.appendingPathComponent("Session/session.json")
        let thumbnails = home.appendingPathComponent("Session/Thumbnails")
        func open(_ folder: URL? = nil, seed: UInt64 = 5) -> (studio: Studio, store: SessionStore) {
            let store = SessionStore(folder ?? home), studio = Studio(restoreSource: false, starter: false, session: store)
            var seeds = RecipeRandom(seed: seed)
            studio.nextSeed = { seeds.next() }
            return (studio, store)
        }

        // Nothing saved.
        let first = open(), untouched = Studio(restoreSource: false, starter: false)
        check(first.studio.stage == .material && first.studio.trials.isEmpty && first.studio.error == nil && first.studio.trialMessage == untouched.trialMessage
              && first.studio.sessionProblem == nil && !first.studio.canBringBack && !first.studio.canStartFresh && !fm.fileExists(atPath: saved.path),
              "a launch with nothing saved starts at source selection, as before")

        // A session with two sets, a variation row, edited picks and an open, edited preview.
        let studio = first.studio
        studio.batchAspect = "Portrait"; studio.setSourceFolder(photos)
        studio.makeTrials(count: 12); wait { !studio.makingTrials }
        wait { fm.fileExists(atPath: saved.path) }
        check(true, "a session is saved on its own soon after a change")
        let edited = studio.trials[3].id
        studio.toggleFavourite(studio.trials[1].id); studio.toggleFavourite(edited); studio.toggleFavourite(studio.trials[7].id)
        studio.openTrial(edited); studio.setRefinement("distortion", value: 0.5); studio.change("contrast") { $0.warp.contrast = 1.37 }
        studio.showTrials()
        studio.makeVariations(of: edited); wait { !studio.makingTrials }
        studio.toggleFavourite(studio.orderedTrials[4].id)
        studio.makeTrials(count: 12); wait { !studio.makingTrials }
        studio.toggleFavourite(studio.orderedTrials[2].id)
        let last = studio.orderedTrials[5].id
        studio.openTrial(last); studio.setRefinement("colour", value: 0.4)
        studio.saveNow()
        let left = studio.art
        first.store.release()

        let second = open(), back = second.studio
        studio.storeActiveTrial()
        check(back.stage == .previews && back.error == nil && back.groups == studio.groups && back.trials.count == studio.trials.count && back.trials.count == 16
              && zip(back.orderedTrials, studio.orderedTrials).allSatisfy(same), "the last session returns with its rows, order, numbers, edits and unpicked previews")
        check(back.favouriteTrials.count == 5 && Set(back.trials.filter { back.favouriteTrials.contains($0.id) }.map(\.number)) == Set(studio.trials.filter { studio.favouriteTrials.contains($0.id) }.map(\.number)),
              "every pick returns as a pick")
        let reopened = back.trials.first { $0.id == back.gridSelection }
        check(reopened?.number == studio.trials.first { $0.id == last }!.number && plain(reopened!.art) == plain(left) && reopened!.refinement.colour == 0.4,
              "edits of the preview that was open are saved, and it is selected")
        check(back.batchAspect == "Portrait" && back.trialsFolder?.path == photos.path, "the format and the source folder name return")
        check(back.trials.allSatisfy { !$0.waiting.isEmpty } && !back.readingPhotos, "photographs are not read at launch")
        func difference(_ a: CGImage, _ b: CGImage) -> Double {
            func pixels(_ image: CGImage) -> [UInt8] {
                let c = Renderer.canvas(w: 120, h: 120)!; c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: 120, height: 120))
                return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: 120 * c.bytesPerRow))
            }
            let (p, q) = (pixels(a), pixels(b))
            return zip(p, q).reduce(0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(p.count)
        }
        let renderer = Renderer(memoryTarget: 256)
        check(zip(back.orderedTrials, studio.orderedTrials).allSatisfy { difference($0.thumbnail, renderer.render($1.art, longEdge: 480)!) < 8 }, // JPEG costs up to 6 on these hard-edged test patterns; the stale thumbnail is 13 off.
              "saved thumbnails show the current settings, including the preview that was open")

        // The same picture goes on as if Meld had not been closed.
        func adjust(_ studio: Studio) -> Artwork {
            studio.openTrial(studio.trials.first { $0.number == 4 }!.id); wait { studio.stage == .refine }
            studio.setRefinement("distortion", value: 1.5)
            return plain(studio.art)
        }
        check(adjust(back) == adjust(studio), "refinement controls continue from the saved values")
        for studio in [back, studio] { studio.setRefinement("distortion", value: 0.5); studio.showTrials() }
        func export(_ studio: Studio, _ name: String) throws -> [String: Data] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            studio.exportTrials(studio.orderedTrials.filter { studio.favouriteTrials.contains($0.id) }, to: folder); wait { !studio.exportingTrials }
            guard let name = files(folder).first else { return [:] }
            let inner = folder.appendingPathComponent(name)
            return try Dictionary(uniqueKeysWithValues: files(inner).map { ($0, try Data(contentsOf: inner.appendingPathComponent($0))) })
        }
        let before = try export(studio, "export-before"), after = try export(back, "export-after")
        let pngs = before.keys.filter { $0.hasSuffix(".png") }
        check(before.count == 11 && Set(before.keys) == Set(after.keys) && pngs.allSatisfy { before[$0] == after[$0] }, "restored picks export byte-identical PNGs and contact sheet")
        func card(_ data: Data) -> String { String(decoding: data, as: UTF8.self).split(separator: "\n").filter { !$0.contains("\"exported\"") }.joined(separator: "\n") }
        check(before.keys.filter { !pngs.contains($0) }.allSatisfy { card(before[$0]!) == card(after[$0]!) && !card(before[$0]!).contains("\"modified\"") && !card(before[$0]!).contains("\"id\"") },
              "recipe cards of restored picks are the same, without the session's extra fields")
        check(back.trials.contains { !$0.waiting.isEmpty }, "an export doesn't keep the photographs it read")
        let count = back.trials.count, number = back.trials.map(\.number).max()!
        let varied = back.trials.first { !$0.waiting.isEmpty }!
        back.makeVariations(of: varied.id); wait { back.trials.count == count + 12 && !back.makingTrials }
        check(back.orderedTrials.prefix(12).map(\.number) == Array(number + 1...number + 12), "variations of a restored preview read its photographs and continue the numbering")
        back.pasteboard = NSPasteboard(name: NSPasteboard.Name("studio.meld.session-test")); back.pasteboard.clearContents()
        back.copyImage(of: back.trials.first { !$0.waiting.isEmpty }!.id); wait { back.pasteboard.data(forType: .png) != nil }
        check(true, "a restored preview can be copied")
        back.setSourceFolder(photos); back.makeTrials(count: 6); wait { !back.makingTrials }
        check(back.trials.count == 12 && back.favouriteTrials.count == 5 && back.trials.filter { !back.favouriteTrials.contains($0.id) && $0.adjusted }.count == 1,
              "a new set keeps restored picks and the restored preview that was adjusted")
        back.saveNow(); second.store.release()

        try missing(root: root, home: home, photos: photos, away: away, check: check, wait: wait, open: { open() }, export: export)
        try memory(root: root, check: check)
        try storage(root: root, home: home, photos: photos, check: check, wait: wait, open: { open($0) })
        try damage(root: root, home: home, check: check, open: { open($0) })
        try fresh(root: root, home: home, photos: photos, check: check, wait: wait, open: { open($0) })
        try processes(root: root, home: home, photos: photos, check: check, open: { open($0) })
        check(files(thumbnails).allSatisfy { $0.hasSuffix(".jpg") }, "only thumbnails are stored beside the session")
    }

    private static func missing(root: URL, home: URL, photos: URL, away: URL, check: (Bool, String) -> Void, wait: (() -> Bool) -> Void,
                                open: () -> (studio: Studio, store: SessionStore), export: (Studio, String) throws -> [String: Data]) throws {
        let fm = FileManager.default
        func attempt(_ studio: Studio, _ id: UUID) { studio.error = nil; studio.openTrial(id); wait { studio.stage == .refine || studio.error != nil } }
        try fm.moveItem(at: photos, to: away)
        var session = open(), studio = session.studio
        let count = studio.trials.count, picks = studio.favouriteTrials.count, pick = studio.trials.first { studio.favouriteTrials.contains($0.id) }!
        check(studio.error == nil && count > 0 && studio.photoProblems.isEmpty, "a session returns without its photographs and without a message")
        attempt(studio, pick.id)
        check(studio.stage == .previews && studio.error?.description.contains("can’t be found") == true && studio.error?.description.contains(pick.title) == true, "opening a preview whose photo is missing says so and stays in the grid")
        check(studio.error?.description.contains("choose their new folder") == true, "the message says what to do when the photos were moved")
        wait { studio.trials.allSatisfy { studio.problem(with: $0) != nil } }
        check(studio.trials.count == count && studio.favouriteTrials.count == picks, "previews with missing photos stay, each with its reason")
        studio.error = nil
        check(try export(studio, "export-missing").isEmpty && studio.error?.title == "\(studio.favouriteTrials.count) of \(counted(studio.favouriteTrials.count, "pick")) weren’t exported" && studio.result == nil && studio.error?.choosesFolder == true && studio.error?.description.contains(pick.title) == true
              && (try fm.contentsOfDirectory(atPath: root.appendingPathComponent("export-missing").path)).isEmpty, "an export names the picks it can't make and leaves no empty folder")
        studio.error = nil; studio.makeVariations(of: pick.id); wait { studio.error != nil }
        check(!studio.makingTrials && studio.trials.count == count, "variations of a preview with a missing photo are refused")
        studio.error = nil; studio.copyImage(of: pick.id); wait { studio.error != nil }
        check(!studio.copying, "copying a preview with a missing photo is refused")
        check(Renderer().render(pick.art, longEdge: 480) == nil, "a picture is never rendered without one of its photographs")
        studio.toggleFavourite(studio.trials.first { !studio.favouriteTrials.contains($0.id) }!.id)
        studio.saveNow(); session.store.release()
        session = open(); studio = session.studio
        check(studio.trials.count == count && studio.favouriteTrials.count == picks + 1, "saving while the photos are away keeps every record")

        let again = studio.trials.first { studio.favouriteTrials.contains($0.id) }!
        attempt(studio, again.id); wait { !studio.photoProblems.isEmpty }
        try fm.moveItem(at: away, to: photos)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didMountNotification, object: nil)
        wait { studio.photoProblems.isEmpty }
        attempt(studio, again.id)
        check(studio.stage == .refine && studio.error == nil, "a returned drive clears the marks and the preview opens")
        studio.showTrials(); studio.saveNow(); session.store.release()

        // The photographs come back without a drive being connected.
        session = open(); studio = session.studio
        try fm.moveItem(at: photos, to: away)
        attempt(studio, studio.trials.first { $0.number == again.number }!.id); wait { studio.trials.allSatisfy { studio.problem(with: $0) != nil } }
        try fm.moveItem(at: away, to: photos); studio.error = nil
        check(try export(studio, "export-returned").count == 2 * studio.favouriteTrials.count + 1 && studio.error == nil, "picks export once their photos are back")
        wait { studio.photoProblems.isEmpty }
        check(studio.trials.allSatisfy { studio.problem(with: $0) == nil }, "an export clears the marks of photos that came back")
        session.store.release()

        // One photograph is replaced by another file, then put back.
        session = open(); studio = session.studio
        let victim = URL(fileURLWithPath: again.art.layers.compactMap(\.sourcePath)[0]), spare = root.appendingPathComponent("spare.png")
        try fm.moveItem(at: victim, to: spare)
        try fm.copyItem(at: root.appendingPathComponent("photos").appendingPathComponent(try fm.contentsOfDirectory(atPath: photos.path).first { $0 != victim.lastPathComponent }!), to: victim)
        let uses = studio.trials.first { $0.number == again.number }!, other = studio.trials.first { !$0.waiting.contains { $0.path == victim.path } }
        attempt(studio, uses.id)
        check(studio.stage == .previews && studio.error?.description.contains("\(victim.lastPathComponent) has changed") == true, "a changed photo is named and its preview is not opened")
        if let other { attempt(studio, other.id); check(studio.stage == .refine, "previews without the changed photo still open"); studio.showTrials() }
        try fm.removeItem(at: victim); try fm.moveItem(at: spare, to: victim)
        attempt(studio, uses.id)
        check(studio.stage == .refine, "the preview works again once the original photo is back"); studio.showTrials()
        // A drag reads the photographs itself.
        let dragged = studio.trials.first { !$0.waiting.isEmpty } ?? studio.trials[0]
        var file: Data?, finished = false
        _ = studio.dragProvider(for: dragged.id).loadFileRepresentation(forTypeIdentifier: "public.png") { url, _ in file = url.flatMap { try? Data(contentsOf: $0) }; finished = true }
        wait { finished }
        check(file != nil, "a restored preview can be dragged out")
        studio.saveNow(); session.store.release()

        // The whole folder moves; choosing it again is enough.
        try fm.moveItem(at: photos, to: away)
        session = open(); studio = session.studio
        attempt(studio, studio.trials[0].id); wait { !studio.photoProblems.isEmpty }
        studio.setSourceFolder(away); wait { studio.photoProblems.isEmpty }
        studio.showTrials()
        attempt(studio, studio.trials[0].id)
        check(studio.stage == .refine && studio.error == nil, "moved photos are found by name in the source folder")
        session.store.release()
        try fm.moveItem(at: away, to: photos)
        let drive = SourceOrigin(path: "/Volumes/Meld test drive/a.png", bytes: 1, modified: Date(), nativeWidth: 1, nativeHeight: 1, workingMaximum: 2400, development: .image)
        do { _ = try PhotoReader(folder: nil, known: [:]).find(drive); check(false, "an unplugged drive is reported") }
        catch { check(error.localizedDescription == "a.png is on Meld test drive, which isn’t connected.", "an unplugged drive is named") }
    }

    /// Many restored picks, each with a photograph of its own.
    private static func memory(root: URL, check: (Bool, String) -> Void) throws {
        let fm = FileManager.default, folder = root.appendingPathComponent("many", isDirectory: true), output = root.appendingPathComponent("export-many", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true); try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let picture = Renderer.pattern(Layer(name: "Many", material: .stripes, frequency: 9), w: 2400, h: 1800)!
        let png = Renderer.normalizedPNG(picture, maximum: 2400)!
        let picks = try (1...60).map { n -> Trial in
            let url = folder.appendingPathComponent("\(n).png"); try png.write(to: url)
            guard let stamp = SourceOrigin.Stamp(url) else { throw CocoaError(.fileReadUnknown) }
            var layer = Layer(name: "\(n)", material: .image)
            layer.waiting = SourceOrigin(path: url.path, bytes: stamp.bytes, modified: stamp.modified, nativeWidth: 2400, nativeHeight: 1800, workingMaximum: 2400, development: .image)
            var art = Artwork(); art.layers = [layer]
            return Trial(number: n, style: .detail, art: art, thumbnail: Renderer.canvas(w: 48, h: 48)!.makeImage()!)
        }
        var footprints: [Double] = []
        let outcome = TrialExporter.write(picks, into: output, photos: PhotoReader(folder: nil, known: [:]), cancelled: { false }) { _ in footprints.append(Benchmark.footprint().now) }
        print("  footprint after every tenth of 60 restored picks: " + stride(from: 9, to: footprints.count, by: 10).map { String(format: "%.0f", footprints[$0]) }.joined(separator: ", ") + " MB")
        check(outcome.exported.count == 60 && outcome.problem(of: 60) == nil && outcome.exported.allSatisfy { !$0.waiting.isEmpty }, "exported picks don't keep their photographs")
        // The reader itself keeps 24.
        check(footprints[50...].min()! - footprints[25...34].min()! < 200, "exporting many restored picks doesn't accumulate memory")
        try fm.removeItem(at: folder); try fm.removeItem(at: output)
    }

    /// A disk that fills up, and a session folder that is deleted while Meld runs.
    private static func storage(root: URL, home: URL, photos: URL, check: (Bool, String) -> Void, wait: (() -> Bool) -> Void, open: (URL) -> (studio: Studio, store: SessionStore)) throws {
        let fm = FileManager.default, folder = root.appendingPathComponent("full", isDirectory: true)
        let session = folder.appendingPathComponent("Session"), file = session.appendingPathComponent("session.json"), thumbnails = session.appendingPathComponent("Thumbnails")
        func names() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: thumbnails.path)) ?? []) }
        func pictures() throws -> [[String: Any]] { (try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any])["pictures"] as! [[String: Any]] }
        func named() throws -> [String] { try pictures().compactMap { $0["thumbnail"] as? String } }
        func used() -> Int { (fm.enumerator(atPath: session.path)?.compactMap { try? fm.attributesOfItem(atPath: session.appendingPathComponent($0 as! String).path)[.size] as? Int } ?? []).reduce(0, +) }
        var (studio, store) = open(folder)
        studio.setSourceFolder(photos); studio.makeTrials(count: 6); wait { !studio.makingTrials }; studio.saveNow()
        // Room for four more thumbnails and the new session.json. A write that doesn't fit leaves half a file, as a full disk does.
        let limit = used() + 4 * (names().map { (try? fm.attributesOfItem(atPath: thumbnails.appendingPathComponent($0).path)[.size] as? Int) ?? 0 }.max() ?? 0) + 120_000
        var written = 0
        store.put = { data, url in
            let isPicture = url.pathExtension == "jpg"
            if isPicture ? used() + data.count > limit - 120_000 : used() + data.count > limit { try data.prefix(data.count / 2).write(to: url); throw CocoaError(.fileWriteOutOfSpace) }
            if isPicture { written += 1 }
            try data.write(to: url)
        }
        for trial in studio.trials { studio.toggleFavourite(trial.id) }
        studio.makeTrials(count: 12); wait { !studio.makingTrials }; studio.saveNow()
        wait { studio.sessionProblem != nil }
        let kept = names()
        check(try studio.sessionProblem!.contains("every thumbnail") && written > 0 && written < 12 && kept.count == 6 + written && Set(named()) == kept && !fm.fileExists(atPath: file.path + ".new"),
              "a full disk costs only the thumbnails that don't fit, and leaves no partial files")
        let before = written
        studio.toggleFavourite(studio.orderedTrials[0].id); studio.saveNow()
        check(written == before && names() == kept, "trying again doesn't write the same thumbnails twice")
        store.release()
        let picks = studio.favouriteTrials.count
        (studio, store) = open(folder)
        check(studio.trials.count == 18 && studio.favouriteTrials.count == picks && studio.error == nil, "every picture and pick is saved on a full disk")
        // New thumbnails take the last space, so nothing is left for session.json.
        let old = names()
        store.put = { data, url in
            if url.pathExtension == "new", !names().isSubset(of: old) { try data.prefix(100).write(to: url); throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url)
        }
        studio.setSourceFolder(photos); studio.makeTrials(count: 6); wait { !studio.makingTrials }; studio.saveNow()
        wait { studio.sessionProblem != nil }
        let saved = SessionStore(root.appendingPathComponent("full-copy")); saved.release()
        try fm.removeItem(at: root.appendingPathComponent("full-copy/Session")); try fm.copyItem(at: session, to: root.appendingPathComponent("full-copy/Session"))
        let copy = open(root.appendingPathComponent("full-copy"))
        check(copy.studio.trials.map(\.number) == studio.trials.map(\.number) && names().isSubset(of: old) && !fm.fileExists(atPath: file.path + ".new"), "the settings are saved before new thumbnails when only one fits")
        copy.store.release()
        // Not even session.json fits.
        let whole = try Data(contentsOf: file), present = names()
        store.put = { data, url in try data.prefix(100).write(to: url); throw CocoaError(.fileWriteOutOfSpace) }
        studio.makeVariations(of: studio.trials.first { $0.waiting.isEmpty }!.id); wait { !studio.makingTrials }; studio.saveNow()
        wait { studio.sessionProblem?.contains("can’t save this session") == true }
        check(try Data(contentsOf: file) == whole && names() == present && !fm.fileExists(atPath: file.path + ".new"), "a completely full disk keeps the last saved session and leaves no partial files")
        store.put = { try $0.write(to: $1) }
        studio.toggleFavourite(studio.trials[0].id); studio.saveNow(); wait { studio.sessionProblem == nil }
        let waiting = Set(studio.trials.filter { !$0.waiting.isEmpty }.map(\.number))
        check(try Set(named()) == names() && pictures().filter { $0["thumbnail"] == nil }.allSatisfy { waiting.contains($0["number"] as! Int) }, "the missing thumbnails follow once there is room")

        // Files are deleted, and nothing changes afterwards.
        try fm.removeItem(at: file); studio.saveNow()
        check(try Set(named()) == names(), "a deleted session.json is written again when Meld quits")
        try fm.removeItem(at: folder)
        studio.saveNow()
        check(try Set(named()) == names() && names().count > 0, "a deleted session folder is written again when Meld quits, with its thumbnails")
        let other = open(folder)
        check(other.studio.sessionProblem?.contains("Another copy") == true, "a second copy is still refused after the folder was deleted")
        other.store.release(); store.release()
        (studio, store) = open(folder)
        check(studio.trials.count == copy.studio.trials.count + 12 && studio.error == nil, "the session written again is complete"); store.release()
    }

    private static func damage(root: URL, home: URL, check: (Bool, String) -> Void, open: (URL) -> (studio: Studio, store: SessionStore)) throws {
        let fm = FileManager.default
        let good = try Data(contentsOf: home.appendingPathComponent("Session/session.json"))
        /// Opens a copy of the good session with another session.json.
        func launch(_ data: Data?, prepare: (URL) throws -> Void = { _ in }) throws -> (studio: Studio, store: SessionStore, folder: URL, aside: [URL]) {
            let folder = root.appendingPathComponent("damage-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.copyItem(at: home, to: folder)
            if let data { try data.write(to: folder.appendingPathComponent("Session/session.json")) }
            try prepare(folder)
            let (studio, store) = open(folder)
            return (studio, store, folder, try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("Set aside") })
        }
        func edited(_ change: (inout [String: Any]) -> Void) throws -> Data {
            var json = try JSONSerialization.jsonObject(with: good) as! [String: Any]
            change(&json); return try JSONSerialization.data(withJSONObject: json)
        }
        let whole = try launch(nil), count = whole.studio.trials.count
        check(whole.studio.sessionNote == nil && whole.aside.isEmpty && count > 5, "an intact session is not set aside")
        let newer = try edited { $0["format"] = 2 }
        for (data, reason, name) in [(Data("{ not a session".utf8), "can’t be read", "a damaged"), (good.prefix(good.count / 2), "can’t be read", "a half-written"),
                                     (Data(), "can’t be read", "an empty"), (newer, "newer Meld", "a newer")] {
            let result = try launch(data)
            check(try result.studio.trials.isEmpty && result.studio.stage == .material && result.studio.sessionNote?.contains(reason) == true && result.aside.count == 1
                  && Data(contentsOf: result.aside[0].appendingPathComponent("session.json")) == data
                  && fm.contentsOfDirectory(atPath: result.aside[0].appendingPathComponent("Thumbnails").path).count >= count,
                  "\(name) session is set aside whole and Meld starts empty")
            result.store.release()
            let next = open(result.folder)
            check(next.studio.sessionNote == nil, "\(name) session is reported once"); next.store.release()
        }
        func picture(_ json: inout [String: Any], _ index: Int, _ change: (inout [String: Any]) -> Void) {
            var pictures = json["pictures"] as! [[String: Any]]; change(&pictures[index]); json["pictures"] = pictures
        }
        let one = try launch(try edited { json in picture(&json, 1) { p in var art = p["original"] as! [String: Any], warp = art["warp"] as! [String: Any]; warp["wave"] = 1e9; art["warp"] = warp; p["original"] = art } })
        check(one.studio.trials.count == count - 1 && one.studio.sessionNote?.hasPrefix("1 picture of your last session") == true && one.aside.count == 1, "one damaged picture doesn't take the others with it")
        one.studio.saveNow(); one.store.release()
        let next = open(one.folder)
        check(next.studio.sessionNote == nil && next.studio.trials.count == count - 1, "the rest of a damaged session is saved again"); next.store.release()
        let unreadable = try launch(try edited { json in picture(&json, 1) { $0["number"] = "two" } })
        check(unreadable.studio.trials.count == count - 1 && unreadable.aside.count == 1, "one picture that can't be decoded doesn't take the others with it"); unreadable.store.release()
        for key in ["groups", "photos"] {
            var hurt = 0
            let result = try launch(try edited { json in
                var entries = json[key] as! [Any]; hurt = entries.count - 1; entries[hurt] = ["path": 7, "title": 7]; json[key] = entries
            }), studio = result.studio
            let numbers = studio.trials.map(\.number), rows = Set(studio.groups.map(\.id))
            let broken = studio.trials.filter { $0.waiting.contains { $0.bytes == 0 } }
            check(numbers == whole.studio.trials.map(\.number) && studio.favouriteTrials.count == whole.studio.favouriteTrials.count && studio.trials.allSatisfy { rows.contains($0.group) }
                  && studio.orderedTrials.count == count && studio.sessionNote?.hasPrefix("Part of your last session") == true && result.aside.count == 1, "one damaged entry in \(key) loses no picture and no pick")
            check(key == "groups" ? broken.isEmpty && studio.groups.contains { $0.title == "Restored Previews" }
                  : !broken.isEmpty && broken.count < count && broken.allSatisfy { $0.thumbnail.width > 100 }, "only what depends on the damaged entry in \(key) changes")
            studio.saveNow(); result.store.release()
            let next = open(result.folder)
            check(next.studio.sessionNote == nil && next.studio.trials.map(\.number) == numbers, "a session with a repaired entry in \(key) is saved whole"); next.store.release()
        }
        let numbers = try launch(try edited { $0["nextNumber"] = Int.max; $0["nextGroup"] = -5; $0["sets"] = Int.min; $0["aspect"] = "Round" })
        check(numbers.studio.trials.count == count && numbers.studio.batchAspect == "Square", "impossible counters are replaced")
        for counter in [1, Int.max] {
            let result = try launch(try edited { $0["nextNumber"] = counter; $0["nextGroup"] = counter }); result.store.release()
            let store = SessionStore(result.folder), contents = store.load().contents!; store.release()
            check(contents.nextNumber == contents.trials.map(\.number).max()! + 1 && contents.nextGroup == contents.groups.map(\.id).max()! + 1, "new previews never reuse a number (saved counter \(counter))")
        }
        let blank = try launch(nil) { try fm.removeItem(at: $0.appendingPathComponent("Session/Thumbnails")) }
        let trial = blank.studio.trials.first { blank.studio.favouriteTrials.contains($0.id) }!
        check(blank.studio.trials.count == count, "previews return even when their thumbnails are gone")
        blank.studio.openTrial(trial.id)
        check(SelfTest.settle({ blank.studio.trials.first { $0.id == trial.id }!.thumbnail !== trial.thumbnail }, step: 0.01), "a lost thumbnail is made again when its photographs are read")
        // Random damage must never crash a launch.
        var random = RecipeRandom(seed: 9), survived = 0
        let folder = root.appendingPathComponent("damage-random", isDirectory: true)
        try fm.copyItem(at: home, to: folder)
        let target = folder.appendingPathComponent("Session/session.json")
        for _ in 0..<150 {
            var bytes = [UInt8](good)
            for _ in 0..<random.pick([1, 3, 20]) { bytes[Int(random.next() % UInt64(bytes.count))] = UInt8(truncatingIfNeeded: random.pick([48, 57, 45, 101, 34, 123, 0, 255])) }
            try Data(bytes).write(to: target)
            let store = SessionStore(folder); _ = store.load(); store.release(); survived += 1
            for item in try fm.contentsOfDirectory(atPath: folder.path) where item.hasPrefix("Set aside") { try fm.removeItem(at: folder.appendingPathComponent(item)) }
        }
        check(survived == 150, "150 randomly damaged sessions load or are refused without a crash")

        // A disk that can't be written keeps the old session and says so.
        let locked = try launch(nil), path = locked.folder.appendingPathComponent("Session").path, file = locked.folder.appendingPathComponent("Session/session.json")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        locked.studio.toggleFavourite(locked.studio.trials[0].id); locked.studio.saveNow()
        check(try SelfTest.settle({ locked.studio.sessionProblem != nil }, step: 0.01) && Data(contentsOf: file) == good, "a failed save is reported and leaves the saved session")
        locked.studio.startFresh()
        check(locked.studio.trials.count == count && locked.studio.error != nil, "nothing is cleared when it can't be put away")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        locked.studio.saveNow()
        check(try SelfTest.settle({ locked.studio.sessionProblem == nil }, step: 0.01) && Data(contentsOf: file) != good, "the next save after a failure keeps the change")
    }

    private static func fresh(root: URL, home: URL, photos: URL, check: (Bool, String) -> Void, wait: (() -> Bool) -> Void, open: (URL?) -> (studio: Studio, store: SessionStore)) throws {
        let fm = FileManager.default, file = home.appendingPathComponent("Session/session.json"), thumbnails = home.appendingPathComponent("Session/Thumbnails")
        var (studio, store) = open(nil)
        let numbers = studio.orderedTrials.map(\.number), picks = studio.favouriteTrials.count
        check(studio.canStartFresh && !studio.canBringBack, "Start Fresh is offered for a session with previews")
        // Another copy of Meld.
        let kept = try Data(contentsOf: file), other = open(nil)
        check(other.studio.trials.isEmpty && other.studio.sessionProblem?.contains("Another copy") == true && !other.studio.canStartFresh, "a second copy starts empty and says that it isn't saved")
        other.studio.setSourceFolder(photos); other.studio.makeTrials(count: 6); wait { !other.studio.makingTrials }
        other.studio.saveNow()
        check(try Data(contentsOf: file) == kept, "a second copy never writes the session")

        func aside() throws -> [URL] { try fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("Set aside") } }
        studio.startFresh()
        check(studio.trials.isEmpty && studio.favouriteTrials.isEmpty && studio.groups.isEmpty && studio.stage == .material && studio.canBringBack && !studio.canStartFresh && !fm.fileExists(atPath: file.path), "Start Fresh clears previews and picks")
        studio.bringBackSession()
        check(studio.orderedTrials.map(\.number) == numbers && studio.favouriteTrials.count == picks && studio.stage == .previews && !studio.canBringBack, "Bring Back Previous Session undoes it")
        studio.startFresh(); store.release()
        (studio, store) = open(nil)
        check(studio.stage == .material && studio.error == nil && studio.canBringBack, "after Start Fresh the next launch is empty and can still bring the session back")
        studio.setSourceFolder(photos); studio.makeTrials(count: 6); wait { !studio.makingTrials }
        studio.saveNow()
        check(try studio.trials.map(\.number) == Array(1...6) && fm.contentsOfDirectory(atPath: thumbnails.path).count == 6 + numbers.count, "a fresh session starts at 1 and keeps the previous thumbnails")
        // The two sessions trade places, with an edit that wasn't saved yet.
        studio.toggleFavourite(studio.trials[1].id)
        studio.openTrial(studio.trials[0].id); studio.setRefinement("colour", value: 0.3)
        check(studio.canBringBack && studio.canStartFresh, "Bring Back Previous Session is offered while there are previews")
        studio.bringBackSession()
        check(studio.orderedTrials.map(\.number) == numbers && studio.favouriteTrials.count == picks && studio.stage == .previews && studio.canBringBack && !studio.canUndo, "the previous session replaces the current one")
        studio.saveNow(); store.release()
        (studio, store) = open(nil)
        check(studio.orderedTrials.map(\.number) == numbers && studio.canBringBack, "the session that was brought back opens at the next launch")
        studio.bringBackSession()
        check(studio.trials.count == 6 && studio.favouriteTrials.count == 1 && studio.trials.first { $0.number == 1 }?.refinement.colour == 0.3, "bringing back twice returns to the first session, with its last edit")
        check(try aside().isEmpty && fm.contentsOfDirectory(atPath: thumbnails.path).count >= 6 + numbers.count, "nothing is set aside while two sessions trade places")
        // Start Fresh with a previous session that has picks.
        studio.startFresh()
        let past = try aside()
        check(past.count == 1 && studio.canBringBack, "Start Fresh sets an earlier previous session with picks aside")
        let old = root.appendingPathComponent("old", isDirectory: true)
        try fm.createDirectory(at: old, withIntermediateDirectories: true); try fm.copyItem(at: past[0], to: old.appendingPathComponent("Session"))
        let returned = SessionStore(old), (contents, note) = returned.load(); returned.release()
        check(note == nil && Set(contents!.trials.map(\.number)) == Set(numbers) && contents!.picks.count == picks && contents!.stale.isEmpty, "a session that was set aside is complete, and opens in place of the Session folder")
        studio.setSourceFolder(photos); studio.makeTrials(count: 5); wait { !studio.makingTrials }
        studio.bringBackSession(); studio.startFresh() // The previous session has no picks now.
        check(try aside().count == 1, "a previous session without picks or adjusted previews is not set aside")
        studio.bringBackSession(); studio.toggleFavourite(studio.trials[0].id); studio.saveNow()
        check(try studio.trials.count == 6 && fm.contentsOfDirectory(atPath: thumbnails.path).count == 6, "unused thumbnails are removed")
        // Start Fresh twice, with an adjusted preview that isn't picked.
        let elsewhere = root.appendingPathComponent("adjusted only"), store2 = SessionStore(elsewhere), adjusted = Studio(restoreSource: false, starter: false, session: store2)
        for round in 1...2 {
            adjusted.setSourceFolder(photos); adjusted.makeTrials(count: 6); wait { !adjusted.makingTrials }
            if round == 1 { adjusted.openTrial(adjusted.trials[0].id); adjusted.change("contrast") { $0.warp.contrast = 1.4 } }
            adjusted.startFresh()
        }
        store2.release()
        let safe = try fm.contentsOfDirectory(at: elsewhere, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("Set aside") }
        let saved = try safe.first.map { try String(contentsOf: $0.appendingPathComponent("session.json"), encoding: .utf8) }
        check(safe.count == 1 && saved?.contains("\"contrast\":1.4") == true, "Start Fresh sets an earlier previous session with an adjusted preview aside, though nothing was picked")

        // The size on disk is bounded by the picks and 200 other previews.
        let base = studio.trials[0]
        var many = SessionStore.Contents(groups: [TrialGroup(id: 1, title: "Many")], nextNumber: 261, nextGroup: 2)
        for number in 1...260 { var trial = Trial(number: number, style: base.generated, art: base.original, thumbnail: base.thumbnail); trial.group = 1; many.trials.append(trial) }
        many.picks = Set(many.trials.prefix(10).map(\.id))
        store.save(many) { _ in }; store.finish(); store.release()
        store = SessionStore(home)
        let loaded = store.load().contents!
        check(loaded.trials.map(\.number) == Array(1...10) + Array(61...260) && loaded.picks.count == 10 && loaded.nextNumber == 261, "every pick and the newest 200 other previews are saved")
        store.release()
    }

    private static func processes(root: URL, home: URL, photos: URL, check: (Bool, String) -> Void, open: (URL?) -> (studio: Studio, store: SessionStore)) throws {
        let executable = Bundle.main.executableURL!
        /// Runs this executable as another Meld. With `forbidden` the system kills it if it touches one of those folders.
        func child(_ arguments: [String], forbidden: [URL] = []) throws -> (process: Process, output: Pipe) {
            let process = Process(), pipe = Pipe(), arguments = ["--session-child"] + arguments
            process.executableURL = forbidden.isEmpty ? executable : URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            // The sandbox compares real paths, and Foundation would shorten /private/tmp to /tmp.
            let rules = forbidden.map { "(deny file* (subpath \"\(String(cString: realpath($0.path, nil)))\") (with send-signal SIGKILL))" }.joined()
            process.arguments = forbidden.isEmpty ? arguments : ["-p", "(version 1)(allow default)\(rules)", executable.path] + arguments
            process.standardOutput = pipe; try process.run()
            return (process, pipe)
        }
        func text(_ pipe: Pipe) -> String { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }

        // The normal launch, with a remembered folder, in a process that dies if it looks at the photos.
        let settings = root.appendingPathComponent("settings").path, defaults = UserDefaults(suiteName: settings)!
        defaults.set(photos.path, forKey: "source.path")
        defaults.set(try photos.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: "source.bookmark")
        defaults.synchronize()
        let launch = try child(["launch", home.path, settings], forbidden: [photos]), report = text(launch.output)
        launch.process.waitUntilExit()
        check(launch.process.terminationReason == .exit && report.contains("210 previews, 10 picks, source photos"), "a launch restores the session without touching the photo folder (\(report.trimmingCharacters(in: .newlines)))")
        let control = try child(["touch", photos.path], forbidden: [photos]); control.process.waitUntilExit()
        check(control.process.terminationReason == .uncaughtSignal && control.process.terminationStatus == SIGKILL, "the same guard kills a process that only checks a photo's size")

        // Kills between the steps of a save, and at random moments.
        func survives(_ folder: URL, _ message: String) throws {
            let store = SessionStore(folder), (contents, note) = store.load()
            let whole = contents.map { c in c.trials.count == (c.sets % 2 == 0 ? 6 : 4) && c.picks.count == c.trials.count && c.stale.isEmpty } ?? false
            check(whole && note == nil && store.unavailable == nil, message)
            store.release()
        }
        for step in ["thumbnail", "thumbnails", "new file", "replaced"] {
            let folder = root.appendingPathComponent("kill-\(step)", isDirectory: true)
            let run = try child(["save", folder.path, photos.path, step]); run.process.waitUntilExit()
            check(run.process.terminationReason == .uncaughtSignal, "a save is killed at “\(step)”")
            try survives(folder, "a kill at “\(step)” leaves a complete session")
        }
        let last = SessionStore(home), base = last.load().contents!.trials[0]; last.release()
        let folder = root.appendingPathComponent("kill-random", isDirectory: true)
        var random = RecipeRandom(seed: 3)
        for i in 1...12 {
            let run = try child(["save", folder.path, photos.path, "never"])
            _ = run.output.fileHandleForReading.availableData // The first save is done.
            usleep(UInt32(random.value(0...60) * 1000)); kill(run.process.processIdentifier, SIGKILL); run.process.waitUntilExit()
            try survives(folder, "force-quitting while saving leaves a complete session (\(i) of 12)")
        }

        // Kills during Start Fresh and during a swap. The current session has five pictures and the previous one three, all picked.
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
                let run = try child([task, folder.path, step]); run.process.waitUntilExit()
                check(run.process.terminationReason == .uncaughtSignal, "\(task == "fresh" ? "Start Fresh" : "a swap") is killed at “\(step)”")
                // Every complete session on disk, wherever it is.
                var found: Set<Int> = []
                for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where item.lastPathComponent == "Session" || item.lastPathComponent.hasPrefix("Set aside 2") {
                    for name in ["session.json", "previous.json"] where FileManager.default.fileExists(atPath: item.appendingPathComponent(name).path) {
                        let copy = root.appendingPathComponent("found-\(UUID().uuidString)", isDirectory: true), session = copy.appendingPathComponent("Session")
                        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true); try FileManager.default.copyItem(at: item, to: session)
                        if name == "previous.json" { _ = rename(session.appendingPathComponent(name).path, session.appendingPathComponent("session.json").path) }
                        let store = SessionStore(copy), (contents, note) = store.load(); store.release()
                        if let contents, note == nil, contents.stale.isEmpty, contents.picks.count >= contents.trials.count - 1 { found.insert(contents.trials.count) }
                    }
                }
                let (studio, store2) = open(folder), expected = step == "put away" ? 0 : step == "swapped" ? 3 : 5
                check(found == [3, 5] && studio.trials.count == expected && studio.error == nil && studio.canBringBack, "both sessions survive a kill at “\(step)”, and Meld opens \(expected == 0 ? "empty" : "one of them")")
                store2.release()
            }
        }

        // A real quit while previews are made and while picks are exported.
        for task in ["generate", "export"] {
            let folder = root.appendingPathComponent("quit-\(task)", isDirectory: true)
            let run = try child(["quit", folder.path, photos.path, task]), report = text(run.output)
            run.process.waitUntilExit()
            let (studio, store) = open(folder), numbers = studio.trials.map(\.number)
            check(run.process.terminationReason == .exit && !numbers.isEmpty && report.contains("\(numbers.count) previews, \(studio.favouriteTrials.count) picks") && studio.favouriteTrials.count == 3
                  && studio.error == nil && !studio.makingTrials && !studio.exportingTrials, "quitting during \(task == "export" ? "an export" : "generation") keeps the previews made so far and the picks")
            store.release()
        }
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
            let store = SessionStore(URL(fileURLWithPath: arguments[1])), studio = Studio(restoreSource: false, starter: false, session: store)
            studio.setSourceFolder(URL(fileURLWithPath: photos))
            return (studio, store)
        }
        func describe(_ studio: Studio) -> String { "\(studio.trials.count) previews, \(studio.favouriteTrials.count) picks" }
        switch arguments[0] {
        case "launch":
            let start = Date()
            let studio = Studio(restoreSource: true, starter: false, defaults: UserDefaults(suiteName: arguments[2])!, session: SessionStore(URL(fileURLWithPath: arguments[1])))
            let ms = Date().timeIntervalSince(start) * 1000
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            print("\(describe(studio)), source \(studio.sourceFolder?.lastPathComponent ?? "none"), \(Int(ms)) ms")
        case "touch": _ = SourceOrigin.Stamp(URL(fileURLWithPath: arguments[1]).appendingPathComponent("Photo 1.png"))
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
                if n == 0 { print("saved"); store.step = { if $0 == arguments[3] { kill(getpid(), SIGKILL) } } }
            }
        case "fresh", "swap":
            let store = SessionStore(URL(fileURLWithPath: arguments[1])), studio = Studio(restoreSource: false, starter: false, session: store)
            studio.toggleFavourite(studio.trials[0].id)
            store.step = { if $0 == arguments[2] { kill(getpid(), SIGKILL) } }
            if arguments[0] == "fresh" { studio.startFresh() } else { studio.bringBackSession() }
        case "quit":
            NSApplication.shared.setActivationPolicy(.prohibited)
            let (studio, _) = session(arguments[2])
            studio.makeTrials(count: 36); wait { studio.trials.count >= 5 }
            for trial in studio.trials.prefix(3) { studio.toggleFavourite(trial.id) }
            if arguments[3] == "export" {
                studio.cancelTrials()
                studio.exportTrials(studio.trials, to: URL(fileURLWithPath: arguments[1])); wait { studio.trialExportProgress > 0 }
            }
            print(describe(studio))
            NSApp.terminate(nil)
        default: exit(2)
        }
        exit(0)
    }
}
