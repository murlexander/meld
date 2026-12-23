import Foundation

/// Everything of a recipe that can change while Live plays, as plain numbers, so that one look can
/// turn into another. A structure that a recipe doesn't have is present with an amount of 0.
struct LiveLook {
    // Composition
    var wave = 0.0, wavelength = 3.0, twist = 0.0, bulge = 0.0, centreX = 0.5, centreY = 0.5
    /// 0 is no mirror. Above 0 it covers this share at the right or the top, below 0 at the left or the bottom.
    var foldX = 0.0, foldY = 0.0
    // Structures
    var slits = 0.0, slitCell = 0.025, slitAngle = 0.0, slitReach = 0.3, slitWaves = 1.5, slitSqueeze = 0.5
    var mosaic = 0.0, mosaicCell = 0.035, mosaicAngle = 30.0, mosaicSqueeze = 0.6
    /// Blocks lie in one part of the picture. A reach of 100 covers everything, as in Meld.
    var blocks = 0.0, blockSize = 0.08, blockX = 0.5, blockY = 0.5, blockReach = 100.0, blockAngle = 0.0, blockLong = 1.0
    var dots = 0.0, dotMix = 0.8, dotCell = 0.035, dotAngle = 30.0, dotLines = 0.0
    // Colour
    var ink = SIMD3(0.02, 0.03, 0.07), paper = SIMD3(0.8, 0.75, 0.65)
    var mapMix = 0.0, mapKeeps = 0.0
    var stops = (SIMD3(0.0, 0, 0), SIMD3(0.17, 0.17, 0.17), SIMD3(0.33, 0.33, 0.33), SIMD3(0.5, 0.5, 0.5), SIMD3(0.67, 0.67, 0.67), SIMD3(0.83, 0.83, 0.83), SIMD3(1.0, 1, 1))
    var bandsMix = 0.0, bands = 6.0, hue = 0.0
    // Surface
    var saturation = 1.0, contrast = 1.0
    var motionMix = 0.0, motionLength = 0.03, motionAngle = 0.0, zoomMix = 0.0, zoomLength = 0.03
    var grain = 0.0, grainOverlay = 0.0

    /// The fields in groups that change at their own time, so that no moment is only a transition.
    enum Group: CaseIterable { case composition, mirror, structure, colour, surface }
    private static let width = MemoryLayout<LiveLook>.size / MemoryLayout<Double>.size
    private static func index(_ path: PartialKeyPath<LiveLook>) -> Int { MemoryLayout<LiveLook>.offset(of: path)! / MemoryLayout<Double>.size }
    private static let starts: [(Group, Int)] = [(.composition, 0), (.mirror, index(\.foldX)), (.structure, index(\.slits)), (.colour, index(\.ink)), (.surface, index(\.saturation))]
    private static func range(_ group: Group) -> Range<Int> {
        let i = starts.firstIndex { $0.0 == group }!
        return starts[i].1..<(i + 1 < starts.count ? starts[i + 1].1 : width)
    }

    /// Moves one group from `a` towards `b`.
    mutating func mix(_ group: Group, _ a: LiveLook, _ b: LiveLook, _ t: Double) {
        let range = Self.range(group)
        withUnsafeMutableBytes(of: &self) { out in withUnsafeBytes(of: a) { a in withUnsafeBytes(of: b) { b in
            let out = out.bindMemory(to: Double.self), a = a.bindMemory(to: Double.self), b = b.bindMemory(to: Double.self)
            for i in range { out[i] = a[i] + (b[i] - a[i]) * t }
        } } }
    }
}

extension LiveLook {
    init(_ art: Artwork) {
        let w = art.warp, e = art.effects, s = art.structure
        wave = w.wave; wavelength = w.wavelength; twist = w.twist; bulge = w.bulge; centreX = w.centerX; centreY = 1 - w.centerY
        // The larger side is kept, as in `Renderer.effects`.
        if e.symmetry == .vertical || e.symmetry == .both { foldX = e.splitX >= 0.5 ? 1 - e.splitX : -e.splitX }
        if e.symmetry == .horizontal || e.symmetry == .both { foldY = 1 - e.splitY >= 0.5 ? e.splitY : e.splitY - 1 }
        if s.active {
            switch s.kind {
            case .none: break
            case .slits: slits = 1; slitCell = s.cell; slitAngle = s.angle; slitReach = s.reach; slitWaves = s.waves; slitSqueeze = s.squeeze
            case .mosaic: mosaic = 1; mosaicCell = s.cell; mosaicAngle = s.angle; mosaicSqueeze = max(0.1, s.squeeze)
            case .halftone:
                dots = 1; dotMix = min(1, s.amount); dotCell = s.cell; dotAngle = s.angle; dotLines = s.lines ? 1 : 0
                ink = Self.linear(s.inks[0]); paper = Self.linear(s.inks[1])
            }
        }
        if w.pixel > 0.002 { blocks = 1; blockSize = max(0.002, w.pixel * 0.12) }
        let mix = min(1, max(0, e.colourMix))
        switch e.colour {
        case .none: break
        case .gradientMap, .paletteSwap:
            guard e.colours.count >= 2 else { break }
            mapMix = mix; mapKeeps = e.colour == .paletteSwap ? 1 : 0
            setStops(Array(e.colours.prefix(4)))
        case .posterize: bandsMix = mix; bands = Double(max(2, e.levels))
        case .hue: hue = e.hue * mix
        }
        saturation = w.saturation; contrast = w.contrast; grain = min(0.3, e.grain); grainOverlay = e.grainBlend == .overlay ? 1 : 0
        if e.blurAmount > 0.0001 {
            if e.blur == .motion { motionMix = min(1, e.blurMix); motionLength = min(0.1, e.blurAmount); motionAngle = e.blurAngle }
            if e.blur == .zoom { zoomMix = min(1, e.blurMix); zoomLength = min(0.1, e.blurAmount) }
        }
    }
    static func linear(_ ink: Ink) -> SIMD3<Double> { let c = Renderer.linear(ink); return SIMD3(c.x, c.y, c.z) }
    /// Two, three or four colours become seven, which holds each of them exactly.
    mutating func setStops(_ colours: [Ink]) {
        let c = colours.map(Self.linear)
        func at(_ i: Int) -> SIMD3<Double> {
            let x = Double(i) / 6 * Double(c.count - 1), low = min(c.count - 2, Int(x))
            return c[low] + (c[low + 1] - c[low]) * (x - Double(low))
        }
        stops = (at(0), at(1), at(2), at(3), at(4), at(5), at(6))
    }
    /// Places what would be too much on a wall. Even blocks over everything look like a broken video, so Live
    /// lays them as slanted dabs over one part beside the middle. Two mirrors at once make a butterfly, so
    /// one of them goes, and the other stays near its edge. A mirrored structure looks like a fault, so it has
    /// none. Strips are broad, like cut paper, because fine ones look like a broken video too. A blur never
    /// dissolves everything.
    mutating func stage(_ random: inout RecipeRandom) {
        let around = random.value(0...2 * .pi), side = random.pick([-1.0, 1.0]), slant = random.value(11...34), long = random.value(2...3.4), reach = random.value(0.2...0.3), size = random.value(0.024...0.042)
        if blocks > 0 { blockX = 0.5 + 0.3 * cos(around); blockY = 0.5 + 0.3 * sin(around); blockAngle = side * slant; blockLong = long; blockReach = reach; blockSize = min(blockSize, size) }
        let upright = random.value(0...1) < 0.6, share = random.value(0.18...0.32)
        if foldX != 0, foldY != 0 { if upright { foldY = 0 } else { foldX = 0 } }
        foldX = max(-share, min(share, foldX)); foldY = max(-share, min(share, foldY))
        if max(slits, mosaic, blocks, dots) > 0 { foldX = 0; foldY = 0 }
        let broad = random.value(0.05...0.09)
        if slits > 0 { slitCell = max(slitCell, broad); slitWaves = min(slitWaves, 1.3); slitSqueeze = max(slitSqueeze, 0.55) }
        motionMix = min(0.5, motionMix); zoomMix = min(0.45, zoomMix)
    }
    mutating func takeColour(from other: LiveLook) { mix(.colour, other, other, 1) }

    /// This look as the goal of a change from `old`. A structure that ends keeps its shape while it
    /// fades, and one that begins has its own shape from the start.
    func following(_ old: inout LiveLook) -> LiveLook {
        var new = self
        func pass(_ amount: WritableKeyPath<LiveLook, Double>, _ shape: [WritableKeyPath<LiveLook, Double>]) {
            if new[keyPath: amount] < 0.01 { for s in shape { new[keyPath: s] = old[keyPath: s] } }
            else if old[keyPath: amount] < 0.01 { for s in shape { old[keyPath: s] = new[keyPath: s] } }
        }
        pass(\.slits, [\.slitCell, \.slitAngle, \.slitReach, \.slitWaves, \.slitSqueeze])
        pass(\.mosaic, [\.mosaicCell, \.mosaicAngle, \.mosaicSqueeze])
        pass(\.blocks, [\.blockSize, \.blockX, \.blockY, \.blockReach, \.blockAngle, \.blockLong])
        pass(\.dots, [\.dotMix, \.dotCell, \.dotAngle, \.dotLines])
        pass(\.motionMix, [\.motionLength, \.motionAngle]); pass(\.zoomMix, [\.zoomLength])
        pass(\.bandsMix, [\.bands])
        // The wavelength always changes slowly, because Live has a little wave even where the recipe has none.
        if new.dots < 0.01 { new.ink = old.ink; new.paper = old.paper } else if old.dots < 0.01 { old.ink = new.ink; old.paper = new.paper }
        if new.mapMix < 0.01 { new.stops = old.stops; new.mapKeeps = old.mapKeeps } else if old.mapMix < 0.01 { old.stops = new.stops; old.mapKeeps = new.mapKeeps }
        // Strips, cells and streaks look the same after half a turn, so they take the short way.
        for angle in [\LiveLook.slitAngle, \.mosaicAngle, \.blockAngle, \.dotAngle, \.motionAngle] {
            new[keyPath: angle] = old[keyPath: angle] + TrialGenerator.wrap(new[keyPath: angle] - old[keyPath: angle], 90)
        }
        return new
    }
}
