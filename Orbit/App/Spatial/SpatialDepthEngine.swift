import CoreML
import CoreVideo
import Foundation
import Vision

// ORBIT SPATIAL DEPTH, the device half. Runs Apple's Core ML build of Depth Anything V2 Small (Apache-2.0,
// 6-bit palettised, ~19 MB) on the Neural Engine, one pass in flight at a time, off the main thread. The map it
// returns is relative; SpatialDepth.swift fits it to ARKit's metric points before anything uses it.

final class SpatialDepthEngine {
    static let modelName = "DepthAnythingV2SmallF16P6"

    private let queue = DispatchQueue(label: "orbit.spatial.depth", qos: .userInitiated)
    private var model: VNCoreMLModel? = nil
    private var loaded = false
    /// nil until the first pass tries to load the model; false if the model isn't in the bundle or won't load.
    private(set) var available: Bool? = nil

    private static func loadModel() -> VNCoreMLModel? {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        var url: URL? = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc")
        if url == nil, let pkg = Bundle.main.url(forResource: modelName, withExtension: "mlpackage") {
            url = try? MLModel.compileModel(at: pkg)
        }
        guard let u = url, let ml = try? MLModel(contentsOf: u, configuration: cfg) else { return nil }
        return try? VNCoreMLModel(for: ml)
    }

    /// Estimates relative depth for an ARKit captured image. Completes on the main queue.
    func estimate(_ buffer: CVPixelBuffer, orientation: DepthOrientation,
                  completion: @escaping (DepthMap?, Bool, Double) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.loaded {
                self.loaded = true
                self.model = Self.loadModel()
            }
            let ok: Bool = self.model != nil
            let start = DispatchTime.now().uptimeNanoseconds
            var map: DepthMap? = nil
            if let model = self.model {
                let request = VNCoreMLRequest(model: model)
                request.imageCropAndScaleOption = .scaleFill
                let handler = VNImageRequestHandler(cvPixelBuffer: buffer,
                                                    orientation: orientation == .portrait ? .right : .up,
                                                    options: [:])
                if (try? handler.perform([request])) != nil,
                   let obs = request.results?.first as? VNPixelBufferObservation {
                    map = Self.read(obs.pixelBuffer, orientation: orientation)
                }
            }
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            DispatchQueue.main.async {
                self.available = ok
                completion(map, ok, seconds)
            }
        }
    }

    /// Copies a one-channel output image into floats, whatever precision Core ML handed back.
    static func read(_ pb: CVPixelBuffer, orientation: DepthOrientation) -> DepthMap? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w: Int = CVPixelBufferGetWidth(pb)
        let h: Int = CVPixelBufferGetHeight(pb)
        let bpr: Int = CVPixelBufferGetBytesPerRow(pb)
        let format: OSType = CVPixelBufferGetPixelFormatType(pb)
        guard w > 1, h > 1 else { return nil }
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = base.advanced(by: y * bpr)
            switch format {
            case kCVPixelFormatType_OneComponent16Half, kCVPixelFormatType_DepthFloat16,
                 kCVPixelFormatType_DisparityFloat16:
                let p = row.assumingMemoryBound(to: Float16.self)
                for x in 0..<w { out[y * w + x] = Float(p[x]) }
            case kCVPixelFormatType_OneComponent32Float, kCVPixelFormatType_DepthFloat32,
                 kCVPixelFormatType_DisparityFloat32:
                let p = row.assumingMemoryBound(to: Float.self)
                for x in 0..<w { out[y * w + x] = p[x] }
            case kCVPixelFormatType_OneComponent8:
                let p = row.assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { out[y * w + x] = Float(p[x]) }
            case kCVPixelFormatType_OneComponent16:
                let p = row.assumingMemoryBound(to: UInt16.self)
                for x in 0..<w { out[y * w + x] = Float(p[x]) }
            default:
                return nil
            }
        }
        return DepthMap(width: w, height: h, values: out, orientation: orientation)
    }
}
