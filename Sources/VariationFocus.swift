import Foundation

/// What a row of variations changes. A focused row keeps everything else exactly as it is.
enum VariationFocus: String, CaseIterable {
    case everything, composition, colour, pattern
    static let single: [VariationFocus] = [.composition, .colour, .pattern]
    func title(_ base: String) -> String {
        self == .everything ? "Variations of \(base)" : "\(rawValue.capitalized) variations of \(base)"
    }
}

extension Artwork {
    /// This artwork with only the settings that belong to `focus` taken from a relative with the
    /// same layers. This is the one place that says which setting belongs to which focus. Which
    /// photographs are used, their opacity, blend and kind of mask, contrast and blur belong to
    /// none, so a focused row never changes them. A pattern's own two colours belong to both
    /// colour and pattern.
    func taking(_ focus: VariationFocus, from other: Artwork) -> Artwork {
        guard focus != .everything else { return other }
        var art = self
        for (i, from) in other.layers.enumerated() {
            // A pattern row may add a pattern to a picture without one.
            guard i < layers.count else { if focus == .pattern { art.layers.append(from) }; continue }
            let photo = layers[i].material == .image
            switch focus {
            case .composition where photo:
                art.layers[i].scale = from.scale; art.layers[i].rotation = from.rotation; art.layers[i].x = from.x; art.layers[i].y = from.y
                art.layers[i].stretch = from.stretch; art.layers[i].stretchAngle = from.stretchAngle; art.layers[i].tiles = from.tiles
                // A position means something else for each kind of mask.
                if from.mask == layers[i].mask {
                    art.layers[i].maskPosition = from.maskPosition; art.layers[i].maskSoftness = from.maskSoftness; art.layers[i].maskAngle = from.maskAngle
                    art.layers[i].maskX = from.maskX; art.layers[i].maskY = from.maskY
                }
            case .colour where !photo:
                art.layers[i].ink = from.ink; art.layers[i].paper = from.paper
            case .pattern where !photo:
                art.layers[i].material = from.material; art.layers[i].name = from.name; art.layers[i].frequency = from.frequency
                art.layers[i].scale = from.scale; art.layers[i].rotation = from.rotation; art.layers[i].x = from.x; art.layers[i].y = from.y
                art.layers[i].opacity = from.opacity; art.layers[i].blend = from.blend
                art.layers[i].ink = from.ink; art.layers[i].paper = from.paper
            default: break
            }
        }
        switch focus {
        case .everything: break
        case .composition:
            art.warp.wave = other.warp.wave; art.warp.wavelength = other.warp.wavelength
            art.warp.twist = other.warp.twist; art.warp.bulge = other.warp.bulge
            art.warp.centerX = other.warp.centerX; art.warp.centerY = other.warp.centerY
            art.effects.symmetry = other.effects.symmetry; art.effects.splitX = other.effects.splitX; art.effects.splitY = other.effects.splitY
            if structure.kind == .slits {
                art.structure.reach = other.structure.reach; art.structure.waves = other.structure.waves; art.structure.squeeze = other.structure.squeeze
            }
        case .colour:
            art.warp.saturation = other.warp.saturation
            art.effects.colour = other.effects.colour; art.effects.colourMix = other.effects.colourMix; art.effects.colours = other.effects.colours
            art.effects.levels = other.effects.levels; art.effects.hue = other.effects.hue
            art.structure.inks = other.structure.inks
        case .pattern:
            art.warp.pixel = other.warp.pixel
            art.effects.grain = other.effects.grain; art.effects.grainBlend = other.effects.grainBlend
            art.structure.cell = other.structure.cell; art.structure.angle = other.structure.angle
            art.structure.amount = other.structure.amount; art.structure.lines = other.structure.lines
            if structure.kind == .mosaic { art.structure.squeeze = other.structure.squeeze }
        }
        return art
    }
}

extension TrialGenerator {
    /// One relative that changes a single thing. Consecutive seeds, as in a row of 12, step
    /// through every combination of four choices and three ranges, so a row never repeats itself.
    static func vary(_ base: Artwork, only focus: VariationFocus, materials: [PreparedMaterial], seed: UInt64, amount: Double) -> Artwork {
        var random = RecipeRandom(seed: seed ^ 0x510e527fade682d1)
        let choice = Int(seed % 4), range = Int(seed % 3)
        var art: Artwork
        switch focus {
        case .everything: return vary(base, materials: materials, seed: seed, amount: amount)
        case .composition:
            art = base.taking(.composition, from: vary(base, materials: materials, seed: seed, amount: amount))
            // The full relative may have been placed for another photograph.
            for i in art.layers.indices where art.layers[i].material == .image { Coverage.fill(&art.layers[i], canvas: art.ratio) }
            if !withinBudget(art) { art.effects.symmetry = base.effects.symmetry }
        case .colour:
            art = recoloured(base, materials: materials, choice: choice, range: range, random: &random)
        case .pattern:
            art = base.taking(.pattern, from: vary(base, materials: materials, seed: seed, amount: amount))
            let colours = materials.first { material in base.layers.contains { $0.image === material.layer.image } }?.colours ?? SourcePalette.colours(nil)
            if art.structure.active {
                // The structure is this picture's pattern, so the row steps through its sizes and turns.
                art.structure.cell = min(Structure.cells.upperBound, max(Structure.cells.lowerBound, base.structure.cell * random.value([0.5...0.6, 0.8...1, 1.4...1.7][range])))
                art.structure.angle = wrap(base.structure.angle + Double(choice) * 45 + random.value(-5...5), 90)
                if art.structure.kind == .halftone { art.structure.lines = choice % 2 == 1 && art.effects.blur == .none; art.structure.amount = random.value(0.55...0.95) }
                if art.structure.kind == .mosaic { art.structure.squeeze = random.value([0.3...0.45, 0.5...0.65, 0.75...0.95][(range + choice) % 3]) }
            } else if !art.layers.contains(where: { $0.material != .image }) {
                art.layers.append(Layer(name: "", material: .noise, scale: 1.5))
            }
            if range == 2 { art.effects.grain = random.value(0.1...0.2) }
            // The row is about the pattern, so here it is plain to see: dark ink on a light photograph,
            // light paper on a dark one, and no shape too large or too fine to recognise.
            let light = base.layers.first { $0.material == .image }?.image?.mean ?? 0.5
            for i in art.layers.indices where art.layers[i].material != .image {
                art.layers[i].material = patternShapes[(choice + i) % patternShapes.count]; art.layers[i].name = art.layers[i].material.label
                art.layers[i].frequency = random.value(art.layers[i].material == .noise ? [2...2.6, 3.5...5, 8...12][range] : [5...8, 11...17, 24...36][range])
                art.layers[i].ink = i < base.layers.count ? base.layers[i].ink : colours[0]
                art.layers[i].paper = i < base.layers.count ? base.layers[i].paper : colours.last!
                // Every shape would look the same in two similar colours.
                if abs(art.layers[i].ink.luminance - art.layers[i].paper.luminance) < 0.35 {
                    art.layers[i].ink = colours[0].mixed(with: Ink(0.02, 0.02, 0.03), amount: 0.5)
                    art.layers[i].paper = colours.last!.mixed(with: Ink(0.98, 0.96, 0.91), amount: 0.5)
                }
                (art.layers[i].blend, art.layers[i].opacity) = light > 0.5 ? (.multiply, random.value(0.5...0.75)) : light < 0.25 ? (.screen, random.value(0.3...0.5)) : (.softLight, random.value(0.7...0.95))
                Coverage.fill(&art.layers[i], canvas: art.ratio)
            }
        }
        for i in art.layers.indices { art.layers[i].id = UUID() }
        return art
    }

    /// The same picture in other colours: each treatment in turn, with palettes from this
    /// session's photographs, the most colourful first.
    private static func recoloured(_ base: Artwork, materials: [PreparedMaterial], choice: Int, range: Int, random: inout RecipeRandom) -> Artwork {
        func colourful(_ palette: [Ink]) -> Double { palette.map { max($0.r, $0.g, $0.b) - min($0.r, $0.g, $0.b) }.max() ?? 0 }
        let photo = base.layers.first { $0.material == .image }?.image
        let palettes = materials.map { (own: $0.layer.image === photo, colours: $0.colours) }.sorted { colourful($0.colours) > colourful($1.colours) }
        let all = palettes.isEmpty ? [SourcePalette.colours(nil)] : palettes.map(\.colours), others = palettes.filter { !$0.own }.map(\.colours)
        let treatments: [ColourTreatment] = [.gradientMap, .paletteSwap, .posterize, .hue]
        let turns = [-45.0 ... -35, 12...18, 35...45, -20 ... -12, 24...30, -30 ... -24]
        var art = base
        // A treatment that would overload the picture gives way to the next, with a palette or
        // turn of its own; a hue shift always fits.
        for (step, treatment) in treatments[choice...].enumerated() {
            let pick = range + step * 3
            var next = base
            // Saturation applies after the treatment, so a greyscale picture needs it back first.
            next.warp.saturation = base.warp.saturation < 0.3 ? random.value(0.8...1.2)
                : min(1.8, max(0.4, base.warp.saturation + random.value([-0.35 ... -0.1, 0...0.15, 0.25...0.5][range])))
            let palette = all[pick % all.count]
            colour(treatment, &next.effects, palette: palette, others: others.isEmpty ? [] : [others[pick % others.count]], random: &random)
            if treatment == .gradientMap { next.effects.colourMix = random.value(0.75...1) }
            if treatment == .hue { next.effects.hue = random.value(turns[pick % turns.count]) }
            for i in next.layers.indices where next.layers[i].material != .image {
                next.layers[i].ink = random.pick(palette); next.layers[i].paper = palette.last!.mixed(with: Ink(0.98, 0.96, 0.91), amount: 0.5)
            }
            if base.structure.kind == .halftone {
                let turn = choice + range * 4
                next.structure.inks = Structure.inks(all[turn % all.count], turn: turn)
                next.warp.saturation = min(1.05, next.warp.saturation)
            }
            art = next
            if withinBudget(next) { break }
        }
        return art
    }
}
