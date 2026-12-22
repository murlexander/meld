import CoreImage

enum StructureKind: String, CaseIterable, Codable {
    case none, halftone, slits, mosaic
    var label: String { self == .none ? "Off" : rawValue.capitalized }
}
/// A repeating geometry that rebuilds the whole picture: printed dots or lines, strips that each
/// look at another place, or flat irregular cells. Sizes are fractions of the long edge, so a
/// preview and its export have the same cells.
struct Structure: Equatable {
    var kind = StructureKind.none
    /// Width of a dot cell, a strip or a mosaic cell.
    var cell = 0.03
    /// Turn of the dots, strips or cells, in degrees.
    var angle = 0.0
    /// Halftone: how much of the picture the two inks replace.
    var amount = 1.0
    /// Halftone: lines instead of dots.
    var lines = false
    /// Slits: how far the strips slide along their length, as a fraction of the long edge.
    var reach = 0.25
    /// Slits: waves of sliding across the picture.
    var waves = 1.5
    /// Slits: the share of its width that a strip shows. Mosaic: a cell's width over its length.
    var squeeze = 0.5
    /// Halftone: ink and paper.
    var inks: [Ink] = []

    static let cells = 0.012...0.1

    /// The look a structure starts with when it is chosen by hand.
    static func starting(_ kind: StructureKind, palette: [Ink]) -> Structure {
        var s = Structure(); s.kind = kind
        switch kind {
        case .none: break
        case .halftone: s.cell = 1 / 28.0; s.angle = 30; s.amount = 0.8; s.inks = inks(palette)
        case .slits: s.cell = 1 / 40.0
        case .mosaic: s.cell = 1 / 30.0; s.angle = 30; s.squeeze = 0.6
        }
        return s
    }
    var active: Bool {
        switch kind {
        case .none: return false
        case .halftone: return amount > 0.001 && inks.count == 2
        case .slits: return reach > 0.001 || squeeze < 0.999
        case .mosaic: return cell > 0.002
        }
    }
    /// A dark ink and a lighter paper from the palette, far enough apart to read as dark and light,
    /// without the black of a newspaper print. `turn` steps through four kinds of print: the
    /// palette's own strongest colour on pale paper, blue, the own colour on tinted darker paper,
    /// and green. Further turns start from the palette's next colours. Photographs are mostly
    /// warm, so without the blue and green nearly every halftone was brown on cream.
    static func inks(_ palette: [Ink], turn: Int = 0) -> [Ink] {
        func chroma(_ c: Ink) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
        let ordered = palette.sorted { chroma($0) > chroma($1) }
        let strong = ordered.isEmpty ? Ink(0.15, 0.2, 0.3) : ordered[turn / 4 % ordered.count]
        let grey = strong.luminance, dark = 0.26 / max(0.26, grey)
        func deepen(_ c: Double) -> Double { min(1, max(0, (grey + (c - grey) * 1.8) * dark)) }
        var ink = Ink(deepen(strong.r), deepen(strong.g), deepen(strong.b))
        // Printed reds are brick rather than signal red.
        ink.r = min(ink.r, max(ink.g, ink.b) + 0.26)
        let pale = (palette.max { $0.luminance < $1.luminance } ?? Ink(1, 1, 1)).mixed(with: Ink(0.98, 0.95, 0.88), amount: 0.6)
        switch turn % 4 {
        case 1: return [ink.mixed(with: Ink(0.05, 0.17, 0.38), amount: 0.75), pale.mixed(with: Ink(0.88, 0.92, 0.93), amount: 0.6)]
        case 2: return [ink.mixed(with: Ink(0.05, 0.06, 0.1), amount: 0.4), strong.mixed(with: Ink(0.66, 0.66, 0.6), amount: 0.7)]
        case 3: return [ink.mixed(with: Ink(0.03, 0.24, 0.22), amount: 0.75), pale.mixed(with: Ink(0.76, 0.82, 0.74), amount: 0.6)]
        default: return [ink, pale]
        }
    }
    /// Blur smears strips and printed lines into streaks.
    var blurs: Bool { kind == .slits || (kind == .halftone && lines) }
}
extension Structure: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Structure()
        kind = try c.value(.kind, d.kind); cell = try c.value(.cell, d.cell); angle = try c.value(.angle, d.angle)
        amount = try c.value(.amount, d.amount); lines = try c.value(.lines, d.lines)
        reach = try c.value(.reach, d.reach); waves = try c.value(.waves, d.waves); squeeze = try c.value(.squeeze, d.squeeze)
        inks = try c.value(.inks, d.inks)
    }
}

extension TrialGenerator {
    /// The structure of a new recipe in one of the three structured styles.
    static func structure(_ kind: StructureKind, random: inout RecipeRandom) -> Structure {
        var s = Structure(); s.kind = kind
        switch kind {
        case .none: break
        case .halftone:
            // Large cells only: small ones look like a print filter rather than shapes to paint.
            s.cell = 1 / random.value(15...38); s.lines = random.value(0...1) < 0.35
            s.angle = random.pick([0, 15, 30, 45, -30, 75]) + random.value(-4...4); s.amount = random.value(0.5...0.9)
        case .slits:
            s.cell = 1 / random.value(18...64); s.reach = random.value(0.22...0.42); s.waves = random.value(0.6...2.6)
            s.squeeze = random.value(0.25...0.7)
            s.angle = random.value(0...1) < 0.7 ? random.pick([0, 90]) : random.value(-60...60)
        case .mosaic:
            s.cell = 1 / random.value(16...46); s.squeeze = random.value(0.3...0.9); s.angle = random.value(-90...90)
        }
        return s
    }
    /// Halftone inks follow the picture's own colour treatment when it has one.
    static func inks(for effects: Effects, palette: [Ink], turn: Int = 0) -> [Ink] {
        let treated = (effects.colour == .gradientMap || effects.colour == .paletteSwap) && effects.colourMix > 0.001 && effects.colours.count >= 2
        return Structure.inks(treated ? effects.colours : palette, turn: turn)
    }
}

extension Renderer {
    /// `image` reduced to at most 800 pixels across, changed by `change`, which gets the reduced
    /// long edge and canvas, and enlarged again. Soft pictures look the same, and full-size blurs
    /// of a 4800-pixel image take far more memory.
    private static func reduced(_ image: CIImage, rect: CGRect, _ change: (CIImage, Double, CGRect) -> CIImage) -> CIImage {
        let long = max(rect.width, rect.height), f = min(1, 800 / long)
        let small = CGRect(x: 0, y: 0, width: (rect.width * f).rounded(.up), height: (rect.height * f).rounded(.up))
        return change(image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: f, y: f)), long * f, small)
            .cropped(to: small).clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1 / f, y: 1 / f)).cropped(to: rect)
    }
    private static func blurred(_ image: CIImage, _ radius: Double) -> CIImage {
        image.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(0.5, radius)])
    }
    /// Strips that each show a narrow part of the picture, slid along the strip by a sine curve.
    /// Reads beyond the picture reflect at its edges, so no border or gap enters.
    private static let slitKernel = CIWarpKernel(source: """
        kernel vec2 meldSlits(vec2 size, vec2 turn, vec4 p) {
            vec2 d = destCoord() - 0.5 * size;
            vec2 q = vec2(dot(d, turn), dot(d, vec2(-turn.y, turn.x)));
            float middle = (floor(q.x / p.x) + 0.5) * p.x;
            q = vec2(middle + (q.x - middle) * p.w, q.y + p.y * sin(6.2831853 * p.z * middle));
            vec2 s = vec2(q.x * turn.x - q.y * turn.y, q.x * turn.y + q.y * turn.x) + 0.5 * size;
            s = mod(s, 2.0 * size);
            return clamp(size - abs(s - size), vec2(0.5), size - 0.5);
        }
        """)!
    /// Every pixel takes the colour at the seed of its cell: the nearest of the jittered points
    /// around it, measured in turned axes that are shorter across than along.
    private static let mosaicKernel = CIWarpKernel(source: """
        float meldHash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
        kernel vec2 meldMosaic(vec2 centre, vec2 turn, vec2 cell, vec2 size) {
            vec2 d = destCoord() - centre;
            vec2 p = vec2(dot(d, turn), dot(d, vec2(-turn.y, turn.x))) / cell;
            vec2 g = floor(p); vec2 best = p; float nearest = 100.0;
            for (int j = -1; j <= 1; j++) { for (int i = -1; i <= 1; i++) {
                vec2 c = g + vec2(float(i), float(j));
                vec2 seed = c + 0.5 + 0.8 * (vec2(meldHash(c), meldHash(c + 37.0)) - 0.5);
                vec2 e = seed - p; float far = dot(e, e);
                if (far < nearest) { nearest = far; best = seed; }
            } }
            best = best * cell;
            return clamp(vec2(best.x * turn.x - best.y * turn.y, best.x * turn.y + best.y * turn.x) + centre, vec2(0.5), size - 0.5);
        }
        """)!
    /// How light the softened picture is against its wide surroundings, steepened, so darks become
    /// solid ink, lights plain paper, and dots appear between them, also in a photograph that is
    /// dark all over.
    private static let toneKernel = CIColorKernel(source: """
        kernel vec4 meldTone(__sample soft, __sample wide) {
            vec3 w = vec3(0.2126, 0.7152, 0.0722);
            float tone = pow(clamp(dot(soft.rgb, w), 0.0, 1.0), 0.4545), around = pow(clamp(dot(wide.rgb, w), 0.0, 1.0), 0.4545);
            return vec4(vec3(clamp(0.5 + 2.3 * (tone - mix(0.45, around, 0.65)), 0.0, 1.0)), 1.0);
        }
        """)!
    /// Dots or lines of ink that grow where the tone is dark, on paper.
    private static let halftoneKernel = CIColorKernel(source: """
        kernel vec4 meldHalftone(__sample s, __sample tone, vec4 ink, vec4 paper, vec2 centre, vec2 turn, vec4 p) {
            vec2 d = (destCoord() - centre) / p.x;
            vec2 q = 6.2831853 * vec2(dot(d, turn), dot(d, vec2(-turn.y, turn.x)));
            float screen = p.z > 0.5 ? 0.5 + 0.5 * cos(q.x) : 0.5 + 0.25 * (cos(q.x) + cos(q.y));
            float edge = 1.4 / p.x;
            float light = smoothstep(-edge, edge, tone.r * 1.2 - 0.1 - screen);
            return vec4(mix(s.rgb, mix(ink.rgb, paper.rgb, light), p.y), s.a);
        }
        """)!

    /// Slits and mosaic belong with the other distortions; halftone prints the finished picture.
    static func rebuild(_ s: Structure, _ image: CIImage, rect: CGRect, centre: CIVector) -> CIImage {
        guard s.active else { return image }
        let long = Double(max(rect.width, rect.height)), cell = s.cell * long, a = s.angle * .pi / 180
        let turn = CIVector(x: cos(a), y: sin(a)), size = CIVector(x: rect.width, y: rect.height)
        switch s.kind {
        case .none, .halftone: return image
        case .slits:
            return slitKernel.apply(extent: rect, roiCallback: { _, _ in rect }, image: image.clampedToExtent(),
                                    arguments: [size, turn, CIVector(x: cell, y: s.reach * long, z: s.waves / long, w: s.squeeze)])?.cropped(to: rect) ?? image
        case .mosaic:
            let length = cell / max(0.1, s.squeeze), soft = reduced(image, rect: rect) { small, long, _ in blurred(small, s.cell * 0.3 * long) }
            return mosaicKernel.apply(extent: rect, roiCallback: { _, r in r.insetBy(dx: -2 * length, dy: -2 * length) }, image: soft.clampedToExtent(),
                                      arguments: [centre, turn, CIVector(x: cell, y: length), size])?.cropped(to: rect) ?? image
        }
    }
    func halftone(_ s: Structure, _ image: CIImage, rect: CGRect, centre: CIVector) -> CIImage? {
        guard s.kind == .halftone, s.active else { return image }
        let long = Double(max(rect.width, rect.height)), a = s.angle * .pi / 180
        // The tone is drawn first, as a small picture of its own. As one more branch of a recipe
        // with waves and a blur, it exceeded the memory target and about one export in ten failed.
        var drawn: CGImage?
        let tone = Self.reduced(image, rect: rect) { small, long, canvas in
            drawn = context.createCGImage(small, from: canvas, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
            guard let drawn else { return small }
            let copy = CIImage(cgImage: drawn).clampedToExtent(), soft = Self.blurred(copy, s.cell * 0.35 * long)
            return Self.toneKernel.apply(extent: canvas, arguments: [soft, Self.blurred(copy, 0.2 * long)]) ?? soft
        }
        return drawn == nil ? nil : Self.halftoneKernel.apply(extent: rect, arguments: [
            image, tone, Self.linear(s.inks[0]), Self.linear(s.inks[1]), centre,
            CIVector(x: cos(a), y: sin(a)), CIVector(x: s.cell * long, y: min(1, s.amount), z: s.lines ? 1 : 0, w: 0)])
    }
}
