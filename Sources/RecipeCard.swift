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
        /// Only in saved sessions, which recognise a photograph by its size and date.
        var modified: Double?

        init(_ origin: SourceOrigin, sha256: String? = nil, modified: Double? = nil) {
            path = origin.path; bytes = origin.bytes; self.sha256 = sha256; width = origin.nativeWidth; height = origin.nativeHeight
            workingMaximum = origin.workingMaximum; development = origin.development; self.modified = modified
        }
        var usable: Bool { bytes >= 0 && [width, height].allSatisfy((1...1_000_000).contains) && (1...4000).contains(workingMaximum) }
    }
    struct PlacedLayer: Codable {
        /// Index into `sources`. Layers sharing one photograph share one decoded image again.
        var source: Int?
        /// Only in saved sessions, where the generated and the adjusted picture share their layers.
        var id: UUID?
        var settings: Layer
    }
    struct Art: Codable {
        var aspect: String, background: Ink, warp: Warp, effects: Effects, layers: [PlacedLayer]
        /// Missing from cards written before structures existed.
        var structure: Structure?

        /// Adds the photographs of `art` that `origins` doesn't have yet.
        init(_ art: Artwork, origins: inout [SourceOrigin], identified: Bool = false) {
            layers = art.layers.map { layer in
                let id = identified ? layer.id : nil
                guard let origin = layer.origin else { return PlacedLayer(id: id, settings: layer) }
                if !origins.contains(origin) { origins.append(origin) }
                return PlacedLayer(source: origins.firstIndex(of: origin), id: id, settings: layer)
            }
            aspect = art.aspect; background = art.background; warp = art.warp; effects = art.effects; structure = art.structure
        }
        /// The picture again. `photo` gives each image layer its photograph.
        func artwork(_ photo: (PlacedLayer, inout Layer) throws -> Void) rethrows -> Artwork {
            var art = Artwork()
            art.aspect = aspect; art.background = background; art.warp = warp; art.effects = effects
            art.structure = structure ?? Structure()
            art.layers = try layers.map { placed in
                var layer = placed.settings
                if let id = placed.id { layer.id = id }
                if layer.material == .image { try photo(placed, &layer) }
                return layer
            }
            return art
        }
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
        var origins: [SourceOrigin] = []
        art = Art(trial.art, origins: &origins)
        sources = origins.map { Source($0, sha256: hashes[$0]) }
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
        sources.count <= Self.maximumLayers && sources.allSatisfy(\.usable) && art.usable
            && [Double(output.width), Double(output.height)].allSatisfy((1...100_000).contains) && (0...1).contains(output.detail ?? 1)
    }
}
extension RecipeCard.Art {
    var usable: Bool {
        func all(_ range: ClosedRange<Double>, _ values: Double...) -> Bool { values.allSatisfy(range.contains) }
        // Colour pickers can return values slightly outside 0...1.
        func inks(_ inks: [Ink]) -> Bool { inks.count <= 16 && inks.allSatisfy { all(-1...2, $0.r, $0.g, $0.b) } }
        let w = warp, e = effects, s = structure ?? Structure()
        return layers.count <= RecipeCard.maximumLayers && inks([background])
            && all(0...20, w.wave) && all(0.1...50, w.wavelength) && all(-100...100, w.twist) && all(-1...1, w.bulge) && all(0...1, w.pixel, w.centerX, w.centerY)
            && all(0...4, w.saturation, w.contrast)
            && all(0...1, e.splitX, e.splitY, e.colourMix, e.blurAmount, e.blurMix, e.grain) && all(-360...360, e.hue, e.blurAngle)
            && (1...16).contains(e.levels) && inks(e.colours)
            && all(0...1, s.cell, s.amount, s.reach, s.squeeze) && all(0...20, s.waves) && all(-360...360, s.angle) && inks(s.inks)
            && layers.allSatisfy { placed in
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
        return try card.art.artwork { placed, layer in
            guard let index = placed.source, materials.indices.contains(index) else { throw RecipeCard.Problem.source(layer.name) }
            layer.image = materials[index].layer.image; layer.sourcePath = materials[index].layer.sourcePath
        }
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
