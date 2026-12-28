import AppKit

/// Checks for what a performance could do unnoticed: flash too much, listen without being asked, or be
/// lost or replayed wrongly. The microphone is never used.
@MainActor
enum LiveTests {
    private static let small = LiveFilm.Shape(width: 320, height: 180), check = SelfTest.check

    static func run(output: URL) throws {
        let root = try SelfTest.folder("live", in: output), photos = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for i in 0..<6 { try photograph(i).write(to: photos.appendingPathComponent("Photo \(i).png")) }
        let urls = try MaterialLoader.scan(photos).urls, renderer = try LiveRenderer()
        try light(urls, renderer)
        try replay(urls, renderer, root)
        try kept(urls, renderer, root)
    }
    /// Soft colours with a pattern over them, so there are large shapes and fine detail.
    private static func photograph(_ i: Int) throws -> Data {
        let w = 1200, h = 800 + i * 40, hue = Double(i) / 6
        let context = Renderer.canvas(w: w, h: h)!, colours = [0.0, 0.3, 0.62].map { NSColor(hue: (hue + $0).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.25 + $0, alpha: 1).cgColor }
        context.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colours as CFArray, locations: nil)!, start: .zero, end: CGPoint(x: w, y: h), options: [])
        let layer = Layer(name: "", material: [Material.stripes, .dots, .rings][i % 3], frequency: Double(5 + i * 2), ink: Ink(0.1, 0.12, 0.2), paper: Ink(0.95, 0.9, 0.8))
        context.setAlpha(0.45); context.draw(Renderer.pattern(layer, w: w, h: h)!, in: CGRect(x: 0, y: 0, width: w, height: h))
        return PNGExport.data(context.makeImage()!)!
    }
    private static func folder(_ urls: [URL], _ settings: LiveSettings, _ renderer: LiveRenderer) -> LiveFolder { LiveFolder(urls, name: "photos", seed: settings.seed, ratio: small.ratio, renderer: renderer) }
    /// The finished pixels of every frame.
    private static func play(_ urls: [URL], _ settings: LiveSettings, _ renderer: LiveRenderer, seconds: Double, fps: Int, cues: [LiveCueAt], input: LivePlayer.Input,
                             each: ([UInt8]) -> Void) throws {
        renderer.reset()
        let player = LivePlayer(settings, material: folder(urls, settings, renderer), cues: cues, input: input, waits: true)
        for i in 0..<Int(seconds * Double(fps)) {
            try autoreleasepool {
                player.advance(to: Int((Double(i + 1) / Double(fps) * Double(LiveShow.rate)).rounded()))
                each(try renderer.pixels(player.show.frame(width: small.width, height: small.height, seconds: 1 / Double(fps)), width: small.width, height: small.height))
            }
        }
    }
    private static let toLight: [Float] = (0..<256).map { let c = Float($0) / 255; return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
    /// Relative luminance of the whole picture, measured in the finished pixels.
    private static func luminance(_ bytes: [UInt8]) -> Float {
        bytes.withUnsafeBufferPointer { b in
            stride(from: 0, to: b.count, by: 4).reduce(Float(0)) { $0 + 0.0722 * toLight[Int(b[$1])] + 0.7152 * toLight[Int(b[$1 + 1])] + 0.2126 * toLight[Int(b[$1 + 2])] } / Float(b.count / 4)
        }
    }

    // MARK: Light

    private static func light(_ urls: [URL], _ renderer: LiveRenderer) throws {
        let fps = 60, flicker = (0..<300).map { Float($0 % 12 < 6 ? 0.1 : 0.5) }, steady = (0..<300).map { Float(0.3 + 0.04 * sin(Double($0))) }
        check((4...5).contains(LiveLight.flashes(flicker, fps: 60)) && LiveLight.flashes(steady, fps: 60) == 0, "the count of flashes finds five a second, and none in a shimmer")
        // The worst that could be drawn: black and white by turns, faster and slower.
        for rate in [1.0, 3, 10] {
            renderer.reset()
            var whole: [Float] = [], paper = Artwork(aspect: "Landscape")
            paper.layers = []; paper.warp = Warp(); paper.effects = Effects()
            for i in 0..<fps * 4 {
                paper.background = (Double(i) / Double(fps) * rate).truncatingRemainder(dividingBy: 1) < 0.5 ? Ink(1, 1, 1) : Ink(0, 0, 0)
                var frame = LiveFrame(still: paper, photographs: [:], width: small.width, height: small.height)
                frame.look.finish.z = Float(LiveLight.rise); frame.look.finish.w = 1 / Float(fps)
                whole.append(luminance(try renderer.pixels(frame, width: small.width, height: small.height)))
            }
            let rise = zip(whole, whole.dropFirst()).map { $1 - $0 }.max()! * Float(fps), flashes = LiveLight.flashes(whole, fps: Double(fps))
            check(flashes <= 1 && rise < 0.2 && whole.max()! > (rate == 1 ? 0.05 : 0.005), "black and white \(Int(rate)) times a second gives \(flashes) flashes, and light rises by \(String(format: "%.2f", rise)) a second at most")
        }
        // The count in small squares. A patch of a tenth of the width that blinks five times a second fills a
        // field of ten degrees by its share of it, and a red one counts even when its light stays the same.
        func blink(_ rate: Double, _ on: SIMD4<Float>, _ off: SIMD4<Float>) -> LiveFlashes {
            var count = LiveFlashes(columns: 48, rows: 27, fps: 60)
            for i in 0..<180 {
                var cells = [SIMD4<Float>](repeating: SIMD4(0.3, 0.3, 0.3, 1), count: 48 * 27)
                for y in 10..<14 { for x in 20..<25 { cells[y * 48 + x] = (Double(i) / 60 * rate).truncatingRemainder(dividingBy: 1) < 0.5 ? on : off } }
                cells.withUnsafeBufferPointer { count.add($0) }
            }
            return count
        }
        let grey = SIMD4<Float>(0.5, 0.5, 0.5, 1), black = SIMD4<Float>(0, 0, 0, 1), red = SIMD4<Float>(0.9, 0.02, 0.02, 1), same = SIMD4<Float>(0.21, 0.21, 0.21, 1)
        let fast = blink(5, grey, black), slow = blink(2, grey, black), reds = blink(5, red, same)
        check(abs(fast.fields[0].light - 20 / 144.0) < 0.001 && fast.worst > 0.24 && slow.worst == 0 && reds.whole.light == 0 && abs(reds.fields[0].red - 20 / 144.0) < 0.001, "the count in small squares finds a blinking patch and a red one, and not two flashes a second")
        // The worst that can be played: the wildest setting, Next every second, and a beat or a strobing sound.
        var worst = 0.0, whole = 0
        for (seed, beat) in [(UInt64(1), 0), (2, 20), (9, 8)] {
            let sound = (0..<900).map { LiveHearing(decibels: SIMD4(repeating: beat > 0 && $0 % beat < beat / 3 + 1 ? 0 : -80)) }
            let cues = stride(from: 1, to: 14, by: 1).map { LiveCueAt(at: $0, cue: .next) } + (beat == 8 ? stride(from: 3, to: 14, by: 0.7).map { LiveCueAt(at: $0, cue: $0 < 8 ? .black : .palette) } : [])
            var count = LiveFlashes(columns: 160, rows: 90, fps: Double(fps)), light: [Float] = []
            try play(urls, LiveSettings(seed: seed, wild: 1), renderer, seconds: 14, fps: fps, cues: cues, input: beat > 0 ? .record(sound) : .none) { bytes in
                var cells = [SIMD4<Float>](repeating: .zero, count: 160 * 90)
                for y in 0..<180 { for x in 0..<320 { let i = (y * 320 + x) * 4; cells[y / 2 * 160 + x / 2] += SIMD4(toLight[Int(bytes[i + 2])], toLight[Int(bytes[i + 1])], toLight[Int(bytes[i])], 1) / 4 } }
                cells.withUnsafeBufferPointer { count.add($0) }; light.append(luminance(bytes))
            }
            worst = max(worst, count.worst); whole = max(whole, LiveLight.flashes(light, fps: Double(fps)))
        }
        check(worst <= 0.15 && whole <= 1, "at the wildest with Next every second, at most \(String(format: "%.1f", worst * 100))% of any field of ten degrees flashes over three times a second (the usual limit is 25%), and the whole picture \(whole) times")
    }

    // MARK: Performances

    /// Photographs that take their time, in a window that doesn't wait, and then the same as a video.
    private static func replay(_ urls: [URL], _ renderer: LiveRenderer, _ root: URL) throws {
        final class Slow: LiveMaterial {
            let inner: LiveMaterial; var random = RecipeRandom(seed: 1)
            init(_ inner: LiveMaterial) { self.inner = inner }
            var choices: Int { inner.choices }; var lost: String? { inner.lost }
            var patient: Bool { get { inner.patient } set { inner.patient = newValue } }
            func picture(_ place: Int, using: [Int]?) throws -> LivePicture { usleep(UInt32(random.value(100_000...400_000))); return try inner.picture(place, using: using) }
        }
        let settings = LiveSettings(seed: 8, change: 5, wild: 0.6), cues = stride(from: 0.5, to: 20, by: 1.5).map { LiveCueAt(at: $0, cue: .next) }
        let beat = (0..<1200).map { LiveHearing(decibels: SIMD4(repeating: $0 % 30 < 8 ? -8 : -50)) }
        let window = LivePlayer(settings, material: Slow(folder(urls, settings, renderer)), cues: cues, input: .record(beat), waits: false)
        while window.show.tick < 20 * 120 { window.advance(to: window.show.tick + 12); usleep(8000) }
        window.end()
        var record = LivePerformance(seconds: 20, settings: settings, shape: [320, 180])
        record.photographs = LivePerformance.photographs(urls); record.cues = window.show.log; record.starts = window.starts
        record.sound = .init(heard: LivePerformance.pack(window.heard))
        let file = root.appendingPathComponent("slow.performance.json")
        try record.data().write(to: file)
        let back = try LivePerformance(contentsOf: file), heard = back.sound?.heard.flatMap(LivePerformance.unpack) ?? []
        let film = LivePlayer(back.settings, material: folder(urls, back.settings, renderer), cues: back.cues, starts: back.starts ?? [], played: back.seconds, input: .record(heard), waits: true)
        film.advance(to: 20 * 120)
        func shown(_ player: LivePlayer) throws -> [UInt8] {
            var frame = player.show.frame(width: small.width, height: small.height, seconds: 100); frame.look.finish.z = 1000 // Without the limit on light.
            renderer.reset(); return try renderer.pixels(frame, width: small.width, height: small.height)
        }
        let a = try shown(window), b = try shown(film), apart = Double(a.indices.reduce(0) { $0 + abs(Int(a[$1]) - Int(b[$1])) }) / Double(a.count)
        check(window.starts.count > 2 && film.starts == window.starts && film.titles == window.titles && apart < 0.05, "a performance from its file is the one that was played (\(window.starts.count) pictures, \(String(format: "%.2f", apart)) levels of 255 apart)")
        try String(decoding: record.data(), as: UTF8.self).replacingOccurrences(of: "\"format\" : 2", with: "\"format\" : 1").replacingOccurrences(of: "\"starts\" :", with: "\"unknown\" :").write(to: file, atomically: true, encoding: .utf8)
        let first = try LivePerformance(contentsOf: file)
        check(first.format == 1 && first.starts == nil && first.cues == back.cues, "a performance file of the first version still opens")
    }

    /// Without opening the window: nothing is ordered in.
    private static func kept(_ urls: [URL], _ renderer: LiveRenderer, _ root: URL) throws {
        let settings = LiveSettings(seed: 2), program = LiveSession.Program(settings: settings, folder: "/photos", photographs: urls)
        let session = LiveSession(program, material: { LiveFolder(urls, name: "photos", seed: settings.seed, ratio: $0, renderer: renderer) }, renderer: renderer, ratio: 16 / 9)
        check(session.sound == .off && !session.controls.listening, "Live doesn't listen until it is asked to")
        check(SelfTest.settle({ session.screen.step(0.1); return !session.titles.isEmpty }, step: 0.02), "a performance begins")
        LiveSession.shelf = root.appendingPathComponent("shelf", isDirectory: true)
        for _ in 0..<240 { session.screen.step(0.1) }
        session.end()
        let kept = try session.kept.map(LivePerformance.init(contentsOf:))
        check(kept?.seconds ?? 0 > 20 && kept?.starts?.isEmpty == false && kept?.photographs?.count == urls.count, "a performance that ends without being saved is kept")
    }
}
