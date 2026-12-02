import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS: Vision FX. An MTKView draws the newest camera frame (LensFrameSource) through a Core Image chain at
// 30 fps: night vision, thermal, edges, x-ray and hologram. One CIContext on the Metal device and one command queue
// for the life of the view; the generated pieces (thermal and edge maps, noise, scanlines) are built once.
// `.none` draws nothing (a clear frame, then the view pauses and hides).

struct LensFilterView: UIViewRepresentable {
    let source: LensFrameSource
    let filter: LensFilter

    init(source: LensFrameSource, filter: LensFilter) {
        self.source = source
        self.filter = filter
    }

    func makeCoordinator() -> LensFilterRenderer { LensFilterRenderer(source: source) }

    func makeUIView(context: Context) -> MTKView {
        let renderer = context.coordinator
        let v = MTKView(frame: .zero, device: renderer.device)
        v.framebufferOnly = false
        v.enableSetNeedsDisplay = false
        v.preferredFramesPerSecond = 30
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.autoResizeDrawable = true
        renderer.filter = filter
        v.delegate = renderer
        v.isPaused = filter == .none
        v.isHidden = filter == .none
        return v
    }

    func updateUIView(_ v: MTKView, context: Context) {
        let renderer = context.coordinator
        renderer.source = source
        guard renderer.filter != filter else { return }
        renderer.filter = filter
        if filter == .none {
            v.draw()                 // one clear frame so nothing stale remains
            v.isPaused = true
            v.isHidden = true
        } else {
            v.isHidden = false
            v.isPaused = false
        }
    }

    static func dismantleUIView(_ v: MTKView, coordinator: LensFilterRenderer) {
        v.isPaused = true
        v.delegate = nil
    }
}

// MARK: - Renderer

final class LensFilterRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    var source: LensFrameSource
    var filter: LensFilter = .none

    private let queue: MTLCommandQueue?
    private let context: CIContext?
    private let colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()
    private let born: CFTimeInterval = CACurrentMediaTime()

    // built once
    private let thermalMap: CIImage?
    private let edgeMap: CIImage?
    private let noise: CIImage?
    private let scanlines: CIImage?
    private let fineScanlines: CIImage?

    init(source: LensFrameSource) {
        self.source = source
        let dev: MTLDevice? = MTLCreateSystemDefaultDevice()
        device = dev
        queue = dev?.makeCommandQueue()
        if let dev {
            context = CIContext(mtlDevice: dev, options: [.cacheIntermediates: false])
        } else {
            context = nil
        }
        thermalMap = LensFilterRenderer.gradient([
            (0.00, 0.00, 0.00), (0.18, 0.05, 0.42), (0.62, 0.10, 0.75), (0.92, 0.12, 0.25),
            (1.00, 0.52, 0.05), (1.00, 0.92, 0.15), (1.00, 1.00, 1.00),
        ])
        edgeMap = LensFilterRenderer.gradient([
            (0.00, 0.00, 0.00), (0.16, 0.08, 0.40), (0.56, 0.40, 1.00), (0.80, 0.89, 1.00), (1.00, 1.00, 1.00),
        ])
        noise = CIFilter.randomGenerator().outputImage
        scanlines = LensFilterRenderer.stripes(width: 2, dark: 0.55)
        fineScanlines = LensFilterRenderer.stripes(width: 1.5, dark: 0.78)
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let queue, let context, let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else { return }
        let size: CGSize = view.drawableSize
        guard filter != .none, size.width > 0, size.height > 0, let pb = source.latest() else {
            clear(view, commandBuffer)
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }
        let frame = CIImage(cvPixelBuffer: pb)
        let t: Double = CACurrentMediaTime() - born
        let styled: CIImage = apply(filter, to: frame, time: t).cropped(to: frame.extent)
        let fitted: CIImage = aspectFill(styled, into: size)
        let bounds = CGRect(origin: .zero, size: size)
        context.render(fitted, to: drawable.texture, commandBuffer: commandBuffer, bounds: bounds,
                       colorSpace: colorSpace)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func clear(_ view: MTKView, _ commandBuffer: MTLCommandBuffer) {
        guard let pass = view.currentRenderPassDescriptor else { return }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let encoder: MTLRenderCommandEncoder? = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        encoder?.endEncoding()
    }

    /// Scale to cover the drawable (aspect fill) and centre it.
    private func aspectFill(_ image: CIImage, into size: CGSize) -> CIImage {
        let ext: CGRect = image.extent
        guard ext.width > 0, ext.height > 0, ext.width.isFinite, ext.height.isFinite else { return image }
        let s: CGFloat = max(size.width / ext.width, size.height / ext.height)
        let w: CGFloat = ext.width * s
        let h: CGFloat = ext.height * s
        let origin = CGAffineTransform(translationX: -ext.minX, y: -ext.minY)
        let scale = CGAffineTransform(scaleX: s, y: s)
        let center = CGAffineTransform(translationX: (size.width - w) / 2, y: (size.height - h) / 2)
        let moved: CIImage = image.transformed(by: origin).transformed(by: scale).transformed(by: center)
        return moved.cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: filters

    private func apply(_ filter: LensFilter, to image: CIImage, time: Double) -> CIImage {
        switch filter {
        case .none: return image
        case .night: return night(image, time: time)
        case .thermal: return thermal(image)
        case .edges: return edges(image)
        case .xray: return xray(image)
        case .holo: return holo(image, time: time)
        }
    }

    /// Night vision: brighter and punchier, green phosphor, live grain, thin scanlines.
    private func night(_ image: CIImage, time: Double) -> CIImage {
        let ext: CGRect = image.extent
        let controls = CIFilter.colorControls()
        controls.inputImage = image
        controls.brightness = 0.12
        controls.contrast = 1.35
        controls.saturation = 0
        let lifted = CIFilter.exposureAdjust()
        lifted.inputImage = controls.outputImage
        lifted.ev = 0.9
        let mono = CIFilter.colorMonochrome()
        mono.inputImage = lifted.outputImage
        mono.color = CIColor(red: 0.35, green: 1.0, blue: 0.45)
        mono.intensity = 1
        guard var out = mono.outputImage else { return image }

        if let noise {
            let dx: CGFloat = CGFloat.random(in: 0...512)
            let dy: CGFloat = CGFloat.random(in: 0...512)
            let shifted: CIImage = noise.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: ext)
            let grain = CIFilter.colorMatrix()
            grain.inputImage = shifted
            grain.rVector = CIVector(x: 0, y: 0.05, z: 0, w: 0)
            grain.gVector = CIVector(x: 0, y: 0.16, z: 0, w: 0)
            grain.bVector = CIVector(x: 0, y: 0.06, z: 0, w: 0)
            grain.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            grain.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            let add = CIFilter.additionCompositing()
            add.inputImage = grain.outputImage
            add.backgroundImage = out
            if let o = add.outputImage { out = o }
        }
        if let scanlines {
            let multiply = CIFilter.multiplyCompositing()
            multiply.inputImage = scanlines.cropped(to: ext)
            multiply.backgroundImage = out
            if let o = multiply.outputImage { out = o }
        }
        return out
    }

    /// Thermal: luminance mapped through black > indigo > magenta > red > orange > yellow > white.
    private func thermal(_ image: CIImage) -> CIImage {
        let gray = CIFilter.colorControls()
        gray.inputImage = image
        gray.saturation = 0
        gray.contrast = 1.15
        guard let thermalMap, let lum = gray.outputImage else { return gray.outputImage ?? image }
        let map = CIFilter.colorMap()
        map.inputImage = lum
        map.gradientImage = thermalMap
        return map.outputImage ?? lum
    }

    /// Edges: strong edge detection, tinted violet into ice on black, with a soft bloom.
    private func edges(_ image: CIImage) -> CIImage {
        let detect = CIFilter.edges()
        detect.inputImage = image
        detect.intensity = 9
        let gray = CIFilter.colorControls()
        gray.inputImage = detect.outputImage
        gray.saturation = 0
        gray.contrast = 1.2
        guard let lines = gray.outputImage else { return image }
        var out: CIImage = lines
        if let edgeMap {
            let map = CIFilter.colorMap()
            map.inputImage = lines
            map.gradientImage = edgeMap
            if let o = map.outputImage { out = o }
        }
        let bloom = CIFilter.bloom()
        bloom.inputImage = out
        bloom.radius = 6
        bloom.intensity = 0.7
        return bloom.outputImage ?? out
    }

    /// X-ray: inverted, icy blue monochrome, hard contrast.
    private func xray(_ image: CIImage) -> CIImage {
        let invert = CIFilter.colorInvert()
        invert.inputImage = image
        let mono = CIFilter.colorMonochrome()
        mono.inputImage = invert.outputImage
        mono.color = CIColor(red: 0.62, green: 0.86, blue: 1.0)
        mono.intensity = 1
        let controls = CIFilter.colorControls()
        controls.inputImage = mono.outputImage
        controls.contrast = 1.55
        controls.brightness = -0.04
        controls.saturation = 1.1
        return controls.outputImage ?? image
    }

    /// Hologram: blue-violet tint, red and blue channels pulled apart (chromatic offset), drifting scanlines, glow.
    private func holo(_ image: CIImage, time: Double) -> CIImage {
        let ext: CGRect = image.extent
        let tint = CIFilter.colorMonochrome()
        tint.inputImage = image
        tint.color = CIColor(red: 0.55, green: 0.48, blue: 1.0)
        tint.intensity = 0.82
        let controls = CIFilter.colorControls()
        controls.inputImage = tint.outputImage
        controls.contrast = 1.15
        controls.brightness = 0.04
        controls.saturation = 1.2
        guard let base = controls.outputImage else { return image }

        // chromatic offset: split R, G, B; shift R right and B left; add them back together
        let shift: CGFloat = max(2, ext.width * 0.004)
        let red: CIImage = channel(base, keep: 0).transformed(by: CGAffineTransform(translationX: shift, y: 0))
        let green: CIImage = channel(base, keep: 1)
        let blue: CIImage = channel(base, keep: 2).transformed(by: CGAffineTransform(translationX: -shift, y: 0))
        let addRG = CIFilter.additionCompositing()
        addRG.inputImage = red
        addRG.backgroundImage = green
        let addRGB = CIFilter.additionCompositing()
        addRGB.inputImage = blue
        addRGB.backgroundImage = addRG.outputImage
        var out: CIImage = (addRGB.outputImage ?? base).cropped(to: ext)

        if let fineScanlines {
            let period: Double = 3.0
            let drift: CGFloat = CGFloat((time * 24).truncatingRemainder(dividingBy: period))
            let lines: CIImage = fineScanlines.transformed(by: CGAffineTransform(translationX: 0, y: drift)).cropped(to: ext)
            let multiply = CIFilter.multiplyCompositing()
            multiply.inputImage = lines
            multiply.backgroundImage = out
            if let o = multiply.outputImage { out = o }
        }
        let bloom = CIFilter.bloom()
        bloom.inputImage = out
        bloom.radius = 5
        bloom.intensity = 0.45
        return bloom.outputImage ?? out
    }

    /// One colour channel of an image (0 red, 1 green, 2 blue), opaque.
    private func channel(_ image: CIImage, keep index: Int) -> CIImage {
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        let m = CIFilter.colorMatrix()
        m.inputImage = image
        m.rVector = index == 0 ? CIVector(x: 1, y: 0, z: 0, w: 0) : zero
        m.gVector = index == 1 ? CIVector(x: 0, y: 1, z: 0, w: 0) : zero
        m.bVector = index == 2 ? CIVector(x: 0, y: 0, z: 1, w: 0) : zero
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        m.biasVector = zero
        return m.outputImage ?? image
    }

    // MARK: generated pieces (once)

    /// A 256x1 colour ramp through the given RGB stops (evenly spaced), for CIColorMap.
    private static func gradient(_ stops: [(Double, Double, Double)]) -> CIImage? {
        guard stops.count >= 2 else { return nil }
        let width = 256
        var raw = [UInt8](repeating: 255, count: width * 4)
        let segments: Double = Double(stops.count - 1)
        for x in 0..<width {
            let p: Double = Double(x) / Double(width - 1) * segments
            let i: Int = min(Int(p), stops.count - 2)
            let f: Double = p - Double(i)
            let a = stops[i]
            let b = stops[i + 1]
            let r: Double = a.0 + (b.0 - a.0) * f
            let g: Double = a.1 + (b.1 - a.1) * f
            let bl: Double = a.2 + (b.2 - a.2) * f
            raw[x * 4] = UInt8(max(0, min(255, (r * 255).rounded())))
            raw[x * 4 + 1] = UInt8(max(0, min(255, (g * 255).rounded())))
            raw[x * 4 + 2] = UInt8(max(0, min(255, (bl * 255).rounded())))
            raw[x * 4 + 3] = 255
        }
        let data = Data(raw)
        let space: CGColorSpace = CGColorSpaceCreateDeviceRGB()
        let size = CGSize(width: width, height: 1)
        return CIImage(bitmapData: data, bytesPerRow: width * 4, size: size, format: .RGBA8, colorSpace: space)
    }

    /// Horizontal scanlines: CIStripesGenerator makes vertical stripes, so turn them a quarter.
    private static func stripes(width: Float, dark: CGFloat) -> CIImage? {
        let gen = CIFilter.stripesGenerator()
        gen.center = CGPoint(x: 0, y: 0)
        gen.color0 = CIColor(red: 1, green: 1, blue: 1)
        gen.color1 = CIColor(red: dark, green: dark, blue: dark)
        gen.width = width
        gen.sharpness = 0.6
        guard let out = gen.outputImage else { return nil }
        return out.transformed(by: CGAffineTransform(rotationAngle: CGFloat.pi / 2))
    }
}
