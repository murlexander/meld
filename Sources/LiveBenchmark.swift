import AppKit
import Metal
import simd

/// `Meld --live-benchmark <folder> [seconds per size]` times Live's frames in several sizes without a window.
/// `Meld --live-benchmark <folder> --soak <seconds>` plays a long performance at 1080p as fast as it can and
/// prints the memory it takes along the way.
/// `Meld --live-benchmark <folder> --flashes <seconds> <first seed> <last seed>` plays the worst that can be
/// played, at the wildest setting with Next every second, without and with three beats a second, and prints
/// how much of a field of ten degrees flashes more than three times in a second. See `LiveFlashes`.
@MainActor
enum LiveBenchmark {
    static func run() -> Never {
        setbuf(stdout, nil)
        let args = CommandLine.arguments, i = args.firstIndex(of: "--live-benchmark")!
        guard i + 1 < args.count else { fputs("usage: Meld --live-benchmark <folder> [seconds per size | --soak seconds]\n", stderr); exit(2) }
        let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        do {
            let photographs = try MaterialLoader.scan(folder).urls, renderer = try LiveRenderer()
            func player(_ settings: LiveSettings, _ shape: LiveFilm.Shape, sound: Bool = true) -> LivePlayer {
                // A beat, so that everything that sound moves is part of the work.
                let beat = (0..<36_000).map { LiveHearing(decibels: SIMD4(repeating: $0 % 30 < 8 ? -8 : -50)) }
                return LivePlayer(settings, material: LiveFolder(photographs, name: folder.path, seed: settings.seed, ratio: shape.ratio, renderer: renderer), input: .record(beat), waits: true)
            }
            if let s = args.firstIndex(of: "--soak"), s + 1 < args.count, let seconds = Double(args[s + 1]) { try soak(seconds, player(LiveSettings(seed: 1, change: 10), .init("1080p")!), renderer) }
            if let f = args.firstIndex(of: "--flashes"), f + 3 < args.count, let seconds = Double(args[f + 1]), let first = UInt64(args[f + 2]), let last = UInt64(args[f + 3]) {
                try flashes(photographs, folder.path, renderer, seconds, first...last)
            }
            let seconds = i + 2 < args.count ? Double(args[i + 2]) ?? 12 : 12
            print("\(renderer.device.name), \(photographs.count) photographs, \(Int(seconds)) s of 60 frames for each line. Milliseconds: graphics card, then the whole frame.")
            for shape in [LiveFilm.Shape("1080p")!, .init("1440p")!, .init(width: 3024, height: 1964), .init("4k")!] {
                for paced in [false, true] { try time(player(LiveSettings(seed: 3, change: 5, wild: 0.6), shape), renderer, shape, seconds, paced) }
            }
        } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
        exit(0)
    }
    /// Six pictures in the time given, so nearly every frame is in the middle of a change. `paced` waits for
    /// the next sixtieth of a second as a display does, which lets the graphics card slow down.
    private static func time(_ player: LivePlayer, _ renderer: LiveRenderer, _ shape: LiveFilm.Shape, _ seconds: Double, _ paced: Bool) throws {
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LiveRenderer.shown, width: shape.width, height: shape.height, mipmapped: false)
        kind.usage = [.renderTarget, .shaderRead]; kind.storageMode = .private
        let target = renderer.device.makeTexture(descriptor: kind)!
        var card: [Double] = [], whole: [Double] = [], late = 0
        player.advance(to: 60)
        var next = CACurrentMediaTime()
        for i in 0..<Int(seconds * 60) {
            try autoreleasepool {
                if paced { next += 1 / 60; let rest = next - CACurrentMediaTime(); if rest > 0 { usleep(UInt32(rest * 1_000_000)) } else { next = CACurrentMediaTime() } }
                player.advance(to: 60 + (i + 1) * 2) // Waits for a picture only when the reading can't keep up, which isn't counted here.
                let start = CACurrentMediaTime(), commands = renderer.queue.makeCommandBuffer()!
                try renderer.draw(player.show.frame(width: shape.width, height: shape.height, seconds: 1 / 60), width: shape.width, height: shape.height, into: target, with: commands)
                commands.commit(); commands.waitUntilCompleted()
                let time = (CACurrentMediaTime() - start) * 1000
                card.append((commands.gpuEndTime - commands.gpuStartTime) * 1000); whole.append(time); if time > 1000 / 60 { late += 1 }
            }
        }
        func sum(_ v: [Double]) -> String { let s = v.sorted(); return String(format: "median %5.2f, 99th percentile %5.2f, most %5.2f", s[s.count / 2], s[s.count * 99 / 100], s.last!) }
        print("\(shape.width) × \(shape.height) \(paced ? "at 60 Hz " : "unpaced  ")  \(sum(card))  |  \(sum(whole))  |  \(late) of \(whole.count) over 16.7")
    }
    private static func soak(_ seconds: Double, _ player: LivePlayer, _ renderer: LiveRenderer) throws -> Never {
        let shape = LiveFilm.Shape("1080p")!, start = Date()
        var samples: [(at: Double, now: Double)] = [], frames = 0
        // Ten frames a second of the performance: all its pictures and photographs, and a fraction of its frames.
        _ = try LiveFilm.play(player, renderer: renderer, shape: shape, fps: 10, seconds: seconds, each: { i, _ in
            frames += 1
            guard i % max(1, Int(seconds * 10 / 12)) == 0 || i == Int(seconds * 10) - 1 else { return }
            let now = Benchmark.footprint().now; samples.append((Double(i) / 10, now))
            print(String(format: "%5.0f s  %3d pictures  %4.0f MB", Double(i) / 10, player.titles.count, now))
        })
        print(String(format: "%d minutes in %.0f s, peak %.0f MB, %@%.0f MB between a quarter of the way and the end", Int(seconds / 60), Date().timeIntervalSince(start), Benchmark.footprint().peak,
                     samples.last!.now >= samples[samples.count / 4].now ? "+" : "", samples.last!.now - samples[samples.count / 4].now))
        let starts = player.starts, skipped = zip(starts, starts.dropFirst()).filter { $1.place != $0.place + 1 }.count, gaps = zip(starts, starts.dropFirst()).map { Double($1.tick - $0.tick) / 120 }
        print(String(format: "%d pictures, %d passed over, %d problems, each on for %.0f to %.0f s", starts.count, skipped, player.complaints.count, gaps.min() ?? 0, gaps.max() ?? 0))
        exit(0)
    }
    private static func flashes(_ photographs: [URL], _ name: String, _ renderer: LiveRenderer, _ seconds: Double, _ seeds: ClosedRange<UInt64>) throws -> Never {
        let shape = LiveFilm.Shape(width: 640, height: 360), fps = 60, kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LiveRenderer.shown, width: shape.width, height: shape.height, mipmapped: false)
        kind.usage = [.renderTarget, .shaderRead]; kind.storageMode = .private
        let target = renderer.device.makeTexture(descriptor: kind)!, meters = try [160, 320, 40].map { try LiveMeter(renderer.device, width: shape.width, height: shape.height, across: $0) }
        let beat = (0..<Int(seconds * 60) + 60).map { LiveHearing(decibels: SIMD4(repeating: $0 % 20 < 6 ? -8 : -50)) }
        let cues = stride(from: 1.0, to: seconds, by: 1).map { LiveCueAt(at: $0, cue: .next) }
        print("share of a 10° field over three flashes a second, light/red: a third of the picture | square of a third, half and all of the height | whole picture | the first again in squares half and four times as large")
        for seed in seeds { for loud in [false, true] {
            renderer.reset()
            let settings = LiveSettings(seed: seed, wild: 1)
            let player = LivePlayer(settings, material: LiveFolder(photographs, name: name, seed: seed, ratio: shape.ratio, renderer: renderer), cues: cues, input: loud ? .record(beat) : .none, waits: true)
            var counts = meters.map { LiveFlashes(columns: $0.columns, rows: $0.rows, fps: Double(fps)) }
            for i in 0..<Int(seconds) * fps { try autoreleasepool {
                player.advance(to: (i + 1) * 2)
                let commands = renderer.queue.makeCommandBuffer()!
                try renderer.draw(player.show.frame(width: shape.width, height: shape.height, seconds: 1 / Double(fps)), width: shape.width, height: shape.height, into: target, with: commands)
                for meter in meters { meter.measure(target, with: commands) }
                commands.commit(); commands.waitUntilCompleted()
                for n in meters.indices { counts[n].add(meters[n].values) }
            } }
            func text(_ w: LiveFlashes.Worst) -> String { String(format: "%4.1f/%4.1f", w.light * 100, w.red * 100) }
            print("seed \(seed) \(loud ? "beat " : "quiet")  \(text(counts[0].fields[0])) | \(counts[0].fields.dropFirst().map(text).joined(separator: "  ")) | \(text(counts[0].whole)) | \(text(counts[1].fields[0]))  \(text(counts[2].fields[0]))   \(player.titles.count) pictures")
        } }
        exit(0)
    }
}
