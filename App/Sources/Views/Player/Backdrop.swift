import Metal
import QuartzCore
import SwiftUI
import UIKit

/// The playing cover's colours behind the full player. It is a plain blur under the cover and the
/// queue, and slow waves of the same cover fade in over it while the lyrics show.
struct Backdrop: View {
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tones: CoverTones?

    var body: some View {
        let address = player.track.flatMap { player.large($0) }
        BackdropSurface(
            tones: tones, live: shell.present, waving: shell.mode == .lyrics,
            drifting: player.wantsPlay && !reduceMotion
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: address) {
            let next = await ImageStore.shared.tones(of: address)
            guard !Task.isCancelled else { return }
            tones = next ?? .neutral
        }
    }
}

private struct BackdropSurface: UIViewRepresentable {
    let tones: CoverTones?
    let live: Bool
    let waving: Bool
    let drifting: Bool

    func makeUIView(context: Context) -> BackdropView { BackdropView() }

    func updateUIView(_ view: BackdropView, context: Context) {
        view.update(tones: tones, live: live, waving: waving, drifting: drifting)
    }

    static func dismantleUIView(_ view: BackdropView, coordinator: ()) { view.stop() }
}

/// The colours of one cover made ready for the backdrop. Their brightness is brought into a narrow
/// dark range here, so white text reads over any cover without a veil on top.
final class CoverTones: Sendable {
    static let side = 96
    /// The size of `still`, which the screen stretches to its own.
    private static let stillWidth = 201
    private static let stillHeight = 437

    /// The softened cover as rows of RGBA, `side` texels each way. The waves are cut from it.
    let texels: [Float]
    /// The finished blur for the player without lyrics, shaded and dithered.
    let still: CGImage?

    /// What a song without a cover gives.
    static let neutral = CoverTones(pixels: [UInt8](repeating: 96, count: side * side * 4))

    convenience init?(_ image: UIImage) {
        guard let pixels = image.sampledPixels(side: Self.side) else { return nil }
        self.init(pixels: pixels)
    }

    /// Takes `side` by `side` RGBA pixels.
    private init(pixels: [UInt8]) {
        let toned = Self.toned(Self.merged(pixels))
        texels = Self.enriched(Self.blurred(toned, reach: 7))
        still = Self.still(from: Self.enriched(Self.blurred(toned, reach: 18)))
    }

    /// Runs neighbouring colours together as light does, on squared values. The bright parts of a
    /// cover win over the black between them, so dark areas take the hue of what is near them.
    private static func merged(_ pixels: [UInt8]) -> [Float] {
        let squared = pixels.map { Float($0) * Float($0) / 65025 }
        return blurred(squared, reach: 5).map { max(0, $0).squareRoot() }
    }

    private static func light(_ colours: [Float], _ at: Int) -> Float {
        0.2126 * colours[at] + 0.7152 * colours[at + 1] + 0.0722 * colours[at + 2]
    }

    private static func average(_ colours: [Float], _ value: (Int) -> Float) -> Float {
        stride(from: 0, to: colours.count, by: 4).reduce(0) { $0 + value($1) } / Float(colours.count / 4)
    }

    /// Moves the cover's average brightness into the dark range and flattens its contrast around
    /// that average. The curve has no floor or ceiling to run into, so no area turns flat. Hue and
    /// saturation keep their share of the brightness.
    private static func toned(_ colours: [Float]) -> [Float] {
        let mean = average(colours) { light(colours, $0) }
        let middle = 0.105 + 0.15 * (1 - exp(-mean / 0.22))
        var out = colours
        for at in stride(from: 0, to: colours.count, by: 4) {
            let old = light(colours, at)
            let new = middle * (1 + 0.55 * tanh((old - mean) * 0.34 / middle))
            for channel in 0..<3 {
                let chroma = (colours[at + channel] - old) / (old + 0.05)
                out[at + channel] = new * (1 + chroma)
            }
        }
        return out
    }

    /// Gives back the colour a wide blur averages away. Every place leans toward the cover's
    /// overall hue, which keeps grey patches out of a colourful cover, and loud colours level off.
    private static func enriched(_ colours: [Float]) -> [Float] {
        let mean = average(colours) { light(colours, $0) }
        let cast = (0..<3).map { channel in
            average(colours) { colours[$0 + channel] - light(colours, $0) } / max(mean, 0.001)
        }
        var out = colours
        for at in stride(from: 0, to: colours.count, by: 4) {
            let level = light(colours, at)
            let chroma = (0..<3).map { (colours[at + $0] - level) * 0.6 + cast[$0] * level * 0.4 }
            let reach = max(abs(chroma[0]), abs(chroma[1]), abs(chroma[2]))
            let limit = 0.59 * level
            let gain = reach > 0.00001 ? limit * tanh(reach * 2.5 / limit) / reach : 0
            for channel in 0..<3 { out[at + channel] = min(1, max(0, level + chroma[channel] * gain)) }
        }
        return out
    }

    /// Three passes of a box blur each way, which come close to a Gaussian. Edges are mirrored.
    private static func blurred(_ source: [Float], reach: Int) -> [Float] {
        var from = source
        var into = source
        let share = 1 / Float(reach * 2 + 1)
        func mirrored(_ index: Int) -> Int {
            index < 0 ? -index - 1 : index >= side ? 2 * side - 1 - index : index
        }
        for _ in 0..<3 {
            for (step, across) in [(4, side * 4), (side * 4, 4)] {
                for line in 0..<side {
                    for channel in 0..<3 {
                        let start = line * across + channel
                        var sum: Float = 0
                        for index in -reach...reach { sum += from[start + mirrored(index) * step] }
                        for index in 0..<side {
                            into[start + index * step] = sum * share
                            sum += from[start + mirrored(index + reach + 1) * step]
                            sum -= from[start + mirrored(index - reach) * step]
                        }
                    }
                }
                swap(&from, &into)
            }
        }
        return from
    }

    /// Draws the blur at half the screen's points, darker toward the bottom like the waves are,
    /// with a grain of one step that keeps eight bits from showing bands.
    private static func still(from tones: [Float]) -> CGImage? {
        let (width, height) = (stillWidth, stillHeight)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var noise = SystemRandomNumberGenerator()
        func place(_ index: Int, of count: Int) -> (Int, Float) {
            let at = (0.12 + 0.76 * (Float(index) + 0.5) / Float(count)) * Float(side) - 0.5
            return (Int(at), at - Float(Int(at)))
        }
        for y in 0..<height {
            let (row, down) = place(y, of: height)
            let t = min(1, max(0, ((Float(y) + 0.5) / Float(height) - 0.1) / 0.95))
            let shade = 1.05 - 0.5 * t * t * (3 - 2 * t)
            for x in 0..<width {
                let (column, along) = place(x, of: width)
                let near = (row * side + column) * 4
                let bits = noise.next()
                let grain = Float(bits & 0xffff) / 65536 + Float((bits >> 16) & 0xffff) / 65536 - 0.5
                for channel in 0..<3 {
                    let at = near + channel
                    let top = tones[at] + (tones[at + 4] - tones[at]) * along
                    let low = tones[at + side * 4]
                    let bottom = low + (tones[at + side * 4 + 4] - low) * along
                    let value = (top + (bottom - top) * down) * shade * 255 + grain
                    bytes[(y * width + x) * 4 + channel] = UInt8(min(255, max(0, value)))
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Holds the blur and the waves over it. Without Metal the waves never show and the blur stays.
private final class BackdropView: UIView {
    private let waves = WavesView()
    /// The blurs on screen, the newest last. There is more than one only during a cross-fade.
    private var stills: [CALayer] = []
    private var tones: CoverTones?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor(white: 0.1, alpha: 1)
        clipsToBounds = true
        addSubview(waves)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for still in stills { still.frame = bounds }
        CATransaction.commit()
        waves.frame = bounds
    }

    func update(tones next: CoverTones?, live: Bool, waving: Bool, drifting: Bool) {
        if let next, next !== tones {
            show(next, fading: live && tones != nil)
            tones = next
        }
        waves.update(tones: tones, live: live, shown: waving, drifting: drifting)
    }

    func stop() { waves.stop() }

    /// Lays the new blur over the old one and fades it in, so the light never dips between two.
    private func show(_ next: CoverTones, fading: Bool) {
        let still = CALayer()
        still.contents = next.still
        still.contentsGravity = .resize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        still.frame = bounds
        layer.insertSublayer(still, below: waves.layer)
        let covered = stills
        stills.append(still)
        CATransaction.setCompletionBlock { [weak self] in
            for old in covered { old.removeFromSuperlayer() }
            self?.stills.removeAll { layer in covered.contains { $0 === layer } }
        }
        if fading {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = WavesView.blendTime
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            still.add(fade, forKey: "fade")
        }
        CATransaction.commit()
    }
}

/// The waves in a layer of their own, drawn at half a pixel per point and stretched by the screen.
/// The clock runs only while something in the picture changes.
private final class WavesView: UIView {
    /// How long one song's colours take to become the next one's.
    static let blendTime = 0.8
    /// How fast the waves drift. The shader's own rates are for a speed of one.
    private static let speed = 1.6

    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }

    private var engine: WaveEngine?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?

    private var live = false
    private var shown = false
    private var drifting = false
    /// Whether the waves are on their way in or already in.
    private var risen = false
    /// Goes up with every fade, so the end of an overtaken one is told apart.
    private var fades = 0
    private var leaving = false
    /// Whether the picture differs from the last one drawn.
    private var stale = true

    /// The shader's own seconds so far. They stop with the song and go on from the same place.
    private var drift: Double = 10
    /// The speed of the movement from 0 to 1, eased so a pause does not stop it dead.
    private var pace: Double = 0

    private var tones: CoverTones?
    private var from: [Float] = []
    private var to: [Float] = []
    /// The two covers the waves are drawn from.
    private var plates: WavePlates?
    /// Counts the covers, so one that is overtaken while its textures are made is left out.
    private var turns = 0
    private var blend: Double = 1
    /// Frames that are not finished. A third one is skipped, since the screen has no room for it.
    private var pending = 0
    /// Where frames are drawn. Asking the screen for the next picture may take a while, which would
    /// hold up the main thread and with it the finger.
    private let painter = DispatchQueue(
        label: "org.sonorahq.sonora.backdrop", qos: .userInteractive, autoreleaseFrequency: .workItem)

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        isOpaque = true
        Task { [weak self] in
            let engine = await WaveEngine.shared.value
            self?.take(engine)
        }
    }

    required init?(coder: NSCoder) { nil }

    private func take(_ engine: WaveEngine?) {
        guard let engine else { return }
        self.engine = engine
        metal.device = engine.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.framebufferOnly = true
        if let tones { turn(to: tones.texels, fading: false) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: (bounds.width / 2).rounded(.up), height: (bounds.height / 2).rounded(.up))
        guard size.width > 0, size.height > 0, size != metal.drawableSize else { return }
        metal.drawableSize = size
        stale = true
        run()
    }

    func update(tones next: CoverTones?, live: Bool, shown: Bool, drifting: Bool) {
        let visible = self.live && (risen || leaving)
        self.live = live
        self.shown = shown
        self.drifting = drifting
        if let next, next !== tones {
            tones = next
            turn(to: next.texels, fading: visible && live)
        }
        if !shown, risen { sink() }
        run()
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// Starts the way to a new cover's colours from whatever mixture shows now. The mixture and the
    /// textures are made on another thread, and the waves go on with what they have meanwhile.
    private func turn(to texels: [Float], fading: Bool) {
        turns += 1
        let turn = turns
        guard let engine else { return }
        let (from, to, share) = (from, to, Float(eased))
        Task { [weak self] in
            let mixed = fading && !to.isEmpty
            let (start, made) = await Task.detached(priority: .userInitiated) {
                let start = mixed ? zip(from, to).map { $0 + ($1 - $0) * share } : texels
                return (start, engine.plates(from: mixed ? start : nil, to: texels))
            }.value
            guard let self, turn == turns, let made else { return }
            plates = made
            self.from = start
            self.to = texels
            blend = mixed ? 0 : 1
            stale = true
            run()
        }
    }

    private var eased: Double { blend * blend * (3 - 2 * blend) }

    private func rise() {
        risen = true
        leaving = false
        fades += 1
        UIView.animate(withDuration: 1, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.alpha = 1
        }
    }

    /// Fades the waves out. They keep moving until they are gone.
    private func sink() {
        risen = false
        fades += 1
        let fade = fades
        guard live else {
            layer.removeAllAnimations()
            alpha = 0
            leaving = false
            return
        }
        leaving = true
        UIView.animate(withDuration: 0.9, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.alpha = 0
        } completion: { _ in
            guard fade == self.fades else { return }
            self.leaving = false
            self.run()
        }
    }

    /// Whether the next tick has anything to do.
    private var busy: Bool {
        guard plates != nil, live, shown || leaving, metal.drawableSize.width > 0 else { return false }
        return stale || (shown && !risen) || drifting || pace > 0 || blend < 1
    }

    /// Starts or stops the clock to match what there is to do.
    private func run() {
        guard busy else {
            link?.isPaused = true
            last = nil
            return
        }
        if link == nil {
            let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let step = last.map { min(0.1, max(0, link.targetTimestamp - $0)) } ?? 0
        last = link.targetTimestamp
        let goal: Double = drifting ? 1 : 0
        pace += (goal - pace) * (1 - exp(-step * 4))
        if abs(goal - pace) < 0.01 { pace = goal }
        drift += step * pace * Self.speed
        blend = min(1, blend + step / Self.blendTime)
        stale = true
        if draw() {
            stale = false
            if shown, !risen { rise() }
        }
        run()
    }

    /// Has one frame drawn, or gives up at once when the last ones are not finished.
    private func draw() -> Bool {
        guard let engine, let plates, pending < 2 else { return false }
        let frame = SIMD4<Float>(Float(drift), Float(eased), Float(bounds.height / max(1, bounds.width)), 0)
        let metal = metal
        pending += 1
        painter.async { [weak self] in
            engine.draw(plates, frame, on: metal) {
                DispatchQueue.main.async { self?.pending -= 1 }
            }
        }
        return true
    }
}

/// Stands between the display link and the view, since a link keeps its target alive.
private final class Ticker: NSObject {
    private weak var view: WavesView?

    init(_ view: WavesView) { self.view = view }

    @objc func tick(_ link: CADisplayLink) {
        guard let view else { return link.invalidate() }
        MainActor.assumeIsolated { view.tick(link) }
    }
}

/// The covers the waves go from and to.
private struct WavePlates: @unchecked Sendable {
    let old: MTLTexture
    let new: MTLTexture
}

/// The compiled shader and what it takes to run it.
private final class WaveEngine: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    /// Compiled once, off the main thread, from the first time a song shows in the bar. Nil where
    /// Metal is missing or refuses the shader.
    static let shared = Task.detached(priority: .utility) { WaveEngine() }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "cover_screen")
            descriptor.fragmentFunction = library.makeFunction(name: "cover_waves")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("backdrop: no waves, the shader did not compile: %@", "\(error)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    /// The textures of two covers, the same one twice where nothing fades.
    func plates(from: [Float]?, to: [Float]) -> WavePlates? {
        guard let new = texture(of: to) else { return nil }
        guard let from else { return WavePlates(old: new, new: new) }
        return texture(of: from).map { WavePlates(old: $0, new: new) }
    }

    /// Half floats keep the steps between neighbouring texels finer than the screen shows.
    private func texture(of texels: [Float]) -> MTLTexture? {
        let side = CoverTones.side
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: side, height: side, mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)
        texels.map { Float16($0) }.withUnsafeBytes { bytes in
            texture?.replace(
                region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: bytes.baseAddress!,
                bytesPerRow: side * 8)
        }
        return texture
    }

    /// Draws one frame and calls `done` once it is finished or there is nothing to draw it on.
    func draw(
        _ plates: WavePlates, _ numbers: SIMD4<Float>, on layer: CAMetalLayer, then done: @escaping @Sendable () -> Void
    ) {
        let pass = MTLRenderPassDescriptor()
        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return done() }
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return done() }
        var frame = numbers
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout.size(ofValue: frame), index: 0)
        encoder.setFragmentTexture(plates.old, index: 0)
        encoder.setFragmentTexture(plates.new, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.addCompletedHandler { _ in done() }
        commands.present(drawable)
        commands.commit()
    }

    /// Three turned copies of the softened cover on a plane that slow sines bend. They melt into
    /// each other over most of the screen's width. The bends stay too weak to fold the plane and
    /// the mirrored edges of the blurred cover are level, so nothing leaves a crease.
    private static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Frame { float time; float blend; float aspect; float spare; };
        struct Corner { float4 position [[position]]; float2 uv; };

        vertex Corner cover_screen(uint id [[vertex_id]]) {
            float2 at = float2((id << 1) & 2, id & 2);
            Corner out;
            out.position = float4(at * float2(2, -2) + float2(-1, 1), 0, 1);
            out.uv = at;
            return out;
        }

        constexpr sampler soft(filter::linear, address::mirrored_repeat);

        static float3 copy(texture2d<float> old, texture2d<float> now, float blend, float2 p,
                           float2 centre, float turn, float twist, float scale) {
            float2 d = p - centre;
            float angle = turn + twist * exp(-dot(d, d) * 1.1);
            float c = cos(angle), s = sin(angle);
            float2 uv = 0.5 + float2(c * d.x - s * d.y, s * d.x + c * d.y) * scale;
            return mix(old.sample(soft, uv).rgb, now.sample(soft, uv).rgb, blend);
        }

        static float swell(float2 p, float angle, float offset) {
            float f = saturate((cos(angle) * p.x + sin(angle) * p.y - offset + 0.34) / 0.68);
            return f * f * f * (f * (f * 6 - 15) + 10);
        }

        static float grain(float2 p) {
            float3 q = fract(float3(p.xyx) * 0.1031);
            q += dot(q, q.yzx + 33.33);
            return fract((q.x + q.y) * q.z);
        }

        fragment float4 cover_waves(Corner in [[stage_in]], constant Frame &frame [[buffer(0)]],
                                    texture2d<float> old [[texture(0)]], texture2d<float> now [[texture(1)]]) {
            float t = frame.time, b = frame.blend;
            float2 p = (in.uv - 0.5) * float2(1, frame.aspect);
            p += 0.20 * sin(float2(1.30, 1.469) * p.yx + float2(0.23, -0.184) * t + float2(0.4, 1.78));
            p += 0.09 * sin(float2(2.10, 2.373) * p.yx + float2(-0.19, 0.152) * t + float2(2.6, 5.52));

            float3 c = 1.03 * copy(old, now, b, p, float2(0.1 * sin(t * 0.11), -0.45), t * 0.05, 1.2, 0.5);
            c = mix(c, 0.93 * copy(old, now, b, p, float2(0.3, 0.1 + 0.1 * cos(t * 0.1)), 2.2 - t * 0.06, -1.3, 0.55),
                    swell(p, 0.6 + 0.25 * sin(t * 0.09), 0.05 + 0.15 * sin(t * 0.13)));
            c = mix(c, 1.07 * copy(old, now, b, p, float2(-0.25, 0.75), 4.1 + t * 0.07, 1.3, 0.5),
                    swell(p, 1.9 + 0.25 * sin(t * 0.08 + 2), 0.35 + 0.15 * sin(t * 0.11 + 1)));

            float down = saturate((in.uv.y - 0.1) / 0.95);
            c *= 1.05 - 0.5 * down * down * (3 - 2 * down);
            float2 at = in.position.xy;
            float noise = grain(at) + grain(at + 71.7) - 1;
            return float4(c + noise / 255, 1);
        }
        """
}
