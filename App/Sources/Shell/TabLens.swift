import MetalKit
import UIKit

/// The icon of a tab with its name under it, as the bar draws it.
final class TabFace: UIView {
    static let side: CGFloat = 25
    /// Shown only in the bar whose tabs have a piece of glass of their own.
    let caption = UILabel()
    private let shape = CAShapeLayer()

    init(tab: TabID) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isUserInteractionEnabled = false
        shape.path = IconBook.path(tab.icon, weight: 1.9, solid: false)
            .applying(CGAffineTransform(scaleX: Self.side / 24, y: Self.side / 24)).cgPath
        layer.addSublayer(shape)
        caption.text = tab.title
        caption.font = UIFont(name: "Inter-Medium", size: 10)
        caption.sizeToFit()
        caption.center = CGPoint(x: Self.side / 2, y: Self.side / 2 + BarGeometry.caption)
        caption.layer.opacity = 0
        addSubview(caption)
    }

    required init?(coder: NSCoder) { nil }

    func paint(_ colour: UIColor, still: Bool) {
        guard shape.fillColor != colour.cgColor else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(still)
        CATransaction.setAnimationDuration(0.3)
        shape.fillColor = colour.cgColor
        CATransaction.commit()
        if !still {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            caption.layer.add(fade, forKey: "colour")
        }
        caption.textColor = colour
    }
}

/// The tabs as they look through the lifted lens. The system's clear glass draws the lens itself, but it
/// would blur what lies under it. So the icons lie over it, and this bends them at its rim and parts their
/// colours there, as the system's own tab bar does.
final class LensDrawing: MTKView, MTKViewDelegate {
    /// What the shader reads, laid out as its `Lens` struct is. All of it is in points of the view.
    private struct Uniforms {
        var pill = SIMD4<Float>()
        var size = SIMD2<Float>()
        var swell: Float = 1
        var lift: Float = 0
        var scale: Float = 1
    }

    /// How far the drawing reaches past the bar, which has to hold the lifted lens.
    private static let reach: CGFloat = 12

    nonisolated private static let gpu = MTLCreateSystemDefaultDevice()
    /// Compiled once, since the app is built without Metal's compiler.
    private static let pipeline = Task.detached(priority: .userInitiated) { gpu.flatMap { compile($0) } }

    private var ready: MTLRenderPipelineState?
    private var commands: MTLCommandQueue?
    private var picture: MTLTexture?
    private var lens = Uniforms()

    init() {
        super.init(frame: .zero, device: Self.gpu)
        isUserInteractionEnabled = false
        isOpaque = false
        layer.isOpaque = false
        backgroundColor = .clear
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isPaused = true
        enableSetNeedsDisplay = false
        isHidden = true
        delegate = self
        // A frame comes out together with the layers that moved in it.
        (layer as? CAMetalLayer)?.presentsWithTransaction = true
        commands = device?.makeCommandQueue()
        Task { [weak self] in
            let made = await Self.pipeline.value
            self?.ready = made
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    nonisolated private static func compile(_ device: MTLDevice) -> MTLRenderPipelineState? {
        do {
            let library = try device.makeLibrary(source: lensShader, options: nil)
            let shape = MTLRenderPipelineDescriptor()
            shape.vertexFunction = library.makeFunction(name: "lens_corner")
            shape.fragmentFunction = library.makeFunction(name: "lens_shade")
            shape.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: shape)
        } catch {
            NSLog("the lens of the tabs did not compile: %@", String(describing: error))
            return nil
        }
    }

    /// Takes a picture of the tabs in their colour, for a bar that lies open at `bar`. `faces` are given with
    /// the middle of each. It has to be called before a lens is lifted.
    func take(_ faces: [(TabFace, CGPoint)], bar: CGRect) {
        let region = bar.insetBy(dx: -bar.minX, dy: -Self.reach)
        frame = region
        let scale = window?.screen.scale ?? 3
        contentScaleFactor = scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: region.size, format: format).image { context in
            for (face, middle) in faces {
                context.cgContext.saveGState()
                context.cgContext.translateBy(
                    x: middle.x - region.minX - TabFace.side / 2, y: middle.y - region.minY - TabFace.side / 2)
                face.layer.render(in: context.cgContext)
                context.cgContext.restoreGState()
            }
        }
        guard let device, let drawn = image.cgImage else { return }
        picture = try? MTKTextureLoader(device: device).newTexture(cgImage: drawn, options: [.SRGB: false])
    }

    /// Draws the tabs behind a lens at `pill`, which counts from the superview. Answers whether it could.
    func show(pill: CGRect, swell: CGFloat, lift: CGFloat) -> Bool {
        guard ready != nil, picture != nil, bounds.width > 0 else {
            isHidden = true
            return false
        }
        lens.pill = SIMD4(
            Float(pill.minX - frame.minX), Float(pill.minY - frame.minY), Float(pill.width), Float(pill.height))
        lens.size = SIMD2(Float(bounds.width), Float(bounds.height))
        (lens.swell, lens.lift) = (Float(swell), Float(lift))
        lens.scale = Float(drawableSize.width / bounds.width)
        isHidden = false
        draw()
        return true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let ready, let picture, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
            let buffer = commands?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.setRenderPipelineState(ready)
        encoder.setFragmentBytes(&lens, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(picture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }
}

/// A capsule of glass over the picture of the tabs, which it enlarges. Light is bent toward the middle within `RIM` of the edge,
/// red less than blue.
private let lensShader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Lens {
        float4 pill;
        float2 size;
        float swell;
        float lift;
        float scale;
    };

    constant float RIM = 15.0;
    constant float BEND = 12.0;
    constant float ZOOM = 0.12;

    vertex float4 lens_corner(uint id [[vertex_id]]) {
        return float4(id & 1 ? 1.0 : -1.0, id & 2 ? 1.0 : -1.0, 0.0, 1.0);
    }

    fragment float4 lens_shade(float4 at [[position]], constant Lens &lens [[buffer(0)]],
                               texture2d<float> tabs [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_zero);
        float2 point = at.xy / lens.scale;
        float2 half_size = lens.pill.zw * 0.5;
        float2 middle = lens.pill.xy + half_size;
        float2 off = point - middle;
        float round = half_size.y;
        float2 out = float2(sign(off.x) * max(abs(off.x) - max(half_size.x - round, 0.0), 0.0), off.y);
        float far = length(out);
        float depth = round - far;
        float cover = clamp(depth * lens.scale + 0.5, 0.0, 1.0);
        if (cover <= 0.0) return float4(0.0);
        float2 way = far > 0.0 ? out / far : float2(0.0);
        float rim = clamp(1.0 - depth / RIM, 0.0, 1.0);
        float bend = (1.0 - sqrt(1.0 - 0.85 * rim * rim)) * BEND * lens.lift;
        float2 heart = lens.size * 0.5;
        float4 seen[3];
        for (int i = 0; i < 3; i++) {
            float2 from = middle + (off - way * bend * (0.92 + 0.08 * float(i))) / (1.0 + ZOOM * lens.lift);
            seen[i] = tabs.sample(smooth, (heart + (from - heart) / lens.swell) / lens.size);
        }
        float alpha = max(seen[0].a, max(seen[1].a, seen[2].a));
        return float4(seen[0].r, seen[1].g, seen[2].b, alpha) * cover;
    }
    """
