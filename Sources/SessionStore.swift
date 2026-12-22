import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The last session on disk, saved without being asked and read back at the next launch.
///
/// `Session/session.json` lists the pictures in recipe card coding, and `Session/Thumbnails`
/// holds a JPEG of each. New thumbnails are written first and `session.json` is then replaced in
/// one step, so an interrupted save leaves the session before it. `previous.json` is the session
/// before the last Start Fresh. No photographs are stored, only their paths, sizes and dates.
final class SessionStore {
    /// What a session holds, in memory.
    struct Contents {
        var trials: [Trial] = [], picks: Set<UUID> = [], groups: [TrialGroup] = []
        var nextNumber = 1, nextGroup = 1, sets = 0
        var aspect = "Square", folder: String?, selection: UUID?
        /// Previews whose thumbnail doesn't show their current settings.
        var stale: Set<UUID> = []
        /// Pictures in the file that can't be used.
        var lost = 0
    }
    struct Picture: Codable {
        var number: Int, group: Int, style: CompositionStyle, picked: Bool, thumbnail: String?
        var original: RecipeCard.Art
        /// Missing while the picture is as generated.
        var art: RecipeCard.Art?
        var refinement: Refinement
    }
    private struct File: Codable {
        var format = SessionStore.currentFormat, app = RecipeCard.currentApp
        var nextNumber: Int, nextGroup: Int, sets: Int, aspect: String, folder: String?, selection: Int?
        var groups: [TrialGroup], photos: [RecipeCard.Source], pictures: [Readable<Picture>]
    }
    /// One damaged picture doesn't make the others unreadable.
    private struct Readable<T: Codable>: Codable {
        let value: T?
        init(_ value: T) { self.value = value }
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
        func encode(to encoder: Encoder) throws { try value?.encode(to: encoder) }
    }
    static let currentFormat = 1
    /// Every pick is saved, and this many of the newest other previews, which bounds the size on disk.
    static let unpickedLimit = 200
    /// The user's own session. Tests, benchmarks and snapshots must use a folder of their own.
    static var standard: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "studio.meld.draft", isDirectory: true)
    }

    private let root: URL, folder: URL, thumbnails: URL
    private var file: URL { folder.appendingPathComponent("session.json") }
    private var previous: URL { folder.appendingPathComponent("previous.json") }
    private let queue = DispatchQueue(label: "Meld.session", qos: .utility)
    private var lock: Int32 = -1
    private struct Saved { let thumbnail: CGImage, stale: Artwork?, name: String }
    // Used on `queue` only, except while loading.
    private var saved: [UUID: Saved] = [:], written: Data?, tidied: Set<String>?
    private lazy var renderer = Renderer(memoryTarget: 256)
    /// Why this copy of Meld can't save, or nil.
    private(set) var unavailable: String?
    /// Tests stop or kill the process between the steps of a save.
    var step: (String) -> Void = { _ in }

    init(_ root: URL) {
        self.root = root; folder = root.appendingPathComponent("Session", isDirectory: true)
        thumbnails = folder.appendingPathComponent("Thumbnails", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
            // One copy of Meld owns the session. The system releases the lock when that copy ends, however it ends.
            lock = open(root.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if flock(lock, LOCK_EX | LOCK_NB) != 0 { unavailable = "Another copy of Meld is open, so this one isn’t saved." }
        } catch { unavailable = "Meld can’t save this session: \(error.localizedDescription)" }
    }
    deinit { release() }
    /// Lets another copy take over.
    func release() { queue.sync { if lock >= 0 { close(lock); lock = -1 } } }

    // MARK: Saving

    /// Saves in the background. `done` receives a problem, or nil, on the main thread.
    func save(_ contents: Contents, done: @escaping (String?) -> Void) {
        queue.async {
            var problem: String?
            do { try self.write(contents) }
            catch { problem = "Meld can’t save this session: \(error.localizedDescription)" }
            DispatchQueue.main.async { done(problem) }
        }
    }
    /// Blocks until earlier saves have finished, and returns whether the last one succeeded.
    @discardableResult func finish() -> Bool { queue.sync { upToDate } }
    private var upToDate = true

    private func write(_ contents: Contents) throws {
        // Start Fresh has already put an emptied session away.
        guard lock >= 0, unavailable == nil, !contents.trials.isEmpty else { return }
        upToDate = false
        let extra = contents.trials.filter { !contents.picks.contains($0.id) }.map(\.number).sorted(by: >)
        let oldest = extra.count > Self.unpickedLimit ? extra[Self.unpickedLimit - 1] : 0
        let kept = contents.trials.filter { contents.picks.contains($0.id) || $0.number >= oldest }
        var origins: [SourceOrigin] = [], names: [UUID: Saved] = [:]
        let pictures = try kept.map { trial -> Readable<Picture> in
            let thumbnail = try thumbnail(of: trial, stale: contents.stale.contains(trial.id))
            names[trial.id] = thumbnail
            return Readable(Picture(number: trial.number, group: trial.group, style: trial.generated, picked: contents.picks.contains(trial.id), thumbnail: thumbnail?.name,
                                    original: .init(trial.original, origins: &origins, identified: true),
                                    art: trial.adjusted ? .init(trial.art, origins: &origins, identified: true) : nil, refinement: trial.refinement))
        }
        saved = names
        step("thumbnails")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        // A broken number would otherwise stop every save; this way it costs one picture.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let data = try encoder.encode(File(nextNumber: contents.nextNumber, nextGroup: contents.nextGroup, sets: contents.sets, aspect: contents.aspect, folder: contents.folder,
                                           selection: contents.trials.first { $0.id == contents.selection }?.number,
                                           groups: contents.groups.filter { group in kept.contains { $0.group == group.id } },
                                           photos: origins.map { RecipeCard.Source($0, modified: $0.modified.timeIntervalSinceReferenceDate) }, pictures: pictures))
        if data != written {
            let new = file.appendingPathExtension("new")
            try data.write(to: new)
            step("new file")
            let handle = try FileHandle(forWritingTo: new)
            try handle.synchronize(); try handle.close()
            guard rename(new.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            written = data
        }
        step("replaced")
        tidy(Set(names.values.map(\.name)))
        upToDate = true
    }
    /// Writes a preview's thumbnail unless it is on disk already. Nil if there is none to save.
    private func thumbnail(of trial: Trial, stale: Bool) throws -> Saved? {
        let art = stale ? trial.art : nil
        if let known = saved[trial.id], known.thumbnail === trial.thumbnail, known.stale == art { return known }
        var image: CGImage? = trial.thumbnail
        // An open or just edited preview is ahead of its thumbnail.
        if stale { image = autoreleasepool { renderer.render(trial.art, longEdge: 480) } }
        let jpeg = NSMutableData()
        guard let image, let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let name = "\(UUID().uuidString).jpg"
        try (jpeg as Data).write(to: thumbnails.appendingPathComponent(name))
        step("thumbnail")
        return Saved(thumbnail: trial.thumbnail, stale: art, name: name)
    }
    /// Removes thumbnails that neither the saved nor the previous session uses.
    private func tidy(_ used: Set<String>) {
        guard used != tidied else { return }
        struct Names: Decodable { struct Item: Decodable { var thumbnail: String? }; var pictures: [Item] }
        var used = used; let wanted = used
        if let data = try? Data(contentsOf: previous) {
            guard let names = try? JSONDecoder().decode(Names.self, from: data) else { return } // Keep what a damaged file may need.
            used.formUnion(names.pictures.compactMap(\.thumbnail))
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: thumbnails.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: thumbnails.appendingPathComponent(name))
        }
        tidied = wanted
    }

    // MARK: Loading

    /// The saved session, or nil if there is none. `note` says what could not be read; the file is
    /// then copied aside first, so the next save can't destroy it.
    func load() -> (contents: Contents?, note: String?) {
        queue.sync {
            guard unavailable == nil, FileManager.default.fileExists(atPath: file.path) else { return (nil, nil) }
            var contents: Contents?, newer = false
            do { contents = try read() } catch { if case RecipeCard.Problem.newer = error { newer = true } }
            let lost = contents?.lost ?? 0
            guard contents == nil || lost > 0 else { return (contents, nil) }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let aside = root.appendingPathComponent("Set aside \(formatter.string(from: Date())) \(UUID().uuidString.prefix(4))", isDirectory: true)
            let what = lost > 0 ? "\(counted(lost, "picture")) of your last session can’t be read." : newer ? "Your last session was saved by a newer Meld, so this one starts empty." : "Your last session can’t be read, so Meld starts empty."
            do { try FileManager.default.copyItem(at: folder, to: aside) }
            catch {
                unavailable = "Meld can’t save this session: the last one could not be set aside."
                return (contents, what + " It is still in \(file.path), and Meld won’t save until it is moved.")
            }
            if contents == nil { try? FileManager.default.removeItem(at: file) }
            return (contents, what + " A copy of it is in \(aside.path).")
        }
    }
    private func read() throws -> Contents {
        struct Header: Decodable { var format: Int }
        let data = try Data(contentsOf: file), decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard try decoder.decode(Header.self, from: data).format <= Self.currentFormat else { throw RecipeCard.Problem.newer }
        let file = try decoder.decode(File.self, from: data)
        let photos = file.photos.map { photo -> SourceOrigin? in
            guard photo.usable, let modified = photo.modified else { return nil }
            return SourceOrigin(path: photo.path, bytes: photo.bytes, modified: Date(timeIntervalSinceReferenceDate: modified), nativeWidth: photo.width, nativeHeight: photo.height,
                                workingMaximum: photo.workingMaximum, development: photo.development)
        }
        let numbers = 1...1_000_000
        var contents = Contents()
        for group in file.groups where numbers.contains(group.id) && !contents.groups.contains(where: { $0.id == group.id }) { contents.groups.append(group) }
        for picture in file.pictures {
            let thumbnail = picture.value?.thumbnail.flatMap(image)
            guard let picture = picture.value, let trial = trial(picture, photos: photos, thumbnail: thumbnail), numbers.contains(picture.number),
                  contents.groups.contains(where: { $0.id == picture.group }) else { contents.lost += 1; continue }
            contents.trials.append(trial)
            if picture.picked { contents.picks.insert(trial.id) }
            if picture.number == file.selection { contents.selection = trial.id }
            if let thumbnail { saved[trial.id] = Saved(thumbnail: thumbnail, stale: nil, name: picture.thumbnail!) }
            else { contents.stale.insert(trial.id) }
        }
        contents.groups.removeAll { group in !contents.trials.contains { $0.group == group.id } }
        func next(_ value: Int, after used: [Int]) -> Int { max(numbers.contains(value) ? value : 1, (used.max() ?? 0) + 1) }
        contents.nextNumber = next(file.nextNumber, after: contents.trials.map(\.number)); contents.nextGroup = next(file.nextGroup, after: contents.groups.map(\.id))
        contents.sets = numbers.contains(file.sets) ? file.sets : 0
        contents.aspect = Artwork.aspects.contains(file.aspect) ? file.aspect : "Square"; contents.folder = file.folder
        return contents
    }
    /// A picture whose photographs wait to be read, or nil if its settings can't be used.
    private func trial(_ picture: Picture, photos: [SourceOrigin?], thumbnail: CGImage?) -> Trial? {
        let r = picture.refinement
        guard [picture.original, picture.art ?? picture.original].allSatisfy({ $0.usable && Artwork.aspects.contains($0.aspect) }),
              [r.distortion, r.pattern, r.colour].allSatisfy((0...2).contains) else { return nil }
        func artwork(_ art: RecipeCard.Art) -> Artwork? {
            try? art.artwork { placed, layer in
                // An image that never had a file can't be read again; its picture keeps its thumbnail.
                guard let index = placed.source else {
                    layer.waiting = SourceOrigin(path: layer.name, bytes: 0, modified: .distantPast, nativeWidth: 1, nativeHeight: 1, workingMaximum: 1, development: .image); return
                }
                guard photos.indices.contains(index), let photo = photos[index] else { throw RecipeCard.Problem.source(layer.name) }
                layer.waiting = photo; layer.sourcePath = photo.path
            }
        }
        /// Shown if the thumbnail is missing, until the photographs are read.
        func blank(_ art: Artwork) -> CGImage? {
            let (w, h) = Renderer.size(art, longEdge: 480), canvas = Renderer.canvas(w: w, h: h)
            canvas?.setFillColor(art.background.cg); canvas?.fill(CGRect(x: 0, y: 0, width: w, height: h))
            return canvas?.makeImage()
        }
        guard let original = artwork(picture.original), let art = picture.art.map(artwork) ?? original,
              let image = thumbnail ?? blank(art) else { return nil }
        var trial = Trial(number: picture.number, style: picture.style, art: original, thumbnail: image)
        trial.group = picture.group; trial.art = art; trial.refinement = r
        return trial
    }
    /// Reads the file now and decodes it when it is first drawn.
    private func image(_ name: String) -> CGImage? {
        guard !name.contains("/"), let data = try? Data(contentsOf: thumbnails.appendingPathComponent(name)),
              let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              max(image.width, image.height) <= 1000 else { return nil }
        return image
    }

    // MARK: Start Fresh

    /// Whether a session was put away by Start Fresh.
    var hasPrevious: Bool { unavailable == nil && FileManager.default.fileExists(atPath: previous.path) }
    /// Puts the saved session away as the previous one, replacing any earlier one.
    func putAway() -> Bool { swap(file, previous) }
    /// Makes the previous session the saved one again.
    func bringBack() -> Bool { swap(previous, file) }
    private func swap(_ from: URL, _ to: URL) -> Bool {
        queue.sync {
            guard lock >= 0, unavailable == nil, rename(from.path, to.path) == 0 else { return false }
            written = nil; tidied = nil
            return true
        }
    }
}
