import AVFoundation
import CoreVideo

/// Writes a performance as a video, frame by frame, without a window. It is as fast as the Mac can draw
/// and encode, and the same performance always gives the same pictures.
final class LiveFilm {
    struct Shape: Equatable {
        var width: Int, height: Int
        static let named = ["1080p": Shape(width: 1920, height: 1080), "1440p": Shape(width: 2560, height: 1440), "4k": Shape(width: 3840, height: 2160)]
        /// A name, or a size such as 1080x1920. Video needs even numbers.
        init?(_ text: String) {
            if let known = Self.named[text.lowercased()] { self = known; return }
            let parts = text.lowercased().split(separator: "x").compactMap { Int($0) }
            guard parts.count == 2, parts.allSatisfy({ (128...8192).contains($0) && $0 % 2 == 0 }), parts[0] * parts[1] <= 7680 * 4320 else { return nil }
            self.init(width: parts[0], height: parts[1])
        }
        init(width: Int, height: Int) { self.width = width; self.height = height }
        var ratio: Double { Double(width) / Double(height) }
    }
    struct Outcome {
        var frames = 0, stopped = false
        /// Milliseconds that the graphics card needed for each frame.
        var drawing: [Double] = []
        /// Relative luminance of every frame: sixteen parts and then the whole picture.
        var light: [[Float]] = []
        var stills: [(number: Int, style: String, image: CGImage)] = []
    }
    enum Problem: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let why) = self { return "The video couldn’t be written. \(why)" }; return nil }
    }

    /// Draws frames without writing them, for checks and measurements.
    static func play(_ player: LivePlayer, renderer: LiveRenderer, shape: Shape, fps: Int, seconds: Double, stills: Int = 0, each: ((Int, CVPixelBuffer?) throws -> Void)? = nil,
                     pool: CVPixelBufferPool? = nil, stop: () -> Bool = { false }) throws -> Outcome {
        var outcome = Outcome(), cache: CVMetalTextureCache?
        let count = max(1, Int((seconds * Double(fps)).rounded())), each_ = each
        if pool != nil { CVMetalTextureCacheCreate(nil, nil, renderer.device, nil, &cache) }
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LiveRenderer.shown, width: shape.width, height: shape.height, mipmapped: false)
        kind.usage = [.renderTarget, .shaderRead]; kind.storageMode = .shared
        let own = pool == nil ? renderer.device.makeTexture(descriptor: kind) : nil
        let moments = Set((0..<stills).map { Int((Double($0) + 0.6) / Double(stills) * Double(count)) })
        for i in 0..<count {
            if stop() { outcome.stopped = true; break }
            try autoreleasepool {
                player.advance(to: Int((Double(i + 1) / Double(fps) * Double(LiveShow.rate)).rounded()))
                if player.hopeless, let problem = player.problem { throw problem }
                var buffer: CVPixelBuffer?, target = own, view: CVMetalTexture?
                if let pool, let cache {
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw Problem.failed("There isn’t enough memory.") }
                    CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, LiveRenderer.shown, shape.width, shape.height, 0, &view)
                    target = view.flatMap(CVMetalTextureGetTexture)
                }
                guard let target, let commands = renderer.queue.makeCommandBuffer() else { throw LiveRenderer.Problem.noGraphics }
                try renderer.draw(player.show.frame(width: shape.width, height: shape.height, seconds: 1 / Double(fps)), width: shape.width, height: shape.height, into: target, with: commands)
                commands.commit(); commands.waitUntilCompleted()
                if let error = commands.error { throw LiveRenderer.Problem.failed(error.localizedDescription) }
                outcome.drawing.append((commands.gpuEndTime - commands.gpuStartTime) * 1000)
                outcome.light.append(renderer.shownLight)
                if moments.contains(i), let still = still(target) { outcome.stills.append((i / fps, player.titles.last ?? "", still)) }
                try each_?(i, buffer)
                outcome.frames += 1
                if i % 60 == 0, let cache { CVMetalTextureCacheFlush(cache, 0) }
            }
        }
        return outcome
    }
    private static func still(_ texture: MTLTexture) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return LiveRenderer.image(bytes, width: texture.width, height: texture.height).flatMap { SourceImage.resized($0, maximum: 640) }
    }

    /// Writes `file`, which must not exist. The sound is the file that Live listened to, if there is one.
    static func write(_ player: LivePlayer, renderer: LiveRenderer, shape: Shape, fps: Int, seconds: Double, sound: URL?, soundStart: Double = 0, to file: URL, stop: @escaping () -> Bool, progress: @escaping (Double) -> Void) throws -> Outcome {
        let master = file.pathExtension.lowercased() == "mov"
        let writer = try AVAssetWriter(outputURL: file, fileType: master ? .mov : .mp4)
        let pixels = shape.width * shape.height, large = max(shape.width, shape.height) > 4096
        var transfer = AVVideoTransferFunction_ITU_R_709_2
        if #available(macOS 15.0, *) { transfer = AVVideoTransferFunction_IEC_sRGB }
        var settings: [String: Any] = [AVVideoCodecKey: master ? AVVideoCodecType.proRes422HQ : large ? .hevc : .h264, AVVideoWidthKey: shape.width, AVVideoHeightKey: shape.height,
            // The picture is sRGB, and saying so keeps its colours exact in players that manage colour.
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
        if !master {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: min(120_000_000, Int(Double(pixels * fps) * 0.2)), AVVideoExpectedSourceFrameRateKey: fps, AVVideoMaxKeyFrameIntervalDurationKey: 2]
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: shape.width, kCVPixelBufferHeightKey as String: shape.height,
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        guard writer.canAdd(video) else { throw Problem.failed("This Mac can’t encode \(shape.width) × \(shape.height) pixels.") }
        writer.add(video)
        let tape = try sound.map { try Tape($0, start: soundStart, seconds: seconds, fade: LiveShow.ending, master: master) }
        if let tape { guard writer.canAdd(tape.input) else { throw Problem.failed("The sound can’t be added.") }; writer.add(tape.input) }
        guard writer.startWriting() else { throw Problem.failed(writer.error?.localizedDescription ?? "") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw Problem.failed("There isn’t enough memory.") }
        let outcome: Outcome
        do {
            outcome = try play(player, renderer: renderer, shape: shape, fps: fps, seconds: seconds, stills: 12, each: { i, buffer in
                CVBufferSetAttachment(buffer!, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(buffer!, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
                CVBufferSetAttachment(buffer!, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                let moment = Double(i) / Double(fps)
                try tape?.play(until: moment + 0.7)
                let since = Date()
                while !video.isReadyForMoreMediaData {
                    if writer.status == .failed { throw Problem.failed(writer.error?.localizedDescription ?? "") }
                    if Date().timeIntervalSince(since) > 60 { throw Problem.failed("The encoder stopped answering.") }
                    try tape?.play(until: moment + 2); usleep(1000)
                }
                guard adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(fps))) else { throw Problem.failed(writer.error?.localizedDescription ?? "") }
                progress(moment / seconds)
            }, pool: pool, stop: stop)
        } catch { writer.cancelWriting(); throw error }
        let end = Double(outcome.frames) / Double(fps)
        video.markAsFinished()
        if let tape { try tape.play(until: end, waits: true); tape.finish() }
        writer.endSession(atSourceTime: CMTime(value: Int64(outcome.frames), timescale: Int32(fps)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw Problem.failed(writer.error?.localizedDescription ?? "") }
        return outcome
    }

    /// The sound of a video: a file that starts again when it ends and goes quiet with the picture.
    private final class Tape {
        let input: AVAssetWriterInput
        private let audio: AVAudioFile, start: Double, seconds: Double, fade: Double
        private var written: Int64 = 0, finished = false
        init(_ url: URL, start: Double, seconds: Double, fade: Double, master: Bool) throws {
            audio = try AVAudioFile(forReading: url); self.start = start; self.seconds = seconds; self.fade = fade
            let format = audio.processingFormat, channels = min(2, Int(format.channelCount))
            var settings: [String: Any] = [AVFormatIDKey: master ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC, AVSampleRateKey: min(48_000, format.sampleRate), AVNumberOfChannelsKey: channels]
            if master { settings.merge([AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]) { $1 } }
            else { settings[AVEncoderBitRateKey] = 128_000 * channels }
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
        }
        /// The writer holds the picture back for as long as it expects more sound.
        func finish() { if !finished { finished = true; input.markAsFinished() } }
        func play(until moment: Double, waits: Bool = false) throws {
            guard !finished else { return }
            let rate = audio.processingFormat.sampleRate, end = Int64(min(moment, seconds) * rate)
            while written < end {
                if !input.isReadyForMoreMediaData { if waits { usleep(1000); continue }; return }
                // Before it begins there is silence.
                let quiet = Int64(start * rate) - written, wanted = AVAudioFrameCount(min(8192, end - written, quiet > 0 ? quiet : .max))
                guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: wanted) else { return }
                if quiet > 0 {
                    buffer.frameLength = wanted
                    for c in 0..<Int(buffer.format.channelCount) { buffer.floatChannelData?[c].update(repeating: 0, count: Int(wanted)) }
                } else {
                    if audio.framePosition >= audio.length { audio.framePosition = 0 }
                    try audio.read(into: buffer, frameCount: wanted)
                }
                guard buffer.frameLength > 0, let samples = buffer.floatChannelData else { audio.framePosition = 0; continue }
                for c in 0..<Int(buffer.format.channelCount) { for i in 0..<Int(buffer.frameLength) {
                    samples[c][i] *= Float(min(1, max(0, (seconds - Double(written + Int64(i)) / rate) / fade)))
                } }
                guard let sample = Self.sample(buffer, at: written), input.append(sample) else { throw Problem.failed("The sound can’t be encoded.") }
                written += Int64(buffer.frameLength)
            }
            if moment >= seconds { finish() }
        }
        private static func sample(_ buffer: AVAudioPCMBuffer, at start: Int64) -> CMSampleBuffer? {
            let rate = CMTimeScale(buffer.format.sampleRate)
            var sample: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate), presentationTimeStamp: CMTime(value: start, timescale: rate), decodeTimeStamp: .invalid)
            guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription,
                                       sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample,
                  CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList) == noErr else { return nil }
            return sample
        }
    }
}
