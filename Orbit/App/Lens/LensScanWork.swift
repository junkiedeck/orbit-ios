import CoreImage
import CoreLocation
import CoreVideo
import Foundation
import SwiftUI
import UIKit
import Vision

// ORBIT LENS on-device scan work (OCR, barcodes, crops, JPEG) on a background queue, the local voice-command parser
// (NSRegularExpression only), and the last known location for BIZ.

/// A barcode or QR code read on the phone.
struct LensCode {
    let payload: String
    let kind: String
}

enum LensScanWork {
    private static let queue = DispatchQueue(label: "orbit.lens.scan", qos: .userInitiated)

    /// Runs `work` on the scan queue.
    static func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            queue.async { cont.resume(returning: work()) }
        }
    }

    /// Any UIImage (EXIF-rotated photos included) redrawn upright, the long side at most `maxSide` pixels.
    static func upright(_ img: UIImage, maxSide: CGFloat) -> CGImage? {
        let w: CGFloat = img.size.width * img.scale
        let h: CGFloat = img.size.height * img.scale
        guard w > 1, h > 1 else { return nil }
        let longSide: CGFloat = max(w, h)
        let k: CGFloat = min(1, maxSide / longSide)
        let size = CGSize(width: max(1, (w * k).rounded()), height: max(1, (h * k).rounded()))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return out.cgImage
    }

    /// Copies a normalized region (Vision coordinates) out of a camera frame, so the camera's pool is never held.
    static func crop(_ pb: CVPixelBuffer, region: CGRect) -> CGImage? {
        let w = CGFloat(CVPixelBufferGetWidth(pb))
        let h = CGFloat(CVPixelBufferGetHeight(pb))
        guard w > 1, h > 1 else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        let px = CGRect(x: region.minX * w, y: region.minY * h, width: region.width * w, height: region.height * h)
            .integral.intersection(full)
        guard !px.isNull, px.width >= 32, px.height >= 32 else { return nil }
        return LensFrameSource.ciContext.createCGImage(CIImage(cvPixelBuffer: pb), from: px)
    }

    static func resize(_ img: CGImage, maxSide: CGFloat) -> CGImage {
        let w = CGFloat(img.width)
        let h = CGFloat(img.height)
        let longSide: CGFloat = max(w, h)
        guard longSide > maxSide, longSide > 0 else { return img }
        let k: CGFloat = maxSide / longSide
        let nw = max(1, Int((w * k).rounded()))
        let nh = max(1, Int((h * k).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: CGFloat(nw), height: CGFloat(nh)))
        return ctx.makeImage() ?? img
    }

    static func thumb(_ img: CGImage) -> UIImage {
        UIImage(cgImage: resize(img, maxSide: 220))
    }

    /// Max 1600 px on the long side, quality 0.8.
    static func jpeg(_ img: CGImage) -> Data? {
        UIImage(cgImage: resize(img, maxSide: 1600)).jpegData(compressionQuality: 0.8)
    }

    /// Text lines, top to bottom.
    static func readText(_ img: CGImage, fast: Bool) -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = fast ? .fast : .accurate
        req.usesLanguageCorrection = !fast
        let handler = VNImageRequestHandler(cgImage: img, orientation: .up, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        let obs = (req.results ?? []).compactMap { $0 as? VNRecognizedTextObservation }
        var out: [(text: String, top: CGFloat)] = []
        for o in obs {
            guard let best = o.topCandidates(1).first else { continue }
            let s = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            out.append((text: s, top: o.boundingBox.maxY))
        }
        out.sort { $0.top > $1.top }
        return Array(out.prefix(60)).map { $0.text }
    }

    static func readCodes(_ img: CGImage) -> [LensCode] {
        let req = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: img, orientation: .up, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        let obs = (req.results ?? []).compactMap { $0 as? VNBarcodeObservation }
        var out: [LensCode] = []
        var seen = Set<String>()
        for o in obs {
            guard let raw = o.payloadStringValue else { continue }
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.isEmpty || seen.contains(p) { continue }
            seen.insert(p)
            let kind = o.symbology.rawValue.lowercased().contains("qr") ? "QR code" : "Barcode"
            out.append(LensCode(payload: String(p.prefix(300)), kind: kind))
        }
        return Array(out.prefix(8))
    }

    /// Only when location is already allowed (the Lens never asks for it).
    static func knownLocation() -> (lat: Double, lon: Double)? {
        let lm = CLLocationManager()
        let s = lm.authorizationStatus
        guard s == .authorizedWhenInUse || s == .authorizedAlways, let l = lm.location else { return nil }
        return (lat: l.coordinate.latitude, lon: l.coordinate.longitude)
    }
}

/// Boxes a flag shared by two callbacks (whichever fires first wins).
final class LensOnce {
    private let lock = NSLock()
    private var fired = false

    /// True the first time only.
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}

// MARK: - Voice commands

enum LensVoiceCommand: Equatable {
    case scan
    case mode(String, String)            // scan sub-mode (read | guide | biz), question
    case tool(LensTool)
    case filter(LensFilter)
    case flip(Bool?)
    case torch(Bool?)
    case zoom(Bool)
    case close
    case question(String)
}

/// Local voice commands. Anything else is a question for Rose about what's in view.
enum LensVoiceParser {
    static func parse(_ raw: String) -> LensVoiceCommand {
        let trimmed = raw.replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = strip(trimmed, #"^(hey |ok |okay )?(orbit|rose)[, ]+"#)
        let t = spoken.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if t.isEmpty { return .question(trimmed) }
        if matches(#"^(please )?(scan|analy[sz]e|check|look at)( (this|that|it|here))?( please)?$"#, t) { return .scan }
        if matches(#"^(please )?read( (this|that|it|the text|that text))?( (out|aloud|to me))?( please)?$"#, t) {
            return .mode("read", "")
        }
        if matches(#"^(biz|business|biz mode|business mode|scan (the|this) (business|store|shop))$"#, t) { return .mode("biz", "") }
        if let g = groups(#"^(guide me|walk me through|show me how)(.*)$"#, t) {
            let rest = g[2].trimmingCharacters(in: .whitespaces)
            return .mode("guide", rest.isEmpty ? "" : spoken)
        }
        if matches(#"^guide( mode)?$"#, t) { return .mode("guide", "") }
        if matches(#"^(how (do|can|should) i|how to) .+$"#, t) { return .mode("guide", spoken) }
        if matches(#"^(open |use |switch to |start )?(live text|text mode|qr|qr code|scan (a )?qr( code)?)$"#, t) { return .tool(.text) }
        if matches(#"^(open |use |start )?(measure|measuring|ruler|tape measure)( mode)?$"#, t) { return .tool(.measure) }
        if matches(#"^(open |use |start )?(docs|document|documents|scan (a )?document|receipt|business card)( mode)?$"#, t) { return .tool(.docs) }
        if matches(#"^(open |use |start )?(look ?up|identify( this| that)?|what plant is this)( mode)?$"#, t) { return .tool(.lookup) }
        if matches(#"^(open |use |start )?(lift|lift it|lift (the )?subject|cut (it )?out)( mode)?$"#, t) { return .tool(.lift) }
        if matches(#"^(open |use |start )?(brand|brand colou?rs|colou?rs|palette)( mode)?$"#, t) { return .tool(.brand) }
        if matches(#"^(open |use |start |switch to )?(body|body tracking|pose|posture mode)( mode)?$"#, t) { return .tool(.body) }
        if matches(#"^(open |use |start |switch to )?(air|air mode|hands|hand control|gestures?)( mode)?$"#, t) { return .tool(.air) }
        if matches(#"^(open |use |start |switch to )?(objects|object mode|track|tracking|track objects)( mode)?$"#, t) { return .tool(.objects) }
        if matches(#"^(open |use |start |switch to )?(scan mode|normal|camera)$"#, t) { return .tool(.scan) }
        if matches(#"^(open |use |start |switch to )?(translate|translation|translator)( mode)?$"#, t) { return .tool(.translate) }
        if matches(#"^(open |use |start )?(count|count (things|objects|items|them)|counter)$"#, t) { return .tool(.count) }
        if matches(#"^(open |use |start )?(insight|insights|dossier)$"#, t) { return .tool(.insight) }
        if matches(#"^(open |use |start )?(vision fx|filters?|effects)$"#, t) { return .tool(.filters) }
        if matches(#"^(use |switch to |turn on )?(night vision|night mode|night)$"#, t) { return .filter(.night) }
        if matches(#"^(use |switch to |turn on )?(thermal|thermal vision|heat vision|heat)$"#, t) { return .filter(.thermal) }
        if matches(#"^(use |switch to |turn on )?(edges|edge vision|outline|outlines)$"#, t) { return .filter(.edges) }
        if matches(#"^(use |switch to |turn on )?(x ?-?ray|x ?-?ray vision)$"#, t) { return .filter(.xray) }
        if matches(#"^(use |switch to |turn on )?(hologram|holo|hologram vision)$"#, t) { return .filter(.holo) }
        if matches(#"^(selfie|selfie mode|front camera|use the front camera|switch to the front camera)$"#, t) { return .flip(true) }
        if matches(#"^(back camera|rear camera|use the back camera|switch to the back camera)$"#, t) { return .flip(false) }
        if matches(#"^(flip|flip it|flip the camera|flip camera|switch camera|switch the camera|turn around)$"#, t) { return .flip(nil) }
        if let g = groups(#"^(turn )?(the )?(flash ?light|flash|torch|light)( (on|off))?$"#, t) {
            return .torch(g[5].isEmpty ? nil : g[5] == "on")
        }
        if let g = groups(#"^turn (on|off) (the )?(flash ?light|flash|torch|light)$"#, t) { return .torch(g[1] == "on") }
        if let g = groups(#"^zoom (in|out)( more| a bit| please)?$"#, t) { return .zoom(g[1] == "in") }
        if matches(#"^(close|exit|done|quit|go back|bye|that's all|that is all)( (lens|vision|camera|orbit))?$"#, t) { return .close }
        return .question(spoken)
    }

    private static func strip(_ s: String, _ pattern: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    private static func matches(_ pattern: String, _ s: String) -> Bool { groups(pattern, s) != nil }

    /// Every capture group ("" for groups that didn't take part), or nil when it doesn't match.
    private static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }
}
