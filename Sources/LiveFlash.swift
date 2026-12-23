import Metal

/// Counts flashes in what was really drawn, in small squares, as WCAG 2.2 defines them.
///
/// A flash is a pair of opposing changes in relative luminance of 0.1 or more, where the darker one is
/// below 0.8, or a pair of opposing changes of more than 20 in (R - G - B) × 320 where one end is a
/// saturated red (R / (R + G + B) of 0.8 or more). What matters is how much of a field of view of ten
/// degrees flashes more than three times within a second. The usual limit is a quarter of it. How large
/// ten degrees are depends on how far away someone sits, so fields of several sizes are measured: a third
/// of the picture each way, which is a screen on a desk, then larger squares up to the whole height.
struct LiveFlashes {
    let columns: Int, rows: Int, fps: Double
    /// One direction of change after another in one square.
    private struct Turns {
        var extreme: Float = 0, saturated = false, rising = false, known = false
        /// The frames of the last seven changes, the latest first.
        var frames = (Int32.min / 2, Int32.min / 2, Int32.min / 2, Int32.min / 2, Int32.min / 2, Int32.min / 2, Int32.min / 2)
        mutating func turn(_ frame: Int32) { frames = (frame, frames.0, frames.1, frames.2, frames.3, frames.4, frames.5) }
        mutating func light(_ now: Float, _ frame: Int32) {
            guard known else { known = true; extreme = now; return }
            if rising ? now > extreme : now < extreme { extreme = now }
            else if abs(now - extreme) >= 0.1, min(now, extreme) < 0.8 { rising.toggle(); extreme = now; turn(frame) }
        }
        mutating func red(_ c: SIMD4<Float>, _ frame: Int32) {
            let now = max(0, c.x - c.y - c.z) * 320, full = c.x > 0.8 * (c.x + c.y + c.z) && now > 0
            guard known else { known = true; extreme = now; saturated = full; return }
            if rising ? now > extreme : now < extreme { extreme = now; saturated = full }
            else if abs(now - extreme) > 20 {
                let counts = saturated || full
                rising.toggle(); extreme = now; saturated = full
                if counts { turn(frame) }
            }
        }
        /// More than three pairs within a second. Seven changes are half a pair more than three.
        func flashes(_ frame: Int32, _ second: Int32) -> Bool { frame - frames.6 < second }
    }
    private var lights: [Turns], reds: [Turns], frame: Int32 = 0
    /// The largest share of a field that flashed more than three times in a second, by light and by red,
    /// for each size of field, and the share of the whole picture.
    struct Worst { var light = 0.0, red = 0.0; var most: Double { max(light, red) } }
    private(set) var fields: [Worst], whole = Worst()
    private let sizes: [(Int, Int)]
    /// The field that was worst.
    var worst: Double { max(whole.most, fields.map(\.most).max() ?? 0) }

    init(columns: Int, rows: Int, fps: Double) {
        self.columns = columns; self.rows = rows; self.fps = fps
        lights = Array(repeating: Turns(), count: columns * rows); reds = lights
        let short = min(columns, rows)
        sizes = [(max(1, columns / 3), max(1, rows / 3)), (short / 3, short / 3), (short / 2, short / 2), (short, short)].map { (max(1, $0.0), max(1, $0.1)) }
        fields = Array(repeating: Worst(), count: sizes.count)
    }
    mutating func add(_ cells: UnsafeBufferPointer<SIMD4<Float>>) {
        precondition(cells.count >= columns * rows)
        let second = Int32(fps.rounded())
        var light = [Int32](repeating: 0, count: (columns + 1) * (rows + 1)), red = light, any = (0, 0)
        for y in 0..<rows {
            var line = (Int32(0), Int32(0))
            for x in 0..<columns {
                let i = y * columns + x, c = cells[i]
                lights[i].light(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, frame); reds[i].red(c, frame)
                if lights[i].flashes(frame, second) { line.0 += 1; any.0 += 1 }
                if reds[i].flashes(frame, second) { line.1 += 1; any.1 += 1 }
                let at = (y + 1) * (columns + 1) + x + 1
                light[at] = light[at - columns - 1] + line.0; red[at] = red[at - columns - 1] + line.1
            }
        }
        frame += 1
        guard any.0 + any.1 > 0 else { return }
        whole.light = max(whole.light, Double(any.0) / Double(columns * rows)); whole.red = max(whole.red, Double(any.1) / Double(columns * rows))
        for (n, (w, h)) in sizes.enumerated() {
            var most = (Int32(0), Int32(0))
            for y in 0...(rows - h) { for x in 0...(columns - w) {
                let a = y * (columns + 1) + x, b = a + w, c = a + h * (columns + 1), d = c + w
                most.0 = max(most.0, light[d] - light[b] - light[c] + light[a]); most.1 = max(most.1, red[d] - red[b] - red[c] + red[a])
            } }
            fields[n].light = max(fields[n].light, Double(most.0) / Double(w * h)); fields[n].red = max(fields[n].red, Double(most.1) / Double(w * h))
        }
    }
}

/// Reads a finished frame in small squares, on the graphics card.
final class LiveMeter {
    let columns: Int, rows: Int, cells: MTLBuffer
    private let pass: MTLComputePipelineState
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void meter(texture2d<float> shown [[texture(0)]], device float4 *cells [[buffer(0)]], constant uint2 &grid [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
        uint2 size = uint2(shown.get_width(), shown.get_height()), a = at * size / grid, b = max(a + 1, (at + 1) * size / grid);
        float3 sum = float3(0);
        for (uint y = a.y; y < b.y; y++) { for (uint x = a.x; x < b.x; x++) { sum += shown.read(uint2(x, y)).rgb; } }
        cells[at.y * grid.x + at.x] = float4(sum / float((b.x - a.x) * (b.y - a.y)), 1);
    }
    """
    /// `across` squares along the longer side.
    init(_ device: MTLDevice, width: Int, height: Int, across: Int = 160) throws {
        let long = max(width, height), across = min(across, long)
        columns = max(1, (width * across + long / 2) / long); rows = max(1, (height * across + long / 2) / long)
        guard let cells = device.makeBuffer(length: columns * rows * 16, options: .storageModeShared) else { throw LiveRenderer.Problem.noGraphics }
        self.cells = cells
        pass = try device.makeComputePipelineState(function: device.makeLibrary(source: Self.source, options: nil).makeFunction(name: "meter")!)
    }
    func measure(_ shown: MTLTexture, with commands: MTLCommandBuffer) {
        let encoder = commands.makeComputeCommandEncoder()!
        var grid = SIMD2<UInt32>(UInt32(columns), UInt32(rows))
        encoder.setComputePipelineState(pass); encoder.setTexture(shown, index: 0); encoder.setBuffer(cells, offset: 0, index: 0); encoder.setBytes(&grid, length: 8, index: 1)
        encoder.dispatchThreads(MTLSize(width: columns, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: min(columns, pass.threadExecutionWidth), height: 1, depth: 1))
        encoder.endEncoding()
    }
    var values: UnsafeBufferPointer<SIMD4<Float>> { UnsafeBufferPointer(start: cells.contents().bindMemory(to: SIMD4<Float>.self, capacity: columns * rows), count: columns * rows) }
}
