import Foundation

/// What a control returns to: the value this preview was generated with. A layer or an effect that
/// was added since has no such value, so its controls return to their normal default.
/// `self` is the artwork being edited.
extension Artwork {
    func resetValue(_ path: KeyPath<Warp, Double>, generated: Artwork?) -> Double { (generated?.warp ?? Warp())[keyPath: path] }

    func resetValue(_ path: KeyPath<Layer, Double>, of layer: Layer, generated: Artwork?) -> Double {
        let mask: [PartialKeyPath<Layer>] = [\Layer.maskPosition, \Layer.maskSoftness, \Layer.maskAngle]
        // A position means something else for each kind of mask.
        if let original = generated?.layers.first(where: { $0.id == layer.id }), !mask.contains(path) || original.mask == layer.mask { return original[keyPath: path] }
        return path == \Layer.maskPosition ? layer.mask.startingPosition : Layer.starting(layer.material)[keyPath: path]
    }

    func resetValue(_ path: KeyPath<Structure, Double>, generated: Artwork?) -> Double {
        if let original = generated?.structure, original.kind == structure.kind { return original[keyPath: path] }
        return Structure.starting(structure.kind, palette: [])[keyPath: path]
    }

    func resetValue(_ path: KeyPath<Effects, Double>, generated: Artwork?) -> Double {
        let original = generated?.effects ?? Effects()
        let added: Bool
        switch path {
        case \Effects.colourMix, \Effects.hue: added = original.colour != effects.colour
        case \Effects.blurAmount, \Effects.blurMix, \Effects.blurAngle: added = original.blur != effects.blur
        default: added = false
        }
        guard added else { return original[keyPath: path] }
        switch path {
        case \Effects.colourMix: return 1
        case \Effects.hue: return Effects.startingHue
        case \Effects.blurAmount: return Effects.startingBlur.amount
        case \Effects.blurMix: return Effects.startingBlur.mix
        default: return 0
        }
    }
}
extension Effects {
    /// What a hue shift and a blur start with when they are chosen by hand.
    static let startingHue = 15.0, startingBlur = (amount: 0.03, mix: 0.6)
}
extension Layer {
    /// A layer as it is added by hand. A pattern starts blended with the picture below it.
    static func starting(_ material: Material) -> Layer {
        material == .image ? Layer(name: "", material: material) : Layer(name: material.label, material: material, opacity: 0.55, blend: .multiply)
    }
}
extension MaskKind {
    /// Where a mask starts when it is chosen by hand.
    var startingPosition: Double {
        switch self { case .none, .bright, .dark: return 0.5; case .linear: return 0; case .radial: return 0.3 }
    }
}

/// The groups of the Canvas tab. One that holds a setting in use starts open, so that no effect is hidden.
enum CanvasGroup: String, CaseIterable {
    case structure = "Structure", distortion = "Distortion", colour = "Colour", mirror = "Mirror", blur = "Blur and Grain"
    func inUse(_ art: Artwork) -> Bool {
        let warp = art.warp, effects = art.effects
        switch self {
        case .structure: return art.structure.kind != .none
        // The wave frequency and the centre do nothing on their own.
        case .distortion: return [warp.wave, warp.twist, warp.bulge, warp.pixel].contains { $0 != 0 }
        case .colour: return warp.saturation != 1 || warp.contrast != 1 || effects.colour != .none
        case .mirror: return effects.symmetry != .none
        case .blur: return effects.blur != .none || effects.grain != 0
        }
    }
}
