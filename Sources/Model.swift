import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Observation

enum Material: String, CaseIterable, Codable {
    case image, stripes, dots, checker, rings, noise
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self { case .image: return "photo"; case .stripes: return "line.3.horizontal"; case .dots: return "circle.grid.3x3.fill"; case .checker: return "square.grid.3x3.fill"; case .rings: return "circle.dotted"; case .noise: return "sparkles" }
    }
}
enum Blend: String, CaseIterable, Codable {
    case normal, multiply, screen, overlay, softLight, hardLight, colorDodge, colorBurn, difference, exclusion, luminosity, color
    var label: String {
        switch self {
        case .softLight: return "Soft light"; case .hardLight: return "Hard light"
        case .colorDodge: return "Colour dodge"; case .colorBurn: return "Colour burn"; case .color: return "Colour"
        default: return rawValue.capitalized
        }
    }
    var filter: String {
        switch self {
        case .normal: return "CISourceOverCompositing"; case .multiply: return "CIMultiplyBlendMode"; case .screen: return "CIScreenBlendMode"
        case .overlay: return "CIOverlayBlendMode"; case .difference: return "CIDifferenceBlendMode"; case .softLight: return "CISoftLightBlendMode"
        case .hardLight: return "CIHardLightBlendMode"; case .colorDodge: return "CIColorDodgeBlendMode"; case .colorBurn: return "CIColorBurnBlendMode"
        case .exclusion: return "CIExclusionBlendMode"; case .luminosity: return "CILuminosityBlendMode"; case .color: return "CIColorBlendMode"
        }
    }
}
/// Where an image layer shows: everywhere, where the layers below are bright or dark, or along a soft fade.
enum MaskKind: String, CaseIterable, Codable {
    case none, bright, dark, linear, radial
    var label: String {
        switch self { case .none: return "None"; case .bright: return "Bright areas"; case .dark: return "Dark areas"; case .linear: return "Linear fade"; case .radial: return "Radial fade" }
    }
}
enum Symmetry: String, CaseIterable, Codable {
    case none, vertical, horizontal, both
    var label: String {
        switch self { case .none: return "Off"; case .vertical: return "Left · right"; case .horizontal: return "Top · bottom"; case .both: return "Four ways" }
    }
}
enum ColourTreatment: String, CaseIterable, Codable {
    case none, gradientMap, paletteSwap, posterize, hue
    var label: String {
        switch self { case .none: return "None"; case .gradientMap: return "Gradient map"; case .paletteSwap: return "Palette swap"; case .posterize: return "Posterize"; case .hue: return "Hue shift" }
    }
}
enum BlurKind: String, CaseIterable, Codable {
    case none, motion, zoom
    var label: String { self == .none ? "Off" : rawValue.capitalized }
}
/// Whole-composite stages that simplify a preview into a painting idea. Every default means off.
struct Effects: Equatable {
    var symmetry = Symmetry.none
    /// Mirror axes as fractions of the width and of the height from the top.
    var splitX = 0.5
    var splitY = 0.5
    var colour = ColourTreatment.none
    /// How much of the colour treatment replaces the original colours; hue shift scales its angle.
    var colourMix = 0.0
    /// Gradient map and palette swap colours, dark to light.
    var colours: [Ink] = []
    var levels = 6
    var hue = 0.0
    var blur = BlurKind.none
    /// Blur length as a fraction of the long edge.
    var blurAmount = 0.0
    var blurAngle = 0.0
    var blurMix = 0.5
    /// Fine surface texture: grey noise at this opacity.
    var grain = 0.0
    var grainBlend = Blend.softLight
}
extension Effects: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Effects()
        symmetry = try c.value(.symmetry, d.symmetry); splitX = try c.value(.splitX, d.splitX); splitY = try c.value(.splitY, d.splitY)
        colour = try c.value(.colour, d.colour); colourMix = try c.value(.colourMix, d.colourMix); colours = try c.value(.colours, d.colours)
        levels = try c.value(.levels, d.levels); hue = try c.value(.hue, d.hue)
        blur = try c.value(.blur, d.blur); blurAmount = try c.value(.blurAmount, d.blurAmount)
        blurAngle = try c.value(.blurAngle, d.blurAngle); blurMix = try c.value(.blurMix, d.blurMix)
        grain = try c.value(.grain, d.grain); grainBlend = try c.value(.grainBlend, d.grainBlend)
    }
}
extension KeyedDecodingContainer {
    /// Recipe cards leave out settings added after they were written; those keep their default.
    func value<T: Decodable>(_ key: Key, _ fallback: T) throws -> T { try decodeIfPresent(T.self, forKey: key) ?? fallback }
}
struct Ink: Equatable, Codable {
    var r: Double; var g: Double; var b: Double
    var color: Color { Color(red: r, green: g, blue: b) }
    var cg: CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.deviceRGB) ?? .black
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent
    }
}
struct Layer: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var material: Material
    var image: SourceImage? = nil
    var sourcePath: String? = nil
    /// The photograph of a restored picture, until it has been read again. See `PhotoReader`.
    var waiting: SourceOrigin? = nil
    var origin: SourceOrigin? { image?.origin ?? waiting }
    var visible = true
    var opacity = 1.0
    var blend = Blend.normal
    var scale = 1.0
    var rotation = 0.0
    var x = 0.0
    var y = 0.0
    var frequency = 12.0
    var tiles = 1 // Mirrored image repeats; 1 keeps the original photograph.
    /// Extra scale along `stretchAngle` (degrees, canvas axes) around the layer centre; 1 is off.
    var stretch = 1.0
    var stretchAngle = 0.0
    var mask = MaskKind.none
    /// Luminance threshold (bright/dark), edge offset from the centre in canvas heights (linear),
    /// or radius as a fraction of the long edge (radial).
    var maskPosition = 0.5
    var maskSoftness = 0.2
    var maskAngle = 0.0
    var maskX = 0.5
    var maskY = 0.5
    var ink = Ink(0.17, 0.23, 0.38)
    var paper = Ink(0.95, 0.76, 0.42)
}
/// A recipe card stores a layer's settings; its photograph is listed separately.
extension Layer: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, material, visible, opacity, blend, scale, rotation, x, y, frequency, tiles, stretch, stretchAngle
        case mask, maskPosition, maskSoftness, maskAngle, maskX, maskY, ink, paper
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Layer(name: try c.decode(String.self, forKey: .name), material: try c.decode(Material.self, forKey: .material))
        name = d.name; material = d.material
        visible = try c.value(.visible, d.visible); opacity = try c.value(.opacity, d.opacity); blend = try c.value(.blend, d.blend)
        scale = try c.value(.scale, d.scale); rotation = try c.value(.rotation, d.rotation); x = try c.value(.x, d.x); y = try c.value(.y, d.y)
        frequency = try c.value(.frequency, d.frequency); tiles = try c.value(.tiles, d.tiles)
        stretch = try c.value(.stretch, d.stretch); stretchAngle = try c.value(.stretchAngle, d.stretchAngle)
        mask = try c.value(.mask, d.mask); maskPosition = try c.value(.maskPosition, d.maskPosition)
        maskSoftness = try c.value(.maskSoftness, d.maskSoftness); maskAngle = try c.value(.maskAngle, d.maskAngle)
        maskX = try c.value(.maskX, d.maskX); maskY = try c.value(.maskY, d.maskY)
        ink = try c.value(.ink, d.ink); paper = try c.value(.paper, d.paper)
    }
}
struct Warp: Equatable {
    var wave = 0.0
    var wavelength = 3.0
    var twist = 0.0
    var bulge = 0.0
    var pixel = 0.0
    var saturation = 1.0
    var contrast = 1.0
    var centerX = 0.5
    var centerY = 0.5
}
extension Warp: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Warp()
        wave = try c.value(.wave, d.wave); wavelength = try c.value(.wavelength, d.wavelength)
        twist = try c.value(.twist, d.twist); bulge = try c.value(.bulge, d.bulge); pixel = try c.value(.pixel, d.pixel)
        saturation = try c.value(.saturation, d.saturation); contrast = try c.value(.contrast, d.contrast)
        centerX = try c.value(.centerX, d.centerX); centerY = try c.value(.centerY, d.centerY)
    }
}
/// "1 pick", "2 picks".
func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
/// "91%", rounded the same way everywhere.
func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

struct Artwork: Equatable {
    static let aspects = ["Square", "Portrait", "Landscape"]
    var layers: [Layer] = [] // bottom to top
    var warp = Warp()
    var effects = Effects()
    var structure = Structure()
    var aspect = "Square"
    var background = Ink(0.92, 0.9, 0.85)
    var ratio: Double { aspect == "Portrait" ? 0.8 : aspect == "Landscape" ? 1.4 : 1 }
}

/// The session model. Observation tracks each property separately, so a view re-renders only
/// when something it reads changes; bookkeeping no view reads is ignored.
@Observable final class Studio {
    var art = Artwork()
    var selected: UUID?
    var preview: NSImage?
    var rendering = false
    /// The open picture has been rendering for so long that it is worth saying.
    private(set) var updating = false
    /// The last failed command, until its alert is closed.
    var error: Problem?
    /// The last export, until it is dismissed or other work begins.
    var result: ExportResult?
    /// What could not be read of the saved session, until it is dismissed.
    var sessionNote: String?
    @ObservationIgnored private var sessionUnheard = false
    /// Something that just happened, shown for a few seconds.
    private(set) var confirmation: String?
    @ObservationIgnored private var confirmationEnd: DispatchWorkItem?
    /// Tells VoiceOver that work has ended. Alerts are read by the system.
    @ObservationIgnored var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    var revision = 0
    var comparing = false
    var exporting = false
    private(set) var sourceFolder: URL?
    private(set) var importing = false
    private(set) var trials: [Trial] = []
    private(set) var trialsFolder: URL?
    var favouriteTrials: Set<UUID> = []
    private(set) var stage = SessionStage.material
    private(set) var activeTrialID: UUID?
    var batchAspect = "Square"
    private(set) var refinement = Refinement()
    /// Refine's panels stay as arranged while Meld runs. Choosing Layer opens the sidebar, and it
    /// stays closed if it is closed there.
    var tab = InspectorTab.adjust { didSet { if tab == .layer && oldValue != .layer { layersShown = true } } }
    var inspectorShown = true
    var layersShown = false
    private(set) var makingTrials = false
    private(set) var trialProgress = 0
    private(set) var trialMessage = ""
    /// Photographs of the last set that couldn't be opened, for the command line.
    @ObservationIgnored private(set) var unreadablePhotos: [URL] = []
    private(set) var exportingTrials = false
    private(set) var trialExportProgress = 0
    private(set) var trialExportTotal = 0
    /// Grid rows, newest first. A new set keeps earlier picks and adjusted previews in their original rows.
    private(set) var groups: [TrialGroup] = []
    var gridSelection: UUID?
    /// The selection when the row being made was started.
    @ObservationIgnored private var selectionBeforeRow: UUID?
    var picksOnly = false { didSet { keepSelectionVisible() } }
    /// Main colours of the refined preview as displayed (before any value study).
    private(set) var palette: [Ink] = []
    private(set) var study = Study.colour
    private(set) var copying = false
    /// Grid thumbnail width in points; preview thumbnails are 480 pixels, sharp up to 240 points on Retina.
    static let thumbnailSizes: [Double] = [130, 170, 210, 250]
    private(set) var thumbnailSize = 170.0
    private(set) var canvasZoom = CanvasZoomRequest()
    /// Zooms the picture in Refine, and the thumbnails in the grid.
    func zoom(_ step: Int) {
        if stage == .refine { canvasZoom = CanvasZoomRequest(step: step, count: canvasZoom.count + 1) } else { zoomThumbnails(step) }
    }
    func canZoom(_ step: Int) -> Bool {
        stage == .refine || stage == .previews && thumbnailSize != (step > 0 ? Self.thumbnailSizes.last : Self.thumbnailSizes.first)
    }
    func zoomThumbnails(_ step: Int) {
        let sizes = Self.thumbnailSizes
        let index = sizes.firstIndex(of: thumbnailSize) ?? 1
        thumbnailSize = sizes[min(sizes.count - 1, max(0, index + step))]
        if restoreSource { defaults.set(thumbnailSize, forKey: "grid.thumbnailSize") }
    }
    /// Tests use a private pasteboard so they never replace the user's clipboard.
    @ObservationIgnored var pasteboard = NSPasteboard.general
    /// Seeds new sets and variations. The benchmark fixes it so its runs repeat the same work.
    @ObservationIgnored var nextSeed: () -> UInt64 = { UInt64.random(in: 0...UInt64.max) }
    /// Full-size export rendering, which tests replace to make a pick fail.
    @ObservationIgnored var renderExport: (Artwork, Int) -> CGImage? = Renderer.renderAlone
    @ObservationIgnored private var nextTrialNumber = 1
    @ObservationIgnored private var nextGroupID = 1
    @ObservationIgnored private var setCount = 0
    private let trialsQueue = DispatchQueue(label: "Meld.trials", qos: .userInitiated)
    @ObservationIgnored private var trialJob = CancellableJob()
    @ObservationIgnored private var trialExportJob = CancellableJob()
    private let materialsQueue = DispatchQueue(label: "Meld.materials", qos: .userInitiated)
    private let materialLoader = MaterialLoader()
    @ObservationIgnored private var pendingImports = 0
    private let restoreSource: Bool
    private let defaults: UserDefaults
    /// The remembered folder's bookmark, until the folder is first used.
    @ObservationIgnored private var sourceBookmark: Data?
    @ObservationIgnored private let session: SessionStore?
    @ObservationIgnored private var sessionDirty = false
    @ObservationIgnored private var sessionObservers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var staleThumbnails: Set<UUID> = []
    /// Why the session isn't being saved, or nil.
    private(set) var sessionProblem: String?
    private(set) var hasPreviousSession = false
    /// Why restored previews can't be used right now, by photograph.
    private(set) var photoProblems: [SourceOrigin: String] = [:]
    private(set) var readingPhotos = false
    @ObservationIgnored private var photoJob = CancellableJob()
    private var history: [Artwork] = []
    private var future: [Artwork] = []
    @ObservationIgnored private var lastKey = ""
    @ObservationIgnored private var lastChange = Date.distantPast
    @ObservationIgnored private var refinementHistory: [Refinement] = []
    @ObservationIgnored private var refinementFuture: [Refinement] = []
    private struct PreviewScope: Equatable {
        let visit: Int
        let trial: UUID?
        let comparing: Bool
        let study: Study
        let layers: [UUID]
        let aspect: String
        let edge: Int
    }
    private struct PreviewRequest {
        let art: Artwork
        let scope: PreviewScope
        let token: Int
        let interactive: Bool
    }
    @ObservationIgnored private var pendingPreview: PreviewRequest?
    @ObservationIgnored private var previewScope: PreviewScope?
    @ObservationIgnored private var previewWake: DispatchWorkItem?
    @ObservationIgnored private var previewWakeDate: Date?
    @ObservationIgnored private var previewInFlight = false
    @ObservationIgnored private var lastPreviewStart = Date.distantPast
    @ObservationIgnored private var lastPreviewChange = Date.distantPast
    private let queue = DispatchQueue(label: "Meld.render", qos: .userInitiated)
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var previewVisit = 0
    /// The 100% view renders at 2400 pixels, where a structure needs more than the usual target.
    let renderer = Renderer(memoryTarget: 256)
    private let batchRenderer = Renderer()
    /// Exports, copies and drags render full size on a context of their own (`Renderer.renderAlone`).
    private let exportQueue = DispatchQueue(label: "Meld.export", qos: .userInitiated)
    var current: Layer? { art.layers.first { $0.id == selected } }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Without a `session` nothing is saved or restored.
    init(restoreSource: Bool = true, starter: Bool = true, defaults: UserDefaults = .standard, session: SessionStore? = nil) {
        self.restoreSource = restoreSource; self.defaults = defaults; self.session = session
        if starter { loadStarter(record: false) }
        if restoreSource {
            let size = defaults.double(forKey: "grid.thumbnailSize")
            if Self.thumbnailSizes.contains(size) { thumbnailSize = size }
            defaults.removeObject(forKey: "source.recursive")
            // Looking up the bookmark, or even the path, could wake a drive or ask for permission.
            if let path = defaults.string(forKey: "source.path") {
                sourceFolder = URL(fileURLWithPath: path, isDirectory: true)
                sourceBookmark = defaults.data(forKey: "source.bookmark")
            }
        }
        if session != nil { startSession() }
    }
    deinit { for (center, observer) in sessionObservers { center.removeObserver(observer) } }
    /// Finds the remembered folder again, also after it was moved. Called when the folder is first used.
    private func findSourceFolder() {
        var stale = false
        guard let data = sourceBookmark,
              let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        sourceBookmark = nil
        sourceFolder = url; rememberSource(url)
    }
    private func rememberSource(_ url: URL) {
        guard restoreSource else { return }
        defaults.set(url.path, forKey: "source.path")
        if let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(bookmark, forKey: "source.bookmark")
        }
    }
    var materialsBusy: Bool { importing || readingPhotos }
    /// Opens the folder panel in place. The grid, its selection and work under way stay as they are.
    func chooseSourceFolder() {
        findSourceFolder()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false; panel.prompt = "Use Folder"
        panel.message = "Choose a folder of photos for the next set. RAW files and subfolders are included."
        panel.directoryURL = sourceFolder
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { [weak self] result in
                if result == .OK, let url = panel.url { self?.setSourceFolder(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url { setSourceFolder(url) }
    }
    /// Uses a folder dropped on the start screen. Returns false for anything else.
    func dropFolder(_ urls: [URL]) -> Bool {
        guard let folder = urls.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }) else { return false }
        setSourceFolder(folder)
        return true
    }
    /// The folder for the next set, and where moved photographs are looked for. It is read when a set
    /// is made.
    func setSourceFolder(_ url: URL) {
        sourceFolder = url; sourceBookmark = nil
        rememberSource(url)
        if !photoProblems.isEmpty { checkPhotos() }
    }
    func change(_ key: String, _ body: (inout Artwork) -> Void) {
        let old = art
        body(&art)
        guard art != old else { return }
        if comparing { comparing = false } // An edit of a hidden picture would look like a broken control.
        if key != lastKey || Date().timeIntervalSince(lastChange) > 0.45 {
            history.append(old)
            refinementHistory.append(refinement)
            if history.count > 50 { history.removeFirst(); refinementHistory.removeFirst() }
        }
        lastKey = key; lastChange = Date(); refinementFuture.removeAll()
        if !future.isEmpty { future.removeAll() }
        revision += 1; schedule(interactive: true)
    }
    func updateLayer(_ key: String, _ body: (inout Layer) -> Void) {
        guard let id = selected else { return }
        change("\(id)-\(key)") { a in
            if let i = a.layers.firstIndex(where: { $0.id == id }) { body(&a.layers[i]) }
        }
    }
    /// What the canvas shows instead of the adjusted picture in colour, or nil.
    var canvasLabel: String? {
        let views = (comparing ? ["Original"] : []) + (study == .colour ? [] : [study.rawValue])
        return views.isEmpty ? nil : views.joined(separator: " · ")
    }
    /// Shows the generated picture instead of the adjusted one, until it is switched off or an edit is made.
    func showOriginal(_ on: Bool) {
        guard comparing != on else { return }
        comparing = on; schedule()
    }
    /// Twist and bulge turn around this point. Without either, moving it would change nothing in
    /// sight, and the preview would count as adjusted.
    var hasWarpCentre: Bool { art.warp.twist != 0 || art.warp.bulge != 0 }
    func moveWarpCentre(x: Double, y: Double) {
        guard hasWarpCentre, !comparing else { return }
        change("warp-center") { $0.warp.centerX = min(1, max(0, x)); $0.warp.centerY = min(1, max(0, y)) }
    }
    func undo() {
        guard let previous = history.popLast() else { return }
        future.append(art); refinementFuture.append(refinement)
        art = previous; refinement = refinementHistory.popLast() ?? Refinement(); finishHistory()
    }
    func redo() {
        guard let next = future.popLast() else { return }
        history.append(art); refinementHistory.append(refinement)
        art = next; refinement = refinementFuture.popLast() ?? Refinement(); finishHistory()
    }
    private func finishHistory() {
        if comparing { comparing = false }
        lastKey = ""; revision += 1
        if !art.layers.contains(where: { $0.id == selected }) { selected = art.layers.last?.id }
        schedule()
    }
    func addPattern(_ type: Material) {
        let l = Layer.starting(type)
        change("add-\(UUID())") { $0.layers.append(l) }; selected = l.id
    }
    func toggleVisible(_ id: UUID) {
        change("visible-\(id)-\(UUID())") { a in if let i = a.layers.firstIndex(where: { $0.id == id }) { a.layers[i].visible.toggle() } }
    }
    func remove() {
        guard let id = selected else { return }
        change("delete-\(UUID())") { $0.layers.removeAll { $0.id == id } }
        selected = art.layers.last?.id
    }
    func duplicate() {
        guard var layer = current else { return }
        layer.id = UUID(); layer.name += " copy"
        change("duplicate-\(UUID())") { $0.layers.append(layer) }; selected = layer.id
    }
    // List offsets are top-to-bottom; the renderer stores layers bottom-to-top.
    func reorderLayers(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard !offsets.isEmpty, offsets.allSatisfy({ art.layers.indices.contains($0) }),
              (0...art.layers.count).contains(destination) else { return }
        var displayed = Array(art.layers.reversed())
        displayed.move(fromOffsets: offsets, toOffset: destination)
        change("reorder-\(UUID())") { $0.layers = Array(displayed.reversed()) }
    }
    func importImages(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !urls.contains(where: { $0.pathExtension.lowercased() == "meld" }) else {
            error = Problem(title: "Meld project files can’t be opened", message: "Meld no longer uses project files. Add images instead.")
            return
        }
        let recipes = urls.filter { $0.lastPathComponent.lowercased().hasSuffix(".recipe.json") }
        guard recipes.isEmpty else {
            openRecipes(recipes)
            if recipes.count < urls.count { error = Problem(title: "Only the recipes were opened", message: "Add the other files on their own.") }
            return
        }
        pendingImports += 1; importing = true
        materialsQueue.async { [weak self] in
            guard let self else { return }
            var layers: [Layer] = []; var failed: [String] = []
            for url in urls {
                autoreleasepool {
                    if let loaded = self.materialLoader.load(url) { layers.append(loaded.layer) }
                    else { failed.append(url.lastPathComponent) }
                }
            }
            DispatchQueue.main.async {
                self.pendingImports -= 1; self.importing = self.pendingImports > 0
                if !layers.isEmpty {
                    self.change("import-\(UUID())") { $0.layers.append(contentsOf: layers) }; self.selected = layers.last?.id
                    self.tab = .layer
                    self.say("Added \(counted(layers.count, "image"))")
                }
                if !failed.isEmpty {
                    self.error = Problem(title: failed.count == 1 ? "Couldn’t add \(failed[0])" : "Couldn’t add \(failed.count) images",
                                         message: (failed.count == 1 ? "" : failed.prefix(3).joined(separator: ", ") + (failed.count > 3 ? " and \(failed.count - 3) more. " : ". "))
                                             + "macOS may not read this kind of file. Try a JPEG or TIFF copy.")
                }
            }
        }
    }
    func importPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        // Validate by decoding after selection; type metadata can be unavailable
        // for newly generated textures and files from cloud-backed folders.
        p.allowedContentTypes = []; p.allowsOtherFileTypes = true
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = true
        p.message = "Choose images to add as layers"
        if let window = NSApp.keyWindow {
            p.beginSheetModal(for: window) { [weak self] response in
                if response == .OK { self?.importImages(p.urls) }
            }
        } else if p.runModal() == .OK { importImages(p.urls) }
    }
    @ObservationIgnored private var previewLongEdge = 1000
    func setMagnifiedPreview(_ magnified: Bool) {
        let edge = magnified ? 2400 : 1000
        guard previewLongEdge != edge else { return }
        previewLongEdge = edge
        schedule()
    }
    // Main-thread scheduler: one render in flight and one replaceable latest request.
    // Completed drafts of this same canvas can appear during a gesture; a new trial,
    // comparison, shape, or zoom scope rejects the old canvas's completion entirely.
    func schedule(interactive: Bool = false) {
        generation += 1
        let snapshot = comparing ? activeTrial?.original ?? art : art
        let scope = PreviewScope(visit: previewVisit, trial: activeTrialID, comparing: comparing, study: study,
                                 layers: snapshot.layers.map(\.id), aspect: snapshot.aspect, edge: previewLongEdge)
        previewScope = scope
        lastPreviewChange = Date()
        pendingPreview = PreviewRequest(art: snapshot, scope: scope, token: generation, interactive: interactive)
        if !rendering { rendering = true }
        wakePreview()
    }
    private func wakePreview(after delay: TimeInterval = 0) {
        guard !previewInFlight, pendingPreview != nil else { return }
        // Events may advance a final-quality deadline, but never postpone a draft.
        let wait = max(0, max(delay, 0.05 - Date().timeIntervalSince(lastPreviewStart)))
        let due = Date().addingTimeInterval(wait)
        if let scheduled = previewWakeDate, scheduled <= due { return }
        previewWake?.cancel()
        previewWakeDate = due
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.previewWake = nil; self.previewWakeDate = nil
            self.startPreview()
        }
        previewWake = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wait), execute: work)
    }
    private func startPreview() {
        guard !previewInFlight, let request = pendingPreview else { return }
        pendingPreview = nil; previewInFlight = true; lastPreviewStart = Date()
        let draft = request.interactive && Date().timeIntervalSince(lastPreviewChange) < 0.12
        let edge = draft ? min(640, request.scope.edge) : request.scope.edge
        let start = lastPreviewStart
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if let self, self.previewInFlight, self.rendering, self.lastPreviewStart == start, !self.updating { self.updating = true }
        }
        queue.async { [weak self] in
            guard let self else { return }
            let (image, palette): (CGImage?, [Ink]?) = autoreleasepool {
                let rendered = self.renderer.render(request.art, longEdge: edge,
                                                    bypass: request.scope.comparing && request.scope.trial == nil)
                let palette = draft ? nil : rendered.map { SourcePalette.colours(of: $0) }
                return (rendered.flatMap { request.scope.study.apply($0, context: self.renderer.context) }, palette)
            }
            DispatchQueue.main.async {
                self.previewInFlight = false
                if self.previewScope == request.scope {
                    self.preview = image.map { NSImage(cgImage: $0, size: .zero) }
                    if let palette { self.palette = palette }
                    if image == nil { self.error = Problem(title: "This picture can’t be shown", message: "It couldn’t be rendered. Undo the last change and try again.") }
                    if draft && self.generation == request.token {
                        self.pendingPreview = PreviewRequest(art: request.art, scope: request.scope,
                                                             token: request.token, interactive: false)
                    }
                }
                if self.pendingPreview != nil {
                    let delay = self.pendingPreview?.interactive == false && draft
                        ? max(0, 0.12 - Date().timeIntervalSince(self.lastPreviewChange)) : 0
                    self.wakePreview(after: delay)
                } else { self.endRendering() }
            }
        }
    }
    private func cancelPreview() {
        generation += 1; previewVisit += 1; previewScope = nil; pendingPreview = nil
        previewWake?.cancel(); previewWake = nil; previewWakeDate = nil; endRendering()
    }
    private func endRendering() {
        rendering = false
        if updating { updating = false }
    }
    func loadStarter(record: Bool = true) {
        let base = Layer(name: "Colour study", material: .image, image: Renderer.starterPNG().flatMap { SourceImage(data: $0) })
        let rings = Layer(name: "Rings", material: .rings, opacity: 0.35, blend: .softLight, rotation: -18, frequency: 13, ink: Ink(0.09,0.18,0.35), paper: Ink(0.95,0.69,0.3))
        var next = Artwork(); next.layers = [base, rings]; next.warp.wave = 0.13; next.warp.twist = 0.3
        if record { change("starter-\(UUID())") { $0 = next } } else { art = next; schedule() }
        selected = base.id
    }
    func newCanvas() {
        change("new") { $0 = Artwork() }; selected = nil
    }
    /// Replaces the distortion, and nothing else.
    func preset(_ name: String) {
        change("preset-\(name)") { a in
            var warp = Warp()
            warp.saturation = a.warp.saturation; warp.contrast = a.warp.contrast
            switch name {
            case "Flow": warp.wave = 0.32; warp.wavelength = 3.2; warp.twist = 0.7
            case "Vortex": warp.twist = 2.4; warp.bulge = 0.35
            case "Blocks": warp.pixel = 0.27
            default: break
            }
            a.warp = warp
        }
    }
    func showTrials() {
        if let id = activeTrialID { gridSelection = id }
        cancelPhotos(); storeActiveTrial(); cancelPreview(); activeTrialID = nil
        stage = trials.isEmpty && !makingTrials ? .material : .previews
    }
    /// Not in Refine, where a new set could replace the preview being looked at.
    var canMakeTrials: Bool { sourceFolder != nil && stage != .refine && !materialsBusy && !makingTrials && !exportingTrials }
    func makeTrials(count: Int = 36) {
        guard canMakeTrials else { return }
        findSourceFolder()
        guard let folder = sourceFolder else { return }
        stage = .previews; selectionBeforeRow = gridSelection
        beginWork()
        // The interface offers one useful batch size. A bound also protects programmatic calls.
        let count = min(48, max(1, count))
        trialJob.cancel(); let task = CancellableJob(); trialJob = task
        makingTrials = true; trialProgress = 0; trialMessage = "Reading photos…"
        let aspect = batchAspect
        let seed = nextSeed()
        let group = TrialGroup(id: nextGroupID, title: "Set \(setCount + 1) · \(folder.lastPathComponent) · \(aspect)")
        nextGroupID += 1
        trialsQueue.async { [weak self] in
            guard let self else { return }
            let renderer = self.batchRenderer
            defer { renderer.context.clearCaches() }
            do {
                let scan = try MaterialLoader.scan(folder, cancelled: { task.cancelled })
                // Start with enough material for a recipe, then broaden each group of six.
                func poolSize(_ index: Int) -> Int { 3 + (index / 6) * 2 }
                let wanted = min(12, scan.urls.count, poolSize(count - 1))
                var sampling = RecipeRandom(seed: seed ^ 0x3c6ef372fe94f82b)
                let candidates = Array(scan.urls.shuffled(using: &sampling).prefix(64))
                // Decoding runs ahead on a few threads; the pool keeps sampled order.
                var started = false
                let gatherer = MaterialGatherer(candidates, wanted: wanted, workers: 3, loader: MaterialLoader(),
                                                cancelled: { task.cancelled }) { loadedCount in
                    DispatchQueue.main.async {
                        guard self.trialJob === task, !task.cancelled, !started else { return }
                        self.trialMessage = "Reading photos: \(loadedCount) ready"
                    }
                }
                let initial = gatherer.pool(atLeast: poolSize(0))
                guard !task.cancelled else { return }
                guard !initial.isEmpty else {
                    DispatchQueue.main.async {
                        guard self.trialJob === task, !task.cancelled else { return }
                        self.endTrials()
                        self.trialMessage = ""
                        self.error = scan.urls.isEmpty
                            ? Problem(title: "No photos in “\(folder.lastPathComponent)”", message: "Its subfolders have none either. Choose another folder.", choosesFolder: true)
                            : Problem(title: "The photos in “\(folder.lastPathComponent)” can’t be opened", message: "macOS may not read these files. Choose another folder, or make JPEG or TIFF copies.", choosesFolder: true)
                    }
                    return
                }
                let styles = TrialGenerator.styles(count: count, seed: seed)
                let plans = TrialGenerator.plans(count: count, seed: seed)
                var produced = 0
                // Previews render concurrently on the shared context and arrive in number order.
                Concurrent.ordered(styles.count, width: 3, stop: { task.cancelled }) { i -> Trial? in
                    let pool = gatherer.pool(atLeast: poolSize(i))
                    if task.cancelled { return nil }
                    return autoreleasepool {
                        let art = TrialGenerator.compose(pool, style: styles[i], aspect: aspect, seed: seed &+ UInt64(i+1), plan: plans[i])
                        guard let image = renderer.render(art, longEdge: 480) else { return nil }
                        return Trial(number: i+1, style: styles[i], art: art, thumbnail: image)
                    }
                } deliver: { _, trial in
                    guard let trial, !task.cancelled else { return }
                    produced += 1; let first = produced == 1
                    DispatchQueue.main.async {
                        guard self.trialJob === task, !task.cancelled else { return }
                        if first {
                            // Replace the previous set, keeping picks and adjusted previews in their own rows.
                            self.keepOnlyWork()
                            self.setCount += 1
                            self.trialsFolder = folder; self.trialProgress = 0; started = true
                        }
                        self.append(trial, to: group)
                        self.trialMessage = "Making previews: \(self.trialProgress) of \(count)"
                    }
                }
                if task.cancelled { return }
                let pool = gatherer.pool(atLeast: poolSize(count - 1)), skipped = gatherer.skipped
                let loadedCount = pool.count
                DispatchQueue.main.async { self.unreadablePhotos = gatherer.unreadable }
                DispatchQueue.main.async {
                    guard self.trialJob === task, !task.cancelled else { return }
                    self.endTrials()
                    guard produced > 0 else { self.failed("No previews were made"); return }
                    self.finish("\(counted(produced, "preview")) from \(counted(loadedCount, "photo"))"
                                + (skipped > 0 ? " · \(skipped) unreadable skipped" : "") + (scan.unreadableFolders > 0 ? " · some folders unavailable" : ""))
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.trialJob === task, !task.cancelled else { return }
                    self.endTrials(); self.trialMessage = ""
                    self.error = Problem(title: "Couldn’t read “\(folder.lastPathComponent)”", message: "Reconnect its drive, or choose the folder again.", choosesFolder: true)
                }
            }
        }
    }
    /// The work under way, or nil.
    var progress: String? {
        if exportingTrials { return "Exporting \(trialExportProgress) of \(trialExportTotal)…" }
        if makingTrials { return trialMessage }
        return importing ? "Adding images…" : readingPhotos ? "Reading photos…" : exporting ? "Exporting…" : updating ? "Updating…" : nil
    }
    var hasMessage: Bool { sessionProblem != nil || sessionNote != nil || result != nil }
    /// Shows what just happened for a few seconds, and tells VoiceOver.
    private func say(_ text: String) {
        confirmationEnd?.cancel(); confirmation = text; announce(text)
        let end = DispatchWorkItem { [weak self] in self?.confirmation = nil }
        confirmationEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: end)
    }
    /// The end of a row, a session change or a stopped job. The grid's status keeps it as a tooltip.
    private func finish(_ text: String) { trialMessage = text; say(text) }
    /// New work replaces what the last one left on screen.
    private func beginWork() {
        if result != nil { result = nil }
        confirmationEnd?.cancel()
        if confirmation != nil { confirmation = nil }
    }
    var canStop: Bool { makingTrials || exportingTrials || readingPhotos }
    /// Stops what is under way and keeps what is finished.
    func stop() {
        if makingTrials { cancelTrials() }
        if exportingTrials { cancelTrialExport() }
        if readingPhotos { cancelPhotos(); say("Stopped reading photos") }
    }
    func cancelTrials() {
        guard makingTrials else { return }
        trialJob.cancel(); endTrials()
        finish(trialProgress > 0 ? "Stopped after \(counted(trialProgress, "preview"))" : "Stopped")
    }
    private func failed(_ title: String) {
        trialMessage = ""
        error = Problem(title: title, message: "They couldn’t be rendered. Your other previews are unchanged.")
    }
    /// Without a single preview the start screen is all there is to show.
    private func endTrials() {
        makingTrials = false
        if trials.isEmpty { stage = .material }
    }
    private func keepOnlyWork() {
        trials.removeAll { !favouriteTrials.contains($0.id) && !$0.adjusted }
        groups.removeAll { group in !trials.contains { $0.group == group.id } }
        if let id = gridSelection, !trials.contains(where: { $0.id == id }) { gridSelection = nil }
    }
    /// Adds a preview to a row. The first one brings the row into the grid and is selected, unless
    /// another preview was selected while the row was being made.
    private func append(_ trial: Trial, to group: TrialGroup) {
        var trial = trial
        trial.number = nextTrialNumber; trial.group = group.id; nextTrialNumber += 1
        trials.append(trial); trialProgress += 1
        guard groups.first?.id != group.id else { return }
        groups.insert(group, at: 0); picksOnly = false
        if gridSelection == nil || gridSelection == selectionBeforeRow { gridSelection = trial.id }
    }
    /// Grid order: newest row first, then generation order within a row.
    var orderedTrials: [Trial] {
        groups.flatMap { group in trials.filter { $0.group == group.id } }
    }
    var visibleTrials: [Trial] {
        picksOnly ? orderedTrials.filter { favouriteTrials.contains($0.id) } : orderedTrials
    }
    /// Moves the grid selection through visible previews; arrows use the row width.
    func moveSelection(by offset: Int) {
        let visible = visibleTrials
        guard !visible.isEmpty else { return }
        guard let id = gridSelection, let index = visible.firstIndex(where: { $0.id == id }) else {
            gridSelection = (offset < 0 ? visible.last : visible.first)?.id; return
        }
        gridSelection = visible[min(visible.count - 1, max(0, index + offset))].id
    }
    /// Moves the selection up or down a grid row, keeping its column where possible.
    func moveSelectionVertically(_ step: Int, columns: Int) {
        let columns = max(1, columns)
        var rows: [[UUID]] = []
        for group in groups {
            let ids = visibleTrials.filter { $0.group == group.id }.map(\.id)
            rows += stride(from: 0, to: ids.count, by: columns).map { Array(ids[$0..<min(ids.count, $0 + columns)]) }
        }
        guard !rows.isEmpty else { return }
        guard let id = gridSelection, let row = rows.firstIndex(where: { $0.contains(id) }),
              let column = rows[row].firstIndex(of: id) else { gridSelection = rows[0].first; return }
        let target = rows[min(rows.count - 1, max(0, row + step))]
        gridSelection = target[min(column, target.count - 1)]
    }
    func setPick(_ id: UUID, _ picked: Bool) {
        if picked != favouriteTrials.contains(id) { toggleFavourite(id) }
    }
    /// Opens the neighbouring visible preview from refinement.
    func openAdjacentTrial(_ step: Int) {
        if let id = adjacentTrial(step) { openTrial(id) }
    }
    var canOpenPrevious: Bool { adjacentTrial(-1) != nil }
    var canOpenNext: Bool { adjacentTrial(1) != nil }
    /// The next visible preview in grid order. The open preview itself may be hidden
    /// (for example after removing its pick while Picks is shown).
    private func adjacentTrial(_ step: Int) -> UUID? {
        guard let id = activeTrialID, !makingTrials else { return nil }
        let ordered = orderedTrials
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { return nil }
        let visible = Set(visibleTrials.map(\.id))
        let candidates = step > 0 ? Array(ordered[(index + 1)...]) : Array(ordered[..<index].reversed())
        return candidates.first { visible.contains($0.id) }?.id
    }
    func setStudy(_ value: Study) {
        guard study != value else { return }
        study = value
        if stage == .refine { schedule() }
    }

    /// Twelve close relatives of one preview, added as a new row without decoding anything.
    var canMakeVariations: Bool { commandTarget != nil && !materialsBusy && !makingTrials && !exportingTrials }
    func makeVariations(of id: UUID, count: Int = 12, focus: VariationFocus = .everything) {
        guard !materialsBusy, !makingTrials, !exportingTrials,
              ready(id, "vary", then: { [weak self] in self?.makeVariations(of: id, count: count, focus: focus) }) else { return }
        storeActiveTrial()
        guard let base = trials.first(where: { $0.id == id }) else { return }
        cancelPreview(); activeTrialID = nil; stage = .previews; picksOnly = false; selectionBeforeRow = gridSelection
        let count = min(48, max(1, count))
        trialJob.cancel(); let task = CancellableJob(); trialJob = task
        beginWork(); makingTrials = true; trialProgress = 0; trialMessage = "Making variations of \(base.title)…"
        let group = TrialGroup(id: nextGroupID, title: focus.title(base.title))
        nextGroupID += 1
        // The session's decoded images are the material pool; nothing is read from disk.
        var seen = Set<ObjectIdentifier>(), layers: [Layer] = []
        for trial in trials { for layer in trial.art.layers where layer.material == .image {
            if let image = layer.image, seen.insert(ObjectIdentifier(image)).inserted { layers.append(layer) }
        }}
        let art = base.art, style = base.style, seed = nextSeed()
        trialsQueue.async { [weak self] in
            guard let self else { return }
            let renderer = self.batchRenderer
            defer { renderer.context.clearCaches() }
            let materials = layers.map(PreparedMaterial.init)
            var produced = 0
            // Variations render concurrently and arrive in order, like a new set.
            Concurrent.ordered(count, width: 3, stop: { task.cancelled }) { i -> Trial? in
                if task.cancelled { return nil }
                return autoreleasepool {
                    // The row runs from close relatives to bolder ones.
                    let amount = 0.6 + 1.2 * Double(i) / Double(max(1, count - 1))
                    let varied = TrialGenerator.vary(art, only: focus, materials: materials, seed: seed &+ UInt64(i + 1), amount: amount)
                    guard let image = renderer.render(varied, longEdge: 480) else { return nil }
                    return Trial(number: 0, style: style, art: varied, thumbnail: image)
                }
            } deliver: { _, trial in
                guard let trial, !task.cancelled else { return }
                produced += 1
                DispatchQueue.main.async {
                    guard self.trialJob === task, !task.cancelled else { return }
                    self.append(trial, to: group)
                    self.trialMessage = "Making variations: \(self.trialProgress) of \(count)"
                }
            }
            if task.cancelled { return }
            DispatchQueue.main.async {
                guard self.trialJob === task, !task.cancelled else { return }
                self.endTrials()
                guard produced > 0 else { self.failed("No variations were made"); return }
                self.finish("\(counted(produced, (focus == .everything ? "" : focus.rawValue + " ") + "variation")) of \(base.title)")
            }
        }
    }

    func openRecipePanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = true
        panel.message = "Choose recipes that Meld exported beside its pictures"
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { [weak self] response in
                if response == .OK { self?.openRecipes(panel.urls) }
            }
        } else if panel.runModal() == .OK { openRecipes(panel.urls) }
    }
    var canOpenRecipes: Bool { !materialsBusy && !makingTrials && !exportingTrials }
    /// Opens exported recipes as a new row of picks, so a new set keeps them. Each photograph is
    /// read again and must be the file the recipe was made from; other recipes are refused.
    func openRecipes(_ urls: [URL]) {
        guard canOpenRecipes, !urls.isEmpty else { return }
        storeActiveTrial(); cancelPreview(); activeTrialID = nil; stage = .previews; picksOnly = false; selectionBeforeRow = gridSelection
        trialJob.cancel(); let task = CancellableJob(); trialJob = task
        beginWork(); makingTrials = true; trialProgress = 0; trialMessage = "Opening recipes…"
        let group = TrialGroup(id: nextGroupID, title: "Recipes"), folder = sourceFolder
        nextGroupID += 1
        trialsQueue.async { [weak self] in
            guard let self else { return }
            let renderer = self.batchRenderer, reader = RecipeReader(folder: folder, cancelled: { task.cancelled })
            defer { renderer.context.clearCaches() }
            var opened = 0, problems: [String] = [], lostPhoto = false, differs = false
            for url in urls {
                if task.cancelled { return }
                do {
                    let (trial, app) = try autoreleasepool { () -> (Trial, RecipeCard.App) in
                        let card = try RecipeCard(contentsOf: url), art = try reader.artwork(card)
                        guard let image = renderer.render(art, longEdge: 480) else { throw CocoaError(.fileReadUnknown) }
                        return (Trial(number: 0, style: card.style, art: art, thumbnail: image), card.app)
                    }
                    if app.renderer != RecipeCard.currentRenderer || app.macOS != RecipeCard.currentApp.macOS { differs = true }
                    opened += 1
                    DispatchQueue.main.async {
                        guard self.trialJob === task, !task.cancelled else { return }
                        self.append(trial, to: group); self.favouriteTrials.insert(trial.id)
                        self.trialMessage = "Opening recipes: \(self.trialProgress) of \(urls.count)"
                    }
                } catch {
                    if case RecipeCard.Problem.source = error { lostPhoto = true }
                    problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                guard self.trialJob === task, !task.cancelled else { return }
                self.endTrials()
                self.trialMessage = ""
                if opened > 0 { self.finish("Opened \(counted(opened, "recipe"))" + (differs ? " · made on another version, may look slightly different" : "")) }
                if !problems.isEmpty {
                    self.error = Problem(title: urls.count == 1 ? "Couldn’t open this recipe" : "Couldn’t open \(problems.count) of \(urls.count) recipes",
                                         message: problems.prefix(3).joined(separator: "\n") + (problems.count > 3 ? "\nand \(problems.count - 3) more" : "")
                                             + (lostPhoto ? "\nIf your photos were moved, choose their new folder and open the recipe again." : ""), choosesFolder: lostPhoto)
                }
            }
        }
    }

    /// Copies a full-size PNG of a preview (or the open refinement) to the clipboard.
    func copyImage(of id: UUID? = nil) {
        storeActiveTrial()
        guard !copying, let id = id ?? commandTarget, ready(id, "copy", then: { [weak self] in self?.copyImage(of: id) }),
              let trial = trials.first(where: { $0.id == id }) else { return }
        copying = true
        let snapshot = trial.art, title = trial.title
        exportQueue.async { [weak self] in
            guard let self else { return }
            let data: (png: Data, tiff: Data?)? = autoreleasepool {
                guard let cg = Renderer.renderAlone(snapshot, longEdge: 2400) else { return nil }
                guard let png = PNGExport.data(cg) else { return nil }
                return (png, NSBitmapImageRep(cgImage: cg).tiffRepresentation)
            }
            DispatchQueue.main.async {
                self.copying = false
                guard let data else { self.error = Problem(title: "Couldn’t copy \(title)", message: "The picture couldn’t be rendered."); return }
                let item = NSPasteboardItem()
                item.setData(data.png, forType: .png)
                if let tiff = data.tiff { item.setData(tiff, forType: .tiff) }
                self.pasteboard.clearContents(); self.pasteboard.writeObjects([item])
                self.say("Copied \(title)")
            }
        }
    }

    /// A lazily rendered 2400-pixel PNG for dragging a preview into Finder or another app.
    func dragProvider(for id: UUID) -> NSItemProvider {
        storeActiveTrial()
        let provider = NSItemProvider()
        guard let trial = trials.first(where: { $0.id == id }) else { return provider }
        let name = "Meld \(trial.title)", reader = photoReader()
        provider.suggestedName = name
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    // One temporary folder; earlier drags are removed once receivers have had time to copy them.
                    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Meld drag", isDirectory: true)
                    let old = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
                    for item in old where ((try? item.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) < Date().addingTimeInterval(-600) {
                        try? FileManager.default.removeItem(at: item)
                    }
                    let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appendingPathComponent("\(name).png")
                    try autoreleasepool {
                        guard let cg = Renderer.renderAlone(try reader.filled(trial).art, longEdge: 2400),
                              let png = PNGExport.data(cg) else { throw CocoaError(.fileWriteUnknown) }
                        try png.write(to: url)
                    }
                    completion(url, false, nil)
                } catch {
                    completion(nil, false, error)
                    if let problem = error as? PhotoReader.Problem { DispatchQueue.main.async { self.report(problem, "copy", trial.title) } }
                }
            }
            return nil
        }
        return provider
    }
    func toggleFavourite(_ id: UUID) {
        if favouriteTrials.contains(id) { favouriteTrials.remove(id) }
        else if trials.contains(where: { $0.id == id }) { favouriteTrials.insert(id) }
        keepSelectionVisible()
    }
    /// The preview that menu commands act on: the open one, or the grid selection.
    var commandTarget: UUID? {
        switch stage {
        case .refine: return activeTrialID
        case .previews: return gridSelection
        case .material: return nil
        }
    }
    /// When a pick change or the Picks filter hides the selection, select its nearest visible neighbour.
    /// Without a selection, select the first preview, so that the keyboard commands have one.
    private func keepSelectionVisible() {
        guard stage == .previews else { return }
        guard let id = gridSelection else { gridSelection = visibleTrials.first?.id; return }
        let visible = Set(visibleTrials.map(\.id))
        guard !visible.contains(id) else { return }
        let ordered = orderedTrials
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { gridSelection = nil; return }
        gridSelection = (ordered[index...].first { visible.contains($0.id) } ?? ordered[..<index].last { visible.contains($0.id) })?.id
    }
    func openTrial(_ id: UUID) {
        guard !makingTrials else { return }
        if activeTrialID == id { cancelPhotos(); return }
        guard ready(id, "open", then: { [weak self] in self?.openTrial(id) }) else { return }
        storeActiveTrial()
        guard let trial = trials.first(where: { $0.id == id }) else { return }
        cancelPreview(); previewLongEdge = 1000
        preview = NSImage(cgImage: trial.thumbnail, size: .zero)
        art = trial.art; refinement = trial.refinement
        history = []; future = []; refinementHistory = []; refinementFuture = []; lastKey = ""
        activeTrialID = id; gridSelection = id; stage = .refine; revision += 1; palette = []
        selected = trial.art.layers.first(where: { $0.material == .image })?.id
        comparing = false; confirmation = nil; schedule()
    }
    var activeTrial: Trial? { trials.first { $0.id == activeTrialID } }
    var activeTitle: String? { editedTrial?.title }
    /// The open preview with its current, not yet stored, adjustments.
    private var editedTrial: Trial? { activeTrial.map { var trial = $0; trial.art = art; return trial } }
    func setRefinement(_ key: String, value: Double) {
        guard let original = activeTrial?.original, value.isFinite, ["distortion", "pattern", "colour"].contains(key) else { return }
        let previous = key == "distortion" ? refinement.distortion : key == "colour" ? refinement.colour : refinement.pattern
        change(key) { Refinement.apply(key, value: value, previous: previous, original: original, to: &$0) }
        switch key {
        case "distortion": refinement.distortion = value
        case "colour": refinement.colour = value
        default: refinement.pattern = value
        }
    }
    var canReset: Bool { activeTrial.map { $0.original != art || refinement != Refinement() } == true }
    func resetActiveTrial() {
        guard let trial = activeTrial else { return }
        change("reset-preview-\(UUID())") { $0 = trial.original }
        refinement = Refinement()
    }
    /// Puts the selected layer back where this preview was generated with it.
    func resetPlacement() {
        guard let layer = current else { return }
        let art = art, original = activeTrial?.original
        updateLayer("reset") { l in
            for path in [\Layer.scale, \Layer.rotation, \Layer.x, \Layer.y, \Layer.stretch, \Layer.stretchAngle] { l[keyPath: path] = art.resetValue(path, of: layer, generated: original) }
            l.tiles = original?.layers.first { $0.id == layer.id }?.tiles ?? 1
        }
    }
    func storeActiveTrial() {
        guard let id = activeTrialID, let i = trials.firstIndex(where: { $0.id == id }) else { return }
        let changed = trials[i].art != art
        trials[i].art = art; trials[i].refinement = refinement
        if changed { renderThumbnail(id, art) }
    }
    private func renderThumbnail(_ id: UUID, _ snapshot: Artwork) {
        staleThumbnails.insert(id)
        queue.async { [weak self] in
            guard let self else { return }
            let image = autoreleasepool { self.renderer.render(snapshot, longEdge: 480) }
            DispatchQueue.main.async {
                guard let image, let index = self.trials.firstIndex(where: { $0.id == id }), self.trials[index].art == snapshot else { return }
                self.staleThumbnails.remove(id)
                self.trials[index].thumbnail = image
            }
        }
    }
    /// The size last chosen in an export panel.
    @ObservationIgnored private(set) lazy var exportSize = (restoreSource ? ExportSize(rawValue: defaults.integer(forKey: "export.size")) : nil) ?? .standard
    func copyPalette() { copy(palette.map(\.hex)) }
    func copyColour(_ ink: Ink) { copy([ink.hex]) }
    private func copy(_ colours: [String]) {
        pasteboard.clearContents(); pasteboard.setString(colours.joined(separator: "\n"), forType: .string)
        say(colours.count == 1 ? "Copied \(colours[0])" : "Copied \(counted(colours.count, "colour"))")
    }
    private func rememberExportSize(_ popup: NSPopUpButton) -> ExportSize {
        exportSize = ExportSize.allCases[popup.indexOfSelectedItem]
        if restoreSource { defaults.set(exportSize.rawValue, forKey: "export.size") }
        return exportSize
    }
    var canExportPicks: Bool { !favouriteTrials.isEmpty && !makingTrials && !exportingTrials && !materialsBusy }
    func exportTrials() {
        storeActiveTrial()
        let chosen = trials.filter { favouriteTrials.contains($0.id) }
        guard !chosen.isEmpty, !exportingTrials, !makingTrials else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = false; panel.prompt = "Export Picks"
        panel.message = "Export \(counted(chosen.count, "picture")) with recipes and a contact sheet into a new folder here"
        let picker = ExportSize.picker(selected: exportSize)
        panel.accessoryView = picker.view; panel.isAccessoryViewDisclosed = true
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { [weak self] response in
                if let self, response == .OK, let folder = panel.url { self.exportTrials(chosen, to: folder, size: self.rememberExportSize(picker.popup)) }
            }
        } else if panel.runModal() == .OK, let folder = panel.url { exportTrials(chosen, to: folder, size: rememberExportSize(picker.popup)) }
    }
    func exportTrials(_ chosen: [Trial], to parent: URL, size: ExportSize = .standard) {
        guard !chosen.isEmpty else { return }
        // Other work can start while the panel is open.
        guard !exportingTrials, !makingTrials else {
            error = Problem(title: "Your picks weren’t exported", message: "Meld was still \(makingTrials ? "making previews" : "exporting"). Export them again when that is done.")
            return
        }
        let task = CancellableJob(); trialExportJob = task
        beginWork(); exportingTrials = true; trialExportProgress = 0; trialExportTotal = chosen.count
        let photos = photoReader(task)
        exportQueue.async { [weak self] in
            guard let self else { return }
            let formatter = DateFormatter()
            // A fixed locale keeps the 24-hour folder name regardless of the user's clock setting.
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let folder = parent.appendingPathComponent("Meld picks \(formatter.string(from: Date())) \(UUID().uuidString.prefix(6))", isDirectory: true)
            var outcome = TrialExporter.Outcome()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                // A few picks render and encode at once; the contact sheet keeps their chosen order.
                outcome = TrialExporter.write(chosen, into: folder, size: size, render: self.renderExport, photos: photos, cancelled: { task.cancelled }) { progress in
                    DispatchQueue.main.async { self.trialExportProgress = progress }
                }
                if let failure = outcome.failure { throw failure }
                if let contact = TrialGenerator.contactSheet(outcome.exported) { try TrialExporter.save(contact, to: folder.appendingPathComponent("Contact sheet.png")) }
                if outcome.exported.isEmpty { rmdir(folder.path) } // Only ever removes an empty folder.
                let completed = outcome.exported.count, large = size == .large ? completed - outcome.unavailable.count : 0
                DispatchQueue.main.async {
                    self.exportingTrials = false
                    if completed > 0 {
                        var text = "\(task.cancelled ? "Stopped. Exported" : "Exported") \(counted(completed, "picture"))"
                        if large > 0 { text += "\(large < completed ? ", \(large)" : "") at \(size.rawValue) px" }
                        if outcome.enlarged > 0 { text += " · \(outcome.enlarged) \(outcome.enlarged == 1 ? "is" : "are") enlarged beyond the photos’ own pixels" }
                        if outcome.lockedRecipes > 0 { text += " · \(counted(outcome.lockedRecipes, "recipe")) can’t be reopened because the photos changed" }
                        self.show(ExportResult(text: text, files: [folder]))
                    } else if task.cancelled { self.say("Export stopped") }
                    if let problem = outcome.problem(of: chosen.count) { self.error = problem }
                    // Photographs may also have come back since the last look.
                    if !outcome.missing.isEmpty || !self.photoProblems.isEmpty { self.checkPhotos(outcome.missing.map { $0.problem }) }
                }
            } catch {
                DispatchQueue.main.async {
                    self.exportingTrials = false
                    let saved = outcome.exported.count, reason = error.localizedDescription
                    if saved > 0 { self.show(ExportResult(text: "Exported \(saved) of \(counted(chosen.count, "picture"))", files: [folder])) }
                    self.error = Problem(title: "Couldn’t finish exporting your picks",
                                         message: reason + (reason.hasSuffix(".") ? "" : ".") + (outcome.problem(of: chosen.count).map { " " + $0.message } ?? ""))
                }
            }
        }
    }
    private func show(_ export: ExportResult) { result = export; announce(export.text) }
    func cancelTrialExport() { trialExportJob.cancel() }
    func export() {
        guard let trial = editedTrial else { return }
        let p = NSSavePanel(); p.allowedContentTypes = [.png]
        p.nameFieldStringValue = "Meld \(trial.title).png"
        p.message = "Export this picture with its recipe"
        let picker = ExportSize.picker(selected: exportSize)
        p.accessoryView = picker.view
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            p.beginSheetModal(for: window) { [weak self] response in
                if let self, response == .OK, let url = p.url { self.export(trial, to: url, size: self.rememberExportSize(picker.popup)) }
            }
        } else if p.runModal() == .OK, let url = p.url { export(trial, to: url, size: rememberExportSize(picker.popup)) }
    }
    /// Exports the open preview as it is now.
    func export(to url: URL, size: ExportSize = .standard) {
        if let trial = editedTrial { export(trial, to: url, size: size) }
    }
    func export(_ trial: Trial, to url: URL, size: ExportSize = .standard) {
        guard !exporting else {
            error = Problem(title: "This picture wasn’t exported", message: "Meld was still exporting another one. Export it again when that is done.")
            return
        }
        // The save panel asked about this PNG only if it was already there.
        let replacing = FileManager.default.fileExists(atPath: url.path), render = renderExport
        beginWork(); exporting = true
        exportQueue.async { [weak self] in
            guard let self else { return }
            do {
                let written = try autoreleasepool { try TrialExporter.write(trial, to: url, size: size, replacing: replacing, render: render, cancelled: { false })! }
                DispatchQueue.main.async {
                    self.exporting = false
                    let renamed = written.unavailable == nil && written.url.lastPathComponent != url.lastPathComponent
                    self.show(ExportResult(text: "Exported \(written.url.lastPathComponent)"
                        + (renamed ? ", because \(RecipeCard.url(beside: url).lastPathComponent) already exists" : "")
                        + (written.enlarged ? " at \(size.rawValue) px · enlarged beyond the photos’ own pixels" : "")
                        + (written.card.canReopen ? "" : " · its recipe can’t be reopened because the photos changed"), files: [written.url]))
                    if let name = written.unavailable {
                        self.error = Problem(title: "This picture was exported at 2400 px, not \(size.rawValue) px",
                                             message: "A photo changed or can’t be read: \(name). The picture is named \(written.url.lastPathComponent).")
                    }
                }
            } catch { DispatchQueue.main.async { self.exporting = false; self.error = Problem(title: "Couldn’t export this picture", message: error.localizedDescription) } }
        }
    }

    // MARK: Restored previews

    /// Why a restored preview can't be opened or exported right now, or nil.
    func problem(with trial: Trial) -> String? {
        photoProblems.isEmpty ? nil : trial.waiting.lazy.compactMap { self.photoProblems[$0] }.first
    }
    private func photoReader(_ task: CancellableJob = CancellableJob()) -> PhotoReader {
        var known: [SourceOrigin: SourceImage] = [:]
        for trial in trials { for layer in trial.art.layers + trial.original.layers {
            if let image = layer.image, let origin = image.origin { known[origin] = image }
        }}
        if trials.contains(where: { !$0.waiting.isEmpty }) { findSourceFolder() }
        return PhotoReader(folder: sourceFolder, known: known, cancelled: { task.cancelled })
    }
    /// Whether a preview has its photographs. A restored one reads them when it is first used: this
    /// then returns false, and `next` runs once all of them are in memory.
    private func ready(_ id: UUID, _ verb: String, then next: @escaping () -> Void) -> Bool {
        cancelPhotos()
        guard let trial = trials.first(where: { $0.id == id }), !trial.waiting.isEmpty else { return true }
        let task = CancellableJob(); photoJob = task; readingPhotos = true
        let reader = photoReader(task)
        materialsQueue.async { [weak self] in
            let result = Result { try reader.images(trial.waiting) }
            DispatchQueue.main.async {
                guard let self, self.photoJob === task, !task.cancelled else { return }
                self.readingPhotos = false
                switch result {
                case .success(let images): self.adopt(images); next()
                case .failure(let problem as PhotoReader.Problem): self.report(problem, verb, trial.title)
                case .failure(let error): self.error = Problem(title: "Couldn’t \(verb) \(trial.title)", message: error.localizedDescription)
                }
            }
        }
        return false
    }
    private func cancelPhotos() { photoJob.cancel(); if readingPhotos { readingPhotos = false } }
    private func adopt(_ images: [SourceOrigin: SourceImage]) {
        var filled = trials
        for i in filled.indices { filled[i].fill(images) }
        trials = filled
        for photo in images.keys { photoProblems[photo] = nil }
        for trial in filled where staleThumbnails.contains(trial.id) && trial.waiting.isEmpty { renderThumbnail(trial.id, trial.art) }
    }
    private func report(_ problem: PhotoReader.Problem, _ verb: String, _ title: String) {
        error = Problem(title: "Couldn’t \(verb) \(title)", message: "\(problem.text) The preview stays here and works again once the photo is back.\(problem.hint)", choosesFolder: problem.missing)
        checkPhotos([problem])
    }
    /// Marks the previews whose photographs are missing or changed. It runs only after one was
    /// needed, never at launch, because looking for a file can wake a drive.
    private func checkPhotos(_ found: [PhotoReader.Problem] = []) {
        let waiting = trials.reduce(into: Set<SourceOrigin>()) { $0.formUnion($1.waiting) }, reader = photoReader()
        materialsQueue.async { [weak self] in
            var problems = Dictionary(found.map { ($0.photo, $0.text) }) { first, _ in first }
            for photo in waiting where problems[photo] == nil {
                do { _ = try reader.find(photo) } catch { problems[photo] = error.localizedDescription }
            }
            DispatchQueue.main.async { self?.photoProblems = problems }
        }
    }

    // MARK: Session recovery

    private func startSession() {
        guard let session else { return }
        let (contents, note) = session.load()
        if let contents { show(contents) }
        show(note, of: session); sessionUnheard = true
        watchSession()
        // Pictures that could not be read are gone from the next file, so write it once.
        if contents != nil && note != nil { sessionChanged() }
        let workspace = NSWorkspace.shared.notificationCenter
        sessionObservers = [
            (.default, NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in self?.saveNow() }),
            (workspace, workspace.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
                if let self, !self.photoProblems.isEmpty { self.checkPhotos() }
            })]
    }
    private func show(_ note: String?, of session: SessionStore) {
        sessionNote = note; sessionProblem = session.unavailable; hasPreviousSession = session.hasPrevious
    }
    private func announceSession() { for text in [sessionProblem, sessionNote].compactMap({ $0 }) { announce(text) } }
    /// Announces what went wrong at launch, once there is a window that VoiceOver can read it from.
    func windowOpened() {
        guard sessionUnheard else { return }
        sessionUnheard = false; announceSession()
    }
    private func show(_ contents: SessionStore.Contents) {
        trials = contents.trials; favouriteTrials = contents.picks; groups = contents.groups; staleThumbnails = contents.stale
        nextTrialNumber = contents.nextNumber; nextGroupID = contents.nextGroup; setCount = contents.sets
        batchAspect = contents.aspect; trialsFolder = contents.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        gridSelection = contents.selection ?? visibleTrials.first?.id; stage = trials.isEmpty ? .material : .previews
        trialMessage = "Last session restored"
    }
    /// Asks Observation for the next change to anything that is saved, so no edit can be forgotten here.
    private func watchSession() {
        withObservationTracking { _ = (trials, favouriteTrials, groups, art, refinement, activeTrialID, batchAspect) } onChange: { [weak self] in self?.sessionChanged() }
    }
    private func sessionChanged() {
        sessionDirty = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.saveSession() }
    }
    private func saveSession() {
        guard let session, sessionDirty else { return }
        sessionDirty = false; watchSession()
        var contents = SessionStore.Contents(trials: trials, picks: favouriteTrials, groups: groups, nextNumber: nextTrialNumber, nextGroup: nextGroupID, sets: setCount,
                                             aspect: batchAspect, folder: trialsFolder?.path, selection: activeTrialID ?? gridSelection, stale: staleThumbnails)
        // The open preview is ahead of its stored copy.
        if let i = trials.firstIndex(where: { $0.id == activeTrialID }), trials[i].art != art || trials[i].refinement != refinement {
            contents.trials[i].art = art; contents.trials[i].refinement = refinement; contents.stale.insert(trials[i].id)
        }
        session.save(contents) { [weak self] problem in
            guard let self else { return }
            // Kept for the next change or for quitting to try again.
            if problem != nil { self.sessionDirty = true }
            let shown = problem ?? session.unavailable
            if let shown, self.sessionProblem == nil { self.announce(shown) }
            if self.sessionProblem != shown { self.sessionProblem = shown }
            self.hasPreviousSession = session.hasPrevious
        }
    }
    /// Saves any unsaved change and waits for it, for quitting.
    func saveNow() {
        if let session, !trials.isEmpty, !session.isSaved { sessionDirty = true } // Its folder was deleted.
        saveSession(); session?.finish()
    }
    var canStartFresh: Bool { session != nil && session?.unavailable == nil && !trials.isEmpty && !makingTrials && !exportingTrials }
    var canBringBack: Bool { hasPreviousSession && !makingTrials && !exportingTrials }
    /// Clears every preview and pick. The session stays on disk as the previous one, so
    /// `bringBackSession` can undo this.
    func startFresh() {
        guard canStartFresh, let session else { return }
        guard closeSession(), session.putAway() else { stage = .previews; error = Problem(title: "Couldn’t start fresh", message: "This session couldn’t be put away, so nothing was cleared."); return }
        beginWork(); sessionNote = nil
        replaceSession(with: SessionStore.Contents(aspect: batchAspect))
        trialMessage = ""; hasPreviousSession = true
    }
    /// Shows the previous session. The current one, if there is one, becomes the previous.
    func bringBackSession() {
        guard canBringBack, let session else { return }
        guard closeSession(), session.bringBack() else {
            stage = trials.isEmpty ? .material : .previews; hasPreviousSession = session.hasPrevious
            error = Problem(title: "Couldn’t bring back the previous session", message: "Nothing was changed."); return
        }
        beginWork()
        let (contents, note) = session.load()
        replaceSession(with: contents ?? SessionStore.Contents(aspect: batchAspect))
        if note == nil { finish("Previous session restored") }
        show(note, of: session); announceSession()
    }
    /// Leaves the open preview and saves everything. Returns whether that worked.
    private func closeSession() -> Bool {
        storeActiveTrial(); cancelPreview(); cancelPhotos(); activeTrialID = nil
        sessionDirty = true; saveSession()
        return session?.finish() == true
    }
    private func replaceSession(with contents: SessionStore.Contents) {
        art = Artwork(); preview = nil; history = []; future = []; refinementHistory = []; refinementFuture = []
        picksOnly = false; photoProblems = [:]; show(contents)
    }
}
