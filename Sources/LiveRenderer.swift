import CoreGraphics
import Metal

/// A photograph on the graphics card.
final class LivePhotograph {
    let texture: MTLTexture
    var width: Int { texture.width }
    var height: Int { texture.height }
    init(_ texture: MTLTexture) { self.texture = texture }
}

/// Draws one frame of Live. Core Image needs 23 ms for a Flow picture at 2560 × 1440 on an M2 Pro, and a
/// change would need two of them, so Live has its own passes:
///
/// sheets (photographs and patterns over each other) → geometry (all distortions and structures in one
/// step, four samples per pixel) → blur → colour → finish (halftone, contrast, grain) → steady (limits
/// how fast light rises) → present.
final class LiveRenderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private var passes: [String: MTLRenderPipelineState] = [:]
    private let steady: MTLComputePipelineState, calm: MTLComputePipelineState, gather: MTLComputePipelineState, soften: MTLComputePipelineState
    private let empty: MTLTexture
    /// What was shown last, which the next frame may only slowly exceed.
    private(set) var lights: MTLBuffer
    /// The same for small squares, 320 along the longer side.
    private var cells: MTLBuffer?, gains: MTLTexture?, soft: MTLTexture?, crowd: MTLTexture?
    private struct Canvas { let flat, bent, coloured, finished, soft, around, aroundAgain: MTLTexture }
    private var canvas: Canvas?

    enum Problem: LocalizedError {
        case noGraphics, failed(String)
        var errorDescription: String? {
            switch self {
            case .noGraphics: return "The graphics system isn’t available. Run Meld from a normal session on the Mac."
            case .failed(let why): return "The graphics system stopped. \(why)"
            }
        }
    }

    init(device: MTLDevice? = MTLCreateSystemDefaultDevice()) throws {
        guard let device, let queue = device.makeCommandQueue(), let lights = device.makeBuffer(length: 256, options: .storageModeShared) else { throw Problem.noGraphics }
        self.device = device; self.queue = queue; self.lights = lights
        memset(lights.contents(), 0, lights.length)
        let options = MTLCompileOptions(); options.languageVersion = .version3_0
        let library = try device.makeLibrary(source: LiveShaders.source, options: options)
        for (name, format) in [("sheets", Self.format), ("geometry", Self.format), ("blurred", Self.format), ("colour", Self.format), ("wide", Self.format), ("finish", Self.format), ("present", Self.shown)] {
            let pass = MTLRenderPipelineDescriptor()
            pass.vertexFunction = library.makeFunction(name: "cover"); pass.fragmentFunction = library.makeFunction(name: name)
            pass.colorAttachments[0].pixelFormat = format
            passes[name] = try device.makeRenderPipelineState(descriptor: pass)
        }
        steady = try device.makeComputePipelineState(function: library.makeFunction(name: "steady")!)
        calm = try device.makeComputePipelineState(function: library.makeFunction(name: "calm")!)
        gather = try device.makeComputePipelineState(function: library.makeFunction(name: "gather")!)
        soften = try device.makeComputePipelineState(function: library.makeFunction(name: "soften")!)
        let small = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        empty = device.makeTexture(descriptor: small)!
    }
    /// Light is added up as light, in half floats.
    private static let format = MTLPixelFormat.rgba16Float
    static let shown = MTLPixelFormat.bgra8Unorm_srgb

    /// Starts from black again.
    func reset() { memset(lights.contents(), 0, lights.length); cells = nil }
    /// Lets go of everything that can be made again, after the graphics card failed.
    func recover() { canvas = nil; reset() }
    /// For tests: a frame fails instead of being drawn.
    var failure: (() -> Error?)?

    // MARK: Photographs

    /// Copies a photograph to the graphics card, with smaller versions of itself.
    func photograph(_ image: CGImage) -> LivePhotograph? {
        let w = image.width, h = image.height, row = w * 4
        guard w > 0, h > 0, let bytes = device.makeBuffer(length: row * h, options: .storageModeShared),
              let context = CGContext(data: bytes.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Transparent photographs lie on white paper.
        context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: true)
        kind.storageMode = .private; kind.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: kind), let commands = queue.makeCommandBuffer(), let copy = commands.makeBlitCommandEncoder() else { return nil }
        copy.copy(from: bytes, sourceOffset: 0, sourceBytesPerRow: row, sourceBytesPerImage: row * h, sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        if texture.mipmapLevelCount > 1 { copy.generateMipmaps(for: texture) }
        copy.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        return commands.status == .completed ? LivePhotograph(texture) : nil
    }

    // MARK: Drawing

    private func prepare(_ w: Int, _ h: Int) throws -> Canvas {
        if let canvas, canvas.flat.width == w, canvas.flat.height == h { return canvas }
        canvas = nil
        func texture(_ w: Int, _ h: Int, _ smaller: Bool) throws -> MTLTexture {
            let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: max(1, w), height: max(1, h), mipmapped: smaller)
            kind.storageMode = .private; kind.usage = [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: kind) else { throw Problem.failed("There isn’t enough memory for \(w) × \(h) pixels.") }
            return texture
        }
        let long = Double(max(w, h)), soft = min(1, 800 / long), around = min(1, 96 / long)
        func scaled(_ v: Int, _ f: Double) -> Int { Int((Double(v) * f).rounded(.up)) }
        let new = Canvas(flat: try texture(w, h, true), bent: try texture(w, h, true), coloured: try texture(w, h, true), finished: try texture(w, h, true),
                         soft: try texture(scaled(w, soft), scaled(h, soft), false), around: try texture(scaled(w, around), scaled(h, around), false),
                         aroundAgain: try texture(scaled(w, around), scaled(h, around), false))
        canvas = new
        return new
    }
    private func squares(_ w: Int, _ h: Int) throws -> (cells: MTLBuffer, gains: MTLTexture, soft: MTLTexture, crowd: MTLTexture) {
        let long = Double(max(w, h)), across = min(320, long), columns = max(1, Int((Double(w) * across / long).rounded())), rows = max(1, Int((Double(h) * across / long).rounded()))
        if let cells, let gains, let soft, let crowd, gains.width == columns, gains.height == rows { return (cells, gains, soft, crowd) }
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: columns, height: rows, mipmapped: false)
        kind.storageMode = .private; kind.usage = [.shaderRead, .shaderWrite]
        // Where many squares flash at once, with smaller copies for the share in the surroundings.
        let wide = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: columns, height: rows, mipmapped: true)
        wide.storageMode = .private; wide.usage = [.shaderRead, .shaderWrite, .renderTarget]
        guard let new = device.makeBuffer(length: columns * rows * 48, options: .storageModeShared), let texture = device.makeTexture(descriptor: kind), let even = device.makeTexture(descriptor: kind), let many = device.makeTexture(descriptor: wide) else { throw Problem.failed("There isn’t enough memory.") }
        // They start with everything let through and nothing counted.
        let values = new.contents().bindMemory(to: Float.self, capacity: columns * rows * 12)
        for i in 0..<columns * rows * 12 { values[i] = [9, 10].contains(i % 12) ? 1 : 0 }
        cells = new; gains = texture; soft = even; crowd = many
        return (new, texture, even, many)
    }
    /// `frame` was made for `width` × `height`, and `target` may have another size.
    func draw(_ frame: LiveFrame, width: Int, height: Int, into target: MTLTexture, with commands: MTLCommandBuffer) throws {
        if let error = failure?() { throw error }
        let canvas = try prepare(width, height), long = Double(max(width, height))
        var look = frame.look, sheets = frame.sheets
        look.screenSize = .init(Float(target.width), Float(target.height), 0, 0)
        func draw(_ name: String, into output: MTLTexture, _ inputs: [MTLTexture], _ bind: ((MTLRenderCommandEncoder) -> Void)? = nil) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = output; pass.colorAttachments[0].loadAction = .dontCare; pass.colorAttachments[0].storeAction = .store
            let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
            encoder.label = name; encoder.setRenderPipelineState(passes[name]!)
            encoder.setFragmentBytes(&look, length: MemoryLayout<LiveUniforms.Look>.stride, index: 0)
            for (i, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: i) }
            bind?(encoder)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); encoder.endEncoding()
        }
        func smaller(_ texture: MTLTexture) {
            let blit = commands.makeBlitCommandEncoder()!
            blit.generateMipmaps(for: texture); blit.endEncoding()
        }
        let photographs = (0..<LiveShow.mostSheets).map { $0 < frame.photographs.count ? frame.photographs[$0]?.texture ?? empty : empty }
        draw("sheets", into: canvas.flat, photographs) { $0.setFragmentBytes(&sheets, length: MemoryLayout<LiveUniforms.Sheet>.stride * max(1, sheets.count), index: 1) }
        if look.block.y > 0 || look.mosaic.z > 0 { smaller(canvas.flat) }
        draw("geometry", into: canvas.bent, [canvas.flat])
        if look.blur.x + look.zoom.x > 0.001 { smaller(canvas.bent); draw("blurred", into: canvas.soft, [canvas.bent]) }
        draw("colour", into: canvas.coloured, [canvas.bent, canvas.soft])
        if look.ink.w > 0 {
            // The wide surroundings that a halftone is measured against.
            smaller(canvas.coloured)
            let reach = 0.44 * long, w = Double(canvas.around.width), h = Double(canvas.around.height)
            for (x, y, input, output, level) in [(reach / Double(width), 0, canvas.coloured, canvas.aroundAgain, max(0, log2(long / 48))), (0, reach / Double(height), canvas.aroundAgain, canvas.around, 0)] {
                var way = (SIMD4<Float>(Float(x), Float(y), Float(1 / w), Float(1 / h)), SIMD4<Float>(Float(level), 0, 0, 0))
                draw("wide", into: output, [input]) { $0.setFragmentBytes(&way, length: 32, index: 0) }
            }
        }
        draw("finish", into: canvas.finished, [canvas.coloured, canvas.around])
        smaller(canvas.finished)
        let squares = try squares(width, height), measure = commands.makeComputeCommandEncoder()!
        measure.setComputePipelineState(steady); measure.setTexture(canvas.finished, index: 0)
        measure.setBytes(&look, length: MemoryLayout<LiveUniforms.Look>.stride, index: 0); measure.setBuffer(lights, offset: 0, index: 1)
        measure.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        measure.setBuffer(squares.cells, offset: 0, index: 2)
        for (step, textures) in [(calm, [canvas.finished, squares.gains, squares.crowd]), (gather, [squares.crowd]), (soften, [squares.gains, squares.soft])] {
            measure.setComputePipelineState(step)
            for (i, texture) in textures.enumerated() { measure.setTexture(texture, index: i) }
            measure.dispatchThreads(MTLSize(width: squares.gains.width, height: squares.gains.height, depth: 1), threadsPerThreadgroup: MTLSize(width: step.threadExecutionWidth, height: 4, depth: 1))
        }
        measure.endEncoding()
        let shrink = commands.makeBlitCommandEncoder()!; shrink.generateMipmaps(for: squares.crowd); shrink.endEncoding()
        draw("present", into: target, [canvas.finished, squares.soft]) { [lights] in $0.setFragmentBuffer(lights, offset: 0, index: 1) }
    }

    /// Draws one frame and waits for it. Returns the picture as BGRA bytes.
    func pixels(_ frame: LiveFrame, width: Int, height: Int) throws -> [UInt8] {
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.shown, width: width, height: height, mipmapped: false)
        kind.storageMode = .shared; kind.usage = [.renderTarget, .shaderRead]
        guard let target = device.makeTexture(descriptor: kind), let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
        try draw(frame, width: width, height: height, into: target, with: commands)
        commands.commit(); commands.waitUntilCompleted()
        if let error = commands.error { throw Problem.failed(error.localizedDescription) }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }
    static func image(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }
}
