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

    init(title: String, style: CompositionStyle, art: Artwork, output: Output, hashes: SourceHashes) {
        self.title = title; self.style = style; self.output = output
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
        case notARecipe, newer, source(String)
        var errorDescription: String? {
            switch self {
            case .notARecipe: return "This isn’t a Meld recipe."
            case .newer: return "This recipe was made by a newer Meld."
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
        do { self = try decoder.decode(Self.self, from: data) }
        catch DecodingError.dataCorrupted { throw Problem.newer } // An option this version doesn't have.
        catch { throw Problem.notARecipe }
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
    static func sha256(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        do {
            while try autoreleasepool(invoking: {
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
        var match = SourceHashes.sha256(recorded) == expected ? recorded : nil
        if match == nil {
            match = candidates.first { $0.lastPathComponent == recorded.lastPathComponent && SourceHashes.sha256($0) == expected }
        }
        guard let match, let loaded = autoreleasepool(invoking: { loader.load(match, maximum: source.workingMaximum, cancelled: cancelled) }),
              loaded.layer.image?.origin?.development == source.development else { throw problem }
        images[key] = loaded
        return loaded
    }
}
