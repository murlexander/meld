import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The last session on disk, saved without being asked and read back at the next launch.
///
/// `Session/session.json` lists the pictures in recipe card coding, and `Session/Thumbnails`
/// holds a JPEG of each. New thumbnails are written first and `session.json` is then replaced in
/// one step, so an interrupted save leaves the session before it. `previous.json` is the session
/// before the last Start Fresh. What neither file can hold goes to a `Set aside` folder, which
/// Meld never deletes. No photographs are stored, only their paths, sizes and dates.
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
        /// A row or a photograph in the file was damaged, but no picture is lost.
        var repaired = false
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
        var groups: [Readable<TrialGroup>], photos: [Readable<RecipeCard.Source>], pictures: [Readable<Picture>]
    }
    /// What deciding about thumbnails and Start Fresh needs, whatever the format.
    private struct Names: Decodable {
        struct Item: Decodable {
            var thumbnail: String?, picked: Bool?, art: Presence?
            var isWork: Bool { picked != false || art != nil }
        }
        /// Says that a value is there, whatever it holds.
        struct Presence: Decodable { init(from decoder: Decoder) {} }
        var pictures: [Item]
        init?(_ file: URL) {
            guard let data = try? Data(contentsOf: file), let names = try? JSONDecoder().decode(Names.self, from: data) else { return nil }
            self = names
        }
    }
    /// The session is saved, but some thumbnails are not.
    private struct ThumbnailFailure: Error { let reason: Error }
    /// One damaged picture, row or photograph doesn't make the others unreadable.
    private struct Readable<T: Codable>: Codable {
        let value: T?
        init(_ value: T) { self.value = value }
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
        func encode(to encoder: Encoder) throws { try value?.encode(to: encoder) }
    }
    static let currentFormat = 1
    /// Every pick and every adjusted preview is saved, and this many of the newest others, which
    /// bounds the size on disk.
    static let otherLimit = 200
    /// The user's own session. Tests, benchmarks and snapshots must use a folder of their own.
    static var standard: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "studio.meld.draft", isDirectory: true)
    }

    private let root: URL, folder: URL, thumbnails: URL
    private var file: URL { folder.appendingPathComponent("session.json") }
    private var previous: URL { folder.appendingPathComponent("previous.json") }
    private var unfinished: URL { root.appendingPathComponent("Set aside.new", isDirectory: true) }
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
    /// Tests fill the disk here.
    var put: (Data, URL) throws -> Void = { try $0.write(to: $1) }

    init(_ root: URL) {
        self.root = root; folder = root.appendingPathComponent("Session", isDirectory: true)
        thumbnails = folder.appendingPathComponent("Thumbnails", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
            try takeLock()
        } catch { unavailable = "Meld can’t save this session: \(error.localizedDescription)" }
    }
    /// One copy of Meld owns the session. The system releases the lock when that copy ends, however it ends.
    private func takeLock() throws {
        let new = open(root.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard new >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if lock >= 0 { close(lock) }
        lock = new
        if flock(lock, LOCK_EX | LOCK_NB) != 0 { unavailable = "Another copy of Meld is open, so this one isn’t saved." }
    }
    // The last reference may be a save that just ended on `queue`, which can't wait for itself.
    deinit { if lock >= 0 { close(lock) } }
    /// Lets another copy take over.
    func release() { queue.sync { if lock >= 0 { close(lock); lock = -1 } } }

    // MARK: Saving

    /// Saves in the background. `done` receives a problem, or nil, on the main thread.
    func save(_ contents: Contents, done: @escaping (String?) -> Void) {
        queue.async {
            var problem: String?
            do { try self.write(contents) }
            catch let failure as ThumbnailFailure { problem = "Meld can’t save every thumbnail of this session: \(failure.reason.localizedDescription)" }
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
        // The folder may have been deleted while Meld runs, and the lock with it.
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        var held = stat(), present = stat()
        if fstat(lock, &held) != 0 || stat(root.appendingPathComponent("lock").path, &present) != 0 || held.st_ino != present.st_ino {
            try takeLock()
            if unavailable != nil { return }
        }
        let work = Set(contents.trials.filter { contents.picks.contains($0.id) || $0.adjusted }.map(\.id))
        let extra = contents.trials.filter { !work.contains($0.id) }.map(\.number).sorted(by: >)
        let oldest = extra.count > Self.otherLimit ? extra[Self.otherLimit - 1] : 0
        let kept = contents.trials.filter { work.contains($0.id) || $0.number >= oldest }
        let before = Set(saved.values.map(\.name))
        var names: [UUID: Saved] = [:], failure: Error?
        for trial in kept {
            do { names[trial.id] = try thumbnail(of: trial, stale: contents.stale.contains(trial.id)) } catch { failure = failure ?? error }
        }
        saved = names // Also if the rest fails, so that trying again doesn't write them twice.
        step("thumbnails")
        do { try replace(with: encode(contents, kept, names)) }
        catch {
            // The settings matter more than new thumbnails, which may have taken the last space.
            let new = names.filter { !before.contains($0.value.name) }
            guard !new.isEmpty else { throw error }
            for (id, thumbnail) in new { try? FileManager.default.removeItem(at: thumbnails.appendingPathComponent(thumbnail.name)); names[id] = nil }
            saved = names; failure = error
            try replace(with: encode(contents, kept, names))
        }
        step("replaced")
        tidy(Set(names.values.map(\.name)))
        upToDate = true
        if let failure { throw ThumbnailFailure(reason: failure) }
    }
    private func encode(_ contents: Contents, _ kept: [Trial], _ names: [UUID: Saved]) throws -> Data {
        var origins: [SourceOrigin] = []
        let pictures = kept.map { trial in
            Readable(Picture(number: trial.number, group: trial.group, style: trial.generated, picked: contents.picks.contains(trial.id), thumbnail: names[trial.id]?.name,
                             original: .init(trial.original, origins: &origins, identified: true),
                             art: trial.adjusted ? .init(trial.art, origins: &origins, identified: true) : nil, refinement: trial.refinement))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        // A broken number would otherwise stop every save; this way it costs one picture.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(File(nextNumber: contents.nextNumber, nextGroup: contents.nextGroup, sets: contents.sets, aspect: contents.aspect, folder: contents.folder,
                                       selection: contents.trials.first { $0.id == contents.selection }?.number,
                                       groups: contents.groups.filter { group in kept.contains { $0.group == group.id } }.map { Readable($0) },
                                       photos: origins.map { Readable(RecipeCard.Source($0, modified: $0.modified.timeIntervalSinceReferenceDate)) }, pictures: pictures))
    }
    /// Replaces `session.json` in one step, unless it already says the same.
    private func replace(with data: Data) throws {
        guard data != written || !isSaved else { return }
        let new = file.appendingPathExtension("new")
        do {
            try put(data, new)
            step("new file")
            let handle = try FileHandle(forWritingTo: new)
            try handle.synchronize(); try handle.close()
            guard rename(new.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch { try? FileManager.default.removeItem(at: new); throw error }
        written = data
    }
    /// Whether a saved session is on disk.
    var isSaved: Bool { FileManager.default.fileExists(atPath: file.path) }
    /// Writes a preview's thumbnail unless it is on disk already. Nil if there is none to save.
    private func thumbnail(of trial: Trial, stale: Bool) throws -> Saved? {
        let art = stale ? trial.art : nil
        if let known = saved[trial.id], known.thumbnail === trial.thumbnail, known.stale == art,
           FileManager.default.fileExists(atPath: thumbnails.appendingPathComponent(known.name).path) { return known }
        var image: CGImage? = trial.thumbnail
        // An open or just edited preview is ahead of its thumbnail.
        if stale { image = autoreleasepool { renderer.render(trial.art, longEdge: 480) } }
        let jpeg = NSMutableData()
        guard let image, let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let name = "\(UUID().uuidString).jpg", url = thumbnails.appendingPathComponent(name)
        do { try put(jpeg as Data, url) } catch { try? FileManager.default.removeItem(at: url); throw error }
        step("thumbnail")
        return Saved(thumbnail: trial.thumbnail, stale: art, name: name)
    }
    /// Removes thumbnails that neither the saved nor the previous session uses.
    private func tidy(_ used: Set<String>) {
        guard used != tidied else { return }
        var used = used; let wanted = used
        try? FileManager.default.removeItem(at: unfinished)
        if FileManager.default.fileExists(atPath: previous.path) {
            guard let names = Names(previous) else { return } // Keep what a damaged file may need.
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
            guard contents == nil || lost > 0 || contents!.repaired else { return (contents, nil) }
            let what = lost > 0 ? "\(counted(lost, "picture")) of your last session can’t be read."
                : contents != nil ? "Part of your last session can’t be read. Every picture is here, but some may not open." : newer ? "Your last session was saved by a newer Meld, so this one starts empty." : "Your last session can’t be read, so Meld starts empty."
            let aside: URL
            do { aside = try setAside { try FileManager.default.copyItem(at: folder, to: $0) } }
            catch {
                unavailable = "Meld can’t save this session: the last one could not be set aside."
                return (contents, what + " It is still in \(file.path), and Meld won’t save until it is moved.")
            }
            if contents == nil { try? FileManager.default.removeItem(at: file) }
            return (contents, what + " A copy of it is in \(aside.path).")
        }
    }
    /// Fills a new `Set aside` folder, which appears only when it is complete.
    private func setAside(_ fill: (URL) throws -> Void) throws -> URL {
        try? FileManager.default.removeItem(at: unfinished)
        do {
            try fill(unfinished)
            step("copied")
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let aside = root.appendingPathComponent("Set aside \(formatter.string(from: Date())) \(UUID().uuidString.prefix(4))", isDirectory: true)
            try FileManager.default.moveItem(at: unfinished, to: aside)
            step("set aside")
            return aside
        } catch { try? FileManager.default.removeItem(at: unfinished); throw error }
    }
    private func read() throws -> Contents {
        struct Header: Decodable { var format: Int }
        let data = try Data(contentsOf: file), decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard try decoder.decode(Header.self, from: data).format <= Self.currentFormat else { throw RecipeCard.Problem.newer }
        let file = try decoder.decode(File.self, from: data)
        let photos = file.photos.map { photo -> SourceOrigin? in
            guard let photo = photo.value, photo.usable, let modified = photo.modified else { return nil }
            return SourceOrigin(path: photo.path, bytes: photo.bytes, modified: Date(timeIntervalSinceReferenceDate: modified), nativeWidth: photo.width, nativeHeight: photo.height,
                                workingMaximum: photo.workingMaximum, development: photo.development)
        }
        let numbers = 1...1_000_000
        var contents = Contents()
        contents.repaired = photos.contains { $0 == nil } || file.groups.contains { $0.value == nil }
        for group in file.groups.compactMap(\.value) where numbers.contains(group.id) && !contents.groups.contains(where: { $0.id == group.id }) { contents.groups.append(group) }
        for picture in file.pictures {
            let thumbnail = picture.value?.thumbnail.flatMap(image)
            guard let picture = picture.value, let trial = trial(picture, photos: photos, thumbnail: thumbnail), numbers.contains(picture.number), numbers.contains(picture.group) else { contents.lost += 1; continue }
            if !contents.groups.contains(where: { $0.id == picture.group }) {
                contents.groups.append(TrialGroup(id: picture.group, title: "Restored Previews")); contents.repaired = true
            }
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
                // An image that never had a file, or whose record is damaged, can't be read again; its picture keeps its thumbnail.
                if let index = placed.source, !photos.indices.contains(index) { throw RecipeCard.Problem.source(layer.name) }
                guard let index = placed.source, let photo = photos[index] else {
                    layer.waiting = SourceOrigin(path: layer.name, bytes: 0, modified: .distantPast, nativeWidth: 1, nativeHeight: 1, workingMaximum: 1, development: .image); return
                }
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
    /// Puts the saved session away as the previous one. An earlier previous session with picks
    /// or adjusted previews is set aside first, with its thumbnails.
    func putAway() -> Bool {
        queue.sync {
            guard lock >= 0, unavailable == nil else { return false }
            if FileManager.default.fileExists(atPath: previous.path) {
                let names = Names(previous)
                do { if names?.pictures.contains(where: \.isWork) ?? true { _ = try setAside { try copyPrevious(names, to: $0) } } } catch { return false }
            }
            guard rename(file.path, previous.path) == 0 else { return false }
            step("put away")
            written = nil; tidied = nil
            return true
        }
    }
    private func copyPrevious(_ names: Names?, to aside: URL) throws {
        let manager = FileManager.default
        guard let names else { return try manager.copyItem(at: folder, to: aside) } // Keep what a damaged file may need.
        let pictures = aside.appendingPathComponent("Thumbnails", isDirectory: true)
        try manager.createDirectory(at: pictures, withIntermediateDirectories: true)
        for name in Set(names.pictures.compactMap(\.thumbnail)) where !name.contains("/") && manager.fileExists(atPath: thumbnails.appendingPathComponent(name).path) {
            try manager.copyItem(at: thumbnails.appendingPathComponent(name), to: pictures.appendingPathComponent(name))
        }
        try manager.copyItem(at: previous, to: aside.appendingPathComponent("session.json"))
    }
    /// Makes the previous session the saved one, and the saved one, if there is one, the previous.
    /// The two files trade places in a single step, so neither is ever missing.
    func bringBack() -> Bool {
        queue.sync {
            guard lock >= 0, unavailable == nil else { return false }
            step("before swap")
            guard renamex_np(previous.path, file.path, isSaved ? UInt32(RENAME_SWAP) : 0) == 0 else { return false }
            step("swapped")
            written = nil; tidied = nil
            return true
        }
    }
}
