import CoreGraphics
import Foundation

/// Keeps the photographs that are on screen or come next, and lets the others go, so an hour takes no
/// more memory than a minute.
private final class LiveShelf<Key: Hashable, Value> {
    private var values: [Key: Value] = [:], order: [Key] = []
    private let most: Int
    init(_ most: Int) { self.most = most }
    func value(_ key: Key, _ make: () throws -> Value?) rethrows -> Value? {
        order.removeAll { $0 == key }
        guard let value = try values[key] ?? make() else { return nil }
        values[key] = value; order.append(key)
        while order.count > most { values[order.removeFirst()] = nil }
        return value
    }
    func holds(_ key: Key) -> Bool { values[key] != nil }
}

enum LiveProblem: LocalizedError {
    case nothing(String), missing(String)
    var errorDescription: String? {
        switch self {
        case .nothing(let folder): return "None of the photographs in \(folder) could be opened. macOS may not support them, so try JPEG or TIFF copies."
        case .missing(let why): return why
        }
    }
}

/// A quick look at a small still, to tell a flat or muddled picture from one with a composition.
enum LiveEye {
    /// Higher is better: a wide range of values, large shapes that differ from each other, some colour,
    /// no fine noise from edge to edge, and no large empty fields.
    static func score(_ image: CGImage) -> Double {
        let side = 48, row = side * 4
        var bytes = [UInt8](repeating: 0, count: row * side)
        guard let context = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        context.interpolationQuality = .medium; context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var values = [Double](), colour = 0.0
        for i in 0..<side * side {
            let r = Double(bytes[i * 4]) / 255, g = Double(bytes[i * 4 + 1]) / 255, b = Double(bytes[i * 4 + 2]) / 255
            values.append(0.299 * r + 0.587 * g + 0.114 * b); colour += max(r, g, b) - min(r, g, b)
        }
        colour /= Double(values.count)
        let sorted = values.sorted(), range = sorted[values.count * 95 / 100] - sorted[values.count * 5 / 100], middle = sorted[values.count / 2]
        /// How much squares of `size` differ from each other.
        func spread(_ size: Int) -> Double {
            var means = [Double]()
            for y in stride(from: 0, to: side, by: size) { for x in stride(from: 0, to: side, by: size) {
                var sum = 0.0
                for j in y..<y + size { for i in x..<x + size { sum += values[j * side + i] } }
                means.append(sum / Double(size * size))
            } }
            let mean = means.reduce(0, +) / Double(means.count)
            return (means.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(means.count)).squareRoot()
        }
        let shapes = spread(8), all = spread(1)
        /// The share of squares with next to nothing in them.
        var empty = 0.0
        for y in stride(from: 0, to: side, by: 6) { for x in stride(from: 0, to: side, by: 6) {
            var low = 1.0, high = 0.0
            for j in y..<y + 6 { for i in x..<x + 6 { low = min(low, values[j * side + i]); high = max(high, values[j * side + i]) } }
            empty += min(1, max(0, (0.10 - (high - low)) / 0.06)) / 64
        } }
        return min(range, 0.7) + 2.2 * min(shapes, 0.2) + 0.9 * (shapes / max(all, 0.02)) + 1.8 * min(colour, 0.35) - 0.8 * max(0, 0.22 - middle) - 0.8 * max(0, middle - 0.8) - 1.6 * max(0, empty - 0.12)
    }
}

/// Endless pictures from a folder. Each one is an ordinary Meld recipe. It uses one photograph more
/// than the last one did and leaves one out, so a photograph comes, stays for three pictures and goes.
///
/// The seed alone decides the order. A photograph that can't be read is passed over, stays in the
/// order, and is tried again when its turn comes, so a drive that returns is simply used again.
final class LiveFolder: LiveMaterial {
    let photographs: [URL]
    let choices = 1
    var patient = true
    private let seed: UInt64, ratio: Double, name: String, renderer: LiveRenderer
    private let loader = MaterialLoader(), stills = Renderer()
    private static let tries = 6
    private typealias Loaded = (material: PreparedMaterial, photograph: LivePhotograph)
    private let shelf = LiveShelf<Int, Loaded>(6)
    /// The photographs in playing order, by number, as far as it was needed, and the styles.
    private var order: [Int] = [], lap: UInt64 = 0, styles: [CompositionStyle] = [], round: UInt64 = 0
    /// What couldn't be read when it was tried last. A file that is there but can't be opened isn't opened
    /// again until it changes.
    private var gone: Set<Int> = [], broken: [Int: SourceOrigin.Stamp] = [:]

    init(_ photographs: [URL], name: String, seed: UInt64, ratio: Double, renderer: LiveRenderer) {
        self.photographs = photographs; self.name = name; self.seed = seed; self.ratio = ratio; self.renderer = renderer
    }
    private func load(_ i: Int) -> Loaded? {
        shelf.value(i) { autoreleasepool {
            let url = photographs[i]
            guard let stamp = SourceOrigin.Stamp(url) else { gone.insert(i); return nil }
            gone.remove(i)
            guard broken[i] != stamp else { return nil }
            guard let loaded = loader.load(url, maximum: 2400), let image = loaded.layer.image, let photograph = renderer.photograph(image.pixels) else {
                // It may have gone while it was read.
                if SourceOrigin.Stamp(url) == stamp { broken[i] = stamp } else { gone.insert(i) }
                return nil
            }
            broken[i] = nil
            // The recipe only needs a small copy, for its colours and values.
            var layer = loaded.layer
            layer.image = SourceImage(image.previewPixels, origin: image.origin)
            return (PreparedMaterial(layer), photograph)
        } }
    }
    private func turn(_ place: Int) -> Int {
        while order.count <= place {
            var random = RecipeRandom(seed: seed &+ lap &* 0x5851_f42d_4c95_7f2d), coming = Array(photographs.indices).shuffled(using: &random)
            lap += 1
            // A new round doesn't start with what is still on screen.
            if coming.count > 3, let last = order.last, let i = coming.prefix(2).firstIndex(of: last) { coming.swapAt(i, coming.count - 1) }
            order += coming
        }
        return order[place]
    }
    /// The next three that can be read, from `place` on. A drive that doesn't answer holds nobody up:
    /// after three seconds the photographs at hand have to do.
    private func readable(from place: Int) -> [Int] {
        var found: [Int] = []
        let start = Date()
        for step in 0..<photographs.count + 3 {
            let i = turn(place + step), late = !patient && Date().timeIntervalSince(start) > 3
            if !found.contains(i), !late || shelf.holds(i), load(i) != nil { found.append(i) }
            if found.count == 3 { break }
        }
        return found
    }
    /// The styles in bags of sixteen. Blocks come once in a bag. Tiles don't come at all, because a
    /// mirrored grid over a whole wall is a kaleidoscope. A vortex likes to dissolve into a flow.
    static func bag(seed: UInt64, after last: CompositionStyle?) -> [CompositionStyle] {
        var random = RecipeRandom(seed: seed ^ 0x3c6e_f372_fe94_f82b), left: [CompositionStyle] = [.flow, .flow, .flow, .flow, .vortex, .vortex, .vortex, .detail, .detail, .detail, .slits, .slits, .halftone, .halftone, .mosaic, .blocks]
        var bag: [CompositionStyle] = [], last = last
        while !left.isEmpty {
            let others = left.indices.filter { left[$0] != last }, from = others.isEmpty ? Array(left.indices) : others
            var i = random.pick(from)
            if last == .vortex, random.value(0...1) < 0.5, let flow = from.first(where: { left[$0] == .flow }) { i = flow }
            last = left.remove(at: i); bag.append(last!)
        }
        return bag
    }
    private func style(_ place: Int) -> CompositionStyle {
        while styles.count <= place { styles += Self.bag(seed: seed &+ round &* 0x9e37_79b9_7f4a_7c15, after: styles.last); round += 1 }
        return styles[place]
    }

    func picture(_ place: Int, using: [Int]?) throws -> LivePicture {
        let numbers = (using ?? readable(from: place)).sorted()
        guard numbers.allSatisfy(photographs.indices.contains) else { throw LiveProblem.missing("This performance doesn’t fit its photographs.") }
        let used = numbers.compactMap { load($0) }
        if let using, used.count < using.count { throw LiveProblem.missing(lost ?? "A photograph of this performance can’t be read.") }
        guard !used.isEmpty else {
            throw gone.isEmpty ? LiveProblem.nothing(name) : LiveProblem.missing("The photographs in \(name) can’t be found. Live goes on as soon as they are back.")
        }
        let style = style(place), plan = TrialGenerator.plans(count: 48, seed: seed &+ UInt64(place / 48))[place % 48]
        let aspect = ratio > 1.15 ? "Landscape" : ratio < 0.87 ? "Portrait" : "Square"
        // The best of a few: a folder has nobody to pass over the flat ones. A picture under blocks has to
        // be good without them, because Live shows it around them.
        var random = RecipeRandom(seed: seed &* 131 &+ UInt64(place)), tries = (0..<Self.tries).map { TrialGenerator.compose(used.map(\.material), style: style, aspect: aspect, seed: seed &* 31 &+ UInt64(place * Self.tries + $0) &* 0x2545_f491_4f6c_dd1d, plan: plan) }
        let mirrors = random.value(0...1) < 0.3
        for i in tries.indices where !mirrors { tries[i].effects.symmetry = .none }
        let scores = tries.map { art in autoreleasepool { () -> Double in
            var plain = art; plain.warp.pixel = 0
            return stills.render(plain, longEdge: 160).map(LiveEye.score) ?? 0
        } }
        var art = tries[scores.indices.max { scores[$0] < scores[$1] }!]
        var photographs: [UUID: LivePhotograph] = [:]
        for i in art.layers.indices {
            Coverage.fill(&art.layers[i], canvas: ratio)
            if let image = art.layers[i].image { photographs[art.layers[i].id] = used.first { $0.material.layer.image === image }?.photograph }
            art.layers[i].image = nil
        }
        return LivePicture(art: art, title: style.rawValue, photographs: photographs, palettes: used.map(\.material.colours), uses: numbers)
    }
    var lost: String? {
        let names = (gone.union(broken.keys)).sorted().map { photographs[$0].lastPathComponent }
        guard let first = names.first else { return nil }
        return names.count == 1 ? "\(first) can’t be read. Live goes on without it." : "\(names.count) photographs can’t be read, such as \(first). Live goes on without them."
    }
}

/// Pictures that already exist: a session's picks or recipe files. The first round shows them as they
/// are. In every later round each one returns as a relative of itself. One whose photographs are gone is
/// tried again in the next round. Until then a relative of one of the last pictures takes its place.
final class LivePictures: LiveMaterial {
    struct Entry { let title: String, read: () throws -> Artwork }
    let entries: [Entry]
    var choices: Int { entries.count }
    var patient = true
    private let seed: UInt64, ratio: Double, renderer: LiveRenderer
    private let shelf = LiveShelf<String, LivePhotograph>(8)
    private var problems: [Int: String] = [:]
    /// The last two, with small photographs for the recipe and the ones on the graphics card.
    private var recent: [(entry: Int, art: Artwork, photographs: [UUID: LivePhotograph])] = []

    init(_ entries: [Entry], seed: UInt64, ratio: Double, renderer: LiveRenderer) {
        self.entries = entries; self.seed = seed; self.ratio = ratio; self.renderer = renderer
    }
    func picture(_ place: Int, using: [Int]?) throws -> LivePicture {
        let own = place % entries.count, wanted = using?.first ?? own
        guard entries.indices.contains(wanted) else { throw LiveProblem.missing("This performance doesn’t fit its recipes.") }
        var number = wanted, art: Artwork, known: [UUID: LivePhotograph]?
        do { art = try entries[wanted].read(); problems[wanted] = nil }
        catch {
            problems[wanted] = error.localizedDescription
            guard using == nil, let stand = recent.first(where: { $0.entry != wanted }) ?? recent.first else { throw error }
            number = stand.entry; art = stand.art; known = stand.photographs
        }
        let original = art, images = art.layers.filter { $0.material == .image && $0.image != nil }
        var textures: [String: LivePhotograph] = [:]
        func key(_ image: SourceImage) -> String { image.origin.map { "\($0.path) \($0.modified.timeIntervalSinceReferenceDate) \($0.workingMaximum)" } ?? "\(ObjectIdentifier(image))" }
        for layer in images {
            guard let image = layer.image else { continue }
            textures[key(image)] = known?[layer.id] ?? shelf.value(key(image)) { renderer.photograph(image.pixels) }
        }
        let materials = images.map(PreparedMaterial.init)
        if place >= entries.count || number != own { art = TrialGenerator.vary(art, materials: materials, seed: seed &+ UInt64(place) &* 0x2545_f491_4f6c_dd1d, amount: 1.2) }
        var photographs: [UUID: LivePhotograph] = [:]
        for i in art.layers.indices {
            Coverage.fill(&art.layers[i], canvas: ratio)
            if let image = art.layers[i].image { photographs[art.layers[i].id] = textures[key(image)] }
            art.layers[i].image = nil
        }
        if known == nil {
            var small = original, held: [UUID: LivePhotograph] = [:]
            for i in small.layers.indices { if let image = small.layers[i].image { held[small.layers[i].id] = textures[key(image)]; small.layers[i].image = SourceImage(image.previewPixels, origin: image.origin) } }
            recent.removeAll { $0.entry == number }; recent.insert((number, small, held), at: 0)
            if recent.count > 2 { recent.removeLast() }
        }
        return LivePicture(art: art, title: entries[number].title, photographs: photographs, palettes: materials.map(\.colours), uses: [number])
    }
    var lost: String? { problems.min { $0.key < $1.key }?.value }
}
