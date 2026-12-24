import Foundation

/// Runs a performance: gets pictures ready ahead of time, listens, gives the cues at their moments and
/// keeps a record that can be played again. The window and the video both use it.
final class LivePlayer {
    enum Input {
        case none
        /// `clock` says where the file is playing. Without it the file runs with the show, and waits while
        /// the sound is off.
        case file(LiveSound.Track, clock: (() -> Double)?)
        case microphone(LiveSound.Microphone)
        /// What an earlier performance heard.
        case record([LiveHearing])
    }
    private(set) var show: LiveShow!
    private(set) var input = Input.none
    private var follower: LiveSound.Follower
    /// Everything heard so far, in sixtieths of a second from the start.
    private(set) var heard: [LiveHearing] = []
    /// How many of them a file without a clock has played.
    private var played = 0
    private var waiting: [LiveCueAt]
    private(set) var titles: [String] = []

    private let material: LiveMaterial, waits: Bool, earlier: [LiveStart]
    private let queue = DispatchQueue(label: "Meld.live", qos: .userInitiated)
    private let lock = NSCondition()
    private var pictures: [Int: (place: Int, picture: LivePicture)] = [:], asked = -1, place = 0, ended = false
    private var used: [LiveStart] = []
    /// Seconds between two rounds of attempts when there is nothing to show.
    private let patience: Double
    /// Something that nobody has been told yet, and whether something is wrong now.
    private var news: String?, troubled = false
    /// Why there is no picture at all. Only a video gives up.
    private(set) var problem: Error?
    private(set) var hopeless = false

    /// With `waits` the show stops for a picture that isn't ready, so that a video is always the same.
    /// `starts` are the pictures of an earlier performance and the moments they came, and `played` is its length.
    init(_ settings: LiveSettings, material: LiveMaterial, cues: [LiveCueAt] = [], starts: [LiveStart] = [], played: Double = 0, input: Input = .none, waits: Bool, patience: Double = 5) {
        self.material = material; self.waits = waits; self.input = input; self.patience = patience; earlier = starts
        waiting = cues.sorted { $0.at < $1.at }
        follower = LiveSound.Follower(slow: settings.slow)
        material.patient = waits
        show = LiveShow(settings, starts: starts.map(\.tick), ended: Int((played * Double(LiveShow.rate)).rounded(.down))) { [unowned self] in self.ready($0) }
        ask(0)
    }
    /// Stops looking for photographs.
    func end() { lock.lock(); ended = true; lock.broadcast(); lock.unlock() }

    private func ask(_ index: Int) {
        guard index > asked else { return }
        asked = index
        queue.async { [weak self] in self?.find(index) }
    }
    /// Gets picture `index` ready, however long it takes. What is on screen goes on meanwhile.
    private func find(_ index: Int) {
        var failures = 0, recorded = index < earlier.count ? earlier[index] : nil
        while true {
            lock.lock(); let over = ended || hopeless; lock.unlock()
            if over { return }
            let here = recorded?.place ?? place
            let result = Result { try autoreleasepool { try self.material.picture(here, using: recorded?.uses) } }
            place = here + 1
            lock.lock(); defer { lock.unlock() }
            if case .success(let picture) = result { pictures[index] = (here, picture); tell(material.lost); lock.broadcast(); return }
            guard case .failure(let error) = result else { return }
            // Without the photographs of an earlier performance, others take their place.
            if recorded != nil { recorded = nil; place = here; tell(error.localizedDescription); continue }
            failures += 1
            guard failures % max(1, material.choices) == 0 else { continue }
            problem = error; tell(error.localizedDescription)
            if waits { hopeless = true; lock.broadcast(); return }
            let next = Date().addingTimeInterval(patience)
            while !ended, lock.wait(until: next) {}
        }
    }
    /// A trouble is told once, however long it lasts.
    private func tell(_ text: String?) {
        guard let text else { troubled = false; return }
        if !troubled { news = text; complaints.append(text) }
        troubled = true
    }
    private(set) var complaints: [String] = []
    /// What went wrong since the last time this was asked.
    func takeNews() -> String? { lock.lock(); defer { news = nil; lock.unlock() }; return news }

    private func ready(_ index: Int) -> LivePicture? {
        ask(index)
        lock.lock()
        while waits, pictures[index] == nil, !hopeless, !ended { lock.wait() }
        let found = pictures.removeValue(forKey: index)
        lock.unlock()
        guard let found else { return nil }
        titles.append(found.picture.title); used.append(LiveStart(tick: 0, place: found.place, uses: found.picture.uses)); ask(index + 1)
        return found.picture
    }
    /// The pictures so far and when they really started, so that a slow drive doesn't matter when this is
    /// played again.
    var starts: [LiveStart] { zip(used, show.starts).map { LiveStart(tick: $1, place: $0.place, uses: $0.uses) } }

    var listening: Bool { if case .none = input { return false }; return !muted }
    private(set) var muted = false
    var hasFile: Bool { if case .file = input { return true }; return false }
    var playsRecord: Bool { if case .record = input { return true }; return false }
    /// Changes what Live listens to. The picture follows within about two seconds.
    func listen(to new: Input) {
        if case .file(let track, _) = input {
            // The same track again, for example with a clock now, is still being measured.
            if case .file(let next, _) = new, next === track {} else { track.cancel() }
        }
        if case .microphone(let microphone) = input { microphone.stop() }
        input = new; muted = false; played = 0
    }
    func press(_ cue: LiveCue) {
        if cue == .sound { muted.toggle() }
        show.press(cue)
    }
    /// The performance starts without its sound, which comes with a cue.
    func startMuted() { muted = true }

    /// Moves the show on to a step.
    func advance(to tick: Int) {
        while show.tick < tick {
            while let cue = waiting.first, Int((cue.at * Double(LiveShow.rate)).rounded()) <= show.tick { waiting.removeFirst(); press(cue.cue) }
            if show.tick % (LiveShow.rate / LiveSound.rate) == 0 { listen() }
            show.step()
        }
    }
    private func listen() {
        var hearing: LiveHearing?
        if !muted {
            switch input {
            case .none: break
            case .file(let track, let clock): hearing = track.hearing(at: clock.map { $0() } ?? Double(played) / Double(LiveSound.rate)); played += 1
            case .microphone(let microphone): hearing = microphone.hearing()
            case .record(let record): hearing = heard.count < record.count && record[heard.count] != .none ? record[heard.count] : nil
            }
        }
        heard.append(hearing ?? .none)
        show.sound = follower.hear(hearing)
    }
}

/// One picture of a performance: the step at which it started, its place in the material and the numbers
/// of the photographs or the recipe that it used.
struct LiveStart: Codable, Equatable { var tick: Int, place: Int, uses: [Int] }

/// A performance in a file: what it was made from, its settings and everything that was done. With the
/// same photographs it plays again as it was, in a window or as a video of any size.
struct LivePerformance: Codable {
    /// 2 has the starts of the pictures and the parts of the music. Files of 1 still open.
    static let currentFormat = 2
    struct Photograph: Codable { var path: String, bytes: Int64 }
    struct Sound: Codable {
        /// The sound file that was played, and when it began in seconds from the start.
        var file: String?, at: Double?
        /// What Live heard: 60 measurements a second, compressed. The sound itself isn't in it. A video has
        /// none, because there the file is heard from the start.
        var heard: Data?
        /// Whether Live listened from the start.
        var fromStart = true
        /// Every stretch of music that was played in the window, also after a pause or a change of file.
        var parts: [Part]?
    }
    /// `file` was played from second `at` of the performance until `until`, starting at its own second `from`.
    struct Part: Codable, Equatable { var file: String, at: Double, from = 0.0, until: Double? = nil }
    var format = currentFormat
    var app = RecipeCard.currentApp
    var made = Date()
    var seconds: Double
    var settings: LiveSettings
    /// Width and height that the performance had.
    var shape: [Int]
    var folder: String?
    var photographs: [Photograph]?
    var recipes: [RecipeCard]?
    var sound: Sound?
    var cues: [LiveCueAt] = []
    /// When every picture started, and with what. Later ones follow from the seed.
    var starts: [LiveStart]?

    static func photographs(_ urls: [URL]) -> [Photograph] { urls.map { Photograph(path: $0.path, bytes: SourceOrigin.Stamp($0)?.bytes ?? 0) } }
    func data() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
    init(seconds: Double, settings: LiveSettings, shape: [Int]) { self.seconds = seconds; self.settings = settings; self.shape = shape }
    init(contentsOf url: URL) throws {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        struct Header: Decodable { let format: Int }
        let data = try Data(contentsOf: url)
        guard let header = try? decoder.decode(Header.self, from: data) else { throw LiveProblem.missing("\(url.lastPathComponent) isn’t a Meld performance.") }
        guard header.format <= Self.currentFormat else { throw LiveProblem.missing("This performance was made by a newer Meld.") }
        do { self = try decoder.decode(Self.self, from: data) } catch { throw LiveProblem.missing("\(url.lastPathComponent) isn’t a Meld performance.") }
        let ordered = zip(starts ?? [], (starts ?? []).dropFirst()).allSatisfy { $0.tick < $1.tick }
        let begun = (starts ?? []).allSatisfy { $0.tick >= 0 && (0..<1_000_000).contains($0.place) && !$0.uses.isEmpty }
        let heard = (sound?.parts ?? []).allSatisfy { $0.at >= 0 && $0.from >= 0 && $0.at.isFinite && $0.from.isFinite && ($0.until ?? .infinity) > $0.at }
        guard ordered, begun, heard, LiveSettings.changes.contains(settings.change), (0...1).contains(settings.wild), (photographs?.isEmpty == false) != (recipes?.isEmpty == false),
              recipes?.allSatisfy(\.usable) != false, cues.allSatisfy({ $0.at >= 0 && $0.at < 1_000_000 }) else {
            throw LiveProblem.missing("This performance has settings that Meld can’t use.")
        }
        guard film != nil else {
            throw LiveProblem.missing("This performance has the size \(shape.map(String.init).joined(separator: " × ")), which Meld can’t use. A size has two numbers from 128 to 8192.")
        }
    }
    /// The size for a video, which needs even numbers.
    var film: LiveFilm.Shape? {
        guard shape.count == 2, shape.allSatisfy({ (1...16_384).contains($0) }) else { return nil }
        return LiveFilm.Shape("\(shape[0] / 2 * 2)x\(shape[1] / 2 * 2)")
    }
    /// The first photograph that isn't there any more or has another size, and why.
    var missing: String? {
        // Photographs that it never showed, or that were already gone, don't matter.
        let shown = starts.map { Set($0.flatMap(\.uses)) }
        for (i, photograph) in (photographs ?? []).enumerated() where photograph.bytes > 0 && shown?.contains(i) != false {
            guard let stamp = SourceOrigin.Stamp(URL(fileURLWithPath: photograph.path)) else { return "\(photograph.path) can’t be found." }
            if stamp.bytes != photograph.bytes { return "\(photograph.path) has changed since this performance." }
        }
        return nil
    }

    static func pack(_ heard: [LiveHearing]) -> Data? {
        let bytes = Data(heard.flatMap { [$0.bytes.0, $0.bytes.1, $0.bytes.2, $0.bytes.3] })
        return try? (bytes as NSData).compressed(using: .zlib) as Data
    }
    static func unpack(_ data: Data) -> [LiveHearing]? {
        guard let bytes = try? (data as NSData).decompressed(using: .zlib) as Data, bytes.count % 4 == 0 else { return nil }
        let b = [UInt8](bytes)
        return stride(from: 0, to: b.count, by: 4).map { LiveHearing((b[$0], b[$0 + 1], b[$0 + 2], b[$0 + 3])) }
    }
}
