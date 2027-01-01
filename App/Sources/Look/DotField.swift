import MetalKit
import SwiftUI

/// A few faint lights around a mark, after Reimei's dot shader. They thin out toward the edges of
/// the view and stay clear of its middle, where the mark stands. A new `beat` sends one ring out
/// from there. With Reduce Motion the lights hold still.
struct DotField: View {
    /// The colour of the brighter lights and of the glow under them.
    var color = DotField.violet
    var beat = 0

    static let violet = Color(red: 0x8f / 255, green: 0x7c / 255, blue: 1)

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.unseen) private var unseen
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        DotSurface(
            color: UIColor(color).light(scheme == .light ? .light : .dark), paper: scheme == .light ? 0 : 1, beat: beat,
            still: still, resting: unseen)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct DotSurface: UIViewRepresentable {
    let color: SIMD3<Float>
    /// The grey the dots lean to, which is black on a light page.
    let paper: Float
    let beat: Int
    let still: Bool
    let resting: Bool

    func makeUIView(context: Context) -> DotView { DotView(color: color, beat: beat) }

    func updateUIView(_ view: DotView, context: Context) {
        view.still = still
        view.resting = resting
        view.goal = color
        view.paper = paper
        view.beat = beat
    }

    static func dismantleUIView(_ view: DotView, coordinator: ()) { view.isPaused = true }
}

/// What the shader reads, laid out as its `Field` struct is.
private struct DotUniforms {
    var color = SIMD4<Float>(1, 1, 1, 1)
    var size = SIMD2<Float>(1, 1)
    var scale: Float = 1
    var time: Float = 0
    /// How far the ring has run, from 0 to 1, and how bright it still is.
    var reach: Float = 0
    var ring: Float = 0
}

/// Draws the lights with Metal. The shader is compiled once for all views when the first of them
/// appears, since the app is built without Metal's compiler.
private final class DotView: MTKView, MTKViewDelegate {
    /// How many frames a second the lights drift at.
    private static let drift = 30
    /// How long a ring takes to run out, in seconds.
    private static let crossing: Float = 1.4

    nonisolated private static let gpu = MTLCreateSystemDefaultDevice()
    private static let pipeline = Task.detached(priority: .userInitiated) { gpu.flatMap { compile($0) } }

    var paper: Float = 1 {
        didSet { if paper != oldValue { wake() } }
    }
    var goal: SIMD3<Float> {
        didSet { if goal != oldValue { wake() } }
    }
    var beat: Int {
        didSet {
            guard beat != oldValue, !still else { return }
            ring = 0
            wake()
        }
    }
    var still = false {
        didSet { if still != oldValue { wake() } }
    }
    /// Whether nobody sees the view.
    var resting = false {
        didSet { if resting != oldValue { wake() } }
    }

    private var ready: MTLRenderPipelineState?
    private var commands: MTLCommandQueue?
    private var last: CFTimeInterval?
    /// It starts where the picture that Reduce Motion keeps looks even.
    private var time: Float = 17
    private var color: SIMD3<Float>
    /// How far the ring has run, or nil when there is none.
    private var ring: Float?

    init(color: SIMD3<Float>, beat: Int) {
        (goal, self.color, self.beat) = (color, color, beat)
        super.init(frame: .zero, device: Self.gpu)
        isUserInteractionEnabled = false
        isOpaque = false
        layer.isOpaque = false
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        backgroundColor = .clear
        isPaused = true
        enableSetNeedsDisplay = false
        alpha = 0
        delegate = self
        commands = device?.makeCommandQueue()
        Task { [weak self] in
            let made = await Self.pipeline.value
            guard let self else { return }
            ready = made
            wake()
            UIView.animate(withDuration: 0.6) { self.alpha = made == nil ? 0 : 1 }
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    nonisolated private static func compile(_ device: MTLDevice) -> MTLRenderPipelineState? {
        do {
            let library = try device.makeLibrary(source: dotShader, options: nil)
            let shape = MTLRenderPipelineDescriptor()
            shape.vertexFunction = library.makeFunction(name: "dot_corner")
            shape.fragmentFunction = library.makeFunction(name: "dot_shade")
            shape.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: shape)
        } catch {
            NSLog("the dot field did not compile: %@", String(describing: error))
            return nil
        }
    }

    /// Runs the clock while there is something to see.
    private func wake() {
        guard ready != nil, window != nil, !resting else {
            isPaused = true
            last = nil
            return
        }
        preferredFramesPerSecond = fastest
        isPaused = false
    }

    private var fastest: Int { max(60, window?.screen.maximumFramesPerSecond ?? 60) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let window { contentScaleFactor = window.screen.scale }
        last = nil
        wake()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { wake() }

    /// Moves the colour and the ring a step on. Answers whether either still has a way to go.
    private func advance(_ step: Float) -> Bool {
        let way = goal - color
        let far = max(abs(way.x), abs(way.y), abs(way.z)) > 0.004
        color = far ? color + way * (1 - exp(-step * 4)) : goal
        guard let run = ring else { return far }
        ring = run + step / Self.crossing < 1 ? run + step / Self.crossing : nil
        return true
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let step = Float(min(0.05, now - (last ?? now)))
        last = now
        let moving = advance(step)
        if still {
            if !moving { isPaused = true }
        } else {
            time += step * 0.4
            let rate = moving ? fastest : Self.drift
            if preferredFramesPerSecond != rate { preferredFramesPerSecond = rate }
        }
        guard let ready, bounds.width > 0, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
            let buffer = commands?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        var field = DotUniforms()
        field.color = SIMD4(color, paper)
        field.size = SIMD2(Float(bounds.width), Float(bounds.height))
        field.scale = Float(drawableSize.width / bounds.width)
        field.time = time
        field.reach = ring ?? 0
        field.ring = ring.map { pow(1 - $0, 1.3) } ?? 0
        encoder.setRenderPipelineState(ready)
        encoder.setFragmentBytes(&field, length: MemoryLayout<DotUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

extension UIColor {
    /// The colour's red, green and blue in a light or a dark surrounding.
    fileprivate func light(_ style: UIUserInterfaceStyle) -> SIMD3<Float> {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (1, 1, 1, 1)
        resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(Float(r), Float(g), Float(b))
    }
}

/// Reimei's `dot_matrix.wgsl` in Metal's language, cut down to its drifting noise and its ripple.
/// Ordered dithering thins the lights out, and the pitch is rounded to whole pixels so every dot
/// is the same.
private let dotShader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Field {
        float4 color;
        float2 size;
        float scale;
        float time;
        float reach;
        float ring;
    };

    constant float PITCH = 6.0;
    constant float DOT = 0.36;

    static float cell_hash(float2 cell) {
        float2 p = fract(cell * float2(0.1618034, 0.2718282));
        p += dot(p, p.yx + float2(41.31, 17.47));
        return fract(p.x * p.y * 95.4307);
    }

    static float value_noise(float2 p) {
        float2 cell = floor(p);
        float2 t = p - cell;
        float2 f = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
        float a = cell_hash(cell);
        float b = cell_hash(cell + float2(1, 0));
        float c = cell_hash(cell + float2(0, 1));
        float d = cell_hash(cell + float2(1, 1));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    // The threshold of a cell in an 8 by 8 Bayer matrix.
    static float bayer(uint2 cell) {
        uint rank = 0u;
        for (uint bit = 0u; bit < 3u; bit++) {
            uint x = (cell.x >> bit) & 1u;
            uint y = (cell.y >> bit) & 1u;
            rank = rank * 4u + 2u * (x ^ y) + y;
        }
        return (float(rank) + 0.5) / 64.0;
    }

    static float grain(float2 at) {
        return fract(52.9829189 * fract(dot(floor(at), float2(0.06711056, 0.00583715))));
    }

    vertex float4 dot_corner(uint id [[vertex_id]]) {
        return float4(float(id & 1u) * 2.0 - 1.0, float(id >> 1u) * 2.0 - 1.0, 0.0, 1.0);
    }

    fragment float4 dot_shade(float4 pixel [[position]], constant Field &field [[buffer(0)]]) {
        float pitch = max(1.0, round(PITCH * field.scale));
        float2 pixels = field.size * field.scale;
        float2 offset = floor((floor(pixels / pitch) * pitch - pixels) * 0.5);
        float2 local = pixel.xy + offset;
        float2 cell = floor(local / pitch);
        float2 within = local - cell * pitch;
        float2 place = ((cell + 0.5) * pitch - offset) / field.scale;
        float2 from = place - field.size * 0.5;

        // One oval that ends inside the view, with room for the mark in its middle.
        float away = length(from / (field.size * 0.5));
        float inside = 1.0 - smoothstep(0.35, 0.98, away);
        float room = smoothstep(34.0, 74.0, length(from));
        float drift = value_noise(place * 0.016 + float2(0.35 * field.time, -0.22 * field.time));
        // The last few would stand alone and look like dust.
        float density = max(0.0, inside * room * mix(0.22, 0.56, drift) - 0.07);

        float front = 0.0;
        if (field.ring > 0.0) {
            float reach = (1.0 - pow(1.0 - field.reach, 2.0)) * 1.1;
            front = exp(-pow((reach - away) / 0.12, 2.0)) * field.ring;
            density = max(density, front * 0.8 * (1.0 - smoothstep(0.7, 1.0, away)) * room);
        }

        bool lit = density > bayer(uint2(max(cell, float2(0.0))));
        float3 ink = mix(mix(float3(field.color.w), field.color.rgb, 0.55), field.color.rgb, front);
        float strength = lit ? mix(0.2, 0.42, saturate(density * 1.4)) + 0.35 * front : 0.0;
        float size = max(1.0, round(pitch * DOT));
        float lead = floor((pitch - size) * 0.5);
        float covered = saturate(size * 0.5 + 0.5 - length(within - (lead + size * 0.5)));
        float alpha = strength * covered;

        // A soft light behind it all, broken up so it shows no steps.
        float far = length((pixel.xy / field.scale - field.size * 0.5) / (field.size * 0.5));
        float glow = pow(saturate(1.0 - far), 2.0) * (0.13 + 0.1 * field.ring);
        glow = max(0.0, glow + (grain(pixel.xy) - 0.5) / 255.0 * step(0.002, glow));
        return float4(ink * alpha + field.color.rgb * glow * (1.0 - alpha), alpha + glow * (1.0 - alpha));
    }
    """
