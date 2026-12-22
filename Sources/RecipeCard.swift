import CryptoKit
import Foundation

/// The JSON file written beside each exported PNG: every setting of the picture and the exact
/// files it was made from, so Meld can open it again. It stores layers rather than a seed,
/// because a picture also depends on the sampled photographs, slider edits and variations.
struct RecipeCard: Codable {
    static let currentFormat = 1
    /// Raise this whenever the same recipe would look different.
    static let currentRenderer = 1

    struct App: Codable, Equatable { var version: String, renderer: Int, macOS: String }
    struct Output: Codable {
        var file: String, width: Int, height: Int
        /// Photograph pixels per exported pixel, at most 1 (`LargeExport.detail`).
        var detail: Double?
    }
    struct Source: Codable {
        var path: String, bytes: Int64
        /// Missing when the file had already changed at export; such a card can't be opened.
        var sha256: String?
        var width: Int, height: Int
        /// Decoding at another size gives slightly different pixels.
        var workingMaximum: Int
        var development: SourceOrigin.Development
    }
    struct PlacedLayer: Codable {
        /// Index into `sources`. Layers sharing one photograph share one decoded image again.
        var source: Int?
        var settings: Layer
    }
    struct Art: Codable {
        var aspect: String, background: Ink, warp: Warp, effects: Effects, layers: [PlacedLayer]
        /// Missing from cards written before structures existed.
        var structure: Structure?
    }

    var format = currentFormat
    var app = currentApp
    var title: String
    var style: CompositionStyle
    var exported = Date()
    var output: Output
    var sources: [Source]
    var art: Art

    static var currentApp: App {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return App(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                   renderer: currentRenderer, macOS: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
    }

    init(_ trial: Trial, output: Output, hashes: SourceHashes) {
        title = trial.title; style = trial.style; self.output = output
        let art = trial.art
        var origins: [SourceOrigin] = []
        let layers = art.layers.map { layer -> PlacedLayer in
            guard let origin = layer.image?.origin else { return PlacedLayer(settings: layer) }
            if !origins.contains(origin) { origins.append(origin) }
            return PlacedLayer(source: origins.firstIndex(of: origin), settings: layer)
        }
        self.art = Art(aspect: art.aspect, background: art.background, warp: art.warp, effects: art.effects, layers: layers,
                       structure: art.structure)
        sources = origins.map {
            Source(path: $0.path, bytes: $0.bytes, sha256: hashes[$0], width: $0.nativeWidth, height: $0.nativeHeight,
                   workingMaximum: $0.workingMaximum, development: $0.development)
        }
    }

    /// Whether every photograph was verified at export, so the card can be opened again.
    var canReopen: Bool { sources.allSatisfy { $0.sha256 != nil } }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
    /// `07 · Flow.png` is described by `07 · Flow.recipe.json`.
    static func url(beside png: URL) -> URL { png.deletingPathExtension().appendingPathExtension("recipe.json") }

    enum Problem: LocalizedError {
        case notARecipe, newer, unusable, source(String)
        var errorDescription: String? {
            switch self {
            case .notARecipe: return "This isn’t a Meld recipe."
            case .newer: return "This recipe was made by a newer Meld."
            case .unusable: return "This recipe has settings that Meld can’t use."
            case .source(let name): return "\(name) changed or can’t be found."
            }
        }
    }
    init(contentsOf url: URL) throws {
        struct Header: Decodable { var format: Int }
        let data = try Data(contentsOf: url), decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data) else { throw Problem.notARecipe }
        guard header.format <= Self.currentFormat else { throw Problem.newer }
        guard header.format > 0 else { throw Problem.notARecipe }
        do { self = try decoder.decode(Self.self, from: data) }
        catch DecodingError.dataCorrupted { throw Problem.newer } // An option this version doesn't have.
        catch { throw Problem.notARecipe }
        guard Artwork.aspects.contains(art.aspect) else { throw Problem.newer }
        guard usable else { throw Problem.unusable }
    }

    static let maximumLayers = 200
    /// Whether every number is finite and in a sane range. A damaged card could otherwise crash or
    /// hang a render. The ranges are wider than the sliders, because Distortion multiplies a recipe
    /// that may itself be a reopened, already distorted one.
    var usable: Bool {
        func all(_ range: ClosedRange<Double>, _ values: Double...) -> Bool { values.allSatisfy(range.contains) }
        // Colour pickers can return values slightly outside 0...1.
        func inks(_ inks: [Ink]) -> Bool { inks.count <= 16 && inks.allSatisfy { all(-1...2, $0.r, $0.g, $0.b) } }
        let w = art.warp, e = art.effects, s = art.structure ?? Structure()
        return art.layers.count <= Self.maximumLayers && sources.count <= Self.maximumLayers
            && all(1...100_000, Double(output.width), Double(output.height)) && all(0...1, output.detail ?? 1)
            && sources.allSatisfy { $0.bytes >= 0 && all(1...1_000_000, Double($0.width), Double($0.height)) && (1...4000).contains($0.workingMaximum) }
            && inks([art.background])
            && all(0...20, w.wave) && all(0.1...50, w.wavelength) && all(-100...100, w.twist) && all(-1...1, w.bulge) && all(0...1, w.pixel, w.centerX, w.centerY)
            && all(0...4, w.saturation, w.contrast)
            && all(0...1, e.splitX, e.splitY, e.colourMix, e.blurAmount, e.blurMix, e.grain) && all(-360...360, e.hue, e.blurAngle)
            && (1...16).contains(e.levels) && inks(e.colours)
            && all(0...1, s.cell, s.amount, s.reach, s.squeeze) && all(0...20, s.waves) && all(-360...360, s.angle) && inks(s.inks)
            && art.layers.allSatisfy { placed in
                let l = placed.settings
                // A long panorama may be placed many canvas widths off centre.
                return all(0...1, l.opacity, l.maskSoftness) && all(0.01...20, l.scale) && all(-1000...1000, l.x, l.y) && all(1...10, l.stretch)
                    && all(-360...360, l.rotation, l.stretchAngle, l.maskAngle) && all(-1...2, l.maskPosition, l.maskX, l.maskY)
                    && all(1...100, l.frequency) && (1...16).contains(l.tiles) && inks([l.ink, l.paper])
            }
    }
}

/// SHA-256 of source files, each read once per export. A file that no longer matches the
/// moment it was decoded has none, because its hash would describe another picture.
final class SourceHashes {
    private let lock = NSLock()
    private var known: [SourceOrigin: String?] = [:]
    subscript(origin: SourceOrigin) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let value = known[origin] { return value }
        let value = origin.unchanged ? Self.sha256(URL(fileURLWithPath: origin.path)) : nil
        known[origin] = .some(value)
        return value
    }
    /// Nil when `cancelled`, or when the file can't be read.
    static func sha256(_ url: URL, cancelled: () -> Bool = { false }) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        do {
            while try autoreleasepool(invoking: {
                if cancelled() { throw CocoaError(.userCancelled) }
                guard let part = try file.read(upToCount: 4_000_000), !part.isEmpty else { return false }
                hash.update(data: part); return true
            }) {}
        } catch { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Rebuilds artwork from recipe cards. A photograph is found by its path, or by name inside the
/// current source folder, and must be the same file byte for byte.
final class RecipeReader {
    private let folder: URL?
    private let cancelled: () -> Bool
    private let loader = MaterialLoader()
    private lazy var candidates = folder.flatMap { try? MaterialLoader.scan($0, cancelled: cancelled).urls } ?? []
    private var images: [String: LoadedMaterial] = [:]
    init(folder: URL?, cancelled: @escaping () -> Bool) { self.folder = folder; self.cancelled = cancelled }

    func artwork(_ card: RecipeCard) throws -> Artwork {
        let materials = try card.sources.map(material)
        var art = Artwork()
        art.aspect = card.art.aspect; art.background = card.art.background; art.warp = card.art.warp; art.effects = card.art.effects
        art.structure = card.art.structure ?? Structure()
        art.layers = try card.art.layers.map { placed in
            var layer = placed.settings
            guard layer.material == .image else { return layer }
            guard let index = placed.source, materials.indices.contains(index) else { throw RecipeCard.Problem.source(layer.name) }
            layer.image = materials[index].layer.image; layer.sourcePath = materials[index].layer.sourcePath
            return layer
        }
        return art
    }
    private func material(_ source: RecipeCard.Source) throws -> LoadedMaterial {
        let recorded = URL(fileURLWithPath: source.path), problem = RecipeCard.Problem.source(recorded.lastPathComponent)
        guard let expected = source.sha256 else { throw problem }
        let key = "\(expected) \(source.workingMaximum)"
        if let known = images[key] { return known }
        // Only a regular file of the recorded size is read at all.
        func matches(_ url: URL) -> Bool { SourceOrigin.Stamp(url)?.bytes == source.bytes && SourceHashes.sha256(url, cancelled: cancelled) == expected }
        let match = matches(recorded) ? recorded : candidates.first { $0.lastPathComponent == recorded.lastPathComponent && matches($0) }
        guard let match, let loaded = autoreleasepool(invoking: { loader.load(match, maximum: source.workingMaximum, cancelled: cancelled) }),
              loaded.layer.image?.origin?.development == source.development else { throw problem }
        images[key] = loaded
        return loaded
    }
}
