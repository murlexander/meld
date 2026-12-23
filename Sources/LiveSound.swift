import Accelerate
import AVFoundation

/// How loud a moment is, all together and in three bands. Live hears 60 of these a second and nothing
/// else, so a performance can be repeated from them, and no sound is ever stored.
struct LiveHearing: Equatable {
    /// Decibels from -80 (0) to 0 (255) of everything, 20-200 Hz, 200-2500 Hz and 2500-10000 Hz.
    var bytes: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)
    static let silence = LiveHearing()
    /// Live wasn't listening. No sound measures like this.
    static let none = LiveHearing((0, 255, 255, 255))
    static func == (a: Self, b: Self) -> Bool { a.bytes == b.bytes }
    var decibels: SIMD4<Double> { SIMD4(Double(bytes.0), Double(bytes.1), Double(bytes.2), Double(bytes.3)) / 255 * 80 - 80 }
    init() {}
    init(_ bytes: (UInt8, UInt8, UInt8, UInt8)) { self.bytes = bytes }
    init(decibels d: SIMD4<Double>) {
        func byte(_ v: Double) -> UInt8 { v.isFinite ? UInt8(min(255, max(0, (v + 80) / 80 * 255)).rounded()) : 0 }
        bytes = (byte(d.x), byte(d.y), byte(d.z), byte(d.w))
    }
}

enum LiveSound {
    static let rate = 60
    static let bands = [20.0...200, 200.0...2500, 2500.0...10_000]

    /// The levels that move the picture, each from 0 to 1.
    struct Levels: Equatable {
        /// How much Live listens at all. It comes and goes in about two seconds.
        var presence = 0.0
        var loud = 0.0, low = 0.0, mid = 0.0, high = 0.0
        /// The loudness of the last few seconds.
        var swell = 0.0
    }

    /// Measures the last 2048 samples of a sound.
    final class Analyser {
        static let window = 2048
        private let sampleRate: Double
        private let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        private let hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 2048, isHalfWindow: false)
        private var real = [Float](repeating: 0, count: 1024), imaginary = [Float](repeating: 0, count: 1024)
        init(sampleRate: Double) { self.sampleRate = sampleRate }
        deinit { vDSP_destroy_fftsetup(setup) }

        func hear(_ samples: UnsafeBufferPointer<Float>) -> LiveHearing {
            precondition(samples.count == Self.window)
            // The loudness follows the last thirtieth of a second.
            let recent = UnsafeBufferPointer(rebasing: samples.suffix(min(Self.window, Int(sampleRate / 30))))
            let loud = Double(vDSP.rootMeanSquare(recent))
            var power = [Double](repeating: 0, count: 3)
            let shaped = vDSP.multiply(samples, hann)
            real.withUnsafeMutableBufferPointer { r in imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                shaped.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, 1024) }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                for bin in 1..<1024 {
                    let hertz = Double(bin) * sampleRate / Double(Self.window)
                    guard let band = LiveSound.bands.firstIndex(where: { $0.contains(hertz) }) else { continue }
                    // A sine of amplitude 1 measures the same here as in `loud`.
                    power[band] += Double(r[bin] * r[bin] + i[bin] * i[bin])
                }
            } }
            let scale = 1 / (Double(Self.window) * Double(Self.window) * 0.75)
            func decibels(_ level: Double) -> Double { 20 * log10(max(level, 1e-5)) }
            return LiveHearing(decibels: SIMD4(decibels(loud), decibels((power[0] * scale).squareRoot()), decibels((power[1] * scale).squareRoot()), decibels((power[2] * scale).squareRoot())))
        }
    }

    /// Turns what is heard into levels that breathe. It adapts to a quiet or a loud source, rises in
    /// about a fifth of a second and sinks in about half a second.
    struct Follower {
        var slow = false
        private var ceiling = SIMD4<Double>(repeating: -24), first = SIMD4<Double>(), second = SIMD4<Double>()
        private(set) var levels = Levels()
        init(slow: Bool = false) { self.slow = slow }

        /// `nil` means that Live isn't listening.
        mutating func hear(_ heard: LiveHearing?) -> Levels {
            let dt = 1 / Double(LiveSound.rate)
            levels.presence = min(1, max(0, levels.presence + (heard == nil ? -dt : dt) / 2))
            let decibels = (heard ?? .silence).decibels
            func toward(_ seconds: Double) -> Double { 1 - exp(-dt / (slow ? seconds * 3 : seconds)) }
            for i in 0..<4 {
                ceiling[i] = decibels[i] > ceiling[i] ? ceiling[i] + (decibels[i] - ceiling[i]) * toward(0.25) : max(-46, ceiling[i] - 1.0 * dt)
                let height = min(1, max(0, (decibels[i] - ceiling[i] + 24) / 24)), target = height * height
                first[i] += (target - first[i]) * toward(target > first[i] ? 0.08 : 0.42)
                second[i] += (first[i] - second[i]) * toward(0.11)
            }
            levels.loud = second[0]; levels.low = second[1]; levels.mid = second[2]; levels.high = second[3]
            levels.swell += (levels.loud - levels.swell) * toward(2.5)
            return levels
        }
    }

    enum Problem: LocalizedError {
        case unreadable(String), noInput, refused
        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "\(name) can’t be played. Choose a sound file such as M4A, MP3, WAV or AIFF."
            case .noInput: return "This Mac has no sound input."
            case .refused: return "Meld may not use the microphone. Allow it in System Settings > Privacy & Security > Microphone."
            }
        }
    }

    /// A sound file, measured from its start to its end ahead of being played. It repeats.
    final class Track {
        let file: URL, seconds: Double
        private let condition = NSCondition()
        private var heard: [LiveHearing] = []
        private let count: Int
        private let job = CancellableJob()

        init(_ url: URL) throws {
            file = url
            guard let audio = try? AVAudioFile(forReading: url), audio.length > 0, audio.processingFormat.sampleRate > 0 else { throw Problem.unreadable(url.lastPathComponent) }
            seconds = Double(audio.length) / audio.processingFormat.sampleRate
            count = max(1, Int(seconds * Double(LiveSound.rate)))
            DispatchQueue.global(qos: .userInitiated).async { self.measure(audio) }
        }
        /// Ends the measuring of a sound that isn't needed any more.
        func cancel() { job.cancel() }
        private func measure(_ audio: AVAudioFile) {
            let format = audio.processingFormat, rate = format.sampleRate, analyser = Analyser(sampleRate: rate), window = Analyser.window
            // The samples so far, from `start` on. Before the sound there is silence.
            var samples = [Float](repeating: 0, count: window), start = -window
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536)!
            var ended = false
            for i in 0..<count {
                let end = Int(Double(i + 1) / Double(LiveSound.rate) * rate)
                while start + samples.count < end, !ended {
                    guard (try? audio.read(into: buffer)) != nil, buffer.frameLength > 0, let channels = buffer.floatChannelData else { ended = true; break }
                    let n = Int(buffer.frameLength), channelCount = Int(format.channelCount)
                    var mono = [Float](repeating: 0, count: n)
                    for c in 0..<channelCount { vDSP.add(mono, UnsafeBufferPointer(start: channels[c], count: n), result: &mono) }
                    vDSP.divide(mono, Float(channelCount), result: &mono)
                    samples.append(contentsOf: mono)
                }
                if start + samples.count < end { samples.append(contentsOf: repeatElement(0, count: end - start - samples.count)) }
                let from = end - window - start
                let moment = samples.withUnsafeBufferPointer { analyser.hear(UnsafeBufferPointer(rebasing: $0[from..<from + window])) }
                if from > 262_144 { samples.removeFirst(from); start += from }
                condition.lock(); heard.append(moment); condition.broadcast(); condition.unlock()
                if job.cancelled { return }
            }
        }
        /// What is heard at a moment, counted in sixtieths of a second. It waits for the measuring.
        func hearing(_ index: Int) -> LiveHearing {
            let i = index % count
            condition.lock(); defer { condition.unlock() }
            while heard.count <= i, !job.cancelled { condition.wait(until: Date().addingTimeInterval(0.1)) }
            return heard.count > i ? heard[i] : .silence
        }
    }

    /// The microphone, or whatever input the Mac uses. macOS asks for permission the first time.
    final class Microphone {
        private let engine = AVAudioEngine()
        private let lock = NSLock()
        private var recent = [Float](repeating: 0, count: Analyser.window)
        private var analyser: Analyser?
        private var observer: NSObjectProtocol?

        static func ask(_ answer: @escaping (Bool) -> Void) {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: answer(true)
            case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { allowed in DispatchQueue.main.async { answer(allowed) } }
            default: answer(false)
            }
        }
        func start() throws {
            try listen()
            // Another device was plugged in or chosen.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.engine.inputNode.removeTap(onBus: 0); try? self?.listen()
            }
        }
        private func listen() throws {
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.noInput }
            lock.lock(); analyser = Analyser(sampleRate: format.sampleRate); lock.unlock()
            input.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
                guard let self, let channels = buffer.floatChannelData else { return }
                let n = min(Int(buffer.frameLength), Analyser.window), first = Int(buffer.frameLength) - n
                self.lock.lock(); defer { self.lock.unlock() }
                self.recent.removeFirst(n)
                self.recent.append(contentsOf: UnsafeBufferPointer(start: channels[0] + first, count: n))
            }
            engine.prepare(); try engine.start()
        }
        func stop() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil; engine.inputNode.removeTap(onBus: 0); engine.stop()
        }
        func hearing() -> LiveHearing {
            lock.lock(); defer { lock.unlock() }
            return recent.withUnsafeBufferPointer { analyser?.hear($0) } ?? .silence
        }
    }
}
