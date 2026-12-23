import AppKit
import AVFoundation

/// Checks for Live: its look, its sound analysis, that a performance can be repeated, that nothing can
/// strobe, that memory stays flat, and the command. The microphone is never used: the sound comes from
/// generated signals and files.
@MainActor
enum LiveTests {
    private static let small = LiveFilm.Shape(width: 320, height: 180)

    static func run(output: URL) throws {
        let (root, photos) = try begin(output)
        let urls = try MaterialLoader.scan(photos).urls, renderer = try LiveRenderer()
        try sound(root)
        try look(urls, renderer, root)
        try repeats(urls, renderer)
        try cues(urls, renderer)
        try light(urls, renderer)
        try flow(urls, renderer)
        try controls(urls, renderer)
        try soak(urls, renderer)
    }
    /// A suite of its own, because it starts processes and can run beside the other.
    static func runCommand(output: URL) throws {
        let (root, photos) = try begin(output)
        try write([Float](repeating: 0, count: 48_000) + tone(80, 0.5, seconds: 1) + tone(5000, 0.5, seconds: 1), to: root.appendingPathComponent("tones.wav"))
        try command(root, photos)
    }
    private static func begin(_ output: URL) throws -> (root: URL, photos: URL) {
        let root = URL(fileURLWithPath: String(cString: realpath(output.path, nil)), isDirectory: true).appendingPathComponent("live-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let photos = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for i in 0..<6 { try photograph(i).write(to: photos.appendingPathComponent("Photo \(i).png")) }
        return (root, photos)
    }
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("PASS: \(message)")
    }
    /// Soft colours with a pattern over them, so there are large shapes and fine detail.
    private static func photograph(_ i: Int) throws -> Data {
        let w = 1200, h = 800 + i * 40, hue = Double(i) / 6
        let context = Renderer.canvas(w: w, h: h)!, colours = [0.0, 0.3, 0.62].map { NSColor(hue: (hue + $0).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.25 + $0, alpha: 1).cgColor }
        context.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colours as CFArray, locations: nil)!, start: .zero, end: CGPoint(x: w, y: h), options: [])
        let layer = Layer(name: "", material: [Material.stripes, .dots, .rings][i % 3], frequency: Double(5 + i * 2), ink: Ink(0.1, 0.12, 0.2), paper: Ink(0.95, 0.9, 0.8))
        context.setAlpha(0.45); context.draw(Renderer.pattern(layer, w: w, h: h)!, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Renderer.normalizedPNG(context.makeImage()!, maximum: w)!
    }
    private static func folder(_ urls: [URL], _ settings: LiveSettings, _ renderer: LiveRenderer) -> LiveFolder { LiveFolder(urls, name: "photos", seed: settings.seed, ratio: small.ratio, renderer: renderer) }
    /// Every frame as linear light, 48 × 27, and what the renderer says it showed.
    private static func play(_ urls: [URL], _ settings: LiveSettings, _ renderer: LiveRenderer, seconds: Double, fps: Int = 30, cues: [LiveCueAt] = [], input: LivePlayer.Input = .none,
                             each: (Int, [UInt8], LivePlayer) -> Void) throws -> LivePlayer {
        renderer.reset()
        let player = LivePlayer(settings, material: folder(urls, settings, renderer), cues: cues, input: input, waits: true)
        for i in 0..<Int(seconds * Double(fps)) {
            try autoreleasepool {
                player.advance(to: Int((Double(i + 1) / Double(fps) * Double(LiveShow.rate)).rounded()))
                each(i, try renderer.pixels(player.show.frame(width: small.width, height: small.height, seconds: 1 / Double(fps)), width: small.width, height: small.height), player)
            }
        }
        return player
    }
    private static let toLight: [Float] = (0..<256).map { let c = Float($0) / 255; return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
    /// Relative luminance of the whole picture and of its sixteen parts, measured in the finished pixels.
    private static func luminance(_ bytes: [UInt8]) -> [Float] {
        var parts = [Float](repeating: 0, count: 17)
        let w = small.width, h = small.height, count = Float(w * h)
        bytes.withUnsafeBufferPointer { b in
            for y in 0..<h { for x in 0..<w {
                let i = (y * w + x) * 4, light = 0.0722 * toLight[Int(b[i])] + 0.7152 * toLight[Int(b[i + 1])] + 0.2126 * toLight[Int(b[i + 2])]
                parts[y * 4 / h * 4 + x * 4 / w] += light * 16 / count; parts[16] += light / count
            } }
        }
        return parts
    }

    // MARK: Sound

    private static func tone(_ hertz: Double, _ level: Double, seconds: Double, rate: Double = 48_000) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(level * sin(2 * .pi * hertz * Double($0) / rate)) }
    }
    private static func write(_ samples: [Float], to url: URL, rate: Double = 48_000) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]).write(from: buffer)
    }
    private static func sound(_ root: URL) throws {
        let analyser = LiveSound.Analyser(sampleRate: 48_000)
        func hear(_ samples: [Float]) -> SIMD4<Double> { samples.withUnsafeBufferPointer { analyser.hear(UnsafeBufferPointer(rebasing: $0[0..<2048])).decibels } }
        // Half of full scale is -9 dB on average.
        for (band, hertz) in [80.0, 700, 5000].enumerated() {
            let heard = hear(tone(hertz, 0.5, seconds: 0.1)), others = (0..<3).filter { $0 != band }.map { heard[$0 + 1] }
            check(abs(heard[band + 1] + 9.03) < 1.2 && abs(heard.x + 9.03) < 1.2 && others.allSatisfy { $0 < heard[band + 1] - 25 }, "\(Int(hertz)) Hz is heard in its own band only (\(Int(heard[band + 1].rounded())) dB)")
        }
        let mixed = hear(zip(tone(80, 0.5, seconds: 0.1), tone(5000, 0.05, seconds: 0.1)).map(+))
        check(abs(mixed.y + 9) < 1.5 && abs(mixed.w + 29) < 1.5 && hear([Float](repeating: 0, count: 2048)) == SIMD4(repeating: -80), "two tones are measured apart, and silence is silence")

        let file = root.appendingPathComponent("tones.wav")
        try write([Float](repeating: 0, count: 48_000) + tone(80, 0.5, seconds: 1) + tone(5000, 0.5, seconds: 1), to: file)
        let track = try LiveSound.Track(file), quiet = track.hearing(30).decibels, low = track.hearing(90).decibels, high = track.hearing(150).decibels
        check(abs(track.seconds - 3) < 0.01 && quiet.x == -80 && low.y > low.w + 25 && high.w > high.y + 25 && track.hearing(30 + 180) == track.hearing(30), "a sound file is heard at the right moments, and repeats")
        do { _ = try LiveSound.Track(root.appendingPathComponent("photos/Photo 0.png")); check(false, "a picture isn't music") }
        catch { check(error.localizedDescription.contains("can’t be played"), "a file that isn't sound is explained") }

        /// Beats of `level` decibels, `rate` a second, for ten seconds.
        func beats(_ level: Double, _ rate: Double, slow: Bool = false) -> (levels: [LiveSound.Levels], step: Double) {
            var follower = LiveSound.Follower(slow: slow), levels: [LiveSound.Levels] = [], step = 0.0
            for i in 0..<600 {
                let on = (Double(i) / 60 * rate).truncatingRemainder(dividingBy: 1) < 0.25, heard = LiveHearing(decibels: SIMD4(repeating: on ? level : -80)), last = follower.levels
                let now = follower.hear(heard)
                step = max(step, abs(now.low - last.low), abs(now.loud - last.loud), abs(now.presence - last.presence)); levels.append(now)
            }
            return (levels, step)
        }
        let loud = beats(-6, 2), soft = beats(-30, 2), strobe = beats(-6, 9), slow = beats(-6, 2, slow: true)
        func swing(_ levels: [LiveSound.Levels]) -> Double { let last = levels.suffix(240).map(\.low); return last.max()! - last.min()! }
        check(loud.step < 0.08 && strobe.step < 0.08 && loud.levels[60].presence < 0.6 && loud.levels.last!.presence == 1, "levels breathe: none changes by more than \(percent(max(loud.step, strobe.step))) in a sixtieth of a second")
        check(swing(loud.levels) > 0.25 && swing(strobe.levels) < swing(loud.levels) * 0.6 && slow.step < loud.step * 0.6, "a beat can be seen (\(percent(swing(loud.levels)))), nine beats a second blur together (\(percent(swing(strobe.levels))))")
        check(abs(soft.levels.last!.swell - loud.levels.last!.swell) < 0.12, "a quiet room moves the picture as a loud one does")
    }

    // MARK: Look

    /// Recipes that stand still look like the same recipes in Meld. The wave is left out: see `LiveFrame`.
    private static func look(_ urls: [URL], _ live: LiveRenderer, _ root: URL) throws {
        let loader = MaterialLoader(), materials = urls.compactMap { loader.load($0, maximum: 2400) }.map { PreparedMaterial($0.layer) }, renderer = Renderer()
        var cells: [(number: Int, style: String, image: CGImage)] = [], worst = (0.0, "")
        for (i, style) in (CompositionStyle.allCases + CompositionStyle.allCases).enumerated() {
            var art = TrialGenerator.compose(materials, style: style, aspect: "Landscape", seed: UInt64(i + 3)); art.warp.wave = 0; art.effects.grain = 0
            let still = renderer.render(art, longEdge: 800)!
            var photographs: [UUID: LivePhotograph] = [:]
            for layer in art.layers { if let image = layer.image { photographs[layer.id] = live.photograph(image.pixels) } }
            live.reset()
            let bytes = try live.pixels(LiveFrame(still: art, photographs: photographs, width: still.width, height: still.height), width: still.width, height: still.height)
            let mine = LiveRenderer.image(bytes, width: still.width, height: still.height)!
            cells.append((i + 3, style.rawValue, still)); cells.append((i + 3, "Live", mine))
            func reduced(_ image: CGImage) -> [UInt8] {
                var out = [UInt8](repeating: 0, count: 100 * 72 * 4)
                let context = CGContext(data: &out, width: 100, height: 72, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                context.interpolationQuality = .high; context.draw(image, in: CGRect(x: 0, y: 0, width: 100, height: 72)); context.flush()
                return out
            }
            let a = reduced(still), b = reduced(mine)
            let difference = Double(a.indices.reduce(0) { $1 % 4 == 3 ? $0 : $0 + abs(Int(a[$1]) - Int(b[$1])) }) / Double(100 * 72 * 3)
            if difference > worst.0 { worst = (difference, style.rawValue) }
        }
        try CommandOutput.sheet(cells)!.write(to: root.appendingPathComponent("look.png"))
        check(worst.0 < 9, "sixteen recipes look the same in Live as in Meld (at most \(String(format: "%.1f", worst.0)) levels of 255 apart, \(worst.1))")
    }

    // MARK: Repeating

    private static func repeats(_ urls: [URL], _ renderer: LiveRenderer) throws {
        let settings = LiveSettings(seed: 5, change: 5, wild: 0.6), cues = [LiveCueAt(at: 2, cue: .next), LiveCueAt(at: 4, cue: .palette), LiveCueAt(at: 6, cue: .wilder)]
        let beat = (0..<720).map { LiveHearing(decibels: SIMD4(repeating: $0 % 30 < 8 ? -8 : -50)) }
        func shots(_ settings: LiveSettings, fps: Int = 30, _ input: LivePlayer.Input = .none) throws -> (pictures: [[UInt8]], player: LivePlayer) {
            var pictures: [[UInt8]] = []
            let player = try play(urls, settings, renderer, seconds: 9, fps: fps, cues: cues, input: input) { i, bytes, _ in if (i + 1) % (fps * 3) == 0 { pictures.append(bytes) } }
            return (pictures, player)
        }
        func apart(_ a: [[UInt8]], _ b: [[UInt8]]) -> Double { zip(a, b).map { x, y in Double(x.indices.reduce(0) { $0 + abs(Int(x[$1]) - Int(y[$1])) }) / Double(x.count) }.max()! }
        let first = try shots(settings, .record(beat)), second = try shots(settings, .record(beat)), coarse = try shots(settings, fps: 60, .record(beat)), silent = try shots(settings)
        var other = settings; other.seed = 6
        check(apart(first.pictures, second.pictures) < 0.05, "the same seed, cues and sound give the same performance")
        check(apart(first.pictures, coarse.pictures) < 0.6, "it doesn't depend on the frame rate (\(String(format: "%.2f", apart(first.pictures, coarse.pictures))) levels of 255 apart)")
        check(try apart(first.pictures, silent.pictures) > 2 && apart(silent.pictures, shots(other).pictures) > 10, "sound moves the picture, and another seed is another performance")
        check(first.player.show.log == cues && first.player.titles == second.player.titles, "the cues and pictures are recorded")

        var record = LivePerformance(seconds: 9, settings: settings, shape: [320, 180])
        record.folder = "/photos"; record.photographs = LivePerformance.photographs(urls); record.cues = first.player.show.log
        record.sound = .init(heard: LivePerformance.pack(first.player.heard))
        let file = urls[0].deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("a.performance.json")
        try record.data().write(to: file)
        let back = try LivePerformance(contentsOf: file), heard = back.sound!.heard.flatMap(LivePerformance.unpack)!
        check(back.settings == settings && back.cues == cues && heard == first.player.heard && back.missing == nil && back.photographs?.count == urls.count, "a performance file holds everything (\((try Data(contentsOf: file)).count) bytes)")
        check(try apart(first.pictures, shots(back.settings, .record(heard)).pictures) < 0.05, "a performance played from its file is the same again")
        record.photographs?[0].bytes += 1; check(record.missing?.contains("has changed") == true, "a changed photograph is noticed")
        for (from, to, says) in [("\"format\" : 1", "\"format\" : 9", "newer"), ("\"change\" : 5", "\"change\" : 0.01", "can’t use"), ("\"settings\"", "\"sittings\"", "isn’t a Meld performance")] {
            try String(decoding: back.data(), as: UTF8.self).replacingOccurrences(of: from, with: to).write(to: file, atomically: true, encoding: .utf8)
            do { _ = try LivePerformance(contentsOf: file); check(false, "a wrong performance file is refused") } catch { check(error.localizedDescription.contains(says), "a wrong performance file is explained: \(error.localizedDescription)") }
        }
    }

    // MARK: Cues

    private static func cues(_ urls: [URL], _ renderer: LiveRenderer) throws {
        func player(_ settings: LiveSettings = LiveSettings(seed: 3, change: 10, wild: 0.4)) -> LivePlayer { LivePlayer(settings, material: folder(urls, settings, renderer), waits: true) }
        func seconds(_ player: LivePlayer, _ s: Double) { player.advance(to: player.show.tick + Int(s * 120)) }
        let plain = player(), held = player(), asked = player()
        seconds(plain, 1); seconds(held, 1); seconds(asked, 1)
        held.press(.hold); seconds(held, 60); seconds(plain, 60)
        check(held.show.index == 0 && plain.show.index >= 4, "hold keeps the picture for as long as it takes")
        let flow = held.show.flow; seconds(held, 1); check(held.show.flow > flow, "a held picture still drifts")
        held.press(.hold); seconds(held, 1); check(held.show.index == 1, "it goes on when it is let go")
        asked.press(.next); seconds(asked, 0.2); check(asked.show.index == 1, "next begins at once")
        asked.press(.next); asked.press(.next); seconds(asked, 4); check(asked.show.index == 2, "several presses don't pile up")
        for _ in 0..<12 { plain.press(.wilder) }; check(plain.show.wild == 1, "wilder ends at the wildest")
        for _ in 0..<12 { plain.press(.calmer) }; check(plain.show.wild < 0.001, "calmer ends at the calmest")
        let before = plain.show.look; plain.press(.palette); seconds(plain, 5); let after = plain.show.look
        check(simd_distance(before.stops.3, after.stops.3) + abs(before.mapMix - after.mapMix) > 0.05, "another palette arrives")
        plain.press(.black); seconds(plain, 3)
        let dark = try renderer.pixels(plain.show.frame(width: small.width, height: small.height, seconds: 100), width: small.width, height: small.height)
        plain.press(.black); seconds(plain, 3)
        let again = try renderer.pixels(plain.show.frame(width: small.width, height: small.height, seconds: 100), width: small.width, height: small.height)
        check(luminance(dark)[16] < 0.001 && luminance(again)[16] > 0.02, "black is black, and the picture comes back")
        let ordinary = player(), slow = player(LiveSettings(seed: 3, change: 10, wild: 0.4, slow: true))
        seconds(ordinary, 60); seconds(slow, 60)
        check(slow.show.flow < ordinary.show.flow * 0.5 && slow.show.index < ordinary.show.index, "Reduce Motion moves at less than half the speed and changes less often")
        check(plain.show.sheets.count <= LiveShow.mostSheets && ordinary.show.sheets.count < LiveShow.mostSheets, "covered sheets are let go")
    }

    // MARK: Light

    private static func light(_ urls: [URL], _ renderer: LiveRenderer) throws {
        let fps = 60, flicker = (0..<300).map { Float($0 % 12 < 6 ? 0.1 : 0.5) }, steady = (0..<300).map { Float(0.3 + 0.04 * sin(Double($0))) }
        check((4...5).contains(LiveLight.flashes(flicker, fps: 60)) && LiveLight.flashes(steady, fps: 60) == 0, "the count of flashes finds five a second, and none in a shimmer")
        // The worst that could be drawn: black and white by turns, faster and slower.
        for rate in [1.0, 3, 10] {
            renderer.reset()
            var whole: [[Float]] = [], paper = Artwork(aspect: "Landscape")
            paper.layers = []; paper.warp = Warp(); paper.effects = Effects()
            for i in 0..<fps * 4 {
                paper.background = (Double(i) / Double(fps) * rate).truncatingRemainder(dividingBy: 1) < 0.5 ? Ink(1, 1, 1) : Ink(0, 0, 0)
                var frame = LiveFrame(still: paper, photographs: [:], width: small.width, height: small.height)
                frame.look.finish.z = Float(LiveLight.rise); frame.look.finish.w = 1 / Float(fps)
                whole.append(luminance(try renderer.pixels(frame, width: small.width, height: small.height)))
            }
            let rise = zip(whole, whole.dropFirst()).map { $1[16] - $0[16] }.max()! * Float(fps), flashes = LiveLight.flashes(whole.map { $0[16] }, fps: Double(fps))
            check(flashes <= 1 && rise < 0.2 && whole.map { $0[16] }.max()! > (rate == 1 ? 0.05 : 0.005), "black and white \(Int(rate)) times a second gives \(flashes) flashes, and light rises by \(String(format: "%.2f", rise)) a second at most")
        }
        // The worst that can be played: the wildest setting, next all the time, black on and off, and a strobing sound.
        let strobe = (0..<900).map { LiveHearing(decibels: SIMD4(repeating: $0 % 8 < 4 ? 0 : -80)) }
        let cues = stride(from: 0.5, to: 12, by: 0.5).map { LiveCueAt(at: $0, cue: .next) } + stride(from: 3, to: 12, by: 1.3).map { LiveCueAt(at: $0, cue: .black) } + stride(from: 1, to: 12, by: 0.7).map { LiveCueAt(at: $0, cue: .palette) }
        for wild in [0.4, 1.0] {
            var light: [[Float]] = []
            _ = try play(urls, LiveSettings(seed: 9, change: 5, wild: wild), renderer, seconds: 12, fps: fps, cues: cues, input: .record(strobe)) { _, bytes, _ in light.append(luminance(bytes)) }
            let whole = LiveLight.flashes(light.map { $0[16] }, fps: Double(fps)), parts = (0..<16).map { part in LiveLight.flashes(light.map { $0[part] }, fps: Double(fps)) }.max()!
            check(whole <= 1 && parts <= 2, "every key and a strobing sound at \(percent(wild)) wild: \(whole) flashes a second in the whole picture, \(parts) in any sixteenth")
        }
    }

    // MARK: Change without cuts

    private static func flow(_ urls: [URL], _ renderer: LiveRenderer) throws {
        var last: [Float]?, most: Float = 0, sum: Float = 0, count = 0, still = 0
        let settings = LiveSettings(seed: 21, change: 8, wild: 0.4)
        let player = try play(urls, settings, renderer, seconds: 40) { i, bytes, _ in
            // Squares of ten pixels, so that fine detail that slides by doesn't count as a cut.
            var now = [Float](repeating: 0, count: 32 * 18)
            for y in 0..<180 { for x in 0..<320 { now[y / 10 * 32 + x / 10] += Float(bytes[(y * 320 + x) * 4 + 1]) / 25_500 } }
            if let last, i > 60 {
                let change = zip(last, now).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / Float(now.count)
                most = max(most, change); sum += change; count += 1; if change < 0.0002 { still += 1 }
            }
            last = now
        }
        check(player.show.index >= 4 && most < 0.03 && Double(most) < 8 * Double(sum) / Double(count), "\(player.show.index + 1) pictures follow each other without a cut (at most \(String(format: "%.1f", most * 100))% between two frames, \(String(format: "%.2f", sum / Float(count) * 100))% on average)")
        check(still * 50 < count, "something always moves")
    }

    // MARK: The window

    /// Without opening it: nothing is ordered in and no key is sent to the Mac.
    private static func controls(_ urls: [URL], _ renderer: LiveRenderer) throws {
        let settings = LiveSettings(seed: 2), program = LiveSession.Program(settings: settings, folder: "/photos", photographs: urls)
        let session = LiveSession(program, material: { LiveFolder(urls, name: "photos", seed: settings.seed, ratio: $0, renderer: renderer) }, renderer: renderer, ratio: 16 / 9)
        check(session.sound == .off && !session.controls.shown && !session.controls.listening && !session.window.isVisible, "Live starts without sound and without controls")
        check(SelfTest.settle({ session.screen.step(0.1); return !session.titles.isEmpty }, step: 0.02), "the window's player gets its pictures")
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], again: Bool = false) -> Bool {
            session.window.key!(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: again, keyCode: code)!)
        }
        check(key(49) && key(49, again: true) && session.controls.held && key(126) && session.controls.wild > 0.45 && key(125) && key(125) && session.controls.wild < 0.35 && key(11) && session.controls.black && !session.controls.shown, "the keys steer and show nothing")
        check(!key(0) && !key(12, .command), "other keys are left to the app")
        session.screen.moved?(); check(session.controls.shown, "the controls come with the pointer")
        check(SelfTest.settle({ !session.controls.shown }, step: 0.1), "and go by themselves")
        let music = urls[0].deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tones.wav")
        let record = try session.record()
        check(record.cues.map(\.cue) == [.hold, .wilder, .calmer, .calmer, .black] && record.sound == nil && record.photographs?.count == urls.count && record.settings == settings, "what was played can be saved")
        check(FileManager.default.fileExists(atPath: music.path), "the music is there") // It isn't played: a test makes no sound.
        var ended = 0; session.whenEnded = { _ in ended += 1 }
        check(key(53) && ended == 1, "Esc ends it"); session.end(); check(ended == 1, "only once")
    }

    // MARK: The command

    private static func command(_ root: URL, _ photos: URL) throws {
        let fm = FileManager.default, home = root.appendingPathComponent("home", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let changes = ["create", "unlink", "xattr", "flags", "mode", "times", "owner"].map { "file-write-" + $0 }.joined(separator: " ")
        // The system kills a command that touches the owner's session, writes among the photographs,
        // takes the focus or asks for the microphone.
        let rules = """
            (version 1)(allow default)(deny file* (subpath "\(SessionStore.standard.path)") (with send-signal SIGKILL))\
            (deny \(changes) (subpath "\(photos.path)") (with send-signal SIGKILL))\
            (deny device-microphone (with send-signal SIGKILL))\
            (deny mach-lookup (global-name "com.apple.windowserver.active") (global-name "com.apple.dock.server"))
            """
        struct Answer { let code: Int32, json: [String: Any], explanation: String }
        func start(_ arguments: [String]) throws -> (Process, Pipe, Pipe) {
            let process = Process(), output = Pipe(), explanation = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec"); process.arguments = ["-p", rules, Bundle.main.executablePath!] + arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
            process.currentDirectoryURL = root; process.standardOutput = output; process.standardError = explanation
            try process.run(); return (process, output, explanation)
        }
        func answer(_ run: (Process, Pipe, Pipe)) -> Answer {
            let hang = DispatchWorkItem { kill(run.0.processIdentifier, SIGKILL) }; DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: hang)
            let data = run.1.fileHandleForReading.readDataToEndOfFile(), explanation = String(decoding: run.2.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            run.0.waitUntilExit(); hang.cancel()
            return Answer(code: run.0.terminationStatus, json: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], explanation: explanation)
        }
        func path(_ name: String) -> URL { root.appendingPathComponent(name) }
        func files() throws -> [String] { try fm.contentsOfDirectory(atPath: root.path).sorted() }

        let runs = try [["live", "photos", "--render", "out/one.mp4", "--seconds", "3", "--size", "320x180", "--fps", "30", "--seed", "7", "--change", "5", "--cues", "1:next 2:palette", "--sound", "tones.wav"],
                        ["live", "photos", "--render", "out/master.mov", "--seconds", "1", "--size", "180x320", "--fps", "24", "--seed", "7", "--wild", "100", "--motion", "slow"]].map(start)
        let one = answer(runs[0]), master = answer(runs[1])
        check(one.code == 0 && one.json["status"] as? String == "done" && (one.json["pictures"] as? [String])?.count ?? 0 >= 2 && (one.json["flashesPerSecond"] as? Int) == 0 && (one.json["drawing"] as? [String: Any])?["frames"] as? Int == 90, "live --render makes a video and reports it: \(one.json["error"] ?? "done")")
        check(master.code == 0, "and a ProRes master, upright: \(master.json["error"] ?? "done")")
        check(try fm.contentsOfDirectory(atPath: path("out").path).sorted() == ["master.frames.png", "master.mov", "master.performance.json", "one.frames.png", "one.mp4", "one.performance.json"], "each video has its performance and a sheet of frames beside it, and nothing else is left")
        /// The frames, the length of the sound, and the first and last light.
        func video(_ name: String) throws -> (frames: Int, size: CGSize, sound: Double, light: [Float], codec: FourCharCode) {
            let asset = AVURLAsset(url: path(name)), reader = try AVAssetReader(asset: asset)
            let track = try load { try await asset.loadTracks(withMediaType: .video)[0] }, size = try load { try await track.load(.naturalSize) }, formats = try load { try await track.load(.formatDescriptions) }
            let sound = try load { () -> Double in
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return 0 }
                return try await track.load(.timeRange).duration.seconds
            }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); reader.add(output); reader.startReading()
            var light: [Float] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                CVPixelBufferLockBaseAddress(image, .readOnly); defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
                let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(image), w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
                var sum: Float = 0
                for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) { sum += toLight[Int(base[y * row + x * 4 + 1])] } }
                light.append(sum / Float((h + 3) / 4 * ((w + 3) / 4)))
            }
            return (light.count, size, sound, light, CMFormatDescriptionGetMediaSubType(formats[0]))
        }
        let film = try video("out/one.mp4"), print = try video("out/master.mov")
        check(film.frames == 90 && film.size == CGSize(width: 320, height: 180) && abs(film.sound - 3) < 0.1 && film.codec == kCMVideoCodecType_H264, "the video has every frame, its size and its sound")
        check(film.light.max()! > 0.05 && film.light[0] < 0.02 && film.light.last! < 0.01, "it comes out of black and ends in black")
        check(print.frames == 24 && print.size == CGSize(width: 180, height: 320) && print.sound == 0 && print.codec == kCMVideoCodecType_AppleProRes422HQ, "a master is ProRes 422 HQ")

        let again = try answer(start(["live", "out/one.performance.json", "--render", "again/two.mp4", "--fps", "30"]))
        let copy = again.code == 0 ? try video("again/two.mp4") : film
        check(again.code == 0 && again.json["pictures"] as? [String] == one.json["pictures"] as? [String] && copy.frames == 90 && zip(copy.light, film.light).allSatisfy { abs($0 - $1) < 0.004 } && abs(copy.sound - 3) < 0.1, "its performance file makes the same video again")

        // Wrong use.
        let before = try files(), wrong: [(String, [String], Int32)] = [
            ("needs a folder", ["live"], 2), ("already there", ["live", "photos", "--render", "out/one.mp4"], 2), ("never writes there", ["live", "photos", "--render", "photos/new.mp4"], 2), ("ends in .mp4", ["live", "photos", "--render", "x.gif"], 2),
            ("even numbers", ["live", "photos", "--render", "x.mp4", "--size", "321x180"], 2), ("--change", ["live", "photos", "--render", "x.mp4", "--change", "1"], 2), ("--cues", ["live", "photos", "--render", "x.mp4", "--cues", "soon:next"], 2),
            ("can’t listen", ["live", "photos", "--render", "x.mp4", "--sound", "microphone"], 2), ("can’t be played", ["live", "photos", "--render", "x.mp4", "--sound", "photos/Photo 0.png"], 1), ("belongs to --render", ["live", "photos", "--fps", "30"], 2),
            ("no photographs", ["live", "home", "--render", "x.mp4"], 1), ("one folder", ["live", "photos", "home", "--render", "x.mp4"], 2)]
        for first in stride(from: 0, to: wrong.count, by: 4) {
            let group = Array(wrong[first..<min(wrong.count, first + 4)])
            for (use, run) in zip(group, try group.map { try start($0.1) }) {
                let refused = answer(run), error = refused.json["error"] as? String ?? ""
                check(refused.code == use.2 && error.contains(use.0), "wrong use is explained: \(error)")
            }
        }
        check(try files() == before, "and leaves nothing behind")

        // Stopped in the middle.
        let long = try start(["live", "photos", "--render", "stopped/long.mp4", "--seconds", "600", "--size", "320x180", "--fps", "30"])
        check(SelfTest.settle({ ((try? fm.contentsOfDirectory(atPath: path("stopped").path)) ?? []).contains { $0.hasPrefix(".meld-") } }, step: 0.05), "a long video begins")
        usleep(1_500_000); long.0.interrupt()
        let stopped = answer(long), left = try fm.contentsOfDirectory(atPath: path("stopped").path).sorted()
        let part = stopped.code == 3 ? try video("stopped/long.mp4").frames : 0
        check(stopped.json["status"] as? String == "unfinished" && part > 5 && left == ["long.frames.png", "long.mp4", "long.performance.json"], "Ctrl-C keeps what is finished (\(part) frames)")
    }

    private static func load<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
        nonisolated(unsafe) var result: Result<T, Error>?
        let done = DispatchSemaphore(value: 0)
        Task.detached { do { result = .success(try await work()) } catch { result = .failure(error) }; done.signal() }
        done.wait()
        return try result!.get()
    }

    // MARK: Memory

    /// Many pictures in a short time. `Meld --live-benchmark` plays for longer and larger.
    private static func soak(_ urls: [URL], _ renderer: LiveRenderer) throws {
        var early = 0.0
        let player = try play(urls, LiveSettings(seed: 77, change: 5), renderer, seconds: 220, fps: 4, cues: stride(from: 2, to: 220, by: 2.5).map { LiveCueAt(at: $0, cue: .next) }) { _, _, player in
            if player.titles.count == 24, early == 0 { early = Benchmark.footprint().now }
        }
        let late = Benchmark.footprint().now
        check(early > 0 && player.titles.count > 60 && late < early + 40, "\(player.titles.count) pictures take no more memory than 24 (\(Int(early)) MB, then \(Int(late)) MB)")
    }
}
