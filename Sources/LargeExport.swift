import AppKit

/// Export sizes offered in the save panels, as pixels on the longest side.
enum ExportSize: Int, CaseIterable {
    case standard = 2400, large = 4800
    var label: String {
        switch self { case .standard: return "2400 px · 20 cm at 300 dpi"; case .large: return "4800 px · 41 cm at 300 dpi" }
    }
    /// A labelled pop-up for a file panel's accessory area.
    static func picker(selected: ExportSize) -> (view: NSView, popup: NSPopUpButton) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: allCases.map(\.label))
        popup.selectItem(at: allCases.firstIndex(of: selected)!)
        popup.setAccessibilityLabel("Size")
        let row = NSStackView(views: [NSTextField(labelWithString: "Size:"), popup])
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        row.setFrameSize(row.fittingSize)
        return (row, popup)
    }
}

/// Exports above the 2400-pixel working copies. They read the original photographs again; a
/// working copy is never enlarged to stand in for one.
enum LargeExport {
    /// Longest side a photograph is decoded at, which bounds memory (171 MB for a 3:2 photo).
    static let decodeLimit = 8000
    enum Problem: Error { case unavailable(String), cancelled }

    /// The artwork with every visible photograph decoded again at the size the export shows it.
    static func prepare(_ art: Artwork, edge: Int, cancelled: () -> Bool) throws -> Artwork {
        // Layers that share a photograph share one decode, at the largest size any of them needs.
        var needs: [(image: SourceImage, edge: Double)] = []
        for layer in photos(art) {
            let need = shownEdge(layer, art: art, edge: edge)
            if let i = needs.firstIndex(where: { $0.image === layer.image }) { needs[i].edge = max(needs[i].edge, need) }
            else { needs.append((layer.image!, need)) }
        }
        var result = art
        for (image, need) in needs {
            if cancelled() { throw Problem.cancelled }
            guard let origin = image.origin else { throw Problem.unavailable("an image") }
            let url = URL(fileURLWithPath: origin.path)
            let target = min(Int(need.rounded(.up)), max(origin.nativeWidth, origin.nativeHeight), decodeLimit)
            // A loader per photograph: a shared one kept its RAW buffers and added about 1 GB to the peak.
            guard origin.unchanged, let detailed = autoreleasepool(invoking: { MaterialLoader().load(url, maximum: target) })?.layer.image,
                  detailed.origin?.development == origin.development,
                  // It may have changed again while it was decoded.
                  detailed.origin?.bytes == origin.bytes, detailed.origin?.modified == origin.modified else { throw Problem.unavailable(url.lastPathComponent) }
            for i in result.layers.indices where result.layers[i].image === image { result.layers[i].image = detailed }
        }
        return result
    }
    /// Photograph pixels per exported pixel, for the visible photograph with the fewest; at most
    /// 1. Below 1 the export enlarges a photograph.
    static func detail(_ art: Artwork, edge: Int) -> Double {
        photos(art).map { layer in
            let pixels = layer.image!.pixels
            return Double(max(pixels.width, pixels.height)) / shownEdge(layer, art: art, edge: edge)
        }.reduce(1, min)
    }
    private static func photos(_ art: Artwork) -> [Layer] {
        art.layers.filter { $0.visible && $0.opacity > 0 && $0.material == .image && $0.image != nil }
    }
    /// The longest side of the whole photograph as placed on an export, in exported pixels.
    private static func shownEdge(_ layer: Layer, art: Artwork, edge: Int) -> Double {
        let canvas = Renderer.size(art, longEdge: edge), pixels = layer.image!.pixels
        let fit = max(Double(canvas.w) / Double(pixels.width), Double(canvas.h) / Double(pixels.height))
        return Double(max(pixels.width, pixels.height)) * fit * layer.scale / Double(max(1, layer.tiles)) * max(1, layer.stretch)
    }
}
