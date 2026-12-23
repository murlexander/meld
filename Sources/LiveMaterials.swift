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
    /// and no fine noise from edge to edge.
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
        return min(range, 0.7) + 2.2 * min(shapes, 0.2) + 0.9 * (shapes / max(all, 0.02)) + 1.8 * min(colour, 0.35) - 0.8 * max(0, 0.22 - middle) - 0.8 * max(0, middle - 0.8)
    }
}

/// Endless pictures from a folder. Each one is an ordinary Meld recipe. It uses one photograph more
/// than the last one did and leaves one out, so a photograph comes, stays for three pictures and goes.
final class LiveFolder: LiveMaterial {
    let photographs: [URL]
    /// Photographs that couldn't be opened, in the order they were tried.
    private(set) var unreadable: [URL] = []
    private let seed: UInt64, ratio: Double, name: String, renderer: LiveRenderer
    private let loader = MaterialLoader(), stills = Renderer()
    private static let tries = 6
    private let shelf = LiveShelf<URL, (material: PreparedMaterial, photograph: LivePhotograph)>(6)
    /// The usable photographs in playing order, as far as they are known.
    private var order: [URL] = [], coming: [URL] = [], lap: UInt64 = 0

    init(_ photographs: [URL], name: String, seed: UInt64, ratio: Double, renderer: LiveRenderer) {
        self.photographs = photographs; self.name = name; self.seed = seed; self.ratio = ratio; self.renderer = renderer
    }
    private func load(_ url: URL) -> (material: PreparedMaterial, photograph: LivePhotograph)? {
        shelf.value(url) { autoreleasepool {
            guard let loaded = loader.load(url, maximum: 2400), let image = loaded.layer.image, let photograph = renderer.photograph(image.pixels) else { return nil }
            // The recipe only needs a small copy, for its colours and values.
            var layer = loaded.layer
            layer.image = SourceImage(image.previewPixels, origin: image.origin)
            return (PreparedMaterial(layer), photograph)
        } }
    }
    private func extend(to count: Int) throws {
        while order.count < count {
            if coming.isEmpty {
                let usable = photographs.filter { !unreadable.contains($0) }
                guard !usable.isEmpty else { throw LiveProblem.nothing(name) }
                var random = RecipeRandom(seed: seed &+ lap &* 0x5851_f42d_4c95_7f2d)
                coming = usable.shuffled(using: &random); lap += 1
                // A new round doesn't start with what is still on screen.
                if coming.count > 3, let last = order.last, let i = coming.prefix(2).firstIndex(of: last) { coming.swapAt(i, coming.count - 1) }
            }
            let next = coming.removeFirst()
            if load(next) != nil { order.append(next) } else { unreadable.append(next) }
        }
    }
    func picture(_ index: Int) throws -> LivePicture {
        try extend(to: index + 3)
        let used = Array(Set(order[index..<index + 3])).sorted { $0.path < $1.path }.compactMap(load)
        guard !used.isEmpty else { throw LiveProblem.nothing(name) }
        let round = UInt64(index / 48), place = index % 48
        let style = TrialGenerator.styles(count: 48, seed: seed &+ round)[place], plan = TrialGenerator.plans(count: 48, seed: seed &+ round)[place]
        let aspect = ratio > 1.15 ? "Landscape" : ratio < 0.87 ? "Portrait" : "Square"
        // The best of a few: a folder has nobody to pass over the flat ones.
        let tries = (0..<Self.tries).map { TrialGenerator.compose(used.map(\.material), style: style, aspect: aspect, seed: seed &* 31 &+ UInt64(index * Self.tries + $0) &* 0x2545_f491_4f6c_dd1d, plan: plan) }
        let scores = tries.map { art in autoreleasepool { stills.render(art, longEdge: 160).map(LiveEye.score) ?? 0 } }
        var art = tries[scores.indices.max { scores[$0] < scores[$1] }!]
        var photographs: [UUID: LivePhotograph] = [:]
        for i in art.layers.indices {
            Coverage.fill(&art.layers[i], canvas: ratio)
            if let image = art.layers[i].image { photographs[art.layers[i].id] = used.first { $0.material.layer.image === image }?.photograph }
            art.layers[i].image = nil
        }
        return LivePicture(art: art, title: style.rawValue, photographs: photographs, palettes: used.map(\.material.colours))
    }
}

/// Pictures that already exist: a session's picks or recipe files. The first round shows them as they
/// are. In every later round each one returns as a relative of itself.
final class LivePictures: LiveMaterial {
    struct Entry { let title: String, read: () throws -> Artwork }
    let entries: [Entry]
    private let seed: UInt64, ratio: Double, renderer: LiveRenderer
    private let shelf = LiveShelf<String, LivePhotograph>(8)

    init(_ entries: [Entry], seed: UInt64, ratio: Double, renderer: LiveRenderer) {
        self.entries = entries; self.seed = seed; self.ratio = ratio; self.renderer = renderer
    }
    func picture(_ index: Int) throws -> LivePicture {
        let entry = entries[index % entries.count], round = index / entries.count
        var art = try entry.read()
        let materials = art.layers.filter { $0.material == .image && $0.image != nil }.map(PreparedMaterial.init)
        if round > 0 { art = TrialGenerator.vary(art, materials: materials, seed: seed &+ UInt64(index) &* 0x2545_f491_4f6c_dd1d, amount: 1.2) }
        var photographs: [UUID: LivePhotograph] = [:]
        for i in art.layers.indices {
            Coverage.fill(&art.layers[i], canvas: ratio)
            if let image = art.layers[i].image {
                let key = image.origin.map { "\($0.path) \($0.modified.timeIntervalSinceReferenceDate) \($0.workingMaximum)" } ?? "\(ObjectIdentifier(image))"
                photographs[art.layers[i].id] = shelf.value(key) { renderer.photograph(image.pixels) }
            }
            art.layers[i].image = nil
        }
        return LivePicture(art: art, title: entry.title, photographs: photographs, palettes: materials.map(\.colours))
    }
}
