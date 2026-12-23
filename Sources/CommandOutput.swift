import AppKit

/// The output folder of one command: pictures with their recipe cards, `contact-sheet.png` and
/// `set.json`. Files are written in a hidden folder inside it and moved into place when complete, and
/// nothing is ever replaced except `set.json` itself, which is updated after every picture.
@MainActor
final class CommandOutput {
    struct Problem: Codable { let file: String, why: String }
    struct Picture: Codable {
        let number: Int, file: String, recipe: String, style: String, format: String
        /// The recipe it was rendered from, when the command had several.
        var from: String?
        /// Photograph pixels per picture pixel, at most 1. Only at 2400 and 4800 pixels.
        var detail: Double?
        /// The photographs. Only in `set.json`.
        var sources: [String]?
    }
    struct Report: Codable {
        var command: String, status = CommandTool.Status.unfinished, folder: String, size: String
        var from: String?, seed: UInt64?, contactSheet: String?
        var pictures: [Picture] = [], problems: [Problem] = [], notes: [String] = []
        /// Only in `set.json`.
        var arguments: [String]?
    }
    /// What `info` says about the command that made a folder.
    struct Origin: Codable { let command: String, status: CommandTool.Status, from: String?, seed: UInt64?, contactSheet: String?, arguments: [String]? }

    var report: Report
    private let folder: URL, staging: URL
    /// The folder this command writes in, for ending early.
    nonisolated(unsafe) private(set) static var claimed: (folder: URL, staging: URL, created: Bool)?
    private let hashes = SourceHashes()
    private let renderer = Renderer()
    private var cells: [(number: Int, style: String, image: CGImage)] = []
    private var lastProgress = Date()
    /// A file couldn't be written, for example on a full disk, so nothing more is tried.
    private var halted = false
    var stopped: Bool { halted || CommandTool.stop.cancelled }

    /// `photographs` are the folders that nothing may be written in.
    init(_ options: CommandTool.Options, size: String, from: URL?, photographs: [URL]) throws {
        guard let path = options["out"] else { throw CommandTool.Failure.use("\(options.arguments[0]) needs --out <new folder>.") }
        folder = URL(fileURLWithPath: path, isDirectory: true).standardized
        staging = folder.appendingPathComponent(".meld-unfinished", isDirectory: true)
        report = Report(command: options.arguments[0], folder: folder.path, size: size, from: from?.standardized.path, arguments: options.arguments)
        if let inside = Self.container(of: folder, among: photographs) {
            throw CommandTool.Failure.use("--out is inside \(inside.path), which holds the photographs, and Meld never writes there. Choose a folder somewhere else.")
        }
        let files = FileManager.default
        let created = !files.fileExists(atPath: folder.path)
        func checkEmpty() throws {
            guard let contents = try? files.contentsOfDirectory(atPath: folder.path) else { throw CommandTool.Failure.use("\(folder.path) isn’t a folder that can be read. Choose a new one.") }
            guard contents.allSatisfy({ [".DS_Store", staging.lastPathComponent].contains($0) }) else { throw CommandTool.Failure.use("\(folder.path) isn’t empty, and Meld never overwrites. Choose a new folder.") }
        }
        if !created { try checkEmpty() }
        do { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { throw CommandTool.Failure.use("--out can’t be used. \(error.localizedDescription)") }
        // Only one command can make this folder. Another one may have started and finished since the
        // first look, so look again once it is made.
        guard mkdir(staging.path, 0o755) == 0 else {
            throw CommandTool.Failure.use(errno == EEXIST ? "Another command is writing in \(folder.path), or one was killed there. Choose a new folder." : "Nothing can be written in \(folder.path): \(String(cString: strerror(errno))).")
        }
        Self.claimed = (folder, staging, created)
        try checkEmpty()
    }
    /// Removes the unfinished files, and the folder too if this command made it and it is empty.
    /// Returns whether any picture was finished.
    nonisolated static func release() -> Bool {
        guard let claimed else { return false }
        try? FileManager.default.removeItem(at: claimed.staging)
        let made = FileManager.default.fileExists(atPath: claimed.folder.appendingPathComponent("set.json").path)
        if claimed.created, !made { rmdir(claimed.folder.path) } // Only ever removes an empty folder.
        return made
    }
    /// The folder among `folders` that is `url` or contains it. Files are compared by identity, so links
    /// and upper or lower case make no difference.
    static func container(of url: URL, among folders: [URL]) -> URL? {
        func identity(_ path: String) -> [UInt64]? { var s = stat(); return stat(path, &s) == 0 ? [UInt64(bitPattern: Int64(s.st_dev)), s.st_ino] : nil }
        var existing = url.path
        while existing != "/", identity(existing) == nil { existing = (existing as NSString).deletingLastPathComponent }
        guard let real = realpath(existing, nil) else { return nil }
        defer { free(real) }
        var parents: Set<[UInt64]> = [], path = String(cString: real)
        while true {
            if let id = identity(path) { parents.insert(id) }
            if path == "/" { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return folders.first { identity($0.path).map(parents.contains) == true }
    }
    static func origin(of folder: URL) -> Origin? {
        (try? Data(contentsOf: folder.appendingPathComponent("set.json"))).flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }
    }

    // MARK: Pictures

    /// Writes what `studio` makes, in order. Previews are written while the next ones are made.
    func write(from studio: Studio, count: Int, seed: UInt64, _ trials: () -> [Trial]) {
        report.seed = seed
        var next = 0
        func save(_ all: [Trial]) {
            while next < all.count, !stopped {
                var trial = all[next]; next += 1; trial.number = next
                autoreleasepool { write(trial, preview: trial.thumbnail) }
                progress(of: count)
            }
        }
        while studio.makingTrials {
            let before = studio.trials.count
            CommandTool.settle(studio) { !studio.makingTrials || studio.trials.count > before }
            if report.size == "preview" { save(trials()) }
            if halted { studio.cancelTrials() }
        }
        let made = trials()
        save(made)
        if !stopped, !made.isEmpty, made.count < count {
            report.problems.append(Problem(file: report.from ?? "", why: "\(count - made.count) of \(count) pictures couldn’t be rendered. Try another seed."))
        }
    }
    /// Writes one picture with its card, or adds the reason to `problems`. `preview` is the picture at
    /// preview size when it is known.
    func write(_ trial: Trial, preview: CGImage? = nil, from: URL? = nil) {
        if stopped { return }
        let name = String(format: "%02d", trial.number) + "-" + trial.style.rawValue.lowercased()
        let png = staging.appendingPathComponent(name + ".png")
        do {
            let image: CGImage, card: RecipeCard
            if let size = Int(report.size).flatMap(ExportSize.init) {
                guard let written = try TrialExporter.write(trial, to: png, size: size, replacing: false, hashes: hashes, cancelled: { CommandTool.stop.cancelled }) else { return }
                if let photo = written.unavailable {
                    // Its smaller stand-in belongs to an app export, where someone reads the message. Here
                    // it stays with the unfinished files.
                    if let gone = Self.gone(trial) { return lost(gone) }
                    report.problems.append(Problem(file: from?.path ?? png.lastPathComponent, why: "\(photo) changed while the picture was made. Run the command again."))
                    return
                }
                (image, card) = (written.image, written.card)
            } else {
                // The size and renderer of the grid in the app.
                guard let small = preview ?? renderer.render(trial.art, longEdge: 480), let data = PNGExport.data(small) else { throw TrialExporter.RenderFailure() }
                image = small
                card = RecipeCard(trial, output: .init(file: png.lastPathComponent, width: small.width, height: small.height), hashes: hashes)
                try TrialExporter.save(data, to: png)
                try TrialExporter.save(card.data(), to: RecipeCard.url(beside: png))
            }
            if !card.canReopen, let gone = Self.gone(trial) { return lost(gone) }
            let recipe = RecipeCard.url(beside: png)
            // The card first, so that a picture never appears without one.
            try publish(recipe); try publish(png)
            report.pictures.append(Picture(number: trial.number, file: png.lastPathComponent, recipe: recipe.lastPathComponent, style: trial.style.rawValue,
                                           format: trial.art.aspect.lowercased(), from: from?.standardized.path, detail: card.output.detail, sources: card.sources.map(\.path)))
            if !card.canReopen { report.problems.append(Problem(file: name + ".recipe.json", why: "A photograph changed while the picture was made, so this recipe can’t be rendered again.")) }
            cells.append((trial.number, trial.style.rawValue, SourceImage.resized(image, maximum: 480) ?? image))
            try saveSet()
        } catch {
            halted = !(error is TrialExporter.RenderFailure)
            report.problems.append(Problem(file: from?.path ?? png.lastPathComponent, why: error.localizedDescription + (halted ? " Meld stopped there." : "")))
        }
    }
    /// A photograph that isn't where it was, or nil.
    private static func gone(_ trial: Trial) -> String? { trial.art.layers.compactMap { $0.origin?.path }.first { SourceOrigin.Stamp(URL(fileURLWithPath: $0)) == nil } }
    /// Says once that the photographs went away, and stops, because the other pictures need them too.
    func lost(_ path: String) {
        guard !halted else { return }
        halted = true
        report.problems.append(Problem(file: path, why: "This photograph is gone, or its drive was disconnected. Meld stopped there. Put it back and run the command again with another --out."))
    }
    /// Settings that were ignored, and a card from another version.
    func note(_ recipe: CommandRecipe) {
        if !recipe.unknown.isEmpty { report.problems.append(Problem(file: recipe.file.path, why: recipe.unknownText)) }
        let app = recipe.card.app, text = "Made with another version of Meld or macOS, so a picture may look slightly different."
        if app.renderer != RecipeCard.currentRenderer || app.macOS != RecipeCard.currentApp.macOS, !report.notes.contains(text) { report.notes.append(text) }
    }
    func progress(of count: Int) {
        guard Date().timeIntervalSince(lastProgress) > 5 else { return }
        lastProgress = Date(); CommandTool.say("\(report.pictures.count) of \(count)")
    }

    // MARK: Files

    private func publish(_ file: URL) throws {
        let target = folder.appendingPathComponent(file.lastPathComponent)
        if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return }
        // Some network and USB volumes can't do that in one step.
        guard errno == ENOTSUP || errno == EINVAL, !FileManager.default.fileExists(atPath: target.path), rename(file.path, target.path) == 0 else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
        }
    }
    private func saveSet() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let new = staging.appendingPathComponent("set.json")
        try TrialExporter.save(encoder.encode(report), to: new, replacing: true)
        guard rename(new.path, folder.appendingPathComponent("set.json").path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Writes the contact sheet and the final `set.json`, prints the answer and ends the process.
    /// `reason` explains why there is no picture at all, besides `problems`.
    func finish(or reason: String = "") throws -> Never {
        let interrupted = CommandTool.stop.cancelled
        guard !report.pictures.isEmpty else {
            throw CommandTool.Failure(message: interrupted ? "Stopped before the first picture." : ([reason] + report.problems.map(\.why)).filter { !$0.isEmpty }.joined(separator: " "))
        }
        if let sheet = Self.sheet(cells) {
            let file = staging.appendingPathComponent("contact-sheet.png")
            do { try TrialExporter.save(sheet, to: file); try publish(file); report.contactSheet = file.lastPathComponent }
            catch { report.problems.append(Problem(file: file.lastPathComponent, why: error.localizedDescription)) }
        }
        report.status = interrupted ? .unfinished : report.problems.isEmpty ? .done : .partial
        do { try saveSet() } catch { // The last one still lists every picture, as unfinished.
            report.problems.append(Problem(file: "set.json", why: error.localizedDescription))
            if report.status == .done { report.status = .partial }
        }
        _ = Self.release()
        for problem in report.problems { CommandTool.say("\(problem.file): \(problem.why)") }
        CommandTool.say("\(interrupted ? "Stopped. " : "")\(counted(report.pictures.count, "picture")) in \(folder.path)")
        var answer = report; answer.arguments = nil
        for i in answer.pictures.indices { answer.pictures[i].sources = nil }
        CommandTool.finish(answer, report.status, any: true)
    }
    /// One image to choose from by number, about square and at most 1560 pixels, because larger ones
    /// are often shrunk before an agent sees them.
    static func sheet(_ cells: [(number: Int, style: String, image: CGImage)]) -> Data? {
        guard !cells.isEmpty else { return nil }
        let columns = Int(Double(cells.count).squareRoot().rounded(.up)), rows = (cells.count + columns - 1) / columns
        let label = 30, gap = 6, cell = min(480, 1560 / columns, 1560 / rows - label)
        guard let context = Renderer.canvas(w: columns * cell, h: rows * (cell + label)) else { return nil }
        context.setFillColor(Ink(0.97, 0.97, 0.96).cg); context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (i, (number, style, image)) in cells.enumerated() {
            let x = i % columns * cell, y = (rows - 1 - i / columns) * (cell + label), edge = Double(cell - gap * 2)
            let scale = edge / Double(max(image.width, image.height)), w = Double(image.width) * scale, h = Double(image.height) * scale
            // The number sits right above its picture.
            let top = Double(y) + edge + Double(gap)
            context.draw(image, in: CGRect(x: Double(x) + (Double(cell) - w) / 2, y: top - h, width: w, height: h))
            let text = NSMutableAttributedString(string: "\(number)", attributes: [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.black])
            text.append(NSAttributedString(string: "  \(style)", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.darkGray]))
            text.draw(at: CGPoint(x: Double(x) + (Double(cell) - w) / 2, y: top + 2))
        }
        return context.makeImage().flatMap(PNGExport.data)
    }
}
