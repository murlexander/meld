import Foundation
import simd

/// What can be done while Live plays. The raw values are used in `--cues` and in performance files.
enum LiveCue: String, Codable, CaseIterable {
    case next, hold, calmer, wilder, palette, black, sound
}
/// A cue with its time in seconds from the start.
struct LiveCueAt: Codable, Equatable { var at: Double, cue: LiveCue }

/// How a performance is played. With the same material, settings and cues it looks the same again.
struct LiveSettings: Codable, Equatable {
    var seed: UInt64 = 1
    /// Seconds that a picture lasts, about. It is always changing, also in between.
    var change = 30.0
    /// 0 is calm and 1 is wild: how fast and how far everything moves.
    var wild = 0.4
    /// For Reduce Motion: slower, longer and with less turning.
    var slow = false
    static let changes = 5.0...600.0
}

/// One picture for Live: the recipe, and its photographs on the graphics card.
struct LivePicture {
    let art: Artwork
    let title: String
    /// By layer.
    let photographs: [UUID: LivePhotograph]
    let palettes: [[Ink]]
    /// The numbers of its photographs or of its recipe in the material.
    var uses: [Int] = [0]
}
/// Gives the pictures in their order, for ever.
protocol LiveMaterial: AnyObject {
    /// The picture at a place in the order. It may read photographs, so it can take a while. Called on one
    /// queue at a time. The same place and the same `using` always give the same picture. Without `using`,
    /// the material takes what it can read.
    func picture(_ place: Int, using: [Int]?) throws -> LivePicture
    /// How many places in a row can fail before there is nothing at all to show.
    var choices: Int { get }
    /// Whether it may wait for a drive as long as that takes. In a window it may not.
    var patient: Bool { get set }
    /// What is missing at the moment, in a sentence.
    var lost: String? { get }
}

/// The performance. It moves in steps of 1/120 second and draws nothing: `frame` gives the renderer
/// what to draw. Everything random comes from the seed, so the frame rate makes no difference.
final class LiveShow {
    static let rate = 120
    struct Sheet {
        let layer: Layer, photograph: LivePhotograph?, ground: SIMD3<Double>?
        /// When it starts to arrive and how long that takes, as parts of the passage.
        let delay: Double, length: Double
        let seed: Double, darksFirst: Bool, softness: Double
        /// Where in the show it was laid down, for its own slow drift.
        let born: Double
        /// Seconds that its picture takes to arrive, and how much of that is over.
        let passage: Double
        var progress = 0.0
        var arrived: Double { let t = min(1, max(0, (progress - delay) / length)); return 0.65 * t + 0.35 * LiveShow.ease(t) }
    }
    let settings: LiveSettings
    private let ready: (Int) -> LivePicture?
    private(set) var tick = 0
    var time: Double { Double(tick) / Double(Self.rate) }

    private(set) var sheets: [Sheet] = []
    private(set) var look = LiveLook()
    private var from = LiveLook(), goal = LiveLook()
    /// The number of the picture that is arriving or has arrived.
    private(set) var index = -1
    /// The steps at which the pictures started, and those of an earlier performance to follow.
    private(set) var starts: [Int] = []
    private let given: [Int]
    /// The step at which that performance ended. Until then only its own pictures come: another one may have been late.
    private let ended: Int
    /// A picture that is ready but has to wait until there is room for its sheets.
    private var coming: LivePicture?
    /// How a picture comes and how long it stays. Two in a row are never alike.
    enum Tempo: CaseIterable {
        case long, slow, even, quick
        /// Its length as a share of the setting, how much of that it takes to arrive, and how fast things
        /// flow in the meantime.
        var shape: (lasts: Double, arrives: Double, pace: Double) {
            switch self {
            case .long: return (1.75, 0.34, 0.72)
            case .slow: return (1.2, 0.9, 0.9)
            case .even: return (0.85, 0.62, 1.1)
            case .quick: return (0.5, 0.5, 1.5)
            }
        }
    }
    private(set) var tempo = Tempo.even
    private var pace = 1.0
    private var passage = 1.0, passageLength = 1.0, hurry = 1.0
    private var started = 0.0, lasts = 0.0
    private var nextWanted = false
    private var tintFrom = LiveLook(), tintGoal = LiveLook(), tint = 1.0, tintLength = 1.0, tints = 0
    private var palettes: [[Ink]] = []

    private(set) var held = false, black = false
    private var blackness = 0.0
    /// When a video ends. The picture goes to black before it.
    var end: Double?
    static let ending = 2.5
    private(set) var wild: Double
    private var wildNow: Double
    /// How far everything has flowed, in seconds at ordinary speed.
    private(set) var flow = 0.0
    var sound = LiveSound.Levels()
    /// The cues as they took effect.
    private(set) var log: [LiveCueAt] = []

    static let mostSheets = 18, mostLayers = 6

    /// `ready` returns a picture once its photographs are read, or nil while they aren't.
    init(_ settings: LiveSettings, starts: [Int] = [], ended: Int = 0, ready: @escaping (Int) -> LivePicture?) {
        self.settings = settings; self.ready = ready; given = starts; self.ended = starts.isEmpty ? 0 : ended
        wild = settings.wild; wildNow = settings.wild
    }

    // MARK: Playing

    func press(_ cue: LiveCue) {
        log.append(LiveCueAt(at: time, cue: cue))
        switch cue {
        case .next: nextWanted = true
        case .hold: held.toggle()
        case .calmer: wild = max(0, wild - 0.1)
        case .wilder: wild = min(1, wild + 0.1)
        case .black: black.toggle()
        case .palette: turnPalette()
        case .sound: break // Its owner starts and stops the sound.
        }
    }
    private func chance(_ salt: UInt64) -> RecipeRandom { RecipeRandom(seed: settings.seed &* 0x9e37_79b9_7f4a_7c15 ^ salt &* 0xbf58_476d_1ce4_e5b9) }

    func step() {
        let dt = 1 / Double(Self.rate)
        wildNow += (wild - wildNow) * dt * 0.8
        pace += (tempo.shape.pace - pace) * dt * 0.4
        let speed = (0.4 + 1.5 * wildNow) * pace * (settings.slow ? 0.35 : 1) * (1 + sound.presence * (0.9 * sound.swell - 0.45))
        flow += speed * dt
        blackness = min(1, max(0, blackness + (black ? dt : -dt) / 2.5))

        // A picture that is asked for while another arrives lets that one finish sooner, and so does one
        // that may have no room yet. This follows from the show alone, so that a video hurries like the window.
        let covered = passage >= 0.72
        let full = sheets.count + Self.mostLayers > Self.mostSheets
        hurry += ((nextWanted && (!covered || full) ? 4 : 1) - hurry) * dt * 4
        passage += dt * hurry / passageLength
        advance()
        let due = index + 1 < given.count ? tick >= given[index + 1] : tick < ended ? false : index < 0 || nextWanted && covered || !held && passage >= 1.02 && time - started >= lasts
        if due || coming != nil, let picture = coming ?? ready(index + 1) {
            // Nothing that can still be seen is taken away to make room.
            if sheets.count + min(Self.mostLayers, max(1, picture.art.layers.count)) <= Self.mostSheets { coming = nil; begin(picture, asked: nextWanted) } else { coming = picture }
        }
        tick += 1
    }

    private func begin(_ picture: LivePicture, asked: Bool) {
        index += 1; starts.append(tick)
        var random = chance(UInt64(index) &+ 101)
        tempo = random.pick(Tempo.allCases.filter { index == 0 ? $0 == .even : $0 != tempo })
        let shape = tempo.shape
        lasts = max(4, settings.change * shape.lasts * random.value(0.88...1.14) * (1.2 - 0.5 * wild)) * (settings.slow ? 1.6 : 1)
        if index == 0 { lasts *= 0.4 }
        started = time; nextWanted = false; hurry = 1
        // A picture that was asked for comes sooner.
        passageLength = index == 0 ? 0.5 : max(settings.slow ? 5 : 3, asked ? min(4.5 + 3.5 * shape.arrives, lasts * 0.9) * (settings.slow ? 1.6 : 1) : min(90, lasts * shape.arrives))
        passage = 0
        palettes = picture.palettes
        let art = picture.art
        var target = LiveLook(art)
        target.stage(&random)
        if index == 0 { look = target; from = target; goal = target }
        else { from = look; goal = target.following(&from) }
        tintFrom = from; tintGoal = goal; tint = 0; tintLength = passageLength * 1.05

        var visible = art.layers.filter { $0.visible && $0.opacity > 0 && ($0.material != .image || picture.photographs[$0.id] != nil) }
        if visible.isEmpty { visible = [Layer(name: "Plain", material: .noise, opacity: 0)] }
        let darks = random.value(0...1) < 0.5, ground = LiveLook.linear(art.background)
        for (i, layer) in visible.prefix(Self.mostLayers).enumerated() {
            sheets.append(Sheet(layer: layer, photograph: picture.photographs[layer.id], ground: i == 0 ? ground : nil,
                                delay: i == 0 ? 0 : 0.4 + 0.1 * Double(i - 1), length: i == 0 ? 0.97 : 0.55, seed: random.value(0...40),
                                darksFirst: i == 0 ? darks : !darks, softness: random.value(0.12...0.24), born: flow, passage: passageLength))
        }
    }

    static func ease(_ t: Double) -> Double { let t = min(1, max(0, t)); return t * t * (3 - 2 * t) }
    private func advance() {
        for i in sheets.indices { sheets[i].progress += hurry / Double(Self.rate) / sheets[i].passage }
        // Whatever lies under a sheet that covers everything is gone.
        if let last = sheets.lastIndex(where: { $0.ground != nil && $0.arrived >= 1 }), last > 0 { sheets.removeFirst(last) }

        look.mix(.composition, from, goal, Self.ease(passage / 0.95))
        look.mix(.mirror, from, goal, Self.ease((passage - 0.15) / 0.75))
        look.mix(.surface, from, goal, Self.ease(passage))
        // The old structure loosens first and the new one closes in later.
        look.mix(.structure, from, goal, Self.ease(passage / 0.9))
        for amount in [\LiveLook.slits, \.mosaic, \.blocks, \.dots] {
            let a = from[keyPath: amount], b = goal[keyPath: amount]
            look[keyPath: amount] = a + (b - a) * Self.ease(b < a ? passage / 0.7 : (passage - 0.35) / 0.7)
        }
        tint += hurry / Double(Self.rate) / tintLength
        look.mix(.colour, tintFrom, tintGoal, Self.ease(tint - 0.05))
    }
    /// Another colouring of the picture on screen, from the photographs in it.
    private func turnPalette() {
        tints += 1
        var random = chance(UInt64(index + 1) &* 7919 &+ UInt64(tints)), effects = Effects()
        let own = palettes.isEmpty ? SourcePalette.colours(nil) : random.pick(palettes), others = palettes.filter { $0 != own }
        TrialGenerator.colour(tints % 3 == 0 ? .paletteSwap : .gradientMap, &effects, palette: own, others: others, random: &random)
        var art = Artwork(); art.effects = effects
        var new = LiveLook(art)
        // A print takes its inks from the same colours.
        let inks = Structure.inks(effects.colours, turn: tints)
        new.ink = LiveLook.linear(inks[0]); new.paper = LiveLook.linear(inks[1])
        tintFrom = look
        var kept = goal; kept.takeColour(from: new)
        tintGoal = kept; tint = 0.05; tintLength = settings.slow ? 9 : 4.5
    }
    /// Whether the picture has arrived and only drifts, for tests and the contact sheet.
    var resting: Bool { passage >= 0.98 }

    // MARK: What to draw

    func frame(width: Int, height: Int, seconds: Double) -> LiveFrame {
        let long = Double(max(width, height)), size = SIMD2(Double(width) / long, Double(height) / long), ratio = size.x / size.y
        let w = wildNow, s = sound, listening = s.presence
        let far = settings.slow ? 0.5 : 1.0
        /// A slow wave of its own for everything that drifts.
        func sway(_ salt: Double, _ period: Double) -> Double { sin(2 * .pi * (flow / period + salt * 0.6180339887)) }
        var l = LiveUniforms.Look()
        func f(_ v: Double) -> Float { Float(v) }
        func turn(_ degrees: Double) -> (Float, Float) { (f(cos(degrees * .pi / 180)), f(sin(degrees * .pi / 180))) }

        l.canvas = .init(f(size.x), f(size.y), f(1 / long), f(Double(settings.seed % 97)))
        // Even a still recipe is a little liquid.
        // The hard edges of strips and cells would sweep to and fro over the same places with every beat, so
        // the beat pushes them less.
        let push = listening * (1 - 0.75 * min(1, max(look.slits, look.mosaic)))
        let wave = look.wave * (0.6 + w) * (1 + 0.25 * sway(1, 37)) + (0.012 + 0.05 * w) * far + push * 0.13 * s.mid * (0.5 + w)
        l.wave = .init(f(wave * 0.35), f(look.wavelength * (1 + 0.05 * sway(2, 71))), f(flow * 0.21), f(-flow * 0.17))
        let twist = look.twist * (0.72 + 0.7 * w) * (1 + 0.3 * sway(3, 43)) * (1 + 0.45 * push * (s.low - 0.4)) + 0.22 * w * far * sway(4, 53)
        let bulge = look.bulge + (0.05 + 0.16 * w) * sway(5, 31) * far + push * 0.32 * (s.low - 0.3)
        let centre = SIMD2(look.centreX + 0.09 * sway(6, 61), look.centreY + 0.09 * sway(7, 47)) * size
        l.centre = .init(f(centre.x), f(centre.y), f(twist * far), f(min(0.85, max(-0.85, bulge))))
        // The fold wanders, but never past the middle, where the kept side would change.
        func fold(_ v: Double, _ salt: Double) -> Float { f(v == 0 ? 0 : max(-0.5, min(0.5, v * (1 + 0.05 * sway(salt, 67))))) }
        l.fold = .init(fold(look.foldX, 8), fold(look.foldY, 9), f(Double(sheets.count)), 4)

        let loud = 1 + listening * (0.55 * s.loud - 0.38)
        var a = turn(look.slitAngle + 3 * sway(10, 83))
        l.slit = .init(f(look.slitCell), f(look.slitReach * (0.8 + 0.4 * w) * (1 + 0.4 * push * (s.low - 0.35))), f(look.slitWaves * (1 + 0.08 * sway(11, 59))), f(look.slitSqueeze))
        l.slitTurn = .init(a.0, a.1, f(min(1, look.slits * loud)), f(flow * 0.12))
        a = turn(look.mosaicAngle + 6 * sway(12, 97))
        l.mosaic = .init(f(look.mosaicCell), f(look.mosaicCell / max(0.1, look.mosaicSqueeze)), f(min(1, look.mosaic * loud)), f(flow * (0.22 + 0.2 * w)))
        // A mirror's line is soft and winds a little, so it reads as a reflection and not as a fold.
        l.mosaicTurn = .init(a.0, a.1, 0.045, 0.028)
        l.block = .init(f(look.blockSize), f(min(1, look.blocks * loud)), 0.7, f(flow * 0.3))
        l.blockAt = .init(f((look.blockX + 0.05 * sway(15, 101)) * size.x), f((look.blockY + 0.05 * sway(16, 83)) * size.y), f(look.blockReach * (1 + 0.12 * sway(17, 59))), f(look.blockLong))
        a = turn(look.blockAngle + 3 * sway(18, 113)); l.blockTurn = .init(a.0, a.1, 0, 0)
        a = turn(look.dotAngle + 4 * sway(13, 89))
        l.screen = .init(f(look.dotCell), f(look.dotMix), f(look.dotLines), f(listening * (0.16 * s.high - 0.14 * s.low)))
        l.screenTurn = .init(a.0, a.1, 0, 0)
        func colour(_ c: SIMD3<Double>, _ last: Double = 1) -> SIMD4<Float> { .init(f(c.x), f(c.y), f(c.z), f(last)) }
        l.ink = colour(look.ink, look.dots); l.paper = colour(look.paper)
        a = turn(look.motionAngle + 8 * sway(14, 73))
        l.blur = .init(f(look.motionMix), f(look.motionLength), a.0, a.1)
        l.zoom = .init(f(look.zoomMix), f(look.zoomLength), 0, 0)
        l.map = .init(f(look.mapMix), f(look.mapKeeps), f(look.bandsMix), f(look.bands))
        l.tone = .init(f(look.saturation * (1 + 0.12 * (w - 0.4)) + 0.22 * listening * s.high), f(look.contrast), f(look.hue * .pi / 180), f((1 - Self.ease(blackness)) * (end.map { Self.ease(($0 - time) / Self.ending) } ?? 1)))
        l.finish = .init(f(look.grain), f(look.grainOverlay), f(LiveLight.rise), f(seconds))
        let g = look.stops
        l.stops = (colour(g.0), colour(g.1), colour(g.2), colour(g.3), colour(g.4), colour(g.5), colour(g.6))

        let breath = push * 0.05 * s.low
        let drawn = sheets.map { sheet -> LiveUniforms.Sheet in
            var layer = sheet.layer
            let age = flow - sheet.born, salt = sheet.seed
            func drift(_ n: Double, _ period: Double) -> Double { sin(2 * .pi * (age / period + n * 0.37 + salt)) - sin(2 * .pi * (n * 0.37 + salt)) }
            // Slowly closer and farther, never so far that an edge shows.
            layer.scale *= 1 + (0.06 + 0.14 * w) * far * (0.5 - 0.5 * cos(2 * .pi * age / 58)) + breath
            layer.rotation += (2 + 9 * w) * far * 0.5 * drift(1, 79)
            layer.x += (0.02 + 0.07 * w) * far * drift(2, 67); layer.y += (0.02 + 0.07 * w) * far * drift(3, 53)
            return LiveUniforms.Sheet(layer, photograph: sheet.photograph, size: size, ratio: ratio, pixel: 1 / long, ground: sheet.ground,
                                      seep: .init(f(sheet.arrived), f(sheet.softness), sheet.darksFirst ? 1 : 0, f(sheet.seed)))
        }
        return LiveFrame(look: l, sheets: drawn, photographs: sheets.map(\.photograph))
    }
}

/// What the renderer draws in one frame.
struct LiveFrame {
    var look: LiveUniforms.Look
    var sheets: [LiveUniforms.Sheet]
    var photographs: [LivePhotograph?]

    /// A recipe standing still, to compare Live with `Renderer`.
    init(still art: Artwork, photographs: [UUID: LivePhotograph], width: Int, height: Int) {
        let show = LiveShow(LiveSettings(seed: 0, wild: 0.4)) { _ in LivePicture(art: art, title: "", photographs: photographs, palettes: []) }
        show.step()
        self = show.frame(width: width, height: height, seconds: 1)
        let l = LiveLook(art), long = Double(max(width, height)), size = SIMD2(Double(width) / long, Double(height) / long)
        // Core Image takes the slope of Meld's displacement map, not its value, so a wave moves a still by
        // a pixel or two at most. Live gives it the reach it was written for.
        look.wave = .zero; look.block.z = 0; look.blockAt.z = 100; look.blockAt.w = 1; look.blockTurn.x = 1; look.blockTurn.y = 0
        look.block.x = Float(l.blockSize); look.mosaicTurn.z = 0; look.mosaicTurn.w = 0
        look.centre = .init(Float(l.centreX * size.x), Float(l.centreY * size.y), Float(l.twist), Float(l.bulge))
        look.slit.x = Float(l.slitCell); look.slit.w = Float(l.slitSqueeze); look.slit.y = Float(l.slitReach); look.slit.z = Float(l.slitWaves); look.slitTurn.w = 0; look.mosaic.w = 0; look.canvas.w = 0
        func turn(_ degrees: Double) -> (Float, Float) { (Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))) }
        var a = turn(l.slitAngle); look.slitTurn.x = a.0; look.slitTurn.y = a.1
        a = turn(l.mosaicAngle); look.mosaicTurn.x = a.0; look.mosaicTurn.y = a.1
        a = turn(l.dotAngle); look.screenTurn.x = a.0; look.screenTurn.y = a.1
        a = turn(l.motionAngle); look.blur.z = a.0; look.blur.w = a.1
        look.fold.x = Float(l.foldX); look.fold.y = Float(l.foldY); look.blur.x = Float(l.motionMix); look.zoom.x = Float(l.zoomMix); look.tone.x = Float(l.saturation); look.finish.z = 1000
        for i in sheets.indices { sheets[i].seep.x = 1 }
    }
    init(look: LiveUniforms.Look, sheets: [LiveUniforms.Sheet], photographs: [LivePhotograph?]) { self.look = look; self.sheets = sheets; self.photographs = photographs }
}

/// How fast light may rise.
enum LiveLight {
    /// Relative luminance per second, for the whole picture. A flash is a rise and a fall of at least
    /// 0.1, so there can never be more than 1.6 in a second.
    static let rise = 0.16

    /// The most flashes in any one second, as WCAG 2.2 counts them: pairs of opposing changes in relative
    /// luminance of 0.1 or more, where the darker one is below 0.8.
    static func flashes(_ light: [Float], fps: Double) -> Int {
        var extreme = light.first ?? 0, rising = false, turns: [Int] = []
        for (i, now) in light.enumerated() {
            if rising ? now > extreme : now < extreme { extreme = now }
            else if abs(now - extreme) >= 0.1, min(now, extreme) < 0.8 { rising.toggle(); turns.append(i); extreme = now }
        }
        var most = 0, first = 0
        for (last, turn) in turns.enumerated() {
            while Double(turn - turns[first]) >= fps { first += 1 }
            most = max(most, (last - first + 1) / 2)
        }
        return most
    }
}

/// The same layout as the structures in `LiveShaders`.
enum LiveUniforms {
    struct Look {
        var canvas = SIMD4<Float>(), wave = SIMD4<Float>(), centre = SIMD4<Float>(), fold = SIMD4<Float>()
        var slit = SIMD4<Float>(), slitTurn = SIMD4<Float>(), mosaic = SIMD4<Float>(), mosaicTurn = SIMD4<Float>(), block = SIMD4<Float>(), blockAt = SIMD4<Float>(), blockTurn = SIMD4<Float>()
        var screen = SIMD4<Float>(), screenTurn = SIMD4<Float>(), ink = SIMD4<Float>(), paper = SIMD4<Float>()
        var blur = SIMD4<Float>(), zoom = SIMD4<Float>(), map = SIMD4<Float>(), tone = SIMD4<Float>(), finish = SIMD4<Float>()
        var stops = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
        var screenSize = SIMD4<Float>()
    }
    struct Sheet {
        var row0 = SIMD4<Float>(), row1 = SIMD4<Float>(), info = SIMD4<Float>(), mask = SIMD4<Float>(), maskAt = SIMD4<Float>()
        var ink = SIMD4<Float>(), paper = SIMD4<Float>(), seep = SIMD4<Float>(), more = SIMD4<Float>(), ground = SIMD4<Float>()

        /// `Renderer.render`'s placement the other way round: from the canvas, in long edges from its
        /// lower left corner, to the picture.
        init(_ layer: Layer, photograph: LivePhotograph?, size: SIMD2<Double>, ratio: Double, pixel: Double, ground: SIMD3<Double>?, seep: SIMD4<Float>) {
            let image = layer.material == .image
            let extent = photograph.map { SIMD2(Double($0.width), Double($0.height)) } ?? size
            let fit = max(size.x / extent.x, size.y / extent.y) * layer.scale / Double(image ? max(1, layer.tiles) : 1)
            func turn(_ degrees: Double) -> simd_double2x2 { let a = degrees * .pi / 180; return simd_double2x2(rows: [.init(cos(a), -sin(a)), .init(sin(a), cos(a))]) }
            let along = turn(layer.stretchAngle), stretch = along * simd_double2x2(diagonal: .init(max(0.01, layer.stretch), 1)) * along.transpose
            let inverse = (stretch * turn(layer.rotation) * fit).inverse
            let centre = SIMD2(size.x * (0.5 + layer.x), size.y * (0.5 - layer.y))
            let move = extent / 2 - inverse * centre
            func row(_ i: Int) -> SIMD4<Float> {
                // A photograph is read from 0 to 1 and from its top.
                let by = image ? 1 / extent[i] : 1, flip = image && i == 1 ? -1.0 : 1
                return .init(Float(inverse[0][i] * by * flip), Float(inverse[1][i] * by * flip), Float((image && i == 1 ? 1 : 0) + move[i] * by * flip), 0)
            }
            row0 = row(0); row1 = row(1)
            let blend = Float(Blend.allCases.firstIndex(of: layer.blend)!), kind = Float(Material.allCases.firstIndex(of: layer.material)!)
            info = .init(image && photograph == nil ? 6 : kind, blend, Float(layer.opacity), ground == nil ? 0 : 1)
            self.ground = ground.map { .init(Float($0.x), Float($0.y), Float($0.z), 1) } ?? .init()
            self.seep = seep
            func srgb(_ c: Ink) -> SIMD4<Float> { .init(Float(c.r), Float(c.g), Float(c.b), 1) }
            ink = srgb(layer.ink); paper = srgb(layer.paper)
            more = .init(Float(1 / layer.frequency), Float(pixel / fit), 0, 0)
            let soft = max(0.01, layer.maskSoftness), at = layer.maskPosition
            switch layer.mask {
            case .none: break
            case .bright, .dark: mask = .init(1, Float(at - soft), Float(at + soft), layer.mask == .dark ? 1 : 0)
            case .linear:
                let a = layer.maskAngle * .pi / 180
                mask = .init(2, Float(at - soft), Float(at + soft), 0)
                maskAt = .init(Float(size.x / 2), Float(size.y / 2), Float(cos(a) / size.y), Float(sin(a) / size.y))
            case .radial:
                mask = .init(3, Float(at - soft), Float(at + soft), 1)
                maskAt = .init(Float(size.x * layer.maskX), Float(size.y * (1 - layer.maskY)), 0, 0)
            }
        }
    }
}
