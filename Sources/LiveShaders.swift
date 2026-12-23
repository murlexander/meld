/// The Metal source of Live. It is compiled when Live starts, because the command-line tools that
/// build Meld have no Metal compiler. `LiveRenderer` lists the passes in their order.
///
/// Every place is measured from the lower left corner in long edges of the canvas, so a picture is
/// the same at any size. The formulas follow `Renderer` and `Structure`, and `LiveTests` compares
/// the two. What Live adds: every distortion and structure has an amount that grows from nothing, and
/// it grows place by place (`spread`), so one picture turns into the next without a cut.
enum LiveShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Sheet {
        float4 row0, row1;   // canvas to picture: u = dot(row0.xyz, (x, y, 1)); w unused
        float4 info;         // kind (0 photograph, 1 stripes ... 5 noise, 6 plain), blend, opacity, lies on a ground of its own
        float4 mask, maskAt; // as in Renderer.mask
        float4 ink, paper;
        float4 seep;         // arrived 0-1, softness, darks first (1) or lights first (0), seed
        float4 more;         // pattern step, size of a pixel in the pattern
        float4 ground;
    };
    struct Look {
        float4 canvas;       // width, height, size of a pixel, seed
        float4 wave;         // reach, frequency, two phases
        float4 centre;       // x, y, twist, bulge
        float4 fold;         // mirror across x and y, sheets, samples per pixel
        float4 slit;         // cell, reach, waves, squeeze
        float4 slitTurn;     // cos, sin, amount, phase
        float4 mosaic;       // width, length, amount, orbit
        float4 mosaicTurn;   // cos, sin; softness and winding of a mirror's line
        float4 block;        // size, amount, softness of the colour a block takes, phase
        float4 blockAt;      // middle and reach of the part they lie in, length over width
        float4 blockTurn;    // cos, sin
        float4 screen;       // cell, amount, lines, gain
        float4 screenTurn;   // cos, sin
        float4 ink, paper;
        float4 blur;         // mix, length, cos, sin
        float4 zoom;         // mix, length
        float4 map;          // mix, keeps values, bands mix, bands
        float4 tone;         // saturation, contrast, hue in radians, light left by the black key
        float4 finish;       // grain, overlay, limit of a rise per second, seconds of this frame
        float4 stops[7];
        float4 screenSize;   // of the window or the video
    };
    struct Corner { float4 position [[position]]; };

    vertex Corner cover(uint i [[vertex_id]]) {
        return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) };
    }

    constant float3 light = float3(0.2126, 0.7152, 0.0722);
    static float value(float3 c) { return pow(max(dot(c, light), 0.0), 0.4545); }
    static float linear(float c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
    static float3 linear(float3 c) { return float3(linear(c.r), linear(c.g), linear(c.b)); }
    static float hash(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }
    static float scatter(int2 p) {
        uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u;
        h = (h ^ (h >> 13)) * 1274126177u;
        return float((h ^ (h >> 16)) & 0xffffffu) / 16777215.0;
    }
    static float cloud(float2 p) {
        float2 i = floor(p), f = p - i; f = f * f * (3 - 2 * f);
        int2 g = int2(i);
        return mix(mix(scatter(g), scatter(g + int2(1, 0)), f.x), mix(scatter(g + int2(0, 1)), scatter(g + int2(1, 1)), f.x), f.y);
    }
    /// Broad patches from 0 to 1, about as many low as high.
    static float field(float2 p, float seed) {
        float2 q = p + float2(seed * 17.13, seed * 9.71);
        float n = 0.62 * cloud(q * 2.6) + 0.28 * cloud(q * 6.1 + 31) + 0.10 * cloud(q * 14.0 + 77);
        return smoothstep(0.22, 0.78, n);
    }
    /// How far something has arrived here, when it has arrived by `amount` over all.
    static float spread(float amount, float here) {
        float t = clamp(amount * 2.2 - 1.2 * here, 0.0, 1.0);
        return t * t * (3 - 2 * t);
    }
    static float2 turned(float2 d, float2 t) { return float2(dot(d, t), dot(d, float2(-t.y, t.x))); }
    static float2 back(float2 q, float2 t) { return float2(q.x * t.x - q.y * t.y, q.x * t.y + q.y * t.x); }

    // MARK: Sheets

    static float lum(float3 c) { return dot(c, float3(0.3, 0.59, 0.11)); }
    static float3 withLum(float3 c, float l) {
        c += l - lum(c);
        float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b);
        if (n < 0) { c = l + (c - l) * l / max(l - n, 1e-5); }
        if (x > 1) { c = l + (c - l) * (1 - l) / max(x - l, 1e-5); }
        return c;
    }
    static float3 blend(int mode, float3 b, float3 s) {
        switch (mode) {
        case 1: return b * s;
        case 2: return b + s - b * s;
        case 3: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, b <= 0.5);
        case 4: {
            float3 d = select(sqrt(max(b, 0.0)), ((16 * b - 12) * b + 4) * b, b <= 0.25);
            return select(b + (2 * s - 1) * (d - b), b - (1 - 2 * s) * b * (1 - b), s <= 0.5);
        }
        case 5: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, s <= 0.5);
        case 6: return select(min(1.0, b / max(1 - s, 1e-4)), float3(0), b <= 0);
        case 7: return select(1 - min(1.0, (1 - b) / max(s, 1e-4)), float3(1), b >= 1);
        case 8: return abs(b - s);
        case 9: return b + s - 2 * b * s;
        case 10: return withLum(b, lum(s));
        case 11: return withLum(s, lum(b));
        default: return s;
        }
    }
    static float edge(float d, float w) { return clamp(0.5 - d / max(w, 1e-6), 0.0, 1.0); }
    /// The patterns of `Renderer.pattern`. `q` is in long edges.
    static float3 pattern(constant Sheet &s, float2 q, float2 size) {
        float step = s.more.x, w = s.more.y / step, on = 0;
        float2 c = q / step;
        switch (int(s.info.x)) {
        case 1: { float x = fract(c.x); on = edge(abs(x - 0.24) - 0.24, w); break; }
        case 2: on = edge(length(fract(c) - 0.25) - 0.25, w); break;
        case 3: {
            float2 f = fract(c * 0.5) * 2 - 1; // One square of each colour on either side of 0.
            float2 e = clamp(min(abs(f), 1 - abs(f)) / max(w, 1e-6), 0.0, 1.0) * sign(f);
            on = 0.5 + 0.5 * e.x * e.y; break;
        }
        case 4: { float r = length(q - 0.5 * size) / step, k = max(1.0, round(r)); on = edge(abs(r - k) - 0.175, w); break; }
        case 5: on = scatter(int2(floor(c * 8))); break;
        default: break;
        }
        return linear(mix(s.paper.rgb, s.ink.rgb, on)); // Mixed as Core Graphics mixes them.
    }

    fragment float4 sheets(Corner in [[stage_in]], constant Look &k [[buffer(0)]], constant Sheet *all [[buffer(1)]],
                           array<texture2d<float>, 18> photographs [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::mirrored_repeat, max_anisotropy(4));
        float2 p = float2(in.position.x * k.canvas.z, k.canvas.y - in.position.y * k.canvas.z);
        float3 below = float3(0);
        int count = int(k.fold.z);
        for (int i = 0; i < count; i++) {
            constant Sheet &s = all[i];
            float2 uv = float2(dot(s.row0.xyz, float3(p, 1)), dot(s.row1.xyz, float3(p, 1)));
            float3 c;
            if (s.info.x < 0.5) {
                // The size of a pixel is known, because every sheet lies flat.
                c = photographs[i].sample(smooth, uv, gradient2d(s.row0.xy * k.canvas.z, s.row1.xy * k.canvas.z)).rgb;
            } else { c = pattern(s, uv, k.canvas.xy); }
            float3 under = s.info.w > 0.5 ? s.ground.rgb : below;
            float3 over = mix(under, clamp(blend(int(s.info.y), under, c), 0.0, 1.0), s.info.z);
            if (s.mask.x > 0.5) {
                float t = s.mask.x < 1.5 ? value(under) : s.mask.x < 2.5 ? dot(p - s.maskAt.xy, s.maskAt.zw) : length(p - s.maskAt.xy);
                float m = smoothstep(s.mask.y, s.mask.z, t);
                over = mix(under, over, s.mask.w > 0.5 ? 1 - m : m);
            }
            if (s.seep.x < 1) {
                // A new sheet soaks into the picture through its darks or its lights, in broad patches.
                float here = value(below); here = s.seep.z > 0.5 ? here : 1 - here;
                float f = clamp((0.42 * here + 0.58 * field(p, s.seep.w) - 0.5) * 1.55 + 0.5, 0.0, 1.0), soft = s.seep.y; // Spread out, so that some of it changes at every moment.
                float m = smoothstep(f - soft, f + soft, s.seep.x * (1 + 2 * soft) - soft);
                // Pigment gathers a little along the wet edge.
                over = mix(below, over, m) * (1 - 0.32 * m * (1 - m));
            }
            below = over;
        }
        return float4(below, 1);
    }

    // MARK: Geometry

    /// Where the picture at `p` comes from, and how soft it is there (z).
    static float3 origin(float2 p, constant Look &k) {
        float2 size = k.canvas.xy, centre = k.centre.xy;
        float long_ = 1 / k.canvas.z, soft = 0;
        // Mirrors come in from the edge and stop before the middle.
        float2 line = k.mosaicTurn.w * sin(p.yx * 5.3 + k.wave.zw * 1.7 + float2(0, 2)) * min(1.0, 8 * abs(k.fold.xy)), rounded = k.mosaicTurn.z * min(1.0, 8 * abs(k.fold.xy));
        if (k.fold.x > 0) { float d = p.x - size.x * (1 - k.fold.x) - line.x; p.x -= d + sqrt(d * d + rounded.x * rounded.x); }
        if (k.fold.x < 0) { float d = p.x - size.x * -k.fold.x - line.x; p.x -= d - sqrt(d * d + rounded.x * rounded.x); }
        if (k.fold.y > 0) { float d = p.y - size.y * (1 - k.fold.y) - line.y; p.y -= d + sqrt(d * d + rounded.y * rounded.y); }
        if (k.fold.y < 0) { float d = p.y - size.y * -k.fold.y - line.y; p.y -= d - sqrt(d * d + rounded.y * rounded.y); }
        if (k.block.y > 0) {
            float2 side = k.block.x * float2(k.blockAt.w, 1), t = k.blockTurn.xy, cell = floor(turned(p - centre, t) / side), middle = back((cell + 0.5) * side, t) + centre;
            float a = spread(k.block.y, field(middle, k.canvas.w + 3));
            if (k.block.z > 0) {
                // They end block by block, and each one opens and closes in a rhythm of its own.
                float own = scatter(int2(cell) + int2(17, 91)), pace = scatter(int2(cell) + int2(53, 29));
                a *= 1 - smoothstep(0.7, 1.0, length(middle - k.blockAt.xy) / k.blockAt.z + 0.5 * (own - 0.5));
                a *= 1 - 0.85 * smoothstep(0.5, 0.9, 0.5 + 0.5 * sin(k.block.w * (0.6 + 0.8 * pace) + 6.2831853 * own));
            }
            p = mix(p, middle, a); soft = max(soft, k.block.x * k.block.z * a);
        }
        if (k.mosaic.z > 0) {
            float2 cell = k.mosaic.xy, t = k.mosaicTurn.xy, q = turned(p - centre, t) / cell, g = floor(q), best = q;
            float nearest = 100;
            for (int j = -1; j <= 1; j++) { for (int i = -1; i <= 1; i++) {
                float2 c = g + float2(i, j), h = float2(hash(c), hash(c + 37)), o = 0.8 * (h - 0.5);
                float turn = k.mosaic.w * (h.x > 0.5 ? 1 : -1) * (0.6 + 0.8 * h.y), cs = cos(turn), sn = sin(turn);
                float2 seed = c + 0.5 + float2(o.x * cs - o.y * sn, o.x * sn + o.y * cs), e = seed - q;
                float far = dot(e, e);
                if (far < nearest) { nearest = far; best = seed; }
            } }
            float2 seed = clamp(back(best * cell, t) + centre, float2(0), size);
            float a = spread(k.mosaic.z, field(seed, k.canvas.w + 7));
            p = mix(p, seed, a); soft = max(soft, cell.x * 0.75 * a);
        }
        if (k.slitTurn.z > 0) {
            float2 t = k.slitTurn.xy, q = turned(p - 0.5 * size, t);
            float number = floor(q.x / k.slit.x), middle = (number + 0.5) * k.slit.x;
            // Strips start to slide one by one.
            float a = spread(k.slitTurn.z, 0.5 * scatter(int2(int(number), 5)) + 0.5 * cloud(float2(middle * 4, k.canvas.w)));
            q = float2(middle + (q.x - middle) * mix(1.0, k.slit.w, a), q.y + a * k.slit.y * sin(6.2831853 * k.slit.z * middle + k.slitTurn.w));
            float2 s = fmod(back(q, t) + 0.5 * size + 4 * size, 2 * size);
            p = size - abs(s - size);
        }
        float2 d = p - centre;
        float r = length(d);
        if (r < 0.55) { d *= 1 - k.centre.w * smoothstep(0.0, 1.0, 1 - r / 0.55); r = length(d); }
        if (r < 0.7) { float a = -k.centre.z * smoothstep(0.0, 1.0, 1 - r / 0.7), c = cos(a), s = sin(a); d = float2(d.x * c - d.y * s, d.x * s + d.y * c); }
        p = centre + d;
        if (k.wave.x != 0) {
            // Meanders: a wave whose course is bent twice and whose reach differs from place to place,
            // because an even one looks like a ripple filter.
            float2 q = p * k.wave.y * 4.4;
            float one = k.wave.z, two = k.wave.w;
            q += 1.25 * float2(sin(q.y * 0.43 + one), cos(q.x * 0.37 - two + 2.1));
            q += 0.70 * float2(sin(q.y * 0.91 - two + 1.7), cos(q.x * 0.83 + one + 0.6));
            float reach = 0.62 + 0.38 * sin(q.x * 0.31 + q.y * 0.23 + 0.5 * one);
            p += 0.52 * k.wave.x * reach * float2(sin(q.y + one), cos(q.x + two));
        }
        return float3(p.x / size.x, 1 - p.y / size.y, soft > 0 ? max(0.0, log2(soft * long_)) : 0.0);
    }
    fragment float4 geometry(Corner in [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> flat [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::mirrored_repeat);
        constexpr float2 four[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
        int n = int(k.fold.w);
        float3 sum = float3(0);
        for (int i = 0; i < n; i++) {
            float2 at = in.position.xy + (n > 1 ? four[i] : float2(0));
            float3 o = origin(float2(at.x * k.canvas.z, k.canvas.y - at.y * k.canvas.z), k);
            sum += flat.sample(smooth, o.xy, level(o.z)).rgb;
        }
        return float4(sum / n, 1);
    }

    // MARK: Colour

    /// A motion and a zoom blur, at most 800 pixels across.
    fragment float4 blurred(Corner in [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 size = float2(picture.get_width(), picture.get_height());
        float reduce = max(1.0, max(size.x, size.y) / 800);
        float2 p = in.position.xy * reduce * k.canvas.z; // From the upper left here.
        float2 centre = float2(k.centre.x, k.canvas.y - k.centre.y);
        float share = k.zoom.x / max(1e-4, k.blur.x + k.zoom.x), lod = log2(reduce) + 1;
        float3 motion = float3(0), zoom = float3(0); float total = 0;
        for (int i = -12; i <= 12; i++) {
            float t = float(i) / 12, w = exp(-2 * t * t);
            total += w;
            if (share < 1) { motion += w * picture.sample(smooth, (p + float2(k.blur.z, -k.blur.w) * k.blur.y * 2 * t) / k.canvas.xy, level(lod)).rgb; }
            // Core Image smears outwards only, and further the further from the centre.
            if (share > 0) { zoom += w * picture.sample(smooth, (centre + (p - centre) * exp(-8.2 * k.zoom.y * (t + 1) * (t + 1) * 0.5)) / k.canvas.xy, level(lod)).rgb; }
        }
        return float4(mix(motion, zoom, share) / total, 1);
    }
    fragment float4 colour(Corner in [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> picture [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
        constexpr sampler smooth(filter::linear, address::mirrored_repeat);
        uint2 at = uint2(in.position.xy);
        float3 c = picture.read(at).rgb;
        float2 uv = in.position.xy * k.canvas.z / k.canvas.xy;
        float m = min(1.0, k.blur.x + k.zoom.x);
        if (m > 0.001) { c = mix(c, soft.sample(smooth, uv).rgb, m); }
        if (k.map.x > 0.001) {
            float ls = max(dot(c, light), 0.0), x = clamp(pow(ls, 0.4545), 0.0, 1.0) * 6;
            int i = min(5, int(x));
            float3 g = mix(k.stops[i].rgb, k.stops[i + 1].rgb, x - i);
            c = mix(c, mix(g, clamp(g + (ls - dot(g, light)), 0.0, 1.0), k.map.y), k.map.x);
        }
        if (k.map.z > 0.001) {
            // Bands with edges a little soft, because hard ones flicker when the picture moves.
            float l = max(dot(c, light), 0.0001), v = pow(l, 0.4545) * k.map.w, i = floor(v), q = (i + smoothstep(0.38, 0.62, v - i)) / k.map.w;
            c = mix(c, clamp(c * (pow(q, 2.2) / l), 0.0, 1.0), k.map.z);
        }
        if (abs(k.tone.z) > 0.001) {
            float cs = cos(k.tone.z), sn = sin(k.tone.z); float3 axis = float3(0.57735);
            float before = dot(c, light);
            c = c * cs + cross(axis, c) * sn + axis * dot(axis, c) * (1 - cs);
            c = clamp(c + before - dot(c, light), 0.0, 1.0);
        }
        return float4(c, 1);
    }

    // MARK: Finish

    /// Two passes of a wide blur, in a small picture.
    struct Way { float4 stride; float4 detail; }; // stride (x, y) and one over the size (z, w); level
    fragment float4 wide(Corner in [[stage_in]], constant Way &way [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float3 sum = float3(0); float total = 0;
        for (int i = -8; i <= 8; i++) {
            float t = float(i) / 8, w = exp(-2.4 * t * t);
            sum += w * picture.sample(smooth, in.position.xy * way.stride.zw + way.stride.xy * t, level(way.detail.x)).rgb; total += w;
        }
        return float4(sum / total, 1);
    }
    fragment float4 finish(Corner in [[stage_in]], constant Look &k [[buffer(0)]], texture2d<float> picture [[texture(0)]], texture2d<float> around [[texture(1)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 p = float2(in.position.x * k.canvas.z, k.canvas.y - in.position.y * k.canvas.z), uv = in.position.xy * k.canvas.z / k.canvas.xy;
        float3 c = picture.read(uint2(in.position.xy)).rgb;
        if (k.screen.y > 0.001) {
            // As `Structure.halftone`, but read from smaller copies of the picture.
            float cell = k.screen.x, lod = max(0.0, log2(cell * 0.7 / k.canvas.z)), r = cell * 0.3;
            float3 near = float3(0);
            for (int j = -1; j <= 1; j++) { for (int i = -1; i <= 1; i++) {
                near += picture.sample(smooth, uv + float2(i, j) * r / k.canvas.xy, level(lod)).rgb * (i == 0 ? 2 : 1) * (j == 0 ? 2 : 1) / 16;
            } }
            float tone = value(near), wide = value(around.sample(smooth, uv).rgb);
            tone = clamp(0.5 + 2.3 * (tone - mix(0.45, wide, 0.65)) + k.screen.w, 0.0, 1.0);
            float2 q = 6.2831853 * turned(p - k.centre.xy, k.screenTurn.xy) / cell;
            float dots = 0.5 + 0.25 * (cos(q.x) + cos(q.y)), lines = 0.5 + 0.5 * cos(q.x);
            float soft = 1.4 * k.canvas.z / cell * mix(1.0, 2.0, k.screen.z);
            float paper = smoothstep(-soft, soft, tone * 1.2 - 0.1 - mix(dots, lines, k.screen.z));
            c = mix(c, mix(k.ink.rgb, k.paper.rgb, paper), k.screen.y * spread(k.ink.w, field(p, k.canvas.w + 11)));
        }
        c = mix(float3(dot(c, float3(0.2125, 0.7154, 0.0721))), c, k.tone.x);
        c = clamp((c - 0.5) * k.tone.y + 0.5, 0.0, 1.0);
        if (k.finish.x > 0.001) {
            float n = scatter(int2(floor(p * 1200)));
            c = mix(c, blend(k.finish.y > 0.5 ? 3 : 4, c, float3(n)), k.finish.x);
        }
        return float4(c * k.tone.w, 1);
    }

    // MARK: Light

    struct Lights { float all; float parts[16]; float gain; float gains[16]; float shown[17]; };
    /// The light in the whole picture and in its sixteen parts may only rise slowly, whatever the recipe,
    /// the sound or the keys do.
    kernel void steady(texture2d<float> picture [[texture(0)]], constant Look &k [[buffer(0)]], device Lights &s [[buffer(1)]], uint i [[thread_position_in_grid]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float raw[16], all = 0;
        for (int part = 0; part < 16; part++) {
            float sum = 0;
            for (int j = 0; j < 8; j++) { for (int n = 0; n < 8; n++) {
                float2 uv = (float2(part % 4, part / 4) + (float2(n, j) + 0.5) / 8) / 4;
                sum += dot(picture.sample(smooth, uv, level(max(0.0, float(picture.get_num_mip_levels()) - 6))).rgb, light);
            } }
            raw[part] = sum / 64; all += raw[part] / 16;
        }
        float rise = k.finish.z * k.finish.w, fall = 1.8 * rise;
        float target = clamp(all, s.all - fall, s.all + rise);
        s.gain = clamp(target / max(all, 1e-5), 0.0, 1.25);
        s.all = all * s.gain;
        for (int part = 0; part < 16; part++) {
            float here = raw[part] * s.gain, t = clamp(here, s.parts[part] - 2.2 * fall, s.parts[part] + 2.2 * rise);
            s.gains[part] = clamp(t / max(here, 1e-5), 0.0, 1.25);
            s.parts[part] = here * s.gains[part];
            s.shown[part] = s.parts[part];
        }
        s.shown[16] = s.all;
    }
    static float parts(float2 out, device const Lights &s) {
        float2 at = clamp(out * 4 - 0.5, 0.0, 3.0), f = fract(at);
        int2 a = int2(at), b = min(a + 1, 3);
        return s.gain * mix(mix(s.gains[a.y * 4 + a.x], s.gains[a.y * 4 + b.x], f.x), mix(s.gains[b.y * 4 + a.x], s.gains[b.y * 4 + b.x], f.x), f.y);
    }

    /// One small square: the last turning point of its light and of its red, the way they go, and how long
    /// the last two rises still count.
    struct Cell { float light, rising, first, second; float red, redRising, redFirst, redSecond; float full, gain, keep, begun; };
    /// Every small square may become lighter, or redder, by a step that counts as half a flash only twice in
    /// a second. After that it stays a little below the step until one of the two is over. This holds where
    /// more than a tenth of the surroundings do the same. A thin bright line that passes a single
    /// square isn't a flash, and darkening it would leave a square dot.
    kernel void calm(texture2d<float> picture [[texture(0)]], texture2d<float, access::write> gains [[texture(1)]], texture2d<float> crowd [[texture(2)]], constant Look &k [[buffer(0)]],
                     device const Lights &s [[buffer(1)]], device Cell *cells [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
        uint2 grid = uint2(gains.get_width(), gains.get_height());
        device Cell &c = cells[at.y * grid.x + at.x];
        float2 one = 1 / float2(grid), uv = (float2(at) + 0.5) * one;
        float lod = max(0.0, log2(float(picture.get_width()) * one.x) - 1);
        float3 now = float3(0);
        for (int j = 0; j < 2; j++) { for (int i = 0; i < 2; i++) { now += 0.25 * picture.sample(smooth, uv + (float2(i, j) - 0.5) * 0.5 * one, level(lod)).rgb; } }
        now *= parts(uv, s);
        const float step = 0.075, below = 0.065, redStep = 15.0 / 320, redBelow = 13.0 / 320, second = 1.04;
        float dt = k.finish.w;
        if (k.finish.z > 100) { gains.write(float4(1), at); return; } // A still.
        c.first = max(0.0, c.first - dt); c.second = max(0.0, c.second - dt);
        float2 many = c.begun > 0.5 ? smoothstep(float2(0.1), float2(0.3), crowd.sample(smooth, uv, level(5.0)).rg) : float2(0);
        c.begun = 1;
        c.redFirst = max(0.0, c.redFirst - dt); c.redSecond = max(0.0, c.redSecond - dt);

        float l = dot(now, light), most = c.rising < 0.5 && c.second > 0 ? c.light + below : 1e3;
        // It is let go slowly.
        float gain = min(min(1.0, c.gain + 1.2 * dt), mix(1.0, min(1.0, most / max(l, 1e-5)), many.x));
        c.gain = gain; l *= gain; now *= gain;
        if (c.rising > 0.5) { if (l > c.light) { c.light = l; } else if (c.light - l >= step) { c.rising = 0; c.light = l; } }
        else if (l < c.light) { c.light = l; } else if (l - c.light >= step) { c.rising = 1; c.light = l; c.second = c.first; c.first = second; }

        float red = max(0.0, now.r - now.g - now.b), full = now.r > 0.76 * (now.r + now.g + now.b) && red > 0 ? 1 : 0;
        float mostRed = c.redRising < 0.5 && c.redSecond > 0 ? c.red + redBelow : 1e3;
        // Less red at the same light.
        float keep = min(min(1.0, c.keep + 1.2 * dt), red > mostRed ? mix(1.0, (mostRed + l) / max(red + l, 1e-5), many.y) : 1.0);
        c.keep = keep; red = max(0.0, keep * (now.r - now.g - now.b + l) - l);
        if (c.redRising > 0.5) { if (red > c.red) { c.red = red; c.full = full; } else if (c.red - red >= redStep) { c.redRising = 0; c.red = red; c.full = full; } }
        else if (red < c.red) { c.red = red; c.full = full; }
        else if (red - c.red >= redStep) { if (max(full, c.full) > 0.5) { c.redSecond = c.redFirst; c.redFirst = second; } c.redRising = 1; c.red = red; c.full = full; }
        gains.write(float4(gain, keep, 0, 1), at);
    }
    /// Which squares are at their limit, for the next frame.
    kernel void gather(texture2d<float, access::write> crowd [[texture(0)]], device const Cell *cells [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
        device const Cell &c = cells[at.y * crowd.get_width() + at.x];
        crowd.write(float4(c.second > 0 ? 1 : 0, c.redSecond > 0 ? 1 : 0, 0, 1), at);
    }
    /// Spreads every limit over its neighbours: the lowest around, then an average of those. So each square
    /// stays within its own limit, and nothing has an edge.
    kernel void soften(texture2d<float> gains [[texture(0)]], texture2d<float, access::write> soft [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
        int2 end = int2(gains.get_width(), gains.get_height()) - 1;
        float2 sum = 0;
        for (int j = -1; j < 2; j++) { for (int i = -1; i < 2; i++) {
            float2 least = 1;
            for (int y = -1; y < 2; y++) { for (int x = -1; x < 2; x++) { least = min(least, gains.read(uint2(clamp(int2(at) + int2(i + x, j + y), int2(0), end))).rg); } }
            sum += least * float(2 - abs(i)) * float(2 - abs(j)) / 16;
        } }
        soft.write(float4(sum, 0, 1), at);
    }
    fragment float4 present(Corner in [[stage_in]], constant Look &k [[buffer(0)]], device const Lights &s [[buffer(1)]], texture2d<float> picture [[texture(0)]], texture2d<float> gains [[texture(1)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 out = in.position.xy / k.screenSize.xy, calm = 0, cell = 0.5 / float2(gains.get_width(), gains.get_height());
        for (int j = -1; j < 2; j += 2) { for (int i = -1; i < 2; i += 2) { calm += 0.25 * gains.sample(smooth, out + float2(i, j) * cell).rg; } }
        float3 c = picture.sample(smooth, out).rgb * parts(out, s) * calm.x;
        c = max(mix(float3(dot(c, light)), c, calm.y), 0.0);
        float noise = scatter(int2(in.position.xy)) - 0.5; // Keeps slow gradients free of bands.
        return float4(max(c + noise * (0.0012 + 0.006 * c), 0.0), 1);
    }
    """
}
