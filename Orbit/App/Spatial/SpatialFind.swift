import CoreImage
import ImageIO
import SceneKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import simd

// ORBIT 3.0 #4 Find Anything, on the phone. While "Remember things" is on in a saved, recognised Space, a small upright
// photo goes to Rose's PC every 2 seconds; its detector (jarvisx/orbit_find.py: D-FINE on Objects365) names keys,
// glasses, wallets, phones, remotes, tools and more, and the rig places each in the room by raycasting the box's
// centre. The PC keeps only small crops of what it found and where, never the photos. "Where are my keys?" answers
// from any Space; in the right one an arrow points the way. The math is in Core/FindMath.swift.

/// One thing the PC's detector named in a photo.
struct SpatialFound {
    let id: String
    let label: String
    let name: String
    let score: Double
    let centre: SIMD2<Float>                  // in the upright photo, 0...1
}

/// Where something was last seen.
struct SpatialFindHit: Identifiable {
    let space: String
    let spaceName: String
    let label: String
    let name: String
    let pos: SIMD3<Float>
    let at: Double
    let thumb: String
    var id: String { space + "|" + label }

    var when: String {
        RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: at), relativeTo: Date())
    }
}

/// What the arrow points to.
struct SpatialFindTarget: Equatable {
    let name: String
    let pos: SIMD3<Float>
}

enum SpatialFindAPI {
    /// One upright photo; the things in it.
    static func frame(_ jpeg: Data) async throws -> [SpatialFound] {
        let d = try await RoseAPI.send("/api/orbit/find/frame", data: jpeg, type: "image/jpeg", timeout: 20)
        if !EarsAPI.flag(d["ok"]) {
            let e = EarsAPI.str(d["error"])
            throw EarsAPI.Failure(message: e.isEmpty ? "Rose's PC didn't look at that one." : e)
        }
        return ((d["found"] as? [[String: Any]]) ?? []).compactMap { f in
            guard let box = (f["box"] as? [Any])?.map({ EarsAPI.num($0) }), let c = FindMath.centre(box) else { return nil }
            return SpatialFound(id: EarsAPI.str(f["id"]), label: EarsAPI.str(f["label"]), name: EarsAPI.str(f["name"]),
                                score: EarsAPI.num(f["score"]), centre: c)
        }
    }

    static func seen(space: String, name: String, items: [[String: Any]]) async throws {
        _ = try await EarsAPI.call("/api/orbit/find", body: ["op": "seen", "space": space, "name": name, "items": items],
                                   timeout: 20)
    }

    /// "keys", "my glasses": the last place each matching thing was seen, in any Space.
    static func search(_ q: String) async throws -> [SpatialFindHit] {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let d = try await EarsAPI.call("/api/orbit/find?q=" + enc, timeout: 20)
        return ((d["found"] as? [[String: Any]]) ?? []).compactMap { hit($0, space: nil, spaceName: nil) }
    }

    /// Everything remembered in one Space.
    static func here(_ space: String) async throws -> [SpatialFindHit] {
        let d = try await EarsAPI.call("/api/orbit/find?space=" + space, timeout: 20)
        let name = EarsAPI.str(d["name"])
        let items = (d["items"] as? [String: [String: Any]]) ?? [:]
        return items.compactMap { label, rec in
            var r = rec
            r["label"] = label
            return hit(r, space: space, spaceName: name)
        }
        .sorted { $0.at > $1.at }
    }

    static func forget(_ space: String, label: String) async throws {
        _ = try await EarsAPI.call("/api/orbit/find", body: ["op": "forget", "space": space, "label": label], timeout: 20)
    }

    static func thumb(_ space: String, _ f: String) async -> UIImage? {
        let s = space.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let n = f.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let d = try? await RoseAPI.data("/api/orbit/find/thumb?space=\(s)&f=\(n)") else { return nil }
        return UIImage(data: d)
    }

    private static func hit(_ r: [String: Any], space: String?, spaceName: String?) -> SpatialFindHit? {
        let p = ((r["pos"] as? [Any]) ?? []).map { Float(EarsAPI.num($0)) }
        guard p.count == 3, p.allSatisfy({ $0.isFinite }) else { return nil }
        return SpatialFindHit(space: space ?? EarsAPI.str(r["space"]), spaceName: spaceName ?? EarsAPI.str(r["space_name"]),
                              label: EarsAPI.str(r["label"]), name: EarsAPI.str(r["name"]),
                              pos: SIMD3(p[0], p[1], p[2]), at: EarsAPI.num(r["at"]), thumb: EarsAPI.str(r["thumb"]))
    }
}

/// The camera picture as an upright photo, 640 pixels on its long side, for the detector.
enum SpatialFindPhoto {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func jpeg(_ pixels: CVPixelBuffer) -> Data? {
        let upright = CIImage(cvPixelBuffer: pixels).oriented(.right)
        let e = upright.extent
        let long = max(e.width, e.height)
        guard long > 0 else { return nil }
        let s = min(1, CGFloat(FindMath.photoSide) / long)
        let small = upright.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1.0])
        let rect = CGRect(x: 0, y: 0, width: (e.width * s).rounded(.down), height: (e.height * s).rounded(.down))
        guard let cg = context.createCGImage(small, from: rect) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

// MARK: - The sheet

@MainActor
final class SpatialFindModel: ObservableObject {
    @Published private(set) var hits: [SpatialFindHit] = []
    @Published private(set) var here: [SpatialFindHit] = []
    @Published private(set) var thumbs: [String: UIImage] = [:]
    @Published private(set) var searching = false
    @Published private(set) var searched = false
    @Published var problem: String?

    func search(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        searching = true
        problem = nil
        Task {
            do {
                let found = try await SpatialFindAPI.search(t)
                hits = found
                for h in found { thumb(h) }
            } catch {
                problem = EarsAPI.message(error)
            }
            searching = false
            searched = true
        }
    }

    func loadHere(_ space: String) {
        Task {
            guard let list = try? await SpatialFindAPI.here(space) else { return }
            here = list
            for h in list { thumb(h) }
        }
    }

    func forget(_ h: SpatialFindHit) {
        Task {
            do {
                try await SpatialFindAPI.forget(h.space, label: h.label)
                here.removeAll { $0.id == h.id }
                hits.removeAll { $0.id == h.id }
            } catch {
                problem = EarsAPI.message(error)
            }
        }
    }

    private func thumb(_ h: SpatialFindHit) {
        guard !h.thumb.isEmpty, thumbs[h.id] == nil else { return }
        Task {
            if let img = await SpatialFindAPI.thumb(h.space, h.thumb) { thumbs[h.id] = img }
        }
    }
}

struct SpatialFindSheet: View {
    @ObservedObject var rig: SpatialRig
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = SpatialFindModel()
    @State private var query = ""

    private static let quick = ["keys", "glasses", "wallet", "phone", "remote"]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    rememberCard
                    searchCard
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    results
                    hereList
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { if let s = rig.spaceID { model.loadHere(s.uuidString) } }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT Spatial")
                Text("Find Anything")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }

    private var rememberCard: some View {
        let on = Binding<Bool>(get: { rig.findOn }, set: { rig.setFind($0) })
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: on) {
                Text("Remember things in " + (rig.spaceName ?? "this space"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
            }
            .tint(Color.chromeOnline)
            .disabled(!rig.findReady && !rig.findOn)
            Text(rig.findReady
                 ? "While this is on, ORBIT sends a small photo to your PC every 2 seconds. Your PC keeps only small crops of the things it finds (keys, glasses, a wallet…) and where they were, never the photos."
                 : "Save this space first (Spaces), or load a saved one and let ORBIT recognise it: then it knows where things are in it.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            if let n = rig.findNote {
                Text(n)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
            }
        }
        .padding(14)
        .chromeGlass(radius: 18)
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("Where are my…")
            HStack(spacing: 10) {
                TextField("keys", text: $query)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.chromeText)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { model.search(query) }
                    .padding(10)
                    .chromeInset(radius: 12)
                ChromePill(title: model.searching ? "Looking…" : "Find", trailing: "magnifyingglass", height: 38,
                           fontSize: 13) { model.search(query) }
                    .disabled(model.searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(spacing: 8) {
                ForEach(SpatialFindSheet.quick, id: \.self) { q in
                    Button {
                        Haptics.select()
                        query = q
                        model.search(q)
                    } label: {
                        Text(q)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.chromeText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        if !model.hits.isEmpty {
            ChromeCaps("Last seen")
            ForEach(model.hits) { h in row(h, forget: false) }
        } else if model.searched && !model.searching && model.problem == nil {
            Text("ORBIT hasn't seen that yet. Turn on Remember things and look around the rooms you've saved.")
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var hereList: some View {
        if !model.here.isEmpty {
            ChromeCaps("Remembered in " + (rig.spaceName ?? "this space"))
                .padding(.top, 4)
            ForEach(model.here) { h in row(h, forget: true) }
        }
    }

    private func row(_ h: SpatialFindHit, forget: Bool) -> some View {
        let inThisSpace = rig.spaceID?.uuidString == h.space
        let place: String = inThisSpace ? "here" : (h.spaceName.isEmpty ? "another space" : h.spaceName)
        return HStack(spacing: 12) {
            ZStack {
                Color.white.opacity(0.08)
                if let img = model.thumbs[h.id] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "viewfinder").foregroundStyle(Color.chromeText3)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(h.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                Text(place + " · " + h.when)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
            }
            Spacer(minLength: 0)
            if inThisSpace && rig.findReady {
                ChromePill(title: "Show me", trailing: "location.north.line", height: 34, fontSize: 13) {
                    rig.showFound(SpatialFindTarget(name: h.name, pos: h.pos))
                    dismiss()
                }
            } else {
                Text(inThisSpace ? "Look around first" : "Load it in Spaces")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.chromeText3)
            }
            if forget {
                Button {
                    model.forget(h)
                } label: {
                    Image(systemName: "xmark.circle").foregroundStyle(Color.chromeWarm).frame(width: 36, height: 36)
                }
                .accessibilityLabel("Forget " + h.name)
            }
        }
        .padding(10)
        .chromeGlass(radius: 16)
    }
}

// MARK: - The way to it

/// Over the camera: a marker on the thing when it's in view, otherwise an arrow at the edge pointing the way.
struct SpatialFindPointerView: View {
    let pointer: FindMath.Pointer
    let name: String

    var body: some View {
        let x = CGFloat(pointer.point.x)
        let y = CGFloat(pointer.point.y)
        let tag = name + " · " + FindMath.distance(pointer.metres)
        return ZStack {
            if pointer.onScreen {
                VStack(spacing: 6) {
                    Text(tag)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.chromeIce, in: Capsule())
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.chromeIce)
                }
                .position(x: x, y: y - 34)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 46))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.black.opacity(0.7), Color.chromeIce)
                        .rotationEffect(.radians(Double(pointer.angle)))
                    Text(tag)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.6), in: Capsule())
                }
                .position(x: x, y: y)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.linear(duration: 0.25), value: pointer)
        .accessibilityElement()
        .accessibilityLabel(pointer.onScreen ? name + " is in view, " + FindMath.distance(pointer.metres) + " away"
                                             : name + " is " + FindMath.distance(pointer.metres) + " away: turn toward the arrow")
    }
}
