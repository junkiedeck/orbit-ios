import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UIKit

// ORBIT SPATIAL recorder: writes a session to Documents/Spatial/<date>/ (visible in Files › On My iPhone › ORBIT):
// session.jsonl (one SpatialFrameRecord per line, 10 Hz: camera pose, intrinsics, tracking, raw hand joints,
// gesture states), frames/ (480 px JPEGs, 5 Hz) and meta.json. Local only; nothing is uploaded. These recordings
// become replay fixtures for the Spatial core tests.

final class SpatialRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "orbit.spatial.recorder", qos: .utility)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let encoder = JSONEncoder()

    // Queue-owned.
    private var handle: FileHandle?
    private var folder: URL?

    // Main-owned counters for the HUD.
    private(set) var isRecording = false
    private(set) var records = 0
    private(set) var frames = 0
    private(set) var startedAt: Date?
    private var imageInFlight = false

    var status: String? {
        guard isRecording, let s = startedAt else { return nil }
        return String(format: "%.0f s · %d frames", Date().timeIntervalSince(s), frames)
    }

    /// Starts a session folder. Returns its name, or nil if it couldn't be created.
    func start(imageSize: CGSize) -> String? {
        guard !isRecording else { return nil }
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            f.locale = Locale(identifier: "en_US_POSIX")
            return f.string(from: Date())
        }()
        let dir: URL = docs.appendingPathComponent("Spatial", isDirectory: true).appendingPathComponent(stamp, isDirectory: true)
        do {
            try fm.createDirectory(at: dir.appendingPathComponent("frames", isDirectory: true), withIntermediateDirectories: true)
            let meta: [String: Any] = [
                "format": "orbitrec/2",                   // 2: + "h" lines (every hand pass + its events)
                "device": SpatialRecorder.machine(),
                "system": UIDevice.current.systemVersion,
                "started": ISO8601DateFormatter().string(from: Date()),
                "imageSize": [Double(imageSize.width), Double(imageSize.height)],
                "pixels": "captured-image (landscape sensor, origin top-left)",
                "camera": "camera-to-world, column-major",
            ]
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: dir.appendingPathComponent("meta.json"))
            let log: URL = dir.appendingPathComponent("session.jsonl")
            fm.createFile(atPath: log.path, contents: nil)
            let h = try FileHandle(forWritingTo: log)
            queue.sync {
                self.handle = h
                self.folder = dir
            }
        } catch {
            return nil
        }
        isRecording = true
        records = 0
        frames = 0
        startedAt = Date()
        return stamp
    }

    /// Appends a record; with `image`, also saves a downscaled frame (skipped if the previous one is still encoding,
    /// so ARKit's camera buffers are never held for long).
    func append(_ record: SpatialFrameRecord, image: CVPixelBuffer?) {
        guard isRecording else { return }
        var rec = record
        var buffer: CVPixelBuffer? = nil
        if let image, !imageInFlight {
            imageInFlight = true
            frames += 1
            rec.frame = String(format: "frames/f%06d.jpg", frames)
            buffer = image
        }
        records += 1
        let name: String? = rec.frame
        queue.async { [weak self] in
            guard let self, let h = self.handle else { return }
            if var line = try? self.encoder.encode(rec) {
                line.append(0x0A)
                try? h.write(contentsOf: line)
            }
            if let buffer, let name, let dir = self.folder {
                let ci: CIImage = CIImage(cvPixelBuffer: buffer).oriented(.right)
                let scale: CGFloat = 480 / max(ci.extent.width, 1)
                let small: CIImage = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let options: [CIImageRepresentationOption: Any] = [
                    CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.6,
                ]
                if let jpeg = self.context.jpegRepresentation(of: small, colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                              options: options) {
                    try? jpeg.write(to: dir.appendingPathComponent(name))
                }
                DispatchQueue.main.async { self.imageInFlight = false }
            }
        }
    }

    /// Appends any other line kind (orbitrec/2 "h" hand passes).
    func appendLine<T: Encodable>(_ value: T) {
        guard isRecording else { return }
        queue.async { [weak self] in
            guard let self, let h = self.handle, var line = try? self.encoder.encode(value) else { return }
            line.append(0x0A)
            try? h.write(contentsOf: line)
        }
    }

    /// Stops and returns (records, frames).
    @discardableResult
    func stop() -> (Int, Int) {
        guard isRecording else { return (0, 0) }
        isRecording = false
        queue.async { [weak self] in
            try? self?.handle?.close()
            self?.handle = nil
            self?.folder = nil
        }
        return (records, frames)
    }

    static func machine() -> String {
        var sys = utsname()
        uname(&sys)
        return withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
