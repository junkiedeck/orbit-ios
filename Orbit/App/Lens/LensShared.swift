import AVFoundation
import CoreImage
import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS (2026-11-28): the camera system, rebuilt. This file is the contract between the Lens core
// (camera, analysis, HUD, tool dock: Lens*.swift) and the Lens tools (Orbit/App/Lens/Tools/).
//
// Tool views the core presents (all dismiss through their onClose):
//   LensTextTool(onClose:onAsk:)                 Live Text + QR/barcodes (VisionKit DataScanner, its own camera)
//   LensLookUpTool(image:onClose:onAsk:)         Visual Look Up, Live Text and subject lift on a still (VisionKit)
//   LensLiftTool(image:onClose:onAsk:)           cut the subject out as a floating hologram (Vision, iOS 17)
//   LensMeasureTool(onClose:)                    AR distance measuring (ARKit, its own camera)
//   SpatialTool(onClose:)                        ORBIT Spatial: world tracking, 3D hands, pins (ARKit, its own camera)
//   LensDocsTool(onClose:onAsk:)                 document scanner -> text -> Rose (VisionKit, its own camera)
//   LensBrandTool(image:onClose:onAsk:)          brand colour palette from what you're looking at
//   LensFilterView(source:filter:)               live Vision FX renderer (Metal + Core Image) over the preview

/// Every tool in the Lens dock.
enum LensTool: String, CaseIterable, Identifiable {
    case scan, objects, spatial, text, lookup, lift, measure, docs, brand, filters, body, air, translate, insight, count

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scan: return "Scan"
        case .objects: return "Objects"
        case .spatial: return "Spatial"
        case .text: return "Live Text"
        case .lookup: return "Look Up"
        case .lift: return "Lift"
        case .measure: return "Measure"
        case .docs: return "Docs"
        case .brand: return "Brand"
        case .filters: return "Vision FX"
        case .body: return "Body"
        case .air: return "Air"
        case .translate: return "Translate"
        case .insight: return "Insight"
        case .count: return "Count"
        }
    }

    var icon: String {
        switch self {
        case .scan: return "viewfinder"
        case .objects: return "square.dashed.inset.filled"
        case .spatial: return "move.3d"
        case .text: return "text.viewfinder"
        case .lookup: return "sparkle.magnifyingglass"
        case .lift: return "lasso.and.sparkles"
        case .measure: return "ruler"
        case .docs: return "doc.viewfinder"
        case .brand: return "paintpalette"
        case .filters: return "camera.filters"
        case .body: return "figure.arms.open"
        case .air: return "hand.point.up.left"
        case .translate: return "character.bubble"
        case .insight: return "sparkles"
        case .count: return "number.circle"
        }
    }

    /// One line for the HUD when the tool is picked.
    var hint: String {
        switch self {
        case .scan: return "Point at anything. Tap the shutter and Rose explains it."
        case .objects: return "Live object tracking. Tap a box to lock it."
        case .spatial: return "ORBIT maps the room: surfaces, your hands in 3D, pins you place by pinching the air."
        case .text: return "Live text, phone numbers, links and QR codes."
        case .lookup: return "Identify plants, animals, landmarks, art and products."
        case .lift: return "Lift the subject out of the scene as a hologram."
        case .measure: return "Measure real distances in AR."
        case .docs: return "Scan documents, receipts and business cards."
        case .brand: return "Pull a business's brand colours for its new site."
        case .filters: return "Night, thermal, edges, x-ray and hologram vision."
        case .body: return "Body and face tracking in real time."
        case .air: return "Control the Lens with your hand: point, pinch, palm, fist."
        case .translate: return "Live translation over the camera. Freeze it, copy any line."
        case .insight: return "An instant on-device dossier: labels, text, codes, faces."
        case .count: return "Count bottles, people, chairs and more in a frozen frame."
        }
    }

    /// Apple's scanners and ARKit run their own camera: the Lens camera pauses while they're open.
    var ownCamera: Bool {
        self == .text || self == .measure || self == .docs || self == .translate || self == .spatial
    }

    /// These work on a frozen frame (the Lens freezes the newest frame, then opens the tool on it).
    var usesStill: Bool { self == .lookup || self == .lift || self == .brand || self == .insight || self == .count }
}

/// Live vision effects (rendered by LensFilterView).
enum LensFilter: String, CaseIterable, Identifiable {
    case none, night, thermal, edges, xray, holo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Normal"
        case .night: return "Night"
        case .thermal: return "Thermal"
        case .edges: return "Edges"
        case .xray: return "X-Ray"
        case .holo: return "Hologram"
        }
    }

    var icon: String {
        switch self {
        case .none: return "camera"
        case .night: return "moon.stars"
        case .thermal: return "thermometer.sun"
        case .edges: return "square.on.square.dashed"
        case .xray: return "rays"
        case .holo: return "cube.transparent"
        }
    }
}

/// A tool asks Rose about something: a question and, optionally, an image. The Lens runs it (a scan when there's an
/// image, a think otherwise) and shows the answer card.
typealias LensAsk = (_ question: String, _ image: UIImage?) -> Void

/// The newest camera frame, shared by the camera's video queue (writer) and renderers/tools (readers). Thread-safe.
/// Frames are already portrait (rotation set on the output connection) and mirrored for the front camera.
final class LensFrameSource {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    private var mirror = false
    private var stamp: Double = 0

    /// Shared Core Image context (GPU). Never create one per frame.
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    init() {}

    func put(_ pb: CVPixelBuffer, mirrored: Bool) {
        lock.lock()
        buffer = pb
        mirror = mirrored
        stamp = CACurrentMediaTime()
        lock.unlock()
    }

    func latest() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    var mirrored: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mirror
    }

    /// Seconds since the newest frame arrived (camera health; infinity before the first frame).
    var age: Double {
        lock.lock()
        defer { lock.unlock() }
        return stamp == 0 ? Double.infinity : CACurrentMediaTime() - stamp
    }

    func clear() {
        lock.lock()
        buffer = nil
        stamp = 0
        lock.unlock()
    }

    /// The newest frame as an upright UIImage, the long side at most `maxSide` points.
    func snapshot(maxSide: CGFloat = 1920) -> UIImage? {
        guard let pb = latest() else { return nil }
        var img = CIImage(cvPixelBuffer: pb)
        let ext: CGRect = img.extent
        let longSide: CGFloat = max(ext.width, ext.height)
        if longSide > maxSide {
            let k: CGFloat = maxSide / longSide
            img = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        guard let cg = LensFrameSource.ciContext.createCGImage(img, from: img.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
